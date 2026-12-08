import XCTest
@testable import Pianwai

/// 0.5.45 story voice checks (REQ-1130 第二轮 §1 and the 11-30 A/B).
final class V0545StoryVoiceTests: XCTestCase {
    func testReaderLinesMayNotCarryFacts() {
        let established = "米津玄师 导演 过山车 KICK BACK 急促的鼓点 不断转调"
        XCTAssertTrue(StoryVoiceRules.isFactFree("下次听到那几次突然的转调，你可以留意一下。", established: established))
        XCTAssertFalse(StoryVoiceRules.isFactFree("下次听到时想想，这首歌在1975年录了三周。", established: established), "a number is a fact")
        XCTAssertFalse(StoryVoiceRules.isFactFree("下次听到时想想《晴天》的小样。", established: established), "an unestablished title is a fact")
        XCTAssertFalse(StoryVoiceRules.isFactFree("这首歌后来成了他的代表作。", established: established), "not addressed to the listener")
        XCTAssertTrue(StoryVoiceRules.isFactFree("下次听到 KICK BACK 的开头，留意那段鼓。", established: established))
        XCTAssertFalse(StoryVoiceRules.isFactFree("下次听到那几首对唱，你可以留意两条声线总在同一个地方贴到一起。", established: established),
                       "a sound the sources never mentioned is invented")
    }

    func testStoryDoesNotOpenOnADate() {
        XCTAssertEqual(StoryVoiceRules.strippingLeadingDate("1975年10月，皇后乐队带着新歌去找DJ听意见。"), "皇后乐队带着新歌去找DJ听意见。")
        XCTAssertEqual(StoryVoiceRules.strippingLeadingDate("在2007年9月前后，她第一次录这首歌。"), "她第一次录这首歌。")
        let keep = "导演给米津玄师的订单是一首像过山车的歌。"
        XCTAssertEqual(StoryVoiceRules.strippingLeadingDate(keep), keep)
        XCTAssertEqual(StoryVoiceRules.strippingLeadingDate("1975年，发行。"), "1975年，发行。", "too little left to stand alone")
        XCTAssertEqual(StoryVoiceRules.strippingLeadingDate("1975年夏天，Queen走进威尔士的Rockfield Studios。"), "Queen走进威尔士的Rockfield Studios。")
        XCTAssertEqual(StoryVoiceRules.strippingLeadingDate("2023年初，她开始写这首歌的第一段。"), "她开始写这首歌的第一段。")
    }

    func testCreditListIsNotAStory() {
        XCTAssertTrue(StoryVoiceRules.isCreditList("鼓是某某打的，贝斯是某某，吉他由某某弹，键盘是某某，录音工程是某某，混音在某棚完成。"))
        XCTAssertFalse(StoryVoiceRules.isCreditList("导演要一首像过山车的歌，米津把鼓打贝斯的小样拆开重写，最后请常田来编曲。"))
    }

    func testAnnouncedHookIsCut() {
        XCTAssertEqual(StoryVoiceRules.strippingAnnouncement("先告诉你一个反常识的细节：单曲里放的是不插电版。"), "单曲里放的是不插电版。")
        XCTAssertEqual(StoryVoiceRules.strippingAnnouncement("你可能不知道，这首歌最早是鼓打贝斯。"), "这首歌最早是鼓打贝斯。")
        XCTAssertEqual(StoryVoiceRules.strippingAnnouncement("先告诉你一个有意思的事。"), "")
        let plain = "这个做法很反常识，所以导演一开始不同意。"
        XCTAssertEqual(StoryVoiceRules.strippingAnnouncement(plain), plain)
    }

    func testNewInstructionsKeepTheStoryOnThisSong() {
        let text = StoryWritingPreferences.defaultInstructions
        XCTAssertTrue(text.contains("同一位歌手的另一首歌"))
        XCTAssertTrue(text.contains("不能写成事实"))
        XCTAssertTrue(text.contains("不要预告"))
        XCTAssertFalse(text.contains("不强求冲突"), "the 0.5.44 rule that flattened every story is gone")
        // 0.5.47: no fixed order, no closing tip, quotes translated.
        XCTAssertFalse(text.contains("按这个顺序讲"))
        XCTAssertTrue(text.contains("不要用「下次听到……」"))
        XCTAssertTrue(text.contains("不整句夹日文或英文"))
    }

    func testLongSingleBlockGetsOneBreakNearTheMiddle() {
        var pieces = (0..<6).map { "第\($0)句" + String(repeating: "字", count: 50) + "。" }
        StoryVoiceRules.breakLongBlock(&pieces)
        XCTAssertEqual(pieces.filter { $0.hasPrefix("\n\n") }.count, 1)
        XCTAssertTrue(pieces[3].hasPrefix("\n\n"))
        var short = ["一句。", "两句。", "三句。", "四句。"]
        StoryVoiceRules.breakLongBlock(&short)
        XCTAssertFalse(short.contains { $0.hasPrefix("\n\n") }, "short stories stay one paragraph")
    }

    func testClosingListeningTipIsRecognised() {
        XCTAssertTrue(StoryVoiceRules.isListeningTip("下次听到这首歌，你可以留意那段吸氧的喘息声。"))
        XCTAssertTrue(StoryVoiceRules.isListeningTip("下次听到《Azzurro》时，你可以留意那支被保留为动机的旋律。"))
        XCTAssertTrue(StoryVoiceRules.isListeningTip("你可以留意副歌里那句清唱。"))
        XCTAssertFalse(StoryVoiceRules.isListeningTip("米津后来说，把编曲交给常田是对的。"))
        XCTAssertFalse(StoryVoiceRules.isListeningTip("你听到的那段鼓，是他自己打的。"), "a fact addressed to the reader is not a tip")
    }
}
