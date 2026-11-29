import Foundation
import Network
import Observation

/// Separate bounded queue: automatic events never use the manual-feedback quota.
@MainActor @Observable final class StarFeedbackOutbox {
    static let shared = StarFeedbackOutbox()
    typealias Sender = @Sendable (StarFeedbackSubmission) async throws -> Void
    private struct Pending { let capture: StarFeedbackCapture; let saved: Bool; let date: Date }
    private struct State: Codable {
        var installationID: UUID?
        var consent = "undecided"
        var sequence = 0
        var missed = 0
        var queue: [StarFeedbackSubmission] = []
    }
    private var state = State()
    private(set) var needsConsent = false
    private(set) var storageFailed = false
    var sharing: Bool { state.consent == "enabled" }
    var shouldCapture: Bool { readable && state.consent != "disabled" }
    var pendingCount: Int { state.queue.count }
    var missedCount: Int { state.missed }
    @ObservationIgnored private var pending: [Pending] = []
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let send: Sender
    @ObservationIgnored private var readable = true
    @ObservationIgnored private var draining: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var monitor: NWPathMonitor?
    @ObservationIgnored private var generation = 0

    init(directory: URL? = PianwaiRuntime.applicationDirectory("StarFeedback"),
         installationID: @escaping () -> UUID = { ResultFeedbackOutbox.shared.installationID }, sender: Sender? = nil) {
        file = directory?.appendingPathComponent("outbox.json")
        send = sender ?? Self.transmit
        if let file, FileManager.default.fileExists(atPath: file.path) {
            do { state = try ResultFeedbackOutbox.decoder().decode(State.self, from: Data(contentsOf: file)) }
            catch { readable = false; storageFailed = true }
        }
        // The manual-feedback queue may not have persisted its generated ID yet.
        // Freeze our identifier with consent so restarts keep one event sequence.
        if state.installationID == nil {
            state.installationID = state.queue.first?.installationID ?? installationID()
        }
    }
    func record(_ capture: StarFeedbackCapture, saved: Bool, now: Date = Date()) {
        guard readable else { return }
        let value = Pending(capture: capture, saved: saved, date: now)
        if state.consent == "undecided" {
            // Keep the first action frozen while the native permission dialog is up.
            if pending.count < 20 { pending.append(value) }
            needsConsent = true
        } else if sharing { enqueue(value); kick() }
    }
    func dismissConsent() { needsConsent = false }
    func setSharing(_ enabled: Bool) {
        guard readable else { return }
        let prior = state
        state.consent = enabled ? "enabled" : "disabled"
        if !enabled { state.queue.removeAll() }
        guard persist() else { state = prior; return }
        generation += 1
        needsConsent = false
        let waiting = pending; pending.removeAll()
        if enabled { for value in waiting { enqueue(value) }; kick() }
        else { retry?.cancel(); retry = nil }
    }
    private func enqueue(_ value: Pending) {
        guard let installationID = state.installationID else { return }
        let prior = state
        state.sequence += 1
        let snapshot = value.capture.snapshot.boundedForDelivery()
        let event = StarFeedbackSubmission(id: UUID(), installationID: installationID, sequence: state.sequence,
            action: value.saved ? "save" : "unsave", happenedAt: value.date,
            context: value.capture.context, snapshot: snapshot).boundedForDelivery()
        let encoder = ResultFeedbackOutbox.encoder()
        let bytes = (try? encoder.encode(event).count) ?? .max
        let currentBytes = (try? encoder.encode(state.queue).count) ?? .max
        if state.queue.count >= 250 || bytes > 128 * 1024 || currentBytes > 12 * 1024 * 1024 - bytes {
            state.missed += 1
        } else { state.queue.append(event) }
        if !persist() { state = prior; state.missed += 1 }
    }
    func start() {
        guard monitor == nil else { return }
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-isolate-data") { return }
        #endif
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            if path.status == .satisfied { Task { @MainActor [weak self] in await self?.flush() } }
        }
        monitor.start(queue: DispatchQueue(label: "fanwai.star.connection")); self.monitor = monitor
        if sharing, pendingCount > 0 { kick() }
    }
    private func kick() {
        Task { await flush() }
        guard retry == nil else { return }
        retry = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                guard let self, self.sharing, self.pendingCount > 0 else { break }
                await self.flush()
            }
            self?.retry = nil
        }
    }
    func flush() async {
        guard readable, sharing, !state.queue.isEmpty else { return }
        if let draining { await draining.value; return }
        let epoch = generation
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            for event in self.state.queue {
                guard self.sharing, self.generation == epoch, !Task.isCancelled else { break }
                do {
                    try await self.send(event)
                    guard self.generation == epoch else { break }
                    let prior = self.state
                    self.state.queue.removeAll { $0.id == event.id }
                    if !self.persist() { self.state = prior; break }
                } catch { break }
            }
        }
        draining = task; await task.value; draining = nil
    }
    @discardableResult private func persist() -> Bool {
        guard readable, let file else { storageFailed = true; return false }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ResultFeedbackOutbox.encoder().encode(state).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            storageFailed = false; return true
        } catch { storageFailed = true; return false }
    }
    nonisolated private static func transmit(_ event: StarFeedbackSubmission) async throws {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-isolate-data") { throw URLError(.notConnectedToInternet) }
        #endif
        var request = URLRequest(url: URL(string: "https://api.fanwai.xyz/v1/star-events")!)
        request.httpMethod = "POST"; request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try ResultFeedbackOutbox.encoder().encode(event)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let receipt = try? ResultFeedbackOutbox.decoder().decode(ResultFeedbackOutbox.Receipt.self, from: data),
              receipt.received, receipt.id == event.id else { throw URLError(.badServerResponse) }
    }
    nonisolated private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.httpCookieStorage = nil; config.httpShouldSetCookies = false
        config.timeoutIntervalForResource = 15
        return URLSession(configuration: config)
    }()
}
