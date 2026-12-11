import Combine
import UIKit

/// R3 (anson 12-01 「R3」, REQ-1201): the island is 番外's own Live Activity (`DiscoveryIsland`).
/// Leaving 番外 mid-lookup keeps the lookup running on the ordinary background allowance (about
/// 30 s); if that runs out first, the island says 「回到番外继续」 and opening 番外 continues the
/// lookup. Nearly every lookup takes 15–40 s (server counts, 12-01), so most finish after leaving.
/// The system continued-processing presentation is no longer requested: 番外 cannot style it and
/// it would put a second activity beside ours.
@MainActor
final class DiscoveryBackground {
    static let shared = DiscoveryBackground()
    private var intentOwned: Set<String> = []
    private var foregroundJobs: [String: DiscoveryJob] = [:]
    private var observers: [AnyCancellable] = []
    private let completionFeedback: @MainActor () -> Void
    private let applicationState: @MainActor () -> UIApplication.State
    private let timeRemaining: @MainActor () -> TimeInterval
    let island: DiscoveryIsland
    private var callbacks: [String: @MainActor () -> Void] = [:]
    private var statuses: [String: @MainActor (String) -> Void] = [:]
    private var leftForegroundDuringLookup = false
    private var grace: UIBackgroundTaskIdentifier = .invalid
    private var watchdog: Task<Void, Never>?
    private var holding = 0
    /// What happened to the last lookup's background time: foreground-running · background-grace ·
    /// saving-locally · paused.
    private(set) var lastSubmission = "not-requested"
    /// Pause this many seconds before iOS would suspend 番外, so the island can still say so.
    static let pauseMargin: TimeInterval = 6

    init(applicationState: @escaping @MainActor () -> UIApplication.State = { UIApplication.shared.applicationState },
         timeRemaining: @escaping @MainActor () -> TimeInterval = { UIApplication.shared.backgroundTimeRemaining },
         island: DiscoveryIsland? = nil,
         completionFeedback: (@MainActor () -> Void)? = nil) {
        self.applicationState = applicationState
        self.timeRemaining = timeRemaining
        self.island = island ?? .shared
        self.completionFeedback = completionFeedback ?? { NeedleDropFeedback.shared.play() }
        observers.append(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.prepareForBackground() } })
        observers.append(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.cameForward() } })
    }

    /// Reserve before performBackgroundTask starts. Existing App work keeps its
    /// original owner; a second Intent must join it rather than submit another task.
    func claimForIntent(_ id: String) -> Bool {
        guard callbacks[id] == nil, !intentOwned.contains(id) else { return false }
        intentOwned.insert(id); return true
    }
    func releaseIntent(_ id: String) { intentOwned.remove(id) }
    func hasApplicationJob(_ id: String) -> Bool { callbacks[id] != nil }

    /// `card` is given for the lookup the reader asked for (not for cards looked up ahead): only that
    /// one gets the island.
    func begin(_ job: DiscoveryJob, card: DiscoveryIsland.Card? = nil, status: @escaping @MainActor (String) -> Void,
               interrupt: @escaping @MainActor () -> Void) {
        if intentOwned.contains(job.subjectID) {
            status("intent-running")
            return
        }
        foregroundJobs[job.subjectID] = job
        callbacks[job.subjectID] = interrupt
        statuses[job.subjectID] = status
        // A Live Activity can be started only while 番外 is in front; the system keeps it out of the
        // island until the reader leaves, then moves it there with its own animation.
        if let card, applicationState() == .active { island.start(job, card: card) }
        guard applicationState() == .active else { prepareForBackground(); return }
        lastSubmission = "foreground-running"
        status("foreground-running")
    }

    func update(_ job: DiscoveryJob) {
        guard callbacks[job.subjectID] != nil else { return }
        foregroundJobs[job.subjectID] = job
        island.update(job)
    }

    func prepareForBackground() {
        guard !foregroundJobs.isEmpty else { return }
        leftForegroundDuringLookup = true
        // Both saving paths have already finished their network work. Only committing the
        // result to disk remains; a short UIKit assertion covers those writes quietly.
        if foregroundJobs.values.allSatisfy({ $0.phase == .saving }) {
            lastSubmission = "saving-locally"
            statuses.values.forEach { $0("saving-locally") }
        } else {
            lastSubmission = "background-grace"
            statuses.values.forEach { $0("background-grace") }
            SystemEntryLog.note("island: left mid-lookup")
        }
        beginGrace()
    }

    /// The words on the island for a job (kept for callers that describe a running lookup).
    static func running(_ job: DiscoveryJob) -> (title: String, subtitle: String) {
        ("查《" + short(job.title) + "》背后的作品", DiscoveryIsland.step(job))
    }
    static func done(_ title: String, leads: Int, story: Bool) -> (title: String, subtitle: String) {
        ("《" + short(title) + "》查好了", "打开番外查看")
    }
    static func short(_ title: String) -> String { title.count <= 12 ? title : String(title.prefix(11)) + "…" }

    func finish(_ id: String, title: String, summary: String, success: Bool, interrupted: Bool = false,
                doneTitle: String? = nil, teaser: String? = nil, found: Int = 0, cause: String? = nil) {
        guard callbacks[id] != nil else { return }
        callbacks[id] = nil
        foregroundJobs[id] = nil
        statuses[id] = nil
        let inFront = applicationState() == .active
        if island.isShowing(id) {
            if success {
                island.saved(id, teaser: teaser, found: found)
                // In 番外 the reader sees the result itself; outside, the island shows the brass check
                // for a moment and the Lock Screen keeps the card for 15 minutes.
                if inFront { island.end(id) } else { holdThenEnd(id) }
            } else {
                island.failed(id, stopped: interrupted, cause: cause)
                if inFront { island.end(id) } else { holdThenEnd(id, seconds: 2) }
            }
        }
        guard callbacks.isEmpty else { return }
        // The needle-drop haptic is for a reader who stayed and watched.
        if success, inFront, !leftForegroundDuringLookup {
            completionFeedback()
        }
        leftForegroundDuringLookup = false
        if holding == 0 { endGrace() }
    }

    /// 番外 came forward: settled activities go, and a lookup still running needs no background time.
    private func cameForward() {
        island.endSettled(keeping: Set(callbacks.keys))
        if holding == 0 { endGrace() }
    }

    private func holdThenEnd(_ id: String, seconds: TimeInterval = 8) {
        holding += 1
        beginGrace()
        let wait = max(0, min(seconds, timeRemaining() - Self.pauseMargin))
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self else { return }
            await self.island.end(id, after: 15 * 60)?.value
            self.holding -= 1
            if self.holding == 0, self.callbacks.isEmpty { self.endGrace() }
        }
    }

    private func beginGrace() {
        guard grace == .invalid else { return }
        grace = UIApplication.shared.beginBackgroundTask(withName: "番外查找") { [weak self] in
            MainActor.assumeIsolated { self?.expire() }
        }
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.grace != .invalid else { return }
                guard self.applicationState() == .background, !self.callbacks.isEmpty else { continue }
                if self.timeRemaining() < Self.pauseMargin { await self.pause(); return }
            }
        }
    }
    private func endGrace() {
        watchdog?.cancel(); watchdog = nil
        guard grace != .invalid else { return }
        UIApplication.shared.endBackgroundTask(grace); grace = .invalid
    }

    /// Background time is nearly gone: say so on the island first, then stop the work cleanly so
    /// it can continue when 番外 is opened.
    func pause() async {
        let ids = Array(callbacks.keys)
        lastSubmission = "paused"
        statuses.values.forEach { $0("paused") }
        for id in ids { await island.paused(id) }
        stopAll()
    }
    /// The reader left 番外 while this lookup was running, so a failure now is one they never saw.
    func isAway(_ id: String) -> Bool { callbacks[id] != nil && applicationState() != .active }
    /// One lookup lost the network while the reader was away (a suspended app's connections drop,
    /// a VPN reconnects): it keeps the same promise as running out of time — 「回到番外继续」.
    func pause(_ id: String) async {
        guard callbacks[id] != nil else { return }
        callbacks[id] = nil; foregroundJobs[id] = nil; statuses[id] = nil
        SystemEntryLog.note("island: network lost while away")
        await island.paused(id)
        guard callbacks.isEmpty else { return }
        leftForegroundDuringLookup = false
        if holding == 0 { endGrace() }
    }
    /// The system took the time back without warning.
    private func expire() {
        lastSubmission = "paused"
        statuses.values.forEach { $0("paused") }
        for id in callbacks.keys { Task { await island.paused(id) } }
        stopAll()
    }
    private func stopAll() {
        let pending = Array(callbacks.values)
        statuses.removeAll(); callbacks.removeAll(); foregroundJobs.removeAll()
        leftForegroundDuringLookup = false
        pending.forEach { $0() }
        if holding == 0 { endGrace() }
    }
}
