import XCTest
import SwiftUI
@testable import Pianwai

/// 0.5.70 (97): anson's answers of 12-10 evening — C (why a page was opened, in its identity line), D (only listed
/// names are underlined), ⑥ (failures said by their cause).
@MainActor final class Decisions1210Tests: XCTestCase {
    func testWhyAPageWasOpenedIsSaidFromItsOwnSide() {
        XCTAssertEqual(ShopNowPage.arrivalPhrase(origin: "時が止まった日", relation: "主题曲出自"), "《時が止まった日》是它的主题曲")
        XCTAssertEqual(ShopNowPage.arrivalPhrase(origin: "KICK BACK", relation: "片头曲出自"), "《KICK BACK》是它的片头曲")
        XCTAssertEqual(ShopNowPage.arrivalPhrase(origin: "夏のクラクション", relation: "翻唱版本"), "《夏のクラクション》的翻唱版本")
        XCTAssertEqual(ShopNowPage.arrivalPhrase(origin: "夏のクラクション", relation: "被采样于"), "采样了《夏のクラクション》")
        XCTAssertEqual(ShopNowPage.arrivalPhrase(origin: "メリーベリーラブ", relation: "采用音乐"), "《メリーベリーラブ》用了它")
        XCTAssertEqual(ShopNowPage.arrivalPhrase(origin: "X", relation: "采样自"), "被《X》采样")
        XCTAssertNil(ShopNowPage.arrivalPhrase(origin: "X", relation: "同一部作品的主题曲"), "free text is not turned around by guesswork")
        XCTAssertNil(ShopNowPage.arrivalPhrase(origin: " ", relation: "主题曲出自"))
    }

    func testOnlyListedNamesAreUnderlined() {
        let body = "录音在VisualArt's Key Studio完成，《Rewrite》的片尾曲交给了NanosizeMir。"
        let plain = Story(id: "s", entityID: "apple:song:1", title: "", body: body, source: Source(title: "t", url: "https://example.org"))
        XCTAssertTrue(StoryTextLinks(story: plain).targets.isEmpty, "a studio, a title in 《》 and a Latin name are not underlined by themselves")
        let listed = Story(id: "s", entityID: "apple:song:1", title: "", body: body, source: Source(title: "t", url: "https://example.org"),
                           mentions: ["NanosizeMir"])
        XCTAssertEqual(StoryTextLinks(story: listed).targets.map(\.name), ["NanosizeMir"])
    }

    func testAJobSaysItsFailureByCause() {
        var job = DiscoveryJob(subjectID: "s", title: "t")
        job.failure = .server; job.failureStatus = 503
        XCTAssertEqual(job.failureLine, "查歌服务出错了（503），过一会儿再查")
        job.failure = .network; job.failureStatus = nil
        XCTAssertEqual(job.failureLine, "没连上网络")
        XCTAssertEqual(DiscoveryJob.Failure.serviceBudget.line(provider: ""), "查歌服务暂停了，过一会儿再查")
        XCTAssertEqual(LookupEntryError.failed("没连上网络，回到番外可以重查。").errorDescription, "没连上网络，回到番外可以重查。")
        XCTAssertEqual(LookupEntryError.failed(nil).errorDescription, "这次没查成，回到番外可以重查。")
        XCTAssertEqual(DiscoveryJob.Failure.reason(ResearchHTTP.Failure.deadline), .slow)
        XCTAssertEqual(DiscoveryJob.Failure.reason(ResearchHTTP.Failure.noEvidence), .noSources)
        XCTAssertEqual(DiscoveryJob.Failure.reason(ResearchHTTP.Failure.http(404)), .server, "the model setting only on the reader's own service")
        XCTAssertEqual(DiscoveryJob.Failure.reason(PersistenceRecoveryError.saveFailed), .notSaved)
        XCTAssertEqual(DiscoveryJob.Failure.serviceUnreachable.line(provider: ""), "暂时连不上查歌服务")
    }

    /// ⑦: the crate card's slip is the wall's paper with the actions in columns, and no model sentence. Rendered to
    /// TEST_RUNNER_PIANWAI_SLIP_OUT (PNG) for the report when set.
    func testTheCrateSlipIsPaperWithoutTheModelsSentence() throws {
        let actions = [ShopNoteAction(title: "打开", symbol: "arrow.up.right") {}, ShopNoteAction(title: "分享", symbol: "square.and.arrow.up") {},
                       ShopNoteAction(title: "播放", symbol: "play.fill") {}, ShopNoteAction(title: "下一首播放", symbol: "text.line.first.and.arrowtriangle.forward") {},
                       ShopNoteAction(title: "收藏", symbol: "star") {}]
        let slip = ShopNoteSlip(title: "時が止まった日", caption: "主题曲出自 · 幾田りら", actions: actions) { _ in }
            .background(CluePaperSurface()).environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: slip)
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.uiImage)
        XCTAssertEqual(image.size.width, 300, accuracy: 1)
        if let out = ProcessInfo.processInfo.environment["PIANWAI_SLIP_OUT"], let data = image.pngData() {
            try data.write(to: URL(fileURLWithPath: out))
        }
    }
}
