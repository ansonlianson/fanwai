import Foundation

/// A notice represents a meaningful release, not every TestFlight build.
/// Keep a pending notice across launches until it really appears on screen.
struct NoticeHistory: Codable, Equatable {
    var lastBuild: Int?
    var pendingNoticeID: String?
    var seenNoticeIDs: Set<String> = []

    mutating func recordLaunch(build: Int, noticeID: String, migratedExistingInstall: Bool = false) {
        let freshInstall = lastBuild == nil && !migratedExistingInstall
        let upgraded = lastBuild.map { build > $0 } ?? migratedExistingInstall
        if freshInstall { seenNoticeIDs.insert(noticeID) }
        if upgraded && !seenNoticeIDs.contains(noticeID) { pendingNoticeID = noticeID }
        // Downgrading a beta must not manufacture another upgrade on its next launch.
        lastBuild = max(lastBuild ?? build, build)
    }

    func canPresent(onboardingFinished: Bool, atRoot: Bool, busy: Bool) -> Bool {
        pendingNoticeID != nil && onboardingFinished && atRoot && !busy
    }

    mutating func didPresent(_ noticeID: String) {
        seenNoticeIDs.insert(noticeID)
        if pendingNoticeID == noticeID { pendingNoticeID = nil }
    }
}
