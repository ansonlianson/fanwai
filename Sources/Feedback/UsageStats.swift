import Foundation
import SwiftUI

/// Anonymous usage counts (0.5.45, anson 11-30 「留存统计：要做」; privacy page 「匿名使用统计」).
/// Records what happened — opened, looked a song up, read the story, followed a relation —
/// never which song, never a name or any typed text. A separate random installation ID (not the
/// feedback one, not the 使用编号). Batched, kept on disk until sent, off in Settings.
/// Simulator and test runs never record: they would count as testers.
@MainActor @Observable final class UsageStats {
    static let shared = UsageStats()
    enum Name: String, Codable, Sendable {
        case open, lookupStart = "lookup_start", lookupDone = "lookup_done", storyRead = "story_read", workOpen = "work_open"
        case mapOpen = "map_open", mapWalk = "map_walk", share, star, listenElsewhere = "listen_elsewhere", feedback
        case updateSeen = "update_seen"
        /// 0.5.69 (91): how a 听歌识曲 attempt ended. The relay accepts it since 12-09 (10bf0d38).
        case recognize
    }
    struct Event: Codable, Sendable, Equatable {
        /// Lets the server drop a batch it already has (0.5.47: a resend after a cut-off reply
        /// counted events two or three times).
        var id: String? = UUID().uuidString.lowercased()
        let name: String
        let at: Date
        var props: [String: String]?
    }
    private struct State: Codable {
        var installationID = UUID()
        var queue: [Event] = []
    }
    struct Submission: Codable {
        var schemaVersion = 1
        let installationID: String
        let version: String
        let build: String
        let events: [Event]
    }
    /// Posts one encoded submission; returns the HTTP status, nil when the network failed.
    typealias Sender = @MainActor (Data) async -> Int?

    static let enabledKey = "usage.share"
    var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: Self.enabledKey)
            if !enabled { state.queue.removeAll(); persist() }
        }
    }
    var queued: [Event] { state.queue }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let live: Bool
    @ObservationIgnored private let sender: Sender
    @ObservationIgnored private var state = State()
    @ObservationIgnored private var sending = false
    @ObservationIgnored private var lastOpen = Date.distantPast
    @ObservationIgnored private var lastRead: [String: Date] = [:]
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    @ObservationIgnored private var openTask: Task<Void, Never>?
    @ObservationIgnored private var pendingEntry: String?

    static var defaultLive: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
        #endif
    }

    init(defaults: UserDefaults = .standard, directory: URL? = PianwaiRuntime.applicationDirectory("UsageStats"),
         live: Bool = UsageStats.defaultLive, sender: Sender? = nil) {
        self.defaults = defaults
        self.live = live
        self.sender = sender ?? UsageStats.post
        enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        file = directory?.appendingPathComponent("queue.json")
        // What an earlier instance queued for the disk is on it before this one reads.
        Self.disk.sync {}
        if let file, let data = try? Data(contentsOf: file), let saved = try? Self.decoder.decode(State.self, from: data) { state = saved }
    }

    /// Only coarse, song-free properties are accepted (keys and values are short codes).
    func record(_ name: Name, _ props: [String: String] = [:]) {
        guard enabled, live else { return }
        let clean = props.filter { $0.key.count <= 24 && $0.value.count <= 40 }
        state.queue.append(.init(name: name.rawValue, at: Date(), props: clean.isEmpty ? nil : clean))
        if state.queue.count > 400 { state.queue.removeFirst(state.queue.count - 400) }
        persist()
        flushSoon(after: state.queue.count >= 20 ? 0 : 60)
    }

    /// A story counts as read once per song page per 10 minutes (the page re-renders often).
    func storyRead(_ key: String, _ props: [String: String] = [:]) {
        if let last = lastRead[key], Date().timeIntervalSince(last) < 600 { return }
        lastRead[key] = Date()
        record(.storyRead, props)
    }

    /// Foreground: one `open` per 30 minutes, with where it came from. The scene turns active
    /// before `onOpenURL` arrives, so the entry is settled a moment later.
    func foreground() {
        openTask?.cancel()
        openTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard let self, !Task.isCancelled else { return }
            let entry = self.pendingEntry ?? "app"
            self.pendingEntry = nil
            self.openTask = nil
            guard Date().timeIntervalSince(self.lastOpen) > 30 * 60 || entry != "app" else { return }
            self.lastOpen = Date()
            self.record(.open, ["entry": entry])
        }
    }

    /// fanwai://lookup comes from the widget or a control; fanwai://task/… from the island.
    func cameFrom(_ url: URL) {
        pendingEntry = url.host == "lookup" ? "widget" : url.host == "task" ? "island" : "link"
        if openTask == nil { foreground() }
    }

    /// The app is going to the background: send what is queued now.
    func flushNow() { flushSoon(after: 0) }

    /// Coarse duration buckets, so a lookup's length is visible without exact timings.
    static func bucket(_ seconds: TimeInterval) -> String {
        seconds < 2 ? "instant" : seconds < 15 ? "<15s" : seconds < 40 ? "15-40s" : seconds < 90 ? "40-90s" : "90s+"
    }

    private func flushSoon(after seconds: Double) {
        // Never cancel a send in flight: the server may already have the batch, and a cancelled
        // reply looked like a failure, so the same events were sent again.
        if sending { flushAgain = true; return }
        flushTask?.cancel()
        flushTask = Task { @MainActor [weak self] in
            if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
            guard !Task.isCancelled else { return }
            await self?.flush()
        }
    }
    @ObservationIgnored private var flushAgain = false

    func flush() async {
        guard enabled, live, !sending, !state.queue.isEmpty else { return }
        sending = true
        defer {
            sending = false
            if flushAgain { flushAgain = false; flushSoon(after: 5) }
        }
        let batch = Array(state.queue.prefix(60))
        let info = Bundle.main.infoDictionary
        let submission = Submission(installationID: state.installationID.uuidString.lowercased(),
                                    version: info?["CFBundleShortVersionString"] as? String ?? "",
                                    build: info?["CFBundleVersion"] as? String ?? "", events: batch)
        guard let body = try? Self.encoder.encode(submission) else { return }
        guard let status = await sender(body) else { return } // offline: stays queued
        // 200 accepted; 400 a batch the server will never take (dropped, not retried forever).
        guard status == 200 || status == 400 else { return }
        state.queue.removeFirst(min(batch.count, state.queue.count))
        persist()
        if status == 200, !state.queue.isEmpty { flushSoon(after: 1) }
    }

    /// One at a time and in order, off the main thread (0.5.70): every counted tap used to write the file before the
    /// tap's own frame could be drawn.
    private static let disk = DispatchQueue(label: "xyz.fanwai.usage-stats", qos: .utility)
    private func persist() {
        guard let file, let data = try? Self.encoder.encode(state) else { return }
        Self.disk.async {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    private static func post(_ body: Data) async -> Int? {
        var request = URLRequest(url: URL(string: "https://api.fanwai.xyz/v1/events")!)
        request.httpMethod = "POST"; request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        guard let (_, response) = try? await session.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }

    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil; configuration.httpCookieStorage = nil; configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration)
    }()
}
