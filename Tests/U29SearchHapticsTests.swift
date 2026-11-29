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
            XCTAssertEqual(background.lastSubmission, "foreground-running", "Progress must not open a system Live Activity")
            background.finish(job.subjectID, title: job.title, summary: "", success: true)
            background.finish(job.subjectID, title: job.title, summary: "", success: true)
            XCTAssertEqual(taps, statuses.count, "A repeated completion must not vibrate twice")
        }
        XCTAssertEqual(taps, 2)
        XCTAssertEqual(statuses, ["foreground-running", "foreground-running"])
        background.prepareForBackground()
        XCTAssertEqual(background.lastSubmission, "foreground-running", "Leaving after completion must not create a native task")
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
    func testLeavingForegroundSubmitsNativeContinuation() async throws {
        var state: UIApplication.State = .active
        var taps = 0
        var statuses: [String] = []
        let background = DiscoveryBackground(applicationState: { state }, completionFeedback: { taps += 1 })
        let job = DiscoveryJob(subjectID: "handoff", title: "后台接力")
        background.begin(job, status: { statuses.append($0) }, interrupt: {})
        XCTAssertEqual(statuses, ["foreground-running"])
        state = .inactive
        NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
        for _ in 0..<200 where background.lastSubmission == "foreground-running" {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotEqual(background.lastSubmission, "foreground-running", "Must submit before entering background")
        XCTAssertTrue(statuses.contains { $0 == "submitted" || $0 == "native-running" || $0.hasPrefix("grace-") })
        print("U29 native handoff: \(background.lastSubmission); statuses: \(statuses)")
        background.finish(job.subjectID, title: job.title, summary: "", success: true)
        XCTAssertEqual(taps, 0, "No extra app haptic accompanies the system task")
    }

}
