@preconcurrency import ActivityKit
import UIKit

/// R3 (anson 12-01 「R3」, REQ-1201): a lookup started in 番外 shows 番外's own Live Activity.
/// It replaces the system continued-processing presentation, which 番外 cannot style, so the two
/// are never on screen together (HIG: one activity per task). While 番外 is in front the system
/// keeps it out of the island; leaving moves it there. Every update follows a real step.
@MainActor final class DiscoveryIsland {
    static let shared = DiscoveryIsland()
    typealias State = LookupActivityAttributes.ContentState

    /// What a lookup card shows besides the job: who sings it and its cover.
    struct Card: Sendable {
        var artist: String
        var album: String
        var artwork: URL?
        /// A cover already on the phone (simulator review); written instead of fetching `artwork`.
        var artworkData: Data? = nil
    }
    /// A running lookup reports at each step, and no step waits longer than a model call (under two minutes). Five
    /// minutes without a report means the app is gone: the system then marks the island stale and it reads
    /// 「回到番外继续」 (0.5.70; it used to count on for up to eight hours).
    nonisolated static func stale(_ state: State) -> Date? {
        state.state == "running" ? Date().addingTimeInterval(300) : nil
    }
    /// What actually talks to ActivityKit; a recorder in tests.
    struct Presenter {
        var start: @MainActor (LookupActivityAttributes, State) -> String?
        var update: @MainActor (String, State) async -> Void
        var end: @MainActor (String, State?, TimeInterval?) async -> Void
    }

    private let presenter: Presenter
    /// subject ID → activity ID
    private(set) var activities: [String: String] = [:]
    private(set) var latest: [String: State] = [:]
    private var queue: [String: State] = [:]
    private var sending: Task<Void, Never>?

    init(presenter: Presenter? = nil) { self.presenter = presenter ?? Self.live }

    func isShowing(_ id: String) -> Bool { activities[id] != nil }

    func start(_ job: DiscoveryJob, card: Card) {
        if activities[job.subjectID] != nil { update(job); return }
        let file = card.artwork == nil && card.artworkData == nil ? nil : UUID().uuidString
        let attributes = LookupActivityAttributes(jobID: job.subjectID, style: "R3", trackTitle: job.title,
                                                  artist: card.artist, album: card.album, artworkFile: file)
        if let data = card.artworkData, let file, let destination = LookupArtworkFiles.file(file), let image = UIImage(data: data) {
            // The widget refuses large images (a full-size cover showed as a grey tile, 12-01 sim).
            try? Self.thumbnail(image)?.write(to: destination, options: .atomic)
        }
        let state = Self.state(job)
        guard let id = presenter.start(attributes, state) else { return }
        activities[job.subjectID] = id; latest[job.subjectID] = state
        SystemEntryLog.note("island: started")
        if card.artworkData == nil, let artwork = card.artwork, let file { Task.detached { await Self.saveArtwork(artwork, file: file) } }
    }

    func update(_ job: DiscoveryJob) {
        guard activities[job.subjectID] != nil else { return }
        send(job.subjectID, Self.state(job))
    }

    /// Saved: brass check, the story's first sentence and how many works were found.
    func saved(_ id: String, teaser: String?, found: Int) {
        guard var state = latest[id] ?? queue[id] else { return }
        state.state = "saved"; state.phase = 3; state.step = "已存进番外"
        state.teaser = teaser; state.found = found
        state.turns = (state.turns ?? 0) + 1
        send(id, state)
    }

    /// Background time ran out before the lookup finished: the island stays and says so; opening
    /// 番外 continues the lookup.
    func paused(_ id: String) async {
        guard var state = latest[id] ?? queue[id] else { return }
        state.state = "paused"; state.step = "回到番外继续"
        queue[id] = nil; latest[id] = state
        guard let activity = activities[id] else { return }
        await presenter.update(activity, state)
        SystemEntryLog.note("island: paused")
    }

    /// `cause`: what went wrong, as the page says it. The step shown until now was the lookup's last progress
    /// (「搜了 3 次」), which must not stay under a failure.
    func failed(_ id: String, stopped: Bool, cause: String? = nil) {
        guard var state = latest[id] ?? queue[id] else { return }
        state.state = stopped ? "stopped" : "failed"
        state.step = stopped ? nil : cause
        send(id, state)
    }

    /// Ends one activity: at once, or keeping the Lock Screen card for `after` seconds (the island
    /// itself always goes when an activity ends). Forgotten here immediately; the system call follows.
    @discardableResult
    func end(_ id: String, after: TimeInterval? = nil) -> Task<Void, Never>? {
        guard let activity = activities.removeValue(forKey: id) else { return nil }
        let state = queue.removeValue(forKey: id) ?? latest[id]
        latest[id] = nil
        let presenter = presenter
        return Task { await presenter.end(activity, state, after) }
    }

    /// 番外 came forward: nothing finished, paused or failed stays on screen ("回到番外立刻撤").
    func endSettled(keeping running: Set<String>) {
        for id in Array(activities.keys) where !running.contains(id) { end(id) }
    }

    private func send(_ id: String, _ state: State) {
        guard state != latest[id] else { return }
        latest[id] = state; queue[id] = state
        guard sending == nil else { return }
        sending = Task { [weak self] in
            while let self, let (subject, next) = self.queue.first {
                self.queue[subject] = nil
                guard let activity = self.activities[subject] else { continue }
                await self.presenter.update(activity, next)
            }
            self?.sending = nil
        }
    }

    // MARK: - What the island says

    static func state(_ job: DiscoveryJob) -> State {
        var state = State(phase: LookupStage.of(job.phase)?.rawValue ?? 0,
                          phaseStartedAt: job.stageStartedAt ?? job.startedAt,
                          state: status(job.phase))
        state.step = step(job)
        state.turns = turns(job)
        state.startedAt = job.startedAt
        return state
    }
    static func status(_ phase: DiscoveryJob.Phase) -> String {
        switch phase {
        case .done: "saved"
        case .interrupted: "paused"
        case .failed: "failed"
        case .stopped: "stopped"
        default: "running"
        }
    }
    /// One notch per real step: each search, each page read, each name checked.
    static func turns(_ job: DiscoveryJob) -> Int {
        (job.searches ?? 0) + job.pages.count + (job.checked ?? 0) + ([.saving, .done].contains(job.phase) ? 1 : 0)
    }
    static func step(_ job: DiscoveryJob) -> String {
        switch job.phase {
        case .sending: return job.requestSent ? "在找资料" : "正在连上资料"
        case .searching:
            if job.lastEvent.hasPrefix("在读"), let last = job.pages.last.flatMap(URL.init(string:))?.host {
                return "读到第 \(job.pages.count) 页 · " + host(last)
            }
            let searched = job.searches ?? 0
            if searched == 0 { return "在找资料" }
            return job.pages.isEmpty ? "搜了 \(searched) 次" : "搜了 \(searched) 次 · 读了 \(job.pages.count) 页"
        case .received: return job.receivedCount.map { "找到 \($0) 个名字" } ?? "资料到了"
        case .checking:
            if let total = job.checkTotal, total > 0, let index = job.checked { return "核对 \(total) 个名字 · 第 \(min(index, total)) 个" }
            return "核对名字"
        case .saving: return "快好了"
        case .done: return "已存进番外"
        case .interrupted: return "回到番外继续"
        case .failed: return job.failureLine ?? "这次没查成"
        case .stopped: return "已停止"
        }
    }
    /// The site's own name, without the TLD: billboard-japan.com → billboard-japan, natalie.mu → natalie.
    static func host(_ value: String) -> String {
        var labels = value.lowercased().split(separator: ".").map(String.init)
        guard labels.count >= 2 else { return value.lowercased() }
        labels.removeLast()
        if labels.count >= 2, ["co", "com", "or", "ne", "go", "ac", "gov", "org", "net", "edu"].contains(labels.last!) { labels.removeLast() }
        return labels.last ?? value.lowercased()
    }
    /// The story's first sentence, short enough for two lines of the expanded island.
    static func teaser(_ story: String?) -> String? {
        guard let story = story?.trimmingCharacters(in: .whitespacesAndNewlines), !story.isEmpty else { return nil }
        let firstParagraph = story.components(separatedBy: "\n").first { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? story
        var sentence = ""
        for character in firstParagraph {
            sentence.append(character)
            if "。！？!?".contains(character), sentence.count >= 8 { break }
        }
        return sentence.count <= 64 ? sentence : String(sentence.prefix(62)) + "…"
    }

    // MARK: - ActivityKit

    nonisolated static func saveArtwork(_ url: URL, file: String) async {
        guard let destination = LookupArtworkFiles.file(file) else { return }
        var request = URLRequest(url: url, timeoutInterval: 6)
        request.cachePolicy = .returnCacheDataElseLoad
        guard let (data, _) = try? await URLSession.shared.data(for: request), let image = UIImage(data: data) else { return }
        try? thumbnail(image)?.write(to: destination, options: .atomic)
    }
    /// 100 × 100 points at 2×, JPEG: small enough for the activity's image budget.
    nonisolated static func thumbnail(_ image: UIImage) -> Data? {
        let format = UIGraphicsImageRendererFormat(); format.scale = 2
        let thumb = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100), format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: 100, height: 100))
        }
        return thumb.jpegData(compressionQuality: 0.85)
    }

    static let live = Presenter(
        start: { attributes, state in
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                SystemEntryLog.note("island: live activities off"); return nil
            }
            do {
                return try Activity.request(attributes: attributes, content: .init(state: state, staleDate: DiscoveryIsland.stale(state)), pushType: nil).id
            } catch {
                SystemEntryLog.note("island: refused " + SystemEntryLog.describe(error)); return nil
            }
        },
        update: { id, state in
            guard let activity = Activity<LookupActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
            await activity.update(.init(state: state, staleDate: DiscoveryIsland.stale(state)))
        },
        end: { id, state, after in
            guard let activity = Activity<LookupActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
            let policy: ActivityUIDismissalPolicy = after.map { .after(.now.addingTimeInterval($0)) } ?? .immediate
            await activity.end(state.map { .init(state: $0, staleDate: nil) }, dismissalPolicy: policy)
        }
    )
}
