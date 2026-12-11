import XCTest
@testable import Pianwai

/// 0.5.45 anonymous usage counts: song-free payload, batching, off switch, never in tests/simulator.
@MainActor final class V0545UsageStatsTests: XCTestCase {
    private func make(_ suite: String, live: Bool = true, status: Int? = 200, sent: @escaping (UsageStats.Submission) -> Void = { _ in })
        throws -> (UsageStats, UserDefaults, URL) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        let stats = UsageStats(defaults: defaults, directory: dir, live: live) { body in
            if let submission = try? UsageStats.decoder.decode(UsageStats.Submission.self, from: body) { sent(submission) }
            return status
        }
        return (stats, defaults, dir)
    }

    func testWhatsNewKeepsEverythingSinceTheExternalBuild() {
        let shown = WhatsNewSheet.shown
        XCTAssertEqual(WhatsNewSheet.compare("0.5.45", "0.5.40"), 1)
        XCTAssertEqual(WhatsNewSheet.compare("0.5.40", "0.5.40"), 0)
        XCTAssertEqual(WhatsNewSheet.compare("0.5.9", "0.5.40"), -1)
        // The external group is on 0.5.68 (89) since 12-08: only later changes remain (0.5.70 (99), anson 12-10).
        XCTAssertEqual(WhatsNewSheet.externalBaseline, "0.5.68")
        // A few main changes, not everything: 0.5.69 听歌识曲; 0.5.70 the work page, names in stories, text size.
        XCTAssertEqual(shown.map(\.since), ["0.5.69", "0.5.70", "0.5.70", "0.5.70"])
        XCTAssertLessThanOrEqual(shown.count, 5)
        XCTAssertFalse(shown.contains { WhatsNewSheet.compare($0.since, "0.5.68") <= 0 }, "items the external group already has drop off")
        XCTAssertEqual(Set(shown.map(\.id)).count, shown.count)
        XCTAssertFalse(shown.contains { $0.detail.contains("内部编号") })
    }

    func testDefaultIsOffInSimulatorAndTests() {
        XCTAssertFalse(UsageStats.defaultLive)
        let before = UsageStats.shared.queued.count
        UsageStats.shared.record(.open, ["entry": "app"])
        XCTAssertEqual(UsageStats.shared.queued.count, before)
    }

    func testPayloadShapeAndFlush() async throws {
        var got: [UsageStats.Submission] = []
        let (stats, _, dir) = try make("V0545Usage.flush") { got.append($0) }
        stats.record(.lookupDone, ["result": "story", "time": UsageStats.bucket(22)])
        stats.record(.mapWalk, ["kind": "film"])
        XCTAssertEqual(stats.queued.count, 2)
        // Survives a relaunch before sending.
        let reopened = UsageStats(defaults: UserDefaults(suiteName: "V0545Usage.flush")!, directory: dir, live: true) { _ in nil }
        XCTAssertEqual(reopened.queued.map(\.name), ["lookup_done", "map_walk"])
        await stats.flush()
        XCTAssertEqual(got.count, 1)
        let submission = try XCTUnwrap(got.first)
        XCTAssertEqual(submission.schemaVersion, 1)
        XCTAssertEqual(submission.events.map(\.name), ["lookup_done", "map_walk"])
        XCTAssertEqual(submission.events.first?.props?["time"], "15-40s")
        XCTAssertNotNil(UUID(uuidString: submission.installationID))
        XCTAssertTrue(stats.queued.isEmpty)
    }

    func testOfflineKeepsQueueAndRejectedBatchIsDropped() async throws {
        let (offline, _, _) = try make("V0545Usage.offline", status: nil)
        offline.record(.open)
        await offline.flush()
        XCTAssertEqual(offline.queued.count, 1)
        let (rejected, _, _) = try make("V0545Usage.rejected", status: 400)
        rejected.record(.open)
        await rejected.flush()
        XCTAssertTrue(rejected.queued.isEmpty)
        let (busy, _, _) = try make("V0545Usage.busy", status: 503)
        busy.record(.open)
        await busy.flush()
        XCTAssertEqual(busy.queued.count, 1)
    }

    func testOffSwitchClearsAndStopsRecording() throws {
        let (stats, defaults, _) = try make("V0545Usage.off")
        stats.record(.star, ["on": "1"])
        stats.enabled = false
        XCTAssertTrue(stats.queued.isEmpty)
        stats.record(.star, ["on": "1"])
        XCTAssertTrue(stats.queued.isEmpty)
        XCTAssertEqual(defaults.object(forKey: UsageStats.enabledKey) as? Bool, false)
    }

    func testLongPropsAreDroppedAndStoryReadIsOncePerPage() throws {
        let (stats, _, _) = try make("V0545Usage.props")
        stats.record(.share, ["kind": "story", "title": String(repeating: "长", count: 41)])
        XCTAssertEqual(stats.queued.last?.props, ["kind": "story"])
        stats.storyRead("a|1", ["scope": "song"]); stats.storyRead("a|1", ["scope": "song"]); stats.storyRead("b|1")
        XCTAssertEqual(stats.queued.filter { $0.name == "story_read" }.count, 2)
    }
}
