import XCTest
@testable import Pianwai

/// REQ-1208 (anson 12-08): one record per album on 唱片墙 and its shelf; one voice for the story,
/// a long press takes the paragraph under the finger.
@MainActor final class REQ1208Tests: XCTestCase {
    private func id(_ raw: String) -> WorkID { WorkID(rawValue: raw)! }

    func testSongsOfAnAlbumHangBehindItsRecordWhereTheNewestWas() {
        let album = id("apple:album:1"), other = id("apple:album:2")
        let a1 = id("apple:song:11"), a2 = id("apple:song:12"), a3 = id("apple:song:13")
        let b1 = id("apple:song:21"), loose = id("apple:song:99")
        let albums: [WorkID: WorkID] = [a1: album, a2: album, a3: album, b1: other]
        // Newest first: a3, loose, a1, b1, album itself, a2.
        let stacks = AlbumStack.group([a3, loose, a1, b1, album, a2]) { albums[$0] ?? $0 }
        XCTAssertEqual(stacks.map(\.key), [album, loose, other], "each group sits where its newest member was")
        XCTAssertEqual(stacks[0].members, [a3, a1, album, a2], "members keep their own newest-first order")
        XCTAssertEqual(stacks[0].front, a3)
        XCTAssertEqual(stacks[0].handle, album, "a stack answers to its album")
        XCTAssertEqual(stacks[1].members, [loose], "a song without an album stands alone")
        XCTAssertFalse(stacks[1].isGroup)
        XCTAssertEqual(stacks[1].handle, loose, "a record of one keeps its own id")
        XCTAssertFalse(stacks[2].isGroup)
        let two = AlbumStack.group([b1, id("apple:song:22")]) { _ in other }
        XCTAssertEqual(two.first?.isGroup, true, "two members make one record with a song list")
        XCTAssertEqual(AlbumStack.group([a1, a1, a2]) { albums[$0] ?? $0 }.first?.members, [a1, a2], "a repeated id counts once")
        XCTAssertTrue(AlbumStack.group([]) { $0 }.isEmpty)
    }

    func testTheKeyIsTheAlbumInTheCatalogue() throws {
        let catalog = CatalogStore(cacheURL: nil)
        let album = id("apple:album:777"), song = id("apple:song:7771"), single = id("apple:song:7779"), orphan = id("apple:song:7778")
        try catalog.merge(.init(works: [
            Work(id: album, title: "BOOTLEG", creator: "米津玄師", kind: "专辑", art: "", detail: "", url: nil),
            Work(id: song, title: "LOSER", creator: "米津玄師", kind: "歌曲", art: "", detail: "", url: nil, linkedAlbumID: album),
            Work(id: single, title: "名もなき詩", creator: "Mr.Children", kind: "歌曲", art: "", detail: "", url: nil)
        ], relations: []))
        XCTAssertEqual(AlbumStack.key(for: album, in: catalog), album, "an album is its own key")
        XCTAssertEqual(AlbumStack.key(for: song, in: catalog), album, "a song goes under its album")
        XCTAssertEqual(AlbumStack.key(for: single, in: catalog), single, "a song without an album stands alone")
        XCTAssertEqual(AlbumStack.key(for: orphan, in: catalog), orphan, "an unknown work stands alone")
        let stacks = AlbumStack.group([single, song, album]) { AlbumStack.key(for: $0, in: catalog) }
        XCTAssertEqual(stacks.map(\.members), [[single], [song, album]])
    }

    func testEveryParagraphReadsInOneVoice() {
        let body = "第一段，讲了一件事。\n\n第二段，换了一件事。\n\n第三段，大家转发的是这一段。"
        let story = Story(id: "s", entityID: "apple:song:1", title: "", body: body, source: Source(title: "", url: ""))
        let built = StoryBodyText(paragraphs: StoryQuoteLayout.paragraphs(story), quotes: [], links: StoryTextLinks(story: story),
                                  size: 17.5, open: [], onName: { _ in }, onQuote: { _ in }).build()
        let text = built.text.string as NSString
        XCTAssertEqual(built.paragraphs.map { text.substring(with: $0) }, ["第一段，讲了一件事。", "第二段，换了一件事。", "第三段，大家转发的是这一段。"])
        var fonts = Set<String>(), colors = Set<String>(), lines = Set<CGFloat>(), gaps: [CGFloat] = []
        for range in built.paragraphs {
            let attributes = built.text.attributes(at: range.location, effectiveRange: nil)
            fonts.insert((attributes[.font] as? UIFont).map { "\($0.fontName) \($0.pointSize)" } ?? "")
            colors.insert((attributes[.foregroundColor] as? UIColor)?.description ?? "")
            let style = attributes[.paragraphStyle] as? NSParagraphStyle
            lines.insert(style?.minimumLineHeight ?? 0); gaps.append(style?.paragraphSpacing ?? 0)
        }
        XCTAssertEqual(fonts, ["PingFangSC-Regular 17.0"], "no standfirst face or size")
        XCTAssertEqual(colors.count, 1, "no brighter first paragraph")
        XCTAssertEqual(lines, [29.5])
        XCTAssertEqual(Set(gaps), [13], "the same gap after every paragraph")
    }

    func testALongPressTakesTheParagraphUnderTheFinger() {
        let text = "第一段。\n第二段有两句。第二句。\n原文一行\n出处"
        let ns = text as NSString
        let second = ns.range(of: "第二段有两句。第二句。")
        XCTAssertEqual(StoryParagraph.range(around: second.location + 9, in: text), second, "the whole paragraph, not the sentence")
        XCTAssertEqual(StoryParagraph.range(around: NSMaxRange(second), in: text), second, "the line break belongs to the paragraph before it")
        XCTAssertEqual(StoryParagraph.range(around: ns.range(of: "原文").location, in: text), ns.range(of: "原文一行"))
        XCTAssertEqual(StoryParagraph.range(around: 999, in: text), ns.range(of: "出处"))
        XCTAssertNil(StoryParagraph.range(around: 0, in: ""))
    }
}
