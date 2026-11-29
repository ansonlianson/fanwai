import XCTest

@MainActor final class U28IPadLayoutUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    override func tearDown() async throws { XCUIDevice.shared.orientation = .portrait }

    private func launch(_ name: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-isolate-data", "--ui-reset", "--ui-state=u28-" + name,
            "--ui-network=offline", "--ui-playback=accepted", "--ui-printed-covers", "-nowState", "ready", "-freezeNowState"]
        app.launch()
        XCTAssertTrue(app.buttons["now-more"].waitForExistence(timeout: 20))
        return app
    }
    private func visible(_ element: XCUIElement, in app: XCUIApplication,
                         file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 8), file: file, line: line)
        let window = app.windows.firstMatch.frame, frame = element.frame
        XCTAssertTrue(window.contains(CGPoint(x: frame.midX, y: frame.midY)),
                      "Outside window: \(frame), window: \(window)", file: file, line: line)
        XCTAssertTrue(element.isHittable, file: file, line: line)
    }
    private func homeVisible(_ app: XCUIApplication) {
        visible(app.staticTexts["now-title"], in: app)
        visible(app.buttons["now-more"], in: app)
        visible(app.tabBars.buttons["收藏"], in: app)
        visible(app.descendants(matching: .any).matching(identifier: "shop-bin").firstMatch, in: app)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'now-hero-'")).firstMatch.exists)
    }
    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "U28-" + name; attachment.lifetime = .keepAlways; add(attachment)
    }
    func testColdLaunchAndLiveRotationKeepControlsVisible() {
        for (name, orientation) in [("landscape-left", UIDeviceOrientation.landscapeLeft),
                                    ("portrait", .portrait), ("landscape-right", .landscapeRight)] {
            XCUIDevice.shared.orientation = orientation
            let app = launch(name)
            homeVisible(app); shot(name + "-cold")
            XCUIDevice.shared.orientation = .portrait
            homeVisible(app)
            XCUIDevice.shared.orientation = .landscapeLeft
            homeVisible(app)
            app.terminate()
        }
    }
    func testMainJourneyInLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = launch("journey")
        homeVisible(app)
        visible(app.buttons["story-expand"], in: app); app.buttons["story-expand"].tap()
        visible(app.textViews["story-full-body"], in: app); shot("reader")
        app.buttons["story-collapse"].tap()
        app.buttons["now-graph"].tap()
        visible(app.segmentedControls["map-segment"], in: app)
        let film = app.buttons["map-node-film"]
        visible(film, in: app); film.tap()
        visible(app.buttons["map-action-open"], in: app); shot("graph")
        app.buttons["map-action-open"].tap()
        visible(app.staticTexts["now-title"], in: app); shot("work")
        app.tabBars.buttons["收藏"].tap()
        visible(app.buttons["collection-settings"], in: app); app.buttons["collection-settings"].tap()
        visible(app.buttons["settings-done"], in: app)
        shot("settings"); app.buttons["settings-done"].tap()
        app.tabBars.buttons["搜索"].tap()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 8)); shot("search")
        app.tabBars.buttons["此刻"].tap()
        XCUIDevice.shared.orientation = .portrait
        visible(app.staticTexts["now-title"], in: app)
        app.terminate()
    }
}
