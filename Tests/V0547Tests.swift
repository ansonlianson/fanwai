import XCTest
import UIKit
@testable import Pianwai

/// 0.5.47 (anson 12-01): Action Button / island hand-off, and stats counted once.
/// 0.5.48: the island is 番外's own R3 Live Activity.
@MainActor final class V0547Tests: XCTestCase {
    @MainActor final class Recorder {
        var started: [(LookupActivityAttributes, LookupActivityAttributes.ContentState)] = []
        var updates: [LookupActivityAttributes.ContentState] = []
        var ended: [(LookupActivityAttributes.ContentState?, TimeInterval?)] = []
        var presenter: DiscoveryIsland.Presenter {
            .init(start: { [unowned self] attributes, state in started.append((attributes, state)); return "activity-\(started.count)" },
                  update: { [unowned self] _, state in updates.append(state) },
                  end: { [unowned self] _, state, after in ended.append((state, after)) })
        }
    }

    /// The island starts while 番外 is in front, moves one notch per real step, and when the lookup
    /// is saved after the reader left it shows the brass check, then leaves the Lock Screen card.
    func testIslandFollowsRealStepsAndShowsTheSavedStory() async throws {
        var state: UIApplication.State = .active
        var taps = 0
        let recorder = Recorder()
        let island = DiscoveryIsland(presenter: recorder.presenter)
        let background = DiscoveryBackground(applicationState: { state }, timeRemaining: { DiscoveryBackground.pauseMargin },
                                             island: island, completionFeedback: { taps += 1 })
        var job = DiscoveryJob(subjectID: "v0548-r3", title: "才二十三")
        background.begin(job, card: .init(artist: "方大同", album: "未来", artwork: nil), status: { _ in }, interrupt: {})
        XCTAssertEqual(recorder.started.first?.0.style, "R3")
        XCTAssertEqual(recorder.started.first?.1.step, "正在连上资料")
        XCTAssertEqual(recorder.started.first?.1.turns, 0)

        // Steps arrive seconds apart in a real lookup; the island sends the latest one each time.
        job.phase = .searching; job.searches = 1; job.lastEvent = "在搜　方大同 才二十三"
        background.update(job)
        try await Task.sleep(for: .milliseconds(30))
        job.pages = ["https://www.natalie.mu/music/news/1"]; job.lastEvent = "在读　natalie.mu"
        background.update(job)
        try await Task.sleep(for: .milliseconds(30))
        job.phase = .checking; job.checked = 4; job.checkTotal = 6
        background.update(job)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(recorder.updates.map(\.step), ["搜了 1 次", "读到第 1 页 · natalie", "核对 6 个名字 · 第 4 个"])
        XCTAssertEqual(recorder.updates.map(\.turns), [1, 2, 6], "one notch per search, page and name")
        XCTAssertEqual(recorder.updates.last?.phase, 1)

        state = .background
        background.prepareForBackground()
        XCTAssertEqual(background.lastSubmission, "background-grace")
        background.finish(job.subjectID, title: job.title, summary: "", success: true,
                          teaser: DiscoveryIsland.teaser("最初他用了四五天录这首歌，听完觉得好像很完美。但后来再听，他觉得感动不到人心。"), found: 4)
        for _ in 0..<100 where recorder.ended.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        let saved = try XCTUnwrap(recorder.updates.last)
        XCTAssertEqual(saved.state, "saved")
        XCTAssertEqual(saved.teaser, "最初他用了四五天录这首歌，听完觉得好像很完美。")
        XCTAssertEqual(saved.found, 4)
        XCTAssertEqual(recorder.ended.first?.1, 15 * 60, "the Lock Screen keeps the card for 15 minutes")
        XCTAssertEqual(taps, 0, "left 番外 during the lookup: the island, not a haptic, tells the end")

        // A reader who stayed: no island left behind, the needle-drop haptic.
        state = .active
        let stay = DiscoveryJob(subjectID: "v0548-stay", title: "一直看着")
        background.begin(stay, card: .init(artist: "", album: "", artwork: nil), status: { _ in }, interrupt: {})
        background.finish(stay.subjectID, title: stay.title, summary: "", success: true)
        for _ in 0..<100 where recorder.ended.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(recorder.ended.last?.1, "ended at once while 番外 is in front")
        XCTAssertEqual(taps, 1)
        XCTAssertFalse(island.isShowing(stay.subjectID))
    }

    /// 0.5.70: a lookup that fails while the reader is away says why on the island and the Lock Screen card — the
    /// cause the page shows — and never the progress step it had reached; stopped by the reader, it says so.
    func testAFailedLookupSaysItsCauseNotItsLastStep() async throws {
        let recorder = Recorder()
        let island = DiscoveryIsland(presenter: recorder.presenter)
        var state: UIApplication.State = .active
        let background = DiscoveryBackground(applicationState: { state }, timeRemaining: { DiscoveryBackground.pauseMargin },
                                             island: island, completionFeedback: {})
        func run(_ id: String, cause: String?, stopped: Bool = false) async throws -> LookupActivityAttributes.ContentState {
            state = .active
            var job = DiscoveryJob(subjectID: id, title: "晴天")
            background.begin(job, card: .init(artist: "周杰伦", album: "叶惠美", artwork: nil), status: { _ in }, interrupt: {})
            job.phase = .searching; job.searches = 3; job.pages = ["https://a.example/1", "https://b.example/2"]
            background.update(job)
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertEqual(recorder.updates.last?.step, "搜了 3 次 · 读了 2 页")
            state = .background
            let ended = recorder.ended.count
            background.finish(id, title: job.title, summary: "回到番外可以重查", success: false, interrupted: stopped, cause: cause)
            for _ in 0..<400 where recorder.ended.count == ended { try await Task.sleep(for: .milliseconds(10)) }
            return try XCTUnwrap(recorder.updates.last)
        }
        let balance = try await run("v0570-balance", cause: "模型服务余额不足")
        XCTAssertEqual(balance.state, "failed")
        XCTAssertEqual(balance.stepLine, "模型服务余额不足")
        let unknown = try await run("v0570-unknown", cause: nil)
        XCTAssertEqual(unknown.state, "failed")
        XCTAssertEqual(unknown.stepLine, "这次没查成", "no cause known: the general line, never 「搜了 3 次 · 读了 2 页」")
        let stopped = try await run("v0570-stopped", cause: "模型服务余额不足", stopped: true)
        XCTAssertEqual(stopped.state, "stopped")
        XCTAssertEqual(stopped.stepLine, "已停止")
        XCTAssertNil(DiscoveryIsland.stale(stopped), "only a running lookup goes stale")
        var running = stopped; running.state = "running"
        XCTAssertNotNil(DiscoveryIsland.stale(running))
    }

    /// Background time nearly gone: the island says 「回到番外继续」 before the work stops, and the
    /// lookup continues when 番外 is opened again.
    func testIslandPausesBeforeTimeRunsOutAndTheLookupContinuesOnReturn() async throws {
        var state: UIApplication.State = .active
        let recorder = Recorder()
        let island = DiscoveryIsland(presenter: recorder.presenter)
        let background = DiscoveryBackground(applicationState: { state }, timeRemaining: { 3 }, island: island, completionFeedback: {})
        var statuses: [String] = []
        var stopped = false
        let job = DiscoveryJob(subjectID: "v0548-pause", title: "ホイッスル")
        background.begin(job, card: .init(artist: "miwa", album: "", artwork: nil), status: { statuses.append($0) }, interrupt: { stopped = true })
        state = .background
        background.prepareForBackground()
        await background.pause()
        XCTAssertEqual(recorder.updates.last?.state, "paused")
        XCTAssertEqual(recorder.updates.last?.step, "回到番外继续")
        XCTAssertTrue(stopped)
        XCTAssertEqual(statuses.last, "paused")
        XCTAssertTrue(recorder.ended.isEmpty, "the island stays until 番外 is opened")

        var paused = job; paused.phase = .interrupted; paused.background = "paused"; paused.island = true
        XCTAssertTrue(LeadResearch.continuesOnReturn(paused))
        var card = paused; card.island = nil
        XCTAssertFalse(LeadResearch.continuesOnReturn(card), "cards looked up ahead do not restart by themselves")
        XCTAssertFalse(LeadResearch.continuesOnReturn(paused, now: Date().addingTimeInterval(3600)), "an hour later it is not what they want")

        state = .active
        NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
        for _ in 0..<100 where recorder.ended.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(recorder.ended.count, 1, "opening 番外 takes the paused island away")
        XCTAssertNil(recorder.ended.first?.1)
    }

    func testIslandWordsAreShort() {
        XCTAssertEqual(DiscoveryIsland.host("WWW.Billboard-Japan.com"), "billboard-japan")
        XCTAssertEqual(DiscoveryIsland.host("natalie.mu"), "natalie")
        XCTAssertEqual(DiscoveryIsland.host("news.yahoo.co.jp"), "yahoo")
        XCTAssertEqual(DiscoveryIsland.teaser("坐在旁边，轻轻拍背。心碰不到心也没关系"), "坐在旁边，轻轻拍背。")
        XCTAssertNil(DiscoveryIsland.teaser("  "))
        let long = String(repeating: "长", count: 90)
        XCTAssertEqual(DiscoveryIsland.teaser(long)?.count, 63)
        var job = DiscoveryJob(subjectID: "w", title: "w")
        job.phase = .searching; job.searches = 3; job.pages = ["https://a.com/1"]; job.lastEvent = "在搜　x"
        XCTAssertEqual(DiscoveryIsland.step(job), "搜了 3 次 · 读了 1 页")
    }

    func testSystemEntryLogKeepsTheLastFewSteps() {
        let suite = "V0547.log." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let before = SystemEntryLog.defaults
        SystemEntryLog.defaults = defaults
        defer { SystemEntryLog.defaults = before }
        for n in 0..<30 { SystemEntryLog.note("intent: step \(n)") }
        XCTAssertEqual(SystemEntryLog.recent.count, 24)
        XCTAssertTrue(SystemEntryLog.recent.last?.hasSuffix("intent: step 29") == true)
        let error = NSError(domain: "BGTaskSchedulerErrorDomain", code: 1, userInfo: [NSLocalizedDescriptionKey: "https://example.com 才二十三"])
        XCTAssertEqual(SystemEntryLog.describe(error), "BGTaskSchedulerErrorDomain/1", "domain and code only, never the message")
    }

    /// A send in flight is never cancelled: each event goes out once.
    func testUsageEventsAreSentOnceEvenWhenMoreArriveDuringASend() async throws {
        let suite = "V0547.usage." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { try? FileManager.default.removeItem(at: dir) }
        var sent: [String] = []
        let stats = UsageStats(defaults: defaults, directory: dir, live: true) { body in
            let submission = try? UsageStats.decoder.decode(UsageStats.Submission.self, from: body)
            sent += submission?.events.compactMap(\.id) ?? []
            try? await Task.sleep(for: .milliseconds(150))
            return 200
        }
        stats.record(.open)
        let first = Task { await stats.flush() }
        try await Task.sleep(for: .milliseconds(30))
        stats.record(.lookupStart)      // arrives during the send
        stats.record(.lookupDone, ["result": "story"])
        await first.value
        await stats.flush()
        XCTAssertEqual(sent.count, 3)
        XCTAssertEqual(Set(sent).count, 3, "no event sent twice")
        XCTAssertTrue(stats.queued.isEmpty)
    }
}
