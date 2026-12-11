import XCTest
@testable import Pianwai

/// 0.5.70 (95): the line under a work's title says what it is once, and never ends in a separator.
final class IdentityLineTests: XCTestCase {
    private func line(_ kind: String, _ entityKind: SeedGraph.Kind, _ subtitle: String) -> String {
        let entity = SeedGraph.Entity(id: "bangumi:subject:1", kind: entityKind, title: "x", subtitle: subtitle,
                                      artworkAsset: nil, fallbackGlyph: nil, hook: "", actions: [])
        let work = Work(id: WorkID(rawValue: "bangumi:subject:1")!, title: "x", creator: "", kind: kind, art: "", detail: "", url: nil)
        return ShopNowPage.identityLine(entity, work: work, rest: subtitle)
    }

    func testKindOnceAndNoTrailingSeparator() {
        XCTAssertEqual(line("电影", .film, "电影 · 2025"), "电影 · 2025", "never 电影 · 电影 · 2025")
        XCTAssertEqual(line("电视剧", .tv, ""), "剧集", "never 剧集 · ")
        XCTAssertEqual(line("电视剧", .tv, "  "), "剧集")
        XCTAssertEqual(line("游戏", .game, "上海アリス幻樂団"), "游戏 · 上海アリス幻樂団")
        XCTAssertEqual(line("电影", .film, "电影"), "电影")
        XCTAssertEqual(line("电视剧", .tv, "电视剧 · 2024"), "电视剧 · 2024", "the catalogue's own word counts as saying it")
        XCTAssertEqual(line("歌曲", .song, "宇多田ヒカル"), "宇多田ヒカル", "a song says only who made it")
    }
}
