import XCTest
@testable import Pianwai

@MainActor final class ThirdPartyPlaybackRegressionTests: XCTestCase {
    private func defaults() throws -> UserDefaults {
        let suite = "Pianwai.PlatformRegression." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testAppleCommandsAndSnapshotsFollowSelectedPlatform() async throws {
        let music = SimulatorPlaybackFixture(mode: .poolJP, track: ("12345678", "ray", "BUMP OF CHICKEN"))
        let library = Library(defaults: try defaults(), arguments: [], catalog: .init(cacheURL: nil), music: music)
        library.startServices()
        XCTAssertEqual(library.currentPlaybackMetadata?.title, "ray")
        for platform in [PlaybackPlatform.netease, .qq] {
            library.playbackPlatform = platform
            await music.refresh()
            XCTAssertNil(library.currentTrack, platform.title)
            XCTAssertFalse(library.canControlPlayback, platform.title)
            XCTAssertFalse(library.isPlaying, platform.title)
            library.togglePlayback()
            await Task.yield()
            library.skip()
            await Task.yield()
            XCTAssertEqual(music.snapshot.status, .playing, platform.title)
            XCTAssertTrue(library.playbackOperations.isEmpty, platform.title)
        }
        library.playbackPlatform = .apple
        XCTAssertEqual(library.currentPlaybackMetadata?.title, "ray")
        library.togglePlayback()
        await Task.yield()
        XCTAssertEqual(music.snapshot.status, .paused)
    }

    func testDomesticCounterIgnoresOldAppleSongAndKeepsEachImportedRecord() throws {
        let defaults = try defaults()
        func song(_ id: String, _ title: String) -> SeedGraph.Entity {
            .init(id: id, kind: .song, title: title, subtitle: "测试艺人", artworkAsset: nil,
                  fallbackGlyph: nil, hook: "", actions: [])
        }
        let apple = song("apple:song:12345678", "ray")
        let netease = song("netease:song:3372716764", "in the pool")
        let qq = song("qq:song:97773", "晴天")
        // Simulate an actual upgrade from 87, which wrote one pair of keys for every platform.
        defaults.set(apple.id, forKey: "redesign.lastEntity")
        defaults.set(try JSONEncoder().encode(apple), forKey: "redesign.lastLiveEntity")
        for (platform, record) in [(PlaybackPlatform.netease, netease), (.qq, qq)] {
            defaults.set(platform.rawValue, forKey: "playback.platform.v1")
            let session = NowSession(arguments: [], defaults: defaults)
            XCTAssertFalse(session.holdsRecord, platform.title)
            session.bring(record)
            session.receiveLiveTrack(apple)
            XCTAssertEqual(session.entity, record, platform.title)
            XCTAssertNil(session.pendingEntity, platform.title)
        }
        for (platform, expected) in [(PlaybackPlatform.apple, apple), (.qq, qq), (.netease, netease)] {
            defaults.set(platform.rawValue, forKey: "playback.platform.v1")
            XCTAssertEqual(NowSession(arguments: [], defaults: defaults).entity, expected, platform.title)
        }
    }

    func testExistingDomesticShareSurvivesUpgradeOnItsOwnPlatform() throws {
        let defaults = try defaults()
        let recording = SeedGraph.Entity(id: "netease:song:3372716764", kind: .song, title: "in the pool",
            subtitle: "牛尾憲輔", artworkAsset: nil, fallbackGlyph: nil, hook: "", actions: [])
        defaults.set(recording.id, forKey: "redesign.lastEntity")
        defaults.set(try JSONEncoder().encode(recording), forKey: "redesign.lastLiveEntity")
        for platform in [PlaybackPlatform.qq, .netease] {
            defaults.set(platform.rawValue, forKey: "playback.platform.v1")
            let session = NowSession(arguments: [], defaults: defaults)
            XCTAssertEqual(session.holdsRecord, platform == .netease)
            if platform == .netease { XCTAssertEqual(session.entity, recording) }
        }
    }
    func testBothPlayersReceiveTheirExactSongAndReportTheDestinationThatOpened() throws {
        let library = Library(defaults: try defaults(), arguments: [], catalog: .init(cacheURL: nil),
            music: SimulatorPlaybackFixture(mode: .poolJP))
        for (platform, id, numericID) in [(PlaybackPlatform.netease, "3372716764", "3372716764"), (.qq, "003d5zeF2C0zOc", "605086504")] {
            let recording = PlatformRecording(platform: platform, identifier: id, numericID: numericID,
                title: "in the pool", artists: ["牛尾憲輔"], album: "", seconds: 245, artwork: "")
            library.playbackPlatform = platform
            try library.catalog.merge(.init(works: [recording.work], relations: []))
            library.listen(recording.work.id)
            let request = try XCTUnwrap(library.listening.handoff)
            XCTAssertEqual(request.url, recording.url)
            for appInstalled in [true, false] {
                var opened: [URL] = []
                library.listening.open(request) { url, done in
                    opened.append(url)
                    done(appInstalled || url.scheme == "https")
                }
                let native = try XCTUnwrap(opened.first)
                if platform == .qq {
                    XCTAssertEqual(native.scheme, "qqmusic")
                    XCTAssertEqual(native.host, "qq.com")
                    XCTAssertEqual(native.path, "/media/playSonglist")
                    let json = try XCTUnwrap(URLComponents(url: native, resolvingAgainstBaseURL: false)?
                        .queryItems?.first(where: { $0.name == "p" })?.value)
                    let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
                    XCTAssertEqual(body["action"] as? String, "play")
                    XCTAssertEqual((body["song"] as? [[String: Any]])?.first?["songid"] as? String, numericID)
                } else {
                    XCTAssertEqual(native.absoluteString, "orpheus://song/" + numericID)
                }
                XCTAssertEqual(opened, appInstalled ? [native] : [native, recording.url])
                XCTAssertEqual(library.listening.lastReceipt?.openedNativeApp, appInstalled)
                XCTAssertEqual(library.listening.lastReceipt?.accepted, true)
                XCTAssertFalse(library.isPlaying)
                XCTAssertTrue(library.playbackOperations.isEmpty)
            }
        }
    }

    func testUnmatchedSearchStaysOnEachPlatformAndSwitchCancelsDelayedOpen() async throws {
        let http = PublicDatabaseHTTP(directory: nil, paced: false, loader: { _ in throw URLError(.notConnectedToInternet) })
        let library = Library(defaults: try defaults(), arguments: [], catalog: .init(cacheURL: nil),
            music: SimulatorPlaybackFixture(mode: .poolJP), domesticCatalog: .init(http: http))
        let id = try XCTUnwrap(WorkID(rawValue: "local:unmatched"))
        try library.catalog.merge(.init(works: [.init(id: id, title: "未知录音", creator: "测试艺人",
            kind: "歌曲", art: "", detail: "", url: nil)], relations: []))
        for platform in [PlaybackPlatform.netease, .qq] {
            library.playbackPlatform = platform
            library.listen(id)
            for _ in 0..<100 where library.listening.busy { try await Task.sleep(for: .milliseconds(10)) }
            let request = try XCTUnwrap(library.listening.handoff)
            XCTAssertEqual(request.copied, "未知录音 测试艺人")
            XCTAssertEqual(request.url, NativeMusicLink.appRoot(platform))
            var opened: [URL] = []
            library.listening.open(request) { url, done in opened.append(url); done(false) }
            XCTAssertEqual(opened, [NativeMusicLink.appRoot(platform)])
            XCTAssertEqual(library.listening.lastReceipt?.accepted, false)
            library.listening.open(request, after: .milliseconds(10)) { _, _ in XCTFail("Opened after platform switch") }
            library.playbackPlatform = .apple
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertTrue(library.playbackOperations.isEmpty)
        }
    }

}
