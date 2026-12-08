import XCTest
import UIKit
@testable import Pianwai

@MainActor final class V0544Tests: XCTestCase {

    // MARK: - P0 Graph & List Hard Bugs

    func testP0UserFacingDetailFiltersInternalCatalogProvenance() {
        XCTAssertEqual(DiscoveryNavigation.userFacingDetail("trackId · cn", sourceTitle: "iTunes"), "")
        XCTAssertEqual(DiscoveryNavigation.userFacingDetail("trackId · jp", sourceTitle: ""), "")
        XCTAssertEqual(DiscoveryNavigation.userFacingDetail("collectionId · us", sourceTitle: ""), "")
        XCTAssertEqual(DiscoveryNavigation.userFacingDetail("artistId · cn", sourceTitle: ""), "")
        XCTAssertEqual(DiscoveryNavigation.userFacingDetail("任意内容", sourceTitle: "Apple Music"), "")
        XCTAssertEqual(DiscoveryNavigation.userFacingDetail("灵感来自滨田金吾的同名曲", sourceTitle: "线索"), "灵感来自滨田金吾的同名曲")
    }

    func testP0DuplicateMusicNodesCollapseToCanonicalID() throws {
        let catalog = CatalogStore(cacheURL: nil)
        let leadID = WorkID(rawValue: "lead:music_work:midnight-cruisin")!
        let songID = WorkID(rawValue: "apple:song:123456789")!
        let leadWork = Work(id: leadID, title: "Midnight Cruisin'", creator: "濱田金吾", kind: "音乐作品", art: "", detail: "", url: nil)
        let songWork = Work(id: songID, title: "Midnight Cruisin'", creator: "濱田金吾", kind: "歌曲", art: "https://example.com/art.jpg",
                            detail: "Midnight Cruisin'", url: "https://music.apple.com/jp/song/123456789")
        try catalog.merge(.init(works: [leadWork, songWork], relations: []))
        let resolved = PublicCrateInventory.mapMusicAlias(for: leadID, among: [leadID, songID], catalog: catalog)
        XCTAssertEqual(resolved, songID, "lead:music_work duplicate must collapse to concrete apple:song node")
    }

    func testP0AlbumCreatorFallbackPopulatesMissingAlbumSubtitle() throws {
        let suite = "V0544.album." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let catalog = CatalogStore(cacheURL: nil)
        let albumID = WorkID(rawValue: "apple:album:1872500001")!
        let songID = WorkID(rawValue: "apple:song:1872500002")!
        let album = Work(id: albumID, title: "second person", creator: "", kind: "专辑", art: "", detail: "", url: nil)
        let song = Work(id: songID, title: "Become a cloud", creator: "Yorushika", kind: "歌曲", art: "", detail: "second person", url: nil)
        try catalog.merge(.init(works: [album, song], relations: [
            .init(from: songID, to: albumID, predicate: .inAlbum, label: "收录于", inverseLabel: "收录歌曲",
                  source: .init(title: "iTunes", detail: "trackId · cn", url: "https://music.apple.com"))
        ]))
        let library = Library(defaults: defaults, arguments: [], catalog: catalog, music: NoApplePlatformFixture())
        let entity = SeedLibraryBridge.entity(for: albumID, in: library)
        XCTAssertEqual(entity.subtitle, "Yorushika", "Album with empty creator must infer creator from its track")
    }

    // MARK: - Item 1 (Share Card) & Item 4 (Performance / Zero-Jump Text)

    func testItem1ShareCardExportsCleanPaperAndDarkroomPNGs() throws {
        let swatch = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).image { ctx in
            UIColor(red: 0.78, green: 0.42, blue: 0.28, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
            UIColor(red: 0.96, green: 0.91, blue: 0.80, alpha: 0.9).setFill()
            ctx.fill(CGRect(x: 80, y: 80, width: 440, height: 440))
            UIColor(red: 0.16, green: 0.12, blue: 0.10, alpha: 1).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 200, y: 200, width: 200, height: 200))
        }
        let work = ShareWork(id: "apple:song:aliens", title: "Aliens", creator: "KIRINJI", kind: .song, kindName: "歌曲", detail: "3", artwork: nil)
        let story = StoryShareSnapshot(
            work: work,
            storyID: "s1",
            excerpt: "堀込泰行在埼玉县坂户市回家的末班车上看着窗外的农田与住宅区，想到在城市边缘格格不入的人就像外星人一样。回到家后他在凌晨用一把木吉他写完副歌，后来与哥哥堀込高树一起把和声改成带着科幻感的漂浮进行。",
            source: Source(title: "音楽ナタリー", url: "https://natalie.mu/music/"),
            additionalSources: []
        )
        for style in StoryShareStyle.allCases {
            let image = ShareCardRenderer.story(story, style: style, artwork: swatch)
            XCTAssertEqual(image.cgImage?.width, 1200)
            XCTAssertGreaterThanOrEqual(image.cgImage?.height ?? 0, 1600)
            if let outDir = ProcessInfo.processInfo.environment["V0544_EXPORT_DIR"], !outDir.isEmpty {
                let dir = URL(fileURLWithPath: outDir)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let filename = style == .paper ? "share-aliens-paper.png" : "share-aliens-darkroom.png"
                try? image.pngData()?.write(to: dir.appendingPathComponent(filename))
            }
        }
        let zhWork = ShareWork(id: "apple:song:cloud", title: "雲になる（Become a cloud）", creator: "ヨルシカ", kind: .song, kindName: "歌曲", detail: "二人称", artwork: nil)
        let zhStory = StoryShareSnapshot(
            work: zhWork,
            storyID: "s2",
            excerpt: "n-buna 以法国作家米歇尔·布托尔的小说《变》为灵感构思整张专辑《二人称》，试图用第二人称视角描写行进途中逐渐消散的记忆，录音时刻意保留了环境残响让吉他像浮云一样游移。",
            source: Source(title: "Real Sound", url: "https://realsound.jp/"),
            additionalSources: []
        )
        for style in StoryShareStyle.allCases {
            let image = ShareCardRenderer.story(zhStory, style: style, artwork: swatch)
            XCTAssertEqual(image.cgImage?.width, 1200)
            if let outDir = ProcessInfo.processInfo.environment["V0544_EXPORT_DIR"], !outDir.isEmpty {
                let dir = URL(fileURLWithPath: outDir)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let filename = style == .paper ? "share-yorushika-paper.png" : "share-yorushika-darkroom.png"
                try? image.pngData()?.write(to: dir.appendingPathComponent(filename))
            }
        }
    }

    func testItem4NameWidthZeroRelayoutDuringPinchAndZeroJumpOnCommit() {
        for root in [false, true] {
            for committed in [0.4, 0.75, 1.0, 1.6, 2.2] as [CGFloat] {
                let w1 = RelationMapObject.nameWidth(96, live: 0.45, committed: committed, root: root)
                let w2 = RelationMapObject.nameWidth(96, live: 1.85, committed: committed, root: root)
                XCTAssertEqual(w1, w2, accuracy: 0.0001, "nameWidth must be independent of live scale to avoid CoreText relayout during pinch")
            }
            for (committed, live) in [(1.0, 0.5), (1.0, 1.8), (0.4, 0.9), (0.95, 0.7), (2.2, 0.3)] as [(CGFloat, CGFloat)] {
                let follow = RelationMapObject.nameSize(live, root: root) / RelationMapObject.nameSize(committed, root: root)
                let during = RelationMapObject.nameWidth(96, live: live, committed: committed, root: root) * follow * live
                let after = RelationMapObject.nameWidth(96, live: live, committed: live, root: root) * live
                XCTAssertEqual(during, after, accuracy: 0.0001, "on-screen width must not jump on finger lift")
            }
        }
    }

    func testItem4ShopSpriteCacheCompositesAndCaches() async throws {
        guard ShopPlates.shared.isAvailable else { return }
        ShopSpriteCache.shared.clear()
        let swatch = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120)).image { ctx in
            UIColor.systemOrange.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
        }
        // 0.5.45: compositing is asynchronous (off the main thread); the body only reads the cache.
        XCTAssertNil(ShopSpriteCache.shared.cached(kind: "cd", coverKey: "test-orange", targetPixels: 280))
        let rendered = await ShopSpriteCache.shared.render(kind: "cd", coverKey: "test-orange", cover: swatch, targetPixels: 280)
        let img1 = try XCTUnwrap(rendered)
        let img2 = try XCTUnwrap(ShopSpriteCache.shared.cached(kind: "cd", coverKey: "test-orange", targetPixels: 280))
        XCTAssertTrue(img1 === img2, "Second lookup must return the cached UIImage instance")
        XCTAssertGreaterThan(img1.size.height, 200)
        let printedImage = await ShopSpriteCache.shared.renderPrinted(kind: "person", face: PrintedFace(tile: "person", title: "Yorushika"), targetPixels: 280)
        let printed = try XCTUnwrap(printedImage)
        XCTAssertGreaterThan(printed.size.width, 100)
    }

    // MARK: - E14 Dual-Platform Fallback

    func testE14NeteaseSearchURLDoesNotDoubleEncode() {
        let url = PlaybackPlatform.netease.searchURL("First Love 宇多田光")
        let raw = url.absoluteString
        XCTAssertFalse(raw.contains("%25"), "Fragment must not be double-percent-encoded: \(raw)")
        XCTAssertTrue(raw.contains("#/search/m/?s="))
        XCTAssertTrue(raw.contains("&type=1"))
    }

    func testE14FallbackPlatformDefaultsAndPersistence() throws {
        let suite = "V0544.fallback." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }

        let l1 = Library(defaults: defaults, arguments: [], catalog: .init(cacheURL: nil), music: NoApplePlatformFixture())
        XCTAssertEqual(l1.playbackPlatform, .apple)
        XCTAssertEqual(l1.fallbackPlatform, .netease, "Apple Music primary should default fallback to NetEase")

        // Switching primary to NetEase must not conflict with fallback
        l1.playbackPlatform = .netease
        XCTAssertNil(l1.fallbackPlatform)

        // Switching back to Apple restores default NetEase until explicitly disabled
        l1.playbackPlatform = .apple
        XCTAssertEqual(l1.fallbackPlatform, .netease)

        // Explicit disable ("无") persists across reload
        l1.fallbackPlatform = nil
        let l2 = Library(defaults: defaults, arguments: [], catalog: .init(cacheURL: nil), music: NoApplePlatformFixture())
        XCTAssertNil(l2.fallbackPlatform)

        // Switching fallback to QQ persists across reload
        l2.fallbackPlatform = .qq
        let l3 = Library(defaults: defaults, arguments: [], catalog: .init(cacheURL: nil), music: NoApplePlatformFixture())
        XCTAssertEqual(l3.fallbackPlatform, .qq)
    }

    func testE14FallbackSurfacesForUncatalogedRelatedMusicWork() throws {
        let suite = "V0544.fallbackWork." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let catalog = CatalogStore(cacheURL: nil)
        let musicWorkID = WorkID(rawValue: "lead:music_work:midnight")!
        let work = Work(id: musicWorkID, title: "Midnight Cruisin'", creator: "濱田金吾", kind: "音乐作品", art: "", detail: "", url: nil)
        try catalog.merge(.init(works: [work], relations: []))
        let library = Library(defaults: defaults, arguments: [], catalog: catalog, music: NoApplePlatformFixture())
        // 0.5.45 (REQ-1130 设计稿②): until Apple Music has been asked, the fallback stays in ⋯.
        XCTAssertNil(library.prominentFallbackWork(musicWorkID))
        RecordingVersionsStore.shared.remember(work, found: [], library: library)
        XCTAssertNotNil(library.prominentFallbackWork(musicWorkID))
        XCTAssertEqual(library.fallbackActionTitle(for: work), "去网易云听")
        XCTAssertEqual(library.playbackPlatform, .apple, "Fallback lookup must never mutate primary platform")
    }

    func testE14CrossLanguageArtistAliasAndDurationFormat() {
        let source = Work(id: WorkID(rawValue: "local:fl")!, title: "First Love", creator: "宇多田光", kind: "歌曲", art: "", detail: "", url: nil)
        let candidate = PlatformRecording(platform: .netease, identifier: "1", numericID: nil,
                                          title: "First Love", artists: ["宇多田ヒカル"], album: "First Love", seconds: 257, artwork: "")
        XCTAssertTrue(PlatformRecording.sameSongAndArtists(source, candidate: candidate))
        XCTAssertEqual(candidate.formattedDuration, "4:17")
    }

    // MARK: - P1 & P2 Search Algorithm & Diagnostics

    func testP1Stage0RecoversNativeJapaneseTitleAndDetectsCover() async {
        let prev = OriginalIdentityAnchor.testLoader
        defer { OriginalIdentityAnchor.testLoader = prev }
        OriginalIdentityAnchor.testLoader = { url in
            let s = url.absoluteString
            if s.contains("country=jp") {
                return Data(#"{"resultCount":1,"results":[{"trackId":1872500002,"trackName":"雲になる","artistName":"ヨルシカ","collectionName":"二人称"}]}"#.utf8)
            }
            if s.contains("country=us") {
                return Data(#"{"resultCount":1,"results":[{"trackId":1872500002,"trackName":"Become a cloud","artistName":"Yorushika","collectionName":"second person"}]}"#.utf8)
            }
            return nil
        }
        let topic = ResearchTopic(id: "apple:song:1872500002", title: "Become a cloud", creator: "Yorushika", album: "second person", layer: "recording")
        let anchor = await OriginalIdentityAnchor.resolve(topic: topic, knownFacts: [])
        XCTAssertTrue(anchor.nativeTitles.contains("雲になる"))
        XCTAssertTrue(anchor.nativeCreators.contains("ヨルシカ"))
        XCTAssertTrue(anchor.nativeAlbums.contains("二人称"))

        var enriched = topic
        enriched.altTitles = anchor.nativeTitles
        enriched.altCreators = anchor.nativeCreators
        enriched.altAlbums = anchor.nativeAlbums
        let queries = ResearchMaterials.queryPlan(enriched)
        XCTAssertTrue(queries.contains { $0.text.contains("雲になる") && $0.text.contains("ヨルシカ") },
                      "Query plan should switch to native Japanese title/creator from Stage 0")
        XCTAssertEqual(WikipediaMaterials.languages(enriched).first, "ja")
    }

    func testP1CoverStandardDualTrackAndCleanOriQuestion() {
        var topic = ResearchTopic(id: "apple:song:999", title: "The Windmills of Your Mind", creator: "Mel Tormé", album: "Velvet Fog", layer: "recording")
        topic.composers = ["Michel Legrand"]
        topic.isCoverOrStandard = true
        let queries = ResearchMaterials.queryPlan(topic)
        let lineage = queries.first { $0.purpose == .lineage }
        XCTAssertNotNil(lineage)
        XCTAssertTrue(lineage!.text.contains("Michel Legrand"))
        XCTAssertFalse(lineage!.text.contains("Mel Tormé"), "Cover lineage query must not lock onto cover performer")

        let ori = ResearchMaterialCollector.oriQuestion(for: lineage!, topic: topic)
        XCTAssertFalse(ori.contains("作品关联与创作经过"), "English query must never inject Chinese ori_question")
        XCTAssertFalse(ori.contains("Mel Tormé"))
    }

    func testP1DomainQualityTiersPreferInterviewsOverLyricFarms() {
        XCTAssertGreaterThan(ResearchMaterials.domainTierAdjustment(url: "https://natalie.mu/music/pp/yorushika", title: "ヨルシカ インタビュー"), 15)
        XCTAssertGreaterThan(ResearchMaterials.domainTierAdjustment(url: "https://www.songfacts.com/facts/noel-harrison/windmills", title: "Story Behind"), 15)
        XCTAssertGreaterThanOrEqual(ResearchMaterials.domainTierAdjustment(url: "https://www.shazam.com/album/1876728371", title: "second person"), 0)
        XCTAssertLessThan(ResearchMaterials.domainTierAdjustment(url: "https://www.uta-net.com/song/12345/", title: "歌詞"), 0)
        XCTAssertLessThan(ResearchMaterials.domainTierAdjustment(url: "https://mojim.com/twy123.htm", title: "歌词"), 0)
    }

    func testP1WindowedStoryExcerptRetainsMidInterviewSongParagraph() {
        let filler = String(repeating: "アルバム全体の構成やライブツアーの日程について話す一般的な前置き文章です。", count: 120)
        let buried = "\n\n「花も騒めく」の制作についてn-bunaは、濱田金吾の「Midnight Cruisin'」のグルーヴに強くインスパイアされて深夜にリズムを組んだとインタビューで語った。\n\n"
        let tail = String(repeating: "その他の楽曲や今後のリリース予定に関する案内テキストが続きます。", count: 40)
        let longText = filler + buried + tail
        XCTAssertGreaterThan(longText.count, 5000)

        var topic = ResearchTopic(id: "apple:song:2", title: "The flowers are also noisy", creator: "Yorushika", album: "second person", layer: "recording")
        topic.altTitles = ["花も騒めく"]
        let packet = ResearchMaterialPacket(topic: topic, queries: [], sources: [
            .init(id: "S1", url: "https://natalie.mu/music/pp/yorushika", title: "ヨルシカ インタビュー", publisher: "音楽ナタリー", text: longText, purposes: [.story]),
            .init(id: "S2", url: "https://realsound.jp/2026/03/post.html", title: "解説", publisher: "Real Sound", text: filler + filler, purposes: [.context])
        ], fetchedAt: Date(), searchSeconds: 0, fetchSeconds: 0, searches: 1, fetches: 0)

        let trimmed = ResearchWriter.storyMaterials(packet, limit: 3000)
        let s1 = trimmed.sources.first { $0.id == "S1" }?.text ?? ""
        XCTAssertTrue(s1.contains("花も騒めく") && s1.contains("Midnight Cruisin'"),
                      "Windowed excerpting must keep the buried song paragraph instead of blind head truncation")
    }

    func testP1QuoteWindowBlocksAlbumLevelTrackInspirationLeak() throws {
        let padding = String(repeating: "アルバム『二人称』は全22曲を収録する作品で、各曲に個別のモチーフが設定されている。", count: 16)
        let pageText = "ヨルシカのアルバム『二人称』（second person）はミシェル・ビュトールの小説『Second Person』から着想を得た。"
            + padding
            + "収録曲「花も騒めく」は濱田金吾の「Midnight Cruisin'」にインスパイアされた楽曲である。"
        let topic = ResearchTopic(id: "apple:album:1", title: "second person", creator: "Yorushika", album: "second person", layer: "release", altTitles: ["二人称"])
        let packet = ResearchMaterialPacket(topic: topic, queries: [], sources: [
            .init(id: "S1", url: "https://realsound.jp/yorushika", title: "ヨルシカ解説", publisher: "Real Sound", text: pageText, purposes: [.lineage])
        ], fetchedAt: Date(), searchSeconds: 0, fetchSeconds: 0, searches: 1, fetches: 0)

        let reply = #"{"leads":[{"ref":"n1","name":"Second Person","target_type":"book","creator":"Michel Butor"},{"ref":"n2","name":"Midnight Cruisin'","target_type":"music_work","creator":"濱田金吾"}],"relations":[{"from":"current","to":"n1","relation":"inspired_by","why":"专辑灵感源自同名小说","source_id":"S1","quote":"ヨルシカのアルバム『二人称』（second person）はミシェル・ビュトールの小説『Second Person』から着想を得た。"},{"from":"current","to":"n2","relation":"inspired_by","why":"灵感来自该曲","source_id":"S1","quote":"収録曲「花も騒めく」は濱田金吾の「Midnight Cruisin'」にインスパイアされた楽曲である。"}]}"#
        let report = try ResearchWriter.groundRelationsDetailed(reply, packet: packet)
        XCTAssertEqual(report.relations.count, 1, "Album should keep its own book inspiration and reject track-level Midnight Cruisin' leak")
        XCTAssertEqual(report.relations.first?["to"] as? String, "n1")
        XCTAssertEqual(report.rejections["albumTrackLeak"], 1)
    }

    func testP1ResilientStoryGroundingSurvivesIndexZeroSlipAndEnglishNumbers() {
        let p = ResearchMaterialPacket(
            topic: .init(id: "apple:song:1", title: "The Windmills of Your Mind", creator: "Mel Tormé", album: "", layer: "recording"),
            queries: [], sources: [
                .init(id: "S1", url: "https://example.org/windmills", title: "Windmills", publisher: "Example",
                      text: "Michel Legrand wrote three different melodies for The Thomas Crown Affair before Alan and Marilyn Bergman picked the circling baroque theme. Director Norman Jewison needed music for the glider scene, and the Bergmans drafted the lyrics overnight.",
                      purposes: [.story])
            ], fetchedAt: Date(), searchSeconds: 0, fetchSeconds: 0, searches: 1, fetches: 0)
        // Sentence 0 has an unsupported hallucinated year 1972, while sentences 1 & 2 are 100% supported (including English "three" -> "3").
        let reply = #"{"story":{"subject":"music_work","sentences":[{"text":"这首经典电影主题曲在1972年广受欢迎。","evidence":[{"source_id":"S1","quote":"Michel Legrand wrote three different melodies"}]},{"text":"作曲家米歇尔·勒格朗起初为电影《龙凤斗智》写了3段不同风格的旋律，最终词作者艾伦与玛丽莲·伯格曼选中了那段带有巴洛克回旋感的主题。","evidence":[{"source_id":"S1","quote":"Michel Legrand wrote three different melodies for The Thomas Crown Affair before Alan and Marilyn Bergman picked the circling baroque theme."}]},{"text":"导演诺曼·朱伊森当时急需为滑翔机片段配乐，伯格曼夫妇便连夜写出了这首层层递进的歌词。","evidence":[{"source_id":"S1","quote":"Director Norman Jewison needed music for the glider scene, and the Bergmans drafted the lyrics overnight."}]}]}}"#
        let report = ResearchWriter.groundStoryDetailed(reply, packet: p)
        XCTAssertNotNil(report.story, "Resilient grounding should drop index-0 unsupported sentence and keep the 2 verified sentences + English number match")
        let body = report.story?["text"] as? String ?? ""
        XCTAssertFalse(body.contains("1972"))
        XCTAssertTrue(body.contains("3段"))
    }

    func testP2SearchTraceCostEstimationAndStore() {
        SearchTraceStore.shared.clear()
        let cost = ConfiguredResearchTransport.estimateCostCNY(input: 12_000, cached: 4_000, output: 1_000, searches: 5, fetches: 2)
        // (4000*0.04 + 8000*2.0 + 1000*8.0)/1e6 + 7*0.005 = 0.02416 + 0.035 = 0.05916
        XCTAssertEqual(cost, 0.05916, accuracy: 0.0001)
        var trace = SearchTrace(subjectID: "apple:song:test", title: "Test", creator: "Artist")
        trace.estimatedCostCNY = cost
        SearchTraceStore.shared.record(trace)
        XCTAssertEqual(SearchTraceStore.shared.latest(for: "apple:song:test")?.estimatedCostCNY, cost)
    }
}
