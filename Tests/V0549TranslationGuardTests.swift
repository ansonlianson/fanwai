import XCTest
@testable import Pianwai

/// 0.5.49 (anson 12-01: 「这里故事有一句日语我也不知道什么意思」): no quoted words a reader cannot read.
final class V0549TranslationGuardTests: XCTestCase {
    private struct Client: StoryModelClient {
        let reply: String?
        func complete(system: String, user: String, maxTokens: Int) async throws -> StoryModelReply {
            guard let reply else { throw URLError(.timedOut) }
            return .init(text: reply, usage: nil, model: "fake")
        }
        func models() async throws -> [String] { [] }
    }
    private let page = "幾田は「ああ、天才だ、ありがとう」と語った。後章の舞台挨拶で、あのちゃんとの会話を録音した。"
    private var packet: ResearchMaterialPacket {
        let topic = ResearchTopic(id: "seishun", title: "青春謳歌 (feat.ano)", creator: "幾田りら", album: "青春謳歌", layer: "recording")
        let source = ResearchSource(id: "S1", url: "https://www.billboard-japan.com/special/detail/4392", title: "インタビュー", publisher: "Billboard JAPAN",
                                    text: page, purposes: [.story])
        return ResearchMaterialPacket(topic: topic, queries: [], sources: [source], fetchedAt: Date(), searchSeconds: 0, fetchSeconds: 0, searches: 0, fetches: 0)
    }
    private let text = "幾田りら读完原作漫画，想的是后章片尾该响起什么样的声音，于是决定写成一首属于这两个人的青春流行曲。\n\n她把和あの的对话录进了歌里。幾田收到录音后听，说：「ああ、天才だ、ありがとう」。幾田自己唱的那版又是另一种样子，她说要感谢很多人。"

    func testOnlyUnreadableQuotedWordsAreLeftovers() {
        XCTAssertEqual(StoryTranslationGuard.leftovers(in: text, quotes: [], names: []), ["ああ、天才だ、ありがとう"])
        XCTAssertEqual(StoryTranslationGuard.leftovers(in: "他说的是「Azzurro」，那首曲子。", quotes: [], names: []), [], "one Latin word is a name")
        XCTAssertEqual(StoryTranslationGuard.leftovers(in: "他说：“I just put three songs together.”", quotes: [], names: []).count, 1)
        XCTAssertEqual(StoryTranslationGuard.leftovers(in: "片名叫《デッドデッドデーモンズ》。", quotes: [], names: []), [], "titles in 《》 stay")
        XCTAssertEqual(StoryTranslationGuard.leftovers(in: "她说“我觉得爱就是在那里发芽的”。", quotes: [], names: []), [])
    }

    func testTranslationReplacesTheWordsAndKeepsTheOriginalOneTapAway() async {
        let reply = #"{"items":[{"id":1,"translation":"啊，天才，谢谢","speaker":"幾田りら"}]}"#
        let result = await StoryTranslationGuard.apply(["text": text, "mentions": []], packet: packet, client: Client(reply: reply))
        let story = result.story
        XCTAssertEqual((story?["text"] as? String)?.contains("「啊，天才，谢谢」"), true)
        XCTAssertEqual((story?["text"] as? String)?.contains("天才だ"), false)
        let quote = (story?["quotes"] as? [[String: Any]])?.first
        XCTAssertEqual(quote?["original"] as? String, "ああ、天才だ、ありがとう")
        XCTAssertEqual(quote?["speaker"] as? String, "幾田りら")
        XCTAssertEqual(quote?["source"] as? String, "Billboard JAPAN")
    }

    func testUntranslatableWordsTakeTheirSentenceWithThem() async {
        let result = await StoryTranslationGuard.apply(["text": text], packet: packet, client: Client(reply: nil))
        let body = result.story?["text"] as? String ?? ""
        XCTAssertFalse(body.contains("天才だ"))
        XCTAssertTrue(body.contains("她把和あの的对话录进了歌里。"), "the sentences around it stay")
        XCTAssertTrue(body.contains("幾田自己唱的那版又是另一种样子"))
    }

    func testNothingToTranslateCostsNothing() async {
        let result = await StoryTranslationGuard.apply(["text": "她说“我觉得爱就是在那里发芽的”。"], packet: packet, client: Client(reply: nil))
        XCTAssertNil(result.usage)
        XCTAssertEqual(result.story?["text"] as? String, "她说“我觉得爱就是在那里发芽的”。")
    }
}
