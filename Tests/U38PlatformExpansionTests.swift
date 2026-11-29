import XCTest
@testable import Pianwai

@MainActor final class U38PlatformExpansionTests: XCTestCase {
    private func preferences() throws -> UserDefaults {
        let name = "Pianwai.U38." + UUID().uuidString
        let result = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { result.removePersistentDomain(forName: name) }
        return result
    }
    private func library(_ defaults: UserDefaults) -> Library {
        .init(defaults: defaults, arguments: [], catalog: .init(cacheURL: nil), music: NoApplePlatformFixture())
    }
    func testAllPlatformsStartWithOfflineCaseThenKeepRealSong() async throws {
        for platform in PlaybackPlatform.allCases {
            let defaults = try preferences()
            defaults.set(platform.rawValue, forKey: "playback.platform.v1")
            let library = library(defaults), session = NowSession(arguments: [], defaults: defaults)
            XCTAssertEqual(session.entity.title, "海街diary")
            XCTAssertTrue(session.isWelcomeCase)
            XCTAssertFalse(session.previewPlaying)
            XCTAssertFalse(session.holdsRecord)
            session.remember(session.entityID)
            XCTAssertNil(defaults.string(forKey: "redesign.lastEntity"))
            let research = LeadResearch(researchOperation: { _ in
                XCTFail("The bundled case must never call a provider")
                return .init(leads: [], story: nil)
            }, evidenceCache: .init(directory: nil), diagnostics: .init(directory: nil), processedDirectory: nil,
               jobs: .init(directory: nil))
            let subject = try XCTUnwrap(research.subject(session.entityID, library: library))
            await research.load(subject, library: library)
            XCTAssertNotNil(research.story(for: session.entityID, library: library))
            XCTAssertTrue(research.navigationLeads(session.entityID, library: library).contains { $0.kind == .film })
            XCTAssertTrue(research.navigationLeads(session.entityID, library: library).contains { $0.kind == .manga })
            XCTAssertTrue(research.jobs.values.isEmpty)
            let real = SeedGraph.Entity(id: "local:u38-user-song", kind: .song, title: "用户自己的歌", subtitle: "艺人",
                                        artworkAsset: nil, fallbackGlyph: nil, hook: "", actions: [])
            if platform == .apple { session.receiveLiveTrack(real) } else { session.bring(real) }
            XCTAssertFalse(session.isWelcomeCase)
            XCTAssertTrue(session.holdsRecord)
            XCTAssertEqual(NowSession(arguments: [], defaults: defaults).entity, real)
        }
    }
    func testExistingWorkAndSavedContentPrecedeDefaultCase() throws {
        let defaults = try preferences(), library = library(defaults)
        let original = try XCTUnwrap(library.catalog.works[WorkID(rawValue: "apple:song:998449530")!])
        let work = Work(id: original.id, title: original.title, creator: original.creator, kind: original.kind,
                        art: "user-retained-cover", detail: original.detail, url: original.url)
        try library.catalog.merge(.init(works: [work], relations: []))
        BundledWelcomeCase.installMissing(in: library.catalog)
        XCTAssertEqual(library.catalog.work(work.id).art, "user-retained-cover")
        let session = NowSession(arguments: [], defaults: defaults)
        session.bring(.init(id: work.id.rawValue, kind: .song, title: work.title, subtitle: work.creator,
                            artworkAsset: work.art, fallbackGlyph: nil, hook: "", actions: []))
        let restored = NowSession(arguments: [], defaults: defaults)
        XCTAssertFalse(restored.isWelcomeCase)
        XCTAssertTrue(restored.holdsRecord)
        XCTAssertEqual(restored.entity.artworkAsset, "user-retained-cover")
    }
    func testNativeRoutingFallsBackAndCancellationCannotOpenStaleURL() throws {
        let router = ListeningRouter(defaults: try preferences(), catalog: .shared)
        for (platform, url, scheme) in [(PlaybackPlatform.qq, "https://y.qq.com/n/ryqq_v2/songDetail/605086504", "qqmusic"),
                                         (.netease, "https://music.163.com/song?id=3372716764", "orpheus")] {
            let request = ListeningRouter.Handoff(platform: platform, url: URL(string: url)!)
            var opened: [URL] = []
            router.open(request) { url, done in opened.append(url); done(url.scheme == "https") }
            XCTAssertEqual(opened.map(\.scheme), [scheme, "https"])
            XCTAssertEqual(opened.last, request.url)
            XCTAssertEqual(router.lastReceipt?.accepted, true)
            opened = []
            router.open(request) { url, done in opened.append(url); done(true) }
            XCTAssertEqual(opened.count, 1)
            var pending: (@MainActor (Bool) -> Void)?
            router.open(request) { _, done in pending = done }
            router.cancel(); pending?(false)
            XCTAssertEqual(opened.count, 1)
        }
    }
    func testStrongMatchRequiresReleaseDurationAndUniqueRecording() {
        let source = PlatformRecording(platform: .netease, identifier: "1", numericID: nil, title: "曲目", artists: ["艺人"], album: "专辑", seconds: 120, artwork: "").work
        let exact = PlatformRecording(platform: .qq, identifier: "abc", numericID: "2", title: "曲目", artists: ["艺人"], album: "专辑", seconds: 122, artwork: "")
        XCTAssertEqual(PlatformRecording.uniqueStrongMatch(source, candidates: [exact, exact]), exact)
        let other = PlatformRecording(platform: .qq, identifier: "other", numericID: "3", title: "曲目", artists: ["艺人"], album: "专辑", seconds: 122, artwork: "")
        XCTAssertNil(PlatformRecording.uniqueStrongMatch(source, candidates: [exact, other]))
        let missing = PlatformRecording(platform: .qq, identifier: "abc", numericID: "2", title: "曲目", artists: ["艺人"], album: "", seconds: 0, artwork: "")
        XCTAssertNil(PlatformRecording.uniqueStrongMatch(source, candidates: [missing]))
        let live = PlatformRecording(platform: .qq, identifier: "abc", numericID: "2", title: "曲目 Live", artists: ["艺人"], album: "专辑", seconds: 122, artwork: "")
        XCTAssertNil(PlatformRecording.uniqueStrongMatch(source, candidates: [live]))
    }
    func testStrongHandoffCanStillRequestVersionChooser() async throws {
        let data = Data(#"{"code":0,"data":{"song":{"list":[{"songmid":"abc","songid":2,"songname":"曲目","singer":[{"name":"艺人"}],"albumname":"专辑","interval":120}]}}}"#.utf8)
        let http = PublicDatabaseHTTP(directory: nil, paced: false, loader: { request in
            (data, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        let router = ListeningRouter(defaults: try preferences(), catalog: .init(http: http))
        let source = PlatformRecording(platform: .netease, identifier: "1", numericID: nil, title: "曲目", artists: ["艺人"], album: "专辑", seconds: 120, artwork: "").work
        router.begin(source, platform: .qq, apple: { XCTFail("Unexpected Apple Music route"); return nil })
        for _ in 0..<100 where router.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(router.handoff); XCTAssertNil(router.choice)
        router.begin(source, platform: .qq, chooseVersion: true, apple: { nil })
        for _ in 0..<100 where router.busy { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNil(router.handoff); XCTAssertEqual(router.choice?.candidates.count, 1)
    }
    func testAlbumAndArtistActionsFollowSelectedPlatform() throws {
        let library = library(try preferences())
        for platform in [PlaybackPlatform.qq, .netease] {
            library.playbackPlatform = platform
            for id in ["apple:album:998449527", "apple:artist:272956503"] {
                let entity = SeedLibraryBridge.entity(for: WorkID(rawValue: id)!, in: library)
                XCTAssertEqual(EntityActions.labels(entity, library: library), [platform.searchTitle])
                XCTAssertEqual(EntityActions.destination(platform.searchTitle, entity, library: library)?.host, platform == .qq ? "y.qq.com" : "music.163.com")
            }
        }
    }
}
