import XCTest
@testable import Pianwai

final class U37NoticePolicyTests: XCTestCase {
    func testUpgradeSurvivesDeferredPresentationAndDoesNotRepeat() throws {
        var history = NoticeHistory(lastBuild: 60)
        history.recordLaunch(build: 62, noticeID: "contact-v1")
        XCTAssertFalse(history.canPresent(onboardingFinished: true, atRoot: false, busy: true))
        history = try JSONDecoder().decode(NoticeHistory.self, from: JSONEncoder().encode(history))
        history.recordLaunch(build: 62, noticeID: "contact-v1")
        XCTAssertTrue(history.canPresent(onboardingFinished: true, atRoot: true, busy: false))
        history.didPresent("contact-v1")
        history.recordLaunch(build: 63, noticeID: "contact-v1")
        XCTAssertNil(history.pendingNoticeID)
    }

    func testFreshInstallAndExistingInstallMigration() {
        var fresh = NoticeHistory()
        fresh.recordLaunch(build: 62, noticeID: "contact-v1")
        XCTAssertNil(fresh.pendingNoticeID)
        var existing = NoticeHistory()
        existing.recordLaunch(build: 62, noticeID: "contact-v1", migratedExistingInstall: true)
        XCTAssertEqual(existing.pendingNoticeID, "contact-v1")
        XCTAssertFalse(existing.canPresent(onboardingFinished: false, atRoot: true, busy: false))
    }

    func testFreshInstallDoesNotGetSameNotesOnPatchBuild() {
        var history = NoticeHistory()
        history.recordLaunch(build: 62, noticeID: "same-release")
        history.recordLaunch(build: 63, noticeID: "same-release")
        XCTAssertNil(history.pendingNoticeID)
        history.recordLaunch(build: 64, noticeID: "next-release")
        XCTAssertEqual(history.pendingNoticeID, "next-release")
    }

    func testSkippingReleasesShowsLatestOnceAndRollbackDoesNotRearm() {
        var history = NoticeHistory(lastBuild: 58)
        history.recordLaunch(build: 64, noticeID: "latest")
        XCTAssertEqual(history.pendingNoticeID, "latest")
        history.didPresent("latest")
        history.recordLaunch(build: 60, noticeID: "older")
        XCTAssertNil(history.pendingNoticeID)
        history.recordLaunch(build: 64, noticeID: "latest")
        XCTAssertNil(history.pendingNoticeID)
    }
}
