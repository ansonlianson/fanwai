import Foundation
import Observation

enum LookupEntryError: Error, LocalizedError {
    case openApp, interrupted, failed(String?), cannotSave
    var errorDescription: String? {
        switch self {
        case .openApp: "请在番外中选择要查的歌。"
        case .interrupted: "查到一半停了，回到番外可以继续。"
        // The real cause (AUDIT-1210 ⑥), with what helps: 重查 for a passing failure, nothing more for one 重查 cannot fix.
        case .failed(let cause): cause ?? "这次没查成，回到番外可以重查。"
        case .cannotSave: "这次记录暂时没有保存到本机。"
        }
    }
}

/// The App and all main-process intents share the exact same library instance.
@MainActor
final class LookupRuntime {
    static let shared = LookupRuntime()
    private var attached: Library?
    var library: Library {
        if let attached { return attached }
        let library = Library(); attached = library; return library
    }
    func attach(_ library: Library) { attached = library }
    func libraryForApp(defaults: UserDefaults) -> Library {
        if let attached { return attached }
        let library = Library(defaults: defaults); attached = library; return library
    }
    lazy var coordinator = LookupCoordinator()
}

@MainActor @Observable
final class LookupCoordinator {
    struct Prepared: Sendable {
        let receipt: LookupTaskReceipt
        let subject: LeadSubject
        let needsWorker: Bool
        var retry = false
    }
    struct OpenRequest: Equatable {
        let id = UUID()
        let taskID: UUID
        let subjectID: String
    }
    static var shared: LookupCoordinator { LookupRuntime.shared.coordinator }
    let store: LookupTaskStore
    private let research: LeadResearch
    private let background: DiscoveryBackground
    @ObservationIgnored private var entries: [String: UUID] = [:]
    @ObservationIgnored private var observer: UUID?
    @ObservationIgnored private var progressListeners: [UUID: Progress] = [:]
    @ObservationIgnored var onChange: (@MainActor (LookupTaskReceipt) -> Void)?
    private(set) var lastReceipt: LookupTaskReceipt?
    private(set) var openRequest: OpenRequest?

    init(store: LookupTaskStore? = nil, research: LeadResearch? = nil, background: DiscoveryBackground? = nil) {
        self.store = store ?? LookupTaskStore()
        self.research = research ?? .shared
        self.background = background ?? .shared
        self.onChange = { LookupActivityController.shared.update($0) }
        observer = self.research.jobs.observe { [weak self] job in self?.changed(job) }
    }
    func prepareCurrent(in library: Library) async throws -> Prepared {
        guard library.playbackPlatform == .apple else { throw LookupEntryError.openApp }
        guard library.music.snapshot.authorization == .authorized else { throw LookupEntryError.openApp }
        // Refresh only; this never requests permission or starts/stops playback.
        await library.music.refresh()
        let snapshot = library.music.snapshot
        guard snapshot.status == .playing, snapshot.nowPlaying != nil else { throw LookupEntryError.openApp }
        library.receivePlayback(snapshot)
        guard let id = library.currentTrack else { throw LookupEntryError.openApp }
        return try prepare(id, in: library)
    }
    func prepare(_ id: WorkID, in library: Library) throws -> Prepared {
        let canonical = library.catalog.canonicalID(for: id)
        guard let work = library.catalog.works[canonical], work.isSong,
              let subject = research.subject(canonical.rawValue, library: library) else { throw LookupEntryError.openApp }
        if let entry = entries[subject.id], var receipt = store.records[entry] {
            receipt.lastRequestedAt = .now; receipt.viewedAt = nil
            do { try store.put(receipt) } catch { throw LookupEntryError.cannotSave }
            lastReceipt = receipt
            return Prepared(receipt: receipt, subject: subject, needsWorker: false)
        }
        // Reusing already saved work never launches a new paid lookup.
        let job = research.jobs.values[subject.id]
        let running = job?.active == true
        let cached = research.hasAcceptedReport(subject.id)
        if cached, !running, var saved = store.records.values.filter({ $0.subjectID == subject.id && $0.state == .saved })
            .max(by: { $0.createdAt < $1.createdAt }) {
            saved.viewedAt = nil; saved.lastRequestedAt = .now; saved.updatedAt = .now
            do { try store.put(saved) } catch { throw LookupEntryError.cannotSave }
            lastReceipt = saved
            return Prepared(receipt: saved, subject: subject, needsWorker: false)
        }
        var receipt = LookupTaskReceipt(subject: subject, artwork: work.art, date: running ? job!.startedAt : .now)
        receipt.lastRequestedAt = .now
        if running, let job { receipt.update(job) }
        if cached, !running { receipt.stage = .saved; receipt.state = .saved }
        do { try store.put(receipt) } catch { throw LookupEntryError.cannotSave }
        lastReceipt = receipt
        if running { entries[subject.id] = receipt.id }
        return Prepared(receipt: receipt, subject: subject, needsWorker: !cached && !running,
                        retry: !cached && !running && research.jobs.values[subject.id] != nil)
    }
    /// Called before the system wrapper. No worker is started until the wrapper
    /// grants execution; a rejected wrapper cannot leave an orphan lookup.
    func reserveIntent(_ prepared: Prepared) -> Bool {
        guard prepared.needsWorker, background.claimForIntent(prepared.subject.id) else { return false }
        entries[prepared.subject.id] = prepared.receipt.id
        return true
    }
    func run(_ prepared: Prepared, library: Library, progress: Progress? = nil) async throws {
        entries[prepared.subject.id] = prepared.receipt.id
        if let progress { progressListeners[prepared.receipt.id] = progress }
        defer {
            progressListeners[prepared.receipt.id] = nil
            entries[prepared.subject.id] = nil
            background.releaseIntent(prepared.subject.id)
        }
        try await withTaskCancellationHandler {
            await research.load(prepared.subject, library: library, force: prepared.retry)
            try Task.checkCancellation()
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(prepared.receipt.id, userInitiated: false) }
        }
        guard var receipt = store.records[prepared.receipt.id] else { throw LookupEntryError.cannotSave }
        if let job = research.jobs.values[prepared.subject.id] { receipt.update(job) }
        // Cache/legacy paths can complete without publishing a new worker job.
        if research.reports[prepared.subject.id]?.contextOnly != true,
           research.reports[prepared.subject.id] != nil, research.state(prepared.subject.id) != .failed,
           research.jobs.values[prepared.subject.id]?.active != true,
           ![.stopped, .interrupted, .failed].contains(receipt.state) {
            receipt.state = .saved; receipt.stage = .saved
        }
        do { try store.put(receipt) } catch { throw LookupEntryError.cannotSave }
        lastReceipt = receipt; onChange?(receipt)
        switch receipt.state {
        case .saved: return
        case .stopped, .interrupted: throw LookupEntryError.interrupted
        case .running, .failed:
            let job = research.jobs.values[prepared.subject.id]
            // 「回到番外可以重查」 only where asking again helps and the line does not already say so.
            let retry = job?.failure.map { !$0.isProviderSetting && ![.personalDailyBudget, .updateRequired].contains($0) } ?? true
            throw LookupEntryError.failed(job?.failureLine.map { retry && !$0.contains("再查") ? $0 + "，回到番外可以重查。" : $0 + "。" })
        }
    }
    func abandon(_ prepared: Prepared) {
        background.releaseIntent(prepared.subject.id)
        entries[prepared.subject.id] = nil
        guard var receipt = store.records[prepared.receipt.id], receipt.state == .running else { return }
        receipt.state = .interrupted; receipt.updatedAt = .now
        try? store.put(receipt); lastReceipt = receipt; onChange?(receipt)
    }
    func cancel(_ id: UUID, userInitiated: Bool = true) {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--ui-u41-transfer"), U41IslandTransferReview.shared.cancelIfOwned(id) { return }
        #endif
        guard let receipt = store.records[id], receipt.state == .running || (userInitiated && receipt.state == .interrupted) else { return }
        research.stop(receipt.subjectID, userInitiated: userInitiated)
    }
    func openAndLookup(in library: Library) async {
        do {
            let prepared = try await prepareCurrent(in: library)
            open(prepared.receipt, library: library)
            if prepared.needsWorker { try await run(prepared, library: library) }
        } catch LookupEntryError.openApp {
            library.searchPresented = true
        } catch {
            library.flash(error.localizedDescription)
        }
    }
    func handle(_ url: URL, library: Library) async {
        if let record = store.record(from: url) { open(record, library: library); return }
        if url.scheme == "fanwai", url.host == "lookup", url.path.isEmpty, url.query == nil {
            await openAndLookup(in: library)
        }
    }
    func open(_ receipt: LookupTaskReceipt, library: Library) {
        guard let rawID = WorkID(rawValue: receipt.subjectID) else { return }
        let id = library.catalog.canonicalID(for: rawID)
        guard library.catalog.works[id] != nil else { return }
        library.explore(id)
        lastReceipt = store.records[receipt.id] ?? receipt
        openRequest = .init(taskID: receipt.id, subjectID: id.rawValue)
    }
    func didPresent(_ request: OpenRequest) {
        guard openRequest?.id == request.id else { return }
        // The actual reading surface has consumed the frozen task. This never
        // changes the task or asks the provider for another result.
        try? store.markViewed(request.taskID)
        lastReceipt = store.records[request.taskID]
        openRequest = nil
    }
    func openPending(in library: Library) {
        guard let pending = store.pending else { return }
        open(pending, library: library)
    }
    private func changed(_ job: DiscoveryJob) {
        guard let id = entries[job.subjectID], var receipt = store.records[id] else { return }
        receipt.update(job)
        do { try store.put(receipt) } catch {
            // A successful worker is not presented as saved if the handoff itself failed.
            receipt.state = .failed; lastReceipt = receipt; return
        }
        lastReceipt = receipt
        if let progress = progressListeners[id] {
            // Completed groups only. A long current stage cannot fill itself by waiting.
            progress.totalUnitCount = 3
            progress.completedUnitCount = receipt.state == .saved ? 3 : Int64(min(2, receipt.stage.rawValue))
            progress.localizedDescription = "查《" + DiscoveryBackground.short(receipt.title) + "》背后的作品"
            progress.localizedAdditionalDescription = receipt.state == .saved ? "打开番外查看" : receipt.stage.title
        }
        onChange?(receipt)
    }
}
