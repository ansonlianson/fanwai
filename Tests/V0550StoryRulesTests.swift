import XCTest
@testable import Pianwai

/// 0.5.50 (anson 12-01 night): the story's own words are Chinese everywhere, and it does not end by
/// summing itself up.
final class V0550StoryRulesTests: XCTestCase {
    private struct Client: StoryModelClient {
        let reply: String?
        func complete(system: String, user: String, maxTokens: Int) async throws -> StoryModelReply {
            guard let reply else { throw URLError(.timedOut) }
            return .init(text: reply, usage: nil, model: "fake")
        }
        func models() async throws -> [String] { [] }
    }
    private var packet: ResearchMaterialPacket {
        let topic = ResearchTopic(id: "seishun", title: "青春謳歌", creator: "幾田りら", album: "青春謳歌", layer: "recording")
        return ResearchMaterialPacket(topic: topic, queries: [], sources: [], fetchedAt: Date(), searchSeconds: 0, fetchSeconds: 0, searches: 0, fetches: 0)
    }
    private let text = "幾田りら把原作漫画读完了，想写一首能听见门出和おんたん说话的歌。她先把每一话都看了两遍，又把两个人在漫画里的对话抄在本子上反复读，想找出她们说话时那种又吵又亲的节奏。\n\n到了除夕，她一个人在录音室里，年越しの录音就这样完成了。她说这首歌是《ああ、天才だ》那种感觉。"

    func testOnlySentencesWithKanaOfTheirOwnAreRewritten() {
        let found = StoryTranslationGuard.bareSentences(in: text, names: ["幾田りら"])
        XCTAssertEqual(found, ["幾田りら把原作漫画读完了，想写一首能听见门出和おんたん说话的歌。", "到了除夕，她一个人在录音室里，年越しの录音就这样完成了。"])
        XCTAssertTrue(StoryTranslationGuard.bareSentences(in: "她唱的是《そうだ！We're ALIVE》。", names: []).isEmpty, "titles stay")
        XCTAssertTrue(StoryTranslationGuard.bareSentences(in: "幾田りら写了这首歌。", names: ["幾田りら"]).isEmpty, "names the story lists stay")
    }

    func testRewrittenSentencesReplaceTheOriginalsAndFailuresGo() async {
        let reply = #"{"items":[],"sentences":[{"id":1,"text":"幾田りら把原作漫画读完了，想写一首能听见门出和凰兰说话的歌。"}]}"#
        let result = await StoryTranslationGuard.apply(["text": text], packet: packet, client: Client(reply: reply))
        let body = result.story?["text"] as? String ?? ""
        XCTAssertTrue(body.contains("门出和凰兰说话的歌"))
        XCTAssertTrue(body.contains("年越しの"), "two letters the model did not rewrite are kept rather than losing the sentence")
        XCTAssertTrue(body.contains("《ああ、天才だ》"), "a title is never touched")
    }

    func testSummaryEndingsAreRecognised() {
        XCTAssertTrue(StoryVoiceRules.isSummaryEnding("年越的录音和那副被故意唱哑的嗓子，就这样留在了歌里。"))
        XCTAssertTrue(StoryVoiceRules.isSummaryEnding("他把一份自己都挑不出毛病的东西推翻了，只为换回那点能被听见的感动。"))
        XCTAssertTrue(StoryVoiceRules.isSummaryEnding("\n\n这也是这首歌最动人的地方。"))
        XCTAssertFalse(StoryVoiceRules.isSummaryEnding("他说：“找他真是找对了。”"))
        XCTAssertFalse(StoryVoiceRules.isSummaryEnding("后来在决赛开场前，她站到场上唱了这首歌。"))
    }

    func testTheNewWritingOpensWithTheThingAndTellsTheRestInFull() {
        let text = StoryWritingPreferences.defaultInstructions
        XCTAssertTrue(text.contains("第一段单独讲全篇最有意思"))
        XCTAssertTrue(text.contains("要讲到结果"))
        XCTAssertTrue(text.contains("不要压缩成提纲"))
        XCTAssertFalse(text.contains("全文不超过300"), "round 2's length cap is not the default")
        XCTAssertFalse(StoryQuoteRules.promptRule.contains("golden"), "no golden line is asked for")
    }

    func testOneSentenceParagraphsAfterTheOpeningJoinTheirNeighbour() {
        var pieces = ["开头一句。", "开头二句。", "\n\n第二段一句。", "\n\n第三段只有一句。", "\n\n第四段一句。", "第四段二句。", "\n\n最后一段一句。"]
        StoryVoiceRules.joinOneSentenceParagraphs(&pieces)
        XCTAssertEqual(pieces.joined(), "开头一句。开头二句。\n\n第二段一句。第三段只有一句。\n\n第四段一句。第四段二句。最后一段一句。")
    }

    @MainActor func testSomeoneElsesArrangementVideoStaysOffTheMapButTheSongsOwnVideoStays() {
        let video = Work(id: WorkID(rawValue: "v:animenz")!, title: "in the pool 钢琴版", creator: "Animenz", kind: "演奏视频", art: "", detail: "", url: nil)
        let song = WorkID(rawValue: "s:pool")!
        let arrangement = RelationEdge(from: video.id, to: song, predicate: .adaptedFrom, label: "原曲", inverseLabel: "钢琴改编", source: .init(title: "线索", url: ""))
        let mv = RelationEdge(from: video.id, to: song, predicate: .musicVideoOf, label: "MV", inverseLabel: "官方MV", source: .init(title: "线索", url: ""))
        XCTAssertFalse(PublicCrateInventory.shows(arrangement, other: video))
        XCTAssertTrue(PublicCrateInventory.shows(mv, other: video))
    }
}
