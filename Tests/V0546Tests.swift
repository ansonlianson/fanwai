import XCTest
@testable import Pianwai

/// 0.5.46 (anson 11-30): the 18:10 watchdog crash, official-only lookups, and no presets.
@MainActor final class V0546Tests: XCTestCase {
    override func tearDown() {
        PresetContent.testingReleaseBehavior = false
        super.tearDown()
    }

    /// The crash: deciding each crate tile's listen actions scanned every catalog work and compiled
    /// regular expressions per comparison, on the main thread, until iOS killed the app (0x8BADF00D).
    func testVersionLookupOnALargeCatalogIsMemoizedAndFast() throws {
        let suite = "V0546.versions." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let catalog = CatalogStore(cacheURL: nil)
        var works: [Work] = (0..<3000).map { n in
            Work(id: WorkID(rawValue: "apple:song:\(800_000 + n)")!, title: "Track \(n) (Remastered 20" + String(format: "%02d", n % 30) + ")", creator: "Artist \(n % 50)",
                 kind: "歌曲", art: "", detail: "", url: "https://music.apple.com/jp/song/\(800_000 + n)", catalogID: "\(800_000 + n)", storeCountry: "jp")
        }
        let piece = Work(id: WorkID(rawValue: "lead:music_work:track-7")!, title: "Track 7", creator: "Artist 7", kind: "音乐作品", art: "", detail: "", url: nil)
        works.append(piece)
        try catalog.merge(.init(works: works, relations: []), persist: false)
        let library = Library(defaults: defaults, arguments: [], catalog: catalog, music: NoApplePlatformFixture())
        let store = RecordingVersionsStore(directory: nil)
        let started = Date()
        let first = store.versions(for: piece, library: library)
        for _ in 0..<300 { _ = store.versions(for: piece, library: library) }
        for _ in 0..<300 { _ = store.lookupState(for: piece, library: library) }
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertLessThan(elapsed, 1.5, "600 tile redraws must not rescan 3000 works each time")
        XCTAssertEqual(first.candidates.first.map { library.catalog.work($0).title }, "Track 7 (Remastered 2007)")
        // A catalog change is seen.
        try catalog.merge(.init(works: [Work(id: WorkID(rawValue: "apple:song:799999")!, title: "Track 7", creator: "Artist 7", kind: "歌曲",
            art: "", detail: "", url: "https://music.apple.com/jp/song/799999", catalogID: "799999", storeCountry: "jp")], relations: []), persist: false)
        let after = store.versions(for: piece, library: library)
        XCTAssertEqual(after.candidates.count, first.candidates.count + 1)
    }

    func testTitleSplitStillRecognisesVersions() {
        XCTAssertEqual(RecordingVersion.split("風になる (Remastered 2019)")?.title, "風になる")
        XCTAssertEqual(RecordingVersion.split("First Love - From THE FIRST TAKE")?.version, "From THE FIRST TAKE")
        XCTAssertNil(RecordingVersion.split("Plain Title"))
        XCTAssertEqual(SongTitlePresentation("Song (Live)").title, "Song")
        XCTAssertEqual(SongTitlePresentation("Song (Live)").version, "Live")
        XCTAssertEqual(SongTitlePresentation("Song (Live)", isSong: false).title, "Song (Live)")
    }

    /// Release builds: no seed demo, no editorial stories or relations; what an older version saved
    /// is removed; the 海街日记 welcome song is the only preset; the reader's own songs stay.
    func testReleaseLoadsNoPresetsAndPurgesSavedOnes() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("V0546-presets-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("catalog-v2.json")
        // An older version: presets loaded and saved along with a song the reader looked up.
        let old = CatalogStore(cacheURL: file)
        XCTAssertFalse(old.stories.isEmpty, "the simulator fixture still has the editorial stories")
        let mine = Work(id: WorkID(rawValue: "apple:song:4242")!, title: "My Song", creator: "Me", kind: "歌曲", art: "", detail: "", url: nil)
        try old.merge(.init(works: [mine], relations: []))
        old.save()
        await old.flushPendingWrites()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        PresetContent.testingReleaseBehavior = true
        let release = CatalogStore(cacheURL: file)
        XCTAssertTrue(release.stories.isEmpty)
        XCTAssertFalse(release.works.keys.contains { $0.rawValue.hasPrefix("editorial:") })
        XCTAssertFalse(release.works.keys.contains { Work.seeds[$0] != nil })
        XCTAssertNotNil(release.works[mine.id], "the reader's own lookups stay")
        XCTAssertTrue(release.entryPoints.isEmpty)
        XCTAssertNil(SeedNowContent.entity("pool"))
        XCTAssertTrue(SeedNowContent.stories(for: "pool").isEmpty)
        XCTAssertTrue(SeedNowContent.connectionGraph.entities.isEmpty)
        let welcome = try XCTUnwrap(BundledWelcomeCase.entity)
        XCTAssertNotNil(release.works[WorkID(rawValue: welcome.id)!], "海街日记 stays")
        await release.flushPendingWrites()
        // Saved once: a second launch finds nothing left to remove.
        let again = CatalogStore(cacheURL: file)
        XCTAssertTrue(again.stories.isEmpty)
        XCTAssertFalse(again.works.keys.contains { $0.rawValue.hasPrefix("editorial:") })

        // 此刻 with no song yet: the welcome song, never a crash on a missing seed.
        let suite = "V0546.now." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let session = NowSession(arguments: [], defaults: defaults)
        XCTAssertEqual(session.entity.id, welcome.id)
        defaults.set("pool", forKey: "redesign.lastEntity")
        XCTAssertEqual(NowSession(arguments: [], defaults: defaults).entity.id, welcome.id)
    }

    /// No 模型: a key saved by an older version is not used; lookups go through 番外's service.
    /// 0.5.68 (anson 12-08) reverses 0.5.46: the reader's own service is offered in every build, release
    /// behaviour included; with nothing chosen, lookups go to 番外's service.
    func testOwnServiceIsOfferedInEveryBuild() throws {
        let suite = "V0546.model." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let keychain = StoryModelKeychain(service: suite)
        let settings = StoryModelSettings(defaults: defaults, keychain: keychain, pass: TrialAccess(defaults: defaults, arguments: []))
        settings.selectProvider("deepseek")
        settings.saveKey("sk-" + String(repeating: "a", count: 32))
        XCTAssertTrue(settings.hasKey)
        XCTAssertEqual(settings.configuration()?.providerID, "deepseek")
        PresetContent.testingReleaseBehavior = true
        defer { PresetContent.testingReleaseBehavior = false }
        XCTAssertTrue(settings.hasKey)
        XCTAssertEqual(settings.configuration()?.providerID, "deepseek")
        XCTAssertEqual(settings.serviceTitle, "DeepSeek")
        settings.selectProvider("")
        XCTAssertFalse(settings.usesOwnService)
        XCTAssertNotEqual(settings.configuration()?.providerID, "deepseek")
        XCTAssertNil(settings.configuration(checking: true))
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: suite] as CFDictionary)
    }

    func testSettingsHaveNoModelUsageOrStyle() {
        XCTAssertEqual(StoryWritingPreferences.Style.allCases.count, 1)
    }
}
