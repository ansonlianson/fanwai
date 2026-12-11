import XCTest
@testable import Pianwai

/// 0.5.70 (99): anson's TestFlight feedback of 12-10 night on 98.
@MainActor final class Feedback1210bTests: XCTestCase {
    /// 「这个竟然没有发现到命运石之门的原作和原曲」: a version named at the end of the title is split off, so the song it is a
    /// version of is what gets looked up.
    func testVersionNamedAtTheEndIsSplitOff() {
        XCTAssertEqual(RecordingVersion.namedVersion("非線形ジェニアック syphonic ver.")?.title, "非線形ジェニアック")
        XCTAssertEqual(RecordingVersion.namedVersion("非線形ジェニアック syphonic ver.")?.version, "syphonic ver.")
        XCTAssertEqual(RecordingVersion.baseTitle("非線形ジェニアック syphonic ver."), "非線形ジェニアック")
        // The research keeps the version in its topic: an arrangement is researched as an arrangement.
        XCTAssertEqual(RecordingVersion.searchTitle("非線形ジェニアック syphonic ver."), "非線形ジェニアック syphonic ver.")
        XCTAssertEqual(RecordingVersion.namedVersion("brave heart -tri.Version-")?.title, "brave heart")
        XCTAssertEqual(RecordingVersion.namedVersion("brave heart -tri.Version-")?.version, "tri.Version")
        XCTAssertEqual(RecordingVersion.namedVersion("Love Song ~Acoustic Ver.~")?.title, "Love Song")
        XCTAssertEqual(RecordingVersion.namedVersion("ハレ晴レユカイ (TV size ver.)")?.title, "ハレ晴レユカイ")
        XCTAssertEqual(RecordingVersion.namedVersion("Song Orchestra Version")?.title, "Song")
        XCTAssertEqual(RecordingVersion.namedVersion("Song - Live Version")?.version, "Live Version")
        XCTAssertEqual(RecordingVersion.namedVersion("Song - Live Version")?.title, "Song")
        XCTAssertEqual(SongTitlePresentation("非線形ジェニアック syphonic ver.").identity(creator: "いとうかなこ"), "syphonic ver. · いとうかなこ")
        // Titles that only look like it stay whole.
        for title in ["Another Version", "A Different Version", "The Final Version", "君の知らない物語 ver.", "Version", "Plain Title",
                      "Love (a story)", "Song (Forever)", "永远 (Forever)", "Song (Clover)", "Song (Cover)", "Story ~Forever~",
                      "Night Fever (From Saturday Night Fever)"] {
            XCTAssertNil(RecordingVersion.namedVersion(title), title)
        }
        XCTAssertEqual(RecordingVersion.namedVersion("Diver (Korean ver.)")?.version, "Korean ver.")
        XCTAssertEqual(RecordingVersion.split("風になる (Remastered 2019)")?.title, "風になる")
        XCTAssertNil(RecordingVersion.split("非線形ジェニアック syphonic ver."), "FIRST TAKE and remasters only")
    }

    /// 「有一些作品可以直接跳转豆瓣，还是跳到网页去了，优先跳 APP」: a Douban address of any kind opens the app's search under the
    /// work's name first; other sites have no app address.
    func testDoubanAddressesOpenTheAppFirst() throws {
        let page = try XCTUnwrap(URL(string: "https://movie.douban.com/subject/26357307/"))
        let app = try XCTUnwrap(WorkDestinations.doubanAppIfDouban(page, name: "ヴァイオレット・エヴァーガーデン"))
        XCTAssertEqual(app.scheme, "douban")
        XCTAssertEqual(URLComponents(url: app, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "ヴァイオレット・エヴァーガーデン")
        XCTAssertNil(WorkDestinations.doubanAppIfDouban(try XCTUnwrap(URL(string: "https://zh.wikipedia.org/wiki/X")), name: "X"))
    }

    /// 「这个作品没有正确放在架子上，飘起来了」: what stands on the stand has its foot on the ledge (behind the lip), under
    /// the sleeve's place, in the shape of the crate's object for its kind.
    func testStandObjectStandsOnTheLedge() {
        for kind in [SeedGraph.Kind.film, .tv, .game, .book, .person, .video] {
            let entity = SeedGraph.Entity(id: "x-\(kind)", kind: kind, title: "X", subtitle: "", artworkAsset: nil, fallbackGlyph: "", hook: "", actions: [])
            let rect = ShopWorldScene.standObjectRect(entity)
            XCTAssertEqual(rect.maxY, 202, accuracy: 0.01, "\(kind)")
            XCTAssertEqual(rect.midX, ShopWorld.standOrigin.x + ShopWorld.sleeve / 2, accuracy: 0.01, "\(kind)")
            XCTAssertGreaterThan(rect.width, 20); XCTAssertLessThan(rect.width, ShopWorld.sleeve)
        }
    }
}
