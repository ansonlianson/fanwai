import XCTest
@testable import Pianwai

/// 0.5.70 (96): anson's feedback of 12-10 — related songs without a cover or a playable version, and story names
/// that opened the store's look-alike songs instead of saying who the name is.
final class Feedback1210Tests: XCTestCase {
    func testOneArtistUnderTwoNames() {
        XCTAssertEqual(ScriptFold.creditAliases("アンディ・ラウ（劉徳華）"), ["アンディ・ラウ（劉徳華）", "アンディ・ラウ", "劉徳華"])
        XCTAssertEqual(ScriptFold.searchCredit("アンディ・ラウ（劉徳華）"), "アンディ・ラウ")
        XCTAssertEqual(ScriptFold.searchCredit("アンディ・ラウ（劉徳華）", country: "hk"), "劉徳華", "Hong Kong lists him as 劉德華")
        XCTAssertEqual(ScriptFold.creditAliases("コヤマヒデカズ（NICO Touches the Walls）").count, 1, "a member and his band")
        XCTAssertTrue(ScriptFold.sameCredits("アンディ・ラウ", "アンディ・ラウ（劉徳華）"))
        XCTAssertTrue(ScriptFold.sameCredits("劉德華", "アンディ・ラウ（劉徳華）"), "Japanese 徳 is 德")
        XCTAssertTrue(ScriptFold.sameCredits("德永英明", "徳永英明"))
        XCTAssertTrue(ScriptFold.sameCredits("刘德华", "劉德華"))
        // A role or a guest in brackets is not a second name.
        XCTAssertEqual(ScriptFold.creditAliases("鳳凰院凶真 (CV:宮野真守)").count, 1)
        XCTAssertEqual(ScriptFold.creditAliases("Aimer"), ["Aimer"])
        // Only 「kana name（own-script name）」: not a member and their group, a disambiguation, a role, or a duet.
        XCTAssertEqual(ScriptFold.creditAliases("吉田美和（DREAMS COME TRUE）").count, 1)
        XCTAssertEqual(ScriptFold.creditAliases("SUNNY (Korean singer)").count, 1)
        XCTAssertEqual(ScriptFold.creditAliases("大橋卓弥 & ニサ・リン（林佳儀）").count, 1)
        XCTAssertEqual(ScriptFold.creditAliases("ルルーシュ（ＣＶ：福山潤）").count, 1)
        XCTAssertFalse(ScriptFold.sameCredits("林佳儀", "大橋卓弥 & ニサ・リン（林佳儀）"), "a duet is not her solo credit")
        XCTAssertFalse(ScriptFold.sameCredits("レオン・ライ", "アンディ・ラウ（劉徳華）"))
        XCTAssertEqual(ScriptFold.simplified("拒絕再玩"), "拒绝再玩")
        XCTAssertTrue(LeadArtwork.sameArtist("アンディ・ラウ", "アンディ・ラウ（劉徳華）"))
        XCTAssertTrue(LeadArtwork.sameArtist("刘德华 & 某人", "アンディ・ラウ（劉徳華）"))
        XCTAssertFalse(LeadArtwork.sameArtist("黎明", "アンディ・ラウ（劉徳華）"))
    }

    /// MusicBrainz credits 真夏の果実 to its writer; the band that recorded it is the store's artist.
    func testTheWorksFirstSingerIsTheOneOnMostOriginalRecordings() {
        func performance(_ artist: String, _ attributes: [String] = [], video: Bool = false) -> [String: Any] {
            ["type": "performance", "attributes": attributes,
             "recording": ["title": "真夏の果実", "video": video, "artist-credit": [["name": artist]]]]
        }
        let relations: [[String: Any]] = [
            performance("安倍なつみ", ["cover", "live"], video: true), performance("サザンオールスターズ", ["medley"]),
            performance("サザンオールスターズ"), performance("BONNIE PINK", ["cover"]), performance("サザンオールスターズ"),
            performance("テレサ・テン"), performance("絢香", ["cover"]), ["type": "composer", "artist": ["name": "桑田佳祐"]],
        ]
        XCTAssertEqual(DatabaseDiscovery.originalPerformer(relations), "サザンオールスターズ")
        XCTAssertNil(DatabaseDiscovery.originalPerformer([performance("絢香", ["cover"])]), "covers only: nobody is the original")
        XCTAssertNil(DatabaseDiscovery.originalPerformer([]))
        // Many covers are unmarked: a tie names nobody; the covering singer and placeholders never count.
        XCTAssertNil(DatabaseDiscovery.originalPerformer([performance("サザンオールスターズ"), performance("テレサ・テン")]))
        XCTAssertEqual(DatabaseDiscovery.originalPerformer([performance("絢香"), performance("絢香"), performance("サザンオールスターズ")], excluding: "絢香"),
                       "サザンオールスターズ")
        XCTAssertNil(DatabaseDiscovery.originalPerformer([performance("[unknown]")]))
    }

    func testANameCardReadsOnlyExactSources() throws {
        let body = "《Rewrite Harvest festa!》的片头、片尾两首主题曲分给了两组不同的人。片尾曲则交给塚越雄一朗所在的NanosizeMir负责。\n录音在秋叶原完成。"
        XCTAssertEqual(StoryNameCard.sentence(naming: "塚越雄一朗", in: body), "片尾曲则交给塚越雄一朗所在的NanosizeMir负责。")
        XCTAssertEqual(StoryNameCard.sentence(naming: "秋叶原", in: body), "录音在秋叶原完成。")
        XCTAssertNil(StoryNameCard.sentence(naming: "井内舞子", in: body))

        let apple = try JSONSerialization.data(withJSONObject: ["results": [
            ["artistName": "秋葉原区立すいそうがく団!", "artistId": 1, "artistLinkUrl": "https://music.apple.com/jp/artist/1"],
            ["artistName": "井内舞子", "artistId": 2, "artistLinkUrl": "https://music.apple.com/jp/artist/2"]]])
        XCTAssertEqual(StoryNameCard.appleArtist(apple, name: "井内舞子")?.absoluteString, "https://music.apple.com/jp/artist/2")
        XCTAssertNil(StoryNameCard.appleArtist(apple, name: "秋叶原"), "a name inside another name is not it")
        let two = try JSONSerialization.data(withJSONObject: ["results": [
            ["artistName": "Lia", "artistId": 3, "artistLinkUrl": "https://music.apple.com/jp/artist/3"],
            ["artistName": "Lia", "artistId": 4, "artistLinkUrl": "https://music.apple.com/jp/artist/4"]]])
        XCTAssertNil(StoryNameCard.appleArtist(two, name: "Lia"), "two artists of one name: neither")

        let netease = try JSONSerialization.data(withJSONObject: ["result": ["artists": [
            ["id": 7, "name": "刘德华", "alias": ["Andy Lau"], "trans": NSNull()], ["id": 8, "name": "黎明", "alias": []]]]])
        XCTAssertEqual(StoryNameCard.neteaseArtist(netease, name: "劉德華"), 7)
        XCTAssertEqual(StoryNameCard.neteaseArtist(netease, name: "Andy Lau"), 7)
        XCTAssertNil(StoryNameCard.neteaseArtist(netease, name: "张学友"))

        let summary = try JSONSerialization.data(withJSONObject: ["type": "standard", "extract": "秋叶原是日本东京都千代田区的一个地区。以电器街闻名。"])
        XCTAssertEqual(StoryNameCard.summary(summary), "秋叶原是日本东京都千代田区的一个地区。")
        let disambiguation = try JSONSerialization.data(withJSONObject: ["type": "disambiguation", "extract": "可以指："])
        XCTAssertNil(StoryNameCard.summary(disambiguation))

        XCTAssertEqual(StoryNameCard.searchPages("井内舞子", music: true).map(\.title), ["百度百科"])
        // One store artist of a common short name is not proof of who it is.
        XCTAssertFalse(StoryNameCard.distinctive("Lia", credited: false))
        XCTAssertTrue(StoryNameCard.distinctive("Lia", credited: true))
        XCTAssertTrue(StoryNameCard.distinctive("NanosizeMir", credited: false))
        XCTAssertTrue(StoryNameCard.distinctive("井内舞子", credited: false))
        XCTAssertFalse(StoryNameCard.distinctive("王磊", credited: false), "two Han characters are shared by many people")
        XCTAssertEqual(StoryNameCard.appleArtists(two, name: "Lia"), .several)
        XCTAssertEqual(StoryNameCard.searchPages("新海诚", music: false).map(\.title), ["百度百科", "豆瓣"])
        XCTAssertTrue(StoryNameCard.searchPages("新海诚", music: false).allSatisfy(\.search), "a search says it is one")
    }
}

/// Live check of the 12-10 cases (opt-in: TEST_RUNNER_PIANWAI_LIVE_FEEDBACK=1). Prints what each lookup found.
final class Feedback1210LiveTests: XCTestCase {
    func testCoversAndNames() async throws {
        guard ProcessInfo.processInfo.environment["PIANWAI_LIVE_FEEDBACK"] == "1" else { throw XCTSkip("live check is opt-in") }
        let songs: [(String, String)] = [("長夜多浪漫", "アンディ・ラウ（劉徳華）"), ("Rainy Blue", "徳永英明"), ("SUMMER HORN", "SUNNY"),
                                         ("Don't You Know Your Love", "ニサ・リン（林佳儀）"), ("Night Tide", "Aritus")]
        var covers = 0
        for (name, creator) in songs {
            let art = await LeadArtwork.songCover(names: [name], creator: creator, countries: ["jp", "us"])
            if art != nil { covers += 1 }
            print("LIVE cover", name, creator, art ?? "-")
        }
        XCTAssertGreaterThanOrEqual(covers, 3, "長夜多浪漫, Rainy Blue and Don't You Know Your Love are listed somewhere")
        let http = PublicDatabaseHTTP(directory: nil, paced: true)
        let detail: Data = try await http.get(PublicDatabaseHTTP.endpoint("musicbrainz.org", "/ws/2/work/2a33fa3a-7f94-38bc-9142-9c0d1ffae92c",
            ["fmt": "json", "inc": "recording-rels+artist-credits"]))
        let relations = (try JSONSerialization.jsonObject(with: detail) as? [String: Any])?["relations"] as? [[String: Any]] ?? []
        XCTAssertEqual(DatabaseDiscovery.originalPerformer(relations), "サザンオールスターズ")
        for name in ["井内舞子", "塚越雄一朗", "秋叶原", "NanosizeMir"] {
            let found = await StoryNameCard.resolve(name, platform: .apple, country: "jp")
            print("LIVE name", name, found.summary ?? "-", found.pages.map { $0.title + " " + $0.url.absoluteString })
        }
    }
}
