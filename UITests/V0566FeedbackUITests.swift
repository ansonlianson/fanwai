import XCTest

@MainActor final class V0566FeedbackUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private func shop(_ extra: [String] = [], story: String? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-isolate-data", "--ui-reset", "--ui-state=feedback66-visual",
                               "--ui-network=offline", "--ui-story-model-fixture", "--ui-onboarding-done",
                               "--ui-u37-skip-onboarding", "-nowState", "ready", "-freezeNowState", "--req1203"] + extra
        if let story { app.launchEnvironment["STORY_AB"] = story }
        app.launch()
        return app
    }

    private func save(_ name: String) {
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    func testSearchPaperDuringWallPull() {
        let app = shop()
        let wall = app.buttons["tab-wall"]
        XCTAssertTrue(wall.waitForExistence(timeout: 15))
        wall.tap()
        XCTAssertTrue(app.buttons["wall-search"].waitForExistence(timeout: 5))
        let start = app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.40))
        start.press(forDuration: 0.12, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 145)),
                    withVelocity: XCUIGestureVelocity(rawValue: 180), thenHoldForDuration: 0.2)
        XCTAssertTrue(app.textFields["wall-inline-search-field"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        save("search-open")
        app.buttons["wall-inline-search-cancel"].tap()
        XCTAssertTrue(app.buttons["wall-search"].waitForExistence(timeout: 5))
    }

    func testStoryOpensFromFadeAtCabinetAndReturns() {
        let app = shop(story: #"{"slug": "wide", "title": "Love Talkin’ (Honey It’s You)", "artist": "山下達郎", "story": "《FOR YOU》录制时，山下达郎与鼓手青山纯、贝斯手伊藤广规先钻进录音室，三个人一起研究节奏型。他们把节奏放在最优先的位置，整张专辑都是先做出节奏型，旋律留到后面再想。山下后来解释，这样做的目的是让旋律稳稳地落在适合跳舞的节拍上，而不是先有旋律再配上伴奏。\n\n青山和伊藤有空就两个人泡在练习室反复做节奏型，山下再加入，三个人一起定下《SPARKLE》这类曲子的节奏型；萨克斯手土岐英史还曾抱怨“又是节奏型”。录音条件也帮了忙：到《FOR YOU》时已经能同步两台磁带机，合唱可以想叠多少层就叠多少层。", "source": "日刊サイゾー", "sourceURL": "https://example.org/story", "scope": "关于专辑《FOR YOU》", "context": "另有 2 个版本"}"#)
        XCTAssertTrue(app.buttons["story-expand"].waitForExistence(timeout: 12))
        let unit = app.frame.width / 402
        let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 42 * unit, dy: 560 * unit))
        start.tap()
        let close = app.buttons["story-collapse"]
        XCTAssertTrue(close.waitForExistence(timeout: 6))
        close.tap()
        XCTAssertTrue(app.buttons["story-expand"].waitForExistence(timeout: 5))
        start.press(forDuration: 0.06, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -165 * unit)))
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.tap()
        XCTAssertTrue(app.buttons["now-graph"].waitForExistence(timeout: 5))
    }

    func testPaperSlipButtonCenters() {
        let app = shop(["--req-e=1", "--req-slip=c4"])
        let labels = ["翻看", "线索", "播放", "下一首", "取下"]
        let buttons = labels.map { app.buttons["shop-note-" + $0] }
        XCTAssertTrue(buttons[0].waitForExistence(timeout: 12))
        let frames = buttons.map(\.frame)
        let pitch = (frames[4].midX - frames[0].midX) / 4
        for (index, frame) in frames.enumerated() {
            XCTAssertEqual(frame.midX, frames[0].midX + CGFloat(index) * pitch, accuracy: 1)
            XCTAssertEqual(frame.midY, frames[0].midY, accuracy: 1)
            XCTAssertGreaterThanOrEqual(frame.height, 43)
        }
        save("slip-centered")
    }

    func testSelectedProseAndOpenedOriginalReachNativeSharePreview() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-story-ab"]
        app.launchEnvironment["STORY_AB"] = """
        {"slug":"frieren","title":"Journey of a Lifetime ~ Frieren Main Theme","artist":"エバン・コール","source":"TOKYO FM","sourceURL":"https://example.org/","story":"卡尔谈到：“我不想让它只是背景音乐。”","quotes":[{"translation":"我不想让它只是背景音乐。","original":"単なるBGMにはしたくありませんでした。","speaker":"エバン・コール","sourceTitle":"THR Japan"}]}
        """
        app.launch()
        let quote = app.links["我不想让它只是背景音乐。"]
        XCTAssertTrue(quote.waitForExistence(timeout: 12))
        quote.tap()
        let body = app.textViews["story-full-body"]
        let original = "単なるBGMにはしたくありませんでした。"
        let opened = NSPredicate { _, _ in
            let value = body.value as? String ?? body.label
            return value.contains(original)
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: opened, object: nil)], timeout: 5), .completed)
        quote.press(forDuration: 1.0)
        let all = app.menuItems["全选"].firstMatch
        XCTAssertTrue(all.waitForExistence(timeout: 5))
        all.tap()
        let share = app.menuItems["分享"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        share.tap()
        let card = app.images["share-card-preview"]
        XCTAssertTrue(card.waitForExistence(timeout: 8))
        let words = card.value as? String ?? ""
        for part in ["卡尔谈到", "我不想让它只是背景音乐。", original, "THR Japan"] { XCTAssertTrue(words.contains(part)) }
        XCTAssertTrue(app.buttons["share-export"].isEnabled)
        save("native-share-open-original")
        app.buttons["share-close"].tap()
        XCTAssertTrue(body.waitForExistence(timeout: 5))
    }
}
