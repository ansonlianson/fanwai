import XCTest
import UIKit
@testable import Pianwai

@MainActor final class U29SearchHapticsTests: XCTestCase {
    func testForegroundSearchCompletesSoftlyOnceAndCanRepeat() {
        var taps = 0
        var statuses: [String] = []
        let background = DiscoveryBackground(applicationState: { .active }, completionFeedback: { taps += 1 })
        for _ in 0..<2 {
            let job = DiscoveryJob(subjectID: "u29", title: "本地测试", userInitiated: true)
            background.begin(job, status: { statuses.append($0) }, interrupt: { XCTFail("Foreground work must not be interrupted") })
            XCTAssertEqual(background.lastSubmission, "foreground-running")
            XCTAssertEqual(taps, statuses.count - 1)
            var saving = job; saving.units = 19; saving.phase = .saving
            background.update(saving)
            XCTAssertEqual(background.lastSubmission, "foreground-running", "Progress updates do not submit again")
            background.finish(job.subjectID, title: job.title, summary: "", success: true)
            background.finish(job.subjectID, title: job.title, summary: "", success: true)
            XCTAssertEqual(taps, statuses.count, "A repeated completion must not vibrate twice")
        }
        XCTAssertEqual(taps, 2)
        XCTAssertEqual(statuses, ["foreground-running", "foreground-running"])
        background.prepareForBackground()
        XCTAssertEqual(background.lastSubmission, "foreground-running", "Leaving after completion asks for nothing new")
    }

    func testFailedOrInterruptedSearchDoesNotPlaySuccessFeedback() {
        var taps = 0
        let background = DiscoveryBackground(applicationState: { .active }, completionFeedback: { taps += 1 })
        for interrupted in [false, true] {
            let job = DiscoveryJob(subjectID: "u29", title: "本地测试")
            background.begin(job, status: { _ in }, interrupt: {})
            background.finish(job.subjectID, title: job.title, summary: "", success: false, interrupted: interrupted)
        }
        XCTAssertEqual(taps, 0)
    }

    func testConcurrentSearchesCoalesceCompletionAndDoNotReplayOnReturn() {
        var state: UIApplication.State = .active
        var taps = 0
        let background = DiscoveryBackground(applicationState: { state }, completionFeedback: { taps += 1 })
        let first = DiscoveryJob(subjectID: "first", title: "第一首")
        let second = DiscoveryJob(subjectID: "second", title: "第二首")
        background.begin(first, status: { _ in }, interrupt: {})
        background.begin(second, status: { _ in }, interrupt: {})
        background.finish(first.subjectID, title: first.title, summary: "", success: true)
        XCTAssertEqual(taps, 0)
        state = .inactive
        background.finish(second.subjectID, title: second.title, summary: "", success: true)
        state = .active
        background.prepareForBackground()
        XCTAssertEqual(taps, 0, "Returning to the app must not replay a completed search")
        XCTAssertEqual(background.lastSubmission, "foreground-running")
    }
    /// R3 (0.5.48): leaving mid-lookup keeps the work on ordinary background time and says so; no
    /// system continued-processing request (it would add a second island beside 番外's own).
    func testLeavingMidLookupKeepsRunningOnBackgroundTime() async throws {
        var state: UIApplication.State = .active
        var taps = 0
        var statuses: [String] = []
        let background = DiscoveryBackground(applicationState: { state }, completionFeedback: { taps += 1 })
        let job = DiscoveryJob(subjectID: "handoff", title: "后台接力")
        background.begin(job, status: { statuses.append($0) }, interrupt: {})
        XCTAssertEqual(statuses, ["foreground-running"])
        state = .inactive
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        XCTAssertEqual(background.lastSubmission, "background-grace")
        XCTAssertEqual(statuses, ["foreground-running", "background-grace"])
        background.finish(job.subjectID, title: job.title, summary: "", success: true)
        XCTAssertEqual(taps, 0, "left 番外 during the lookup: the island, not a haptic, tells the end")
    }

}
