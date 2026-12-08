import XCTest
import UIKit
@testable import Pianwai

@MainActor final class V0566FeedbackTests: XCTestCase {
    func testMixedProseAndOpenedGlossShareCardDistinguishesQuoteAndUsesSmokedOakStage() throws {
        let quote = StoryQuote(
            translation: "我不想让它只是背景音乐。我想和其他演员一样，把音乐也做成某种角色、世界的声音、世界的感情。",
            original: "単なるBGMにはしたくありませんでした。他のキャストと共に、音楽もある種のキャラクターや、世界の声、世界の感情のように作りたかったのです",
            speaker: "エバン・コール",
            golden: false,
            sourceTitle: "THR Japan",
            sourceURL: "https://example.org/thr"
        )
        let story = Story(
            id: "frieren-main",
            entityID: "apple:song:frieren",
            title: "",
            body: """
            埃文·卡尔为《葬送的芙莉莲》写下的第一首曲子，是在接到委托之前就自己先做出来的。

            在2026年的影片音乐会上，它被放在整场曲目的第一首，由栗田博文指挥东京爱乐交响乐团，加上嘉宾演奏者一起奏响，合唱层层叠上去，让声音变得立体。关于自己做音乐的方式，卡尔在动画博览会的座谈上说：“我不想让它只是背景音乐。我想和其他演员一样，把音乐也做成某种角色、世界的声音、世界的感情。”
            """,
            source: Source(title: "TOKYO FM", url: "https://example.org/tokyofm"),
            quotes: [quote]
        )
        let work = ShareWork(
            id: "apple:song:frieren",
            title: "Journey of a Lifetime ~ Frieren Main Theme",
            creator: "エバン・コール",
            kind: .song,
            kindName: "歌曲",
            detail: "",
            artwork: nil
        )
        let mixedExcerpt = """
        在2026年的影片音乐会上，它被放在整场曲目的第一首，由栗田博文指挥东京爱乐交响乐团，加上嘉宾演奏者一起奏响，合唱层层叠上去，让声音变得立体。关于自己做音乐的方式，卡尔在动画博览会的座谈上说：“我不想让它只是背景音乐。我想和其他演员一样，把音乐也做成某种角色、世界的声音、世界的感情。”
        単なるBGMにはしたくありませんでした。他のキャストと共に、音楽もある種のキャラクターや、世界の声、世界の感情のように作りたかったのです
        エバン・コール · THR Japan
        """
        let reader = StoryBodyText(paragraphs: StoryQuoteLayout.paragraphs(story), quotes: [quote],
                                   links: StoryTextLinks(story: story), size: 17, open: [quote.translation],
                                   onName: { _ in }, onQuote: { _ in }).build()
        let displayed = reader.text.string as NSString
        func capture(_ range: NSRange) throws -> StoryShareSnapshot {
            let selection = try XCTUnwrap(StorySelectionTextView.shareSelection(in: reader.text, range: range, glosses: reader.blocks))
            guard case .story(let snapshot)? = ShareCapture.story(story, readingWork: work, excerpt: selection) else {
                throw NSError(domain: "Missing share snapshot", code: 1)
            }
            return snapshot
        }
        let mixed = displayed.range(of: mixedExcerpt)
        XCTAssertNotEqual(mixed.location, NSNotFound)
        let snapshot = try capture(mixed)
        XCTAssertEqual(snapshot.excerpt, mixedExcerpt)
        XCTAssertEqual(snapshot.blocks.count, 2)
        if case .prose(let p, let ranges) = snapshot.blocks[0] {
            XCTAssertEqual(ranges.map { (p as NSString).substring(with: $0) }, [quote.translation])
            XCTAssertTrue(p.contains("卡尔在动画博览会的座谈上说"))
        } else {
            XCTFail("First block should be prose")
        }
        if case .quote(let orig, _, let attr, let isLyric) = snapshot.blocks[1] {
            XCTAssertTrue(orig.hasPrefix("単なるBGM"))
            XCTAssertEqual(attr, "エバン・コール · THR Japan")
            XCTAssertFalse(isLyric)
        } else {
            XCTFail("Second block should be quote callout")
        }

        let cover = UIImage(contentsOfFile: URL.documentsDirectory.appending(path: "REQ1203-covers/v0566-frieren.jpg").path)
        func attach(_ image: UIImage, as name: String) throws {
            let png = try XCTUnwrap(image.pngData())
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }

        for style in StoryShareStyle.allCases {
            let rendered = ShareCardRenderer.story(snapshot, style: style, artwork: cover)
            XCTAssertEqual(rendered.cgImage?.width, 1200)
            XCTAssertGreaterThanOrEqual(rendered.cgImage?.height ?? 0, 1600)
            try attach(rendered, as: "share-mixed-\(style == .paper ? "paper" : "dark")")
        }

        let prose = mixedExcerpt.components(separatedBy: "\n")[0]
        let inline = try capture(displayed.range(of: prose))
        try attach(ShareCardRenderer.story(inline, style: .paper, artwork: cover), as: "share-inline-quote-paper")
        let single = try capture(displayed.range(of: quote.translation))
        XCTAssertEqual(single.original, quote.original)
        XCTAssertEqual(single.quoteSource, "THR Japan")
        try attach(ShareCardRenderer.story(single, style: .paper, artwork: cover), as: "share-single-quote-paper")

        let part = try capture(displayed.range(of: "背景音乐"))
        XCTAssertEqual(part.blocks, [.prose("背景音乐", quotedRanges: [NSRange(location: 0, length: 4)])])
        let untilCredit = displayed.range(of: quote.original + "\nエバン")
        let partial = try capture(untilCredit)
        XCTAssertEqual(partial.blocks, [.quote(text: quote.original, translation: nil, attribution: "エバン", isLyric: false)])
        let creditOnly = try capture(displayed.range(of: "THR Japan"))
        XCTAssertEqual(creditOnly.blocks, [.quote(text: "", translation: nil, attribution: "THR Japan", isLyric: false)])
    }
}
