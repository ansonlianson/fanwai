import XCTest

@MainActor final class U36LookupIntegrationUITests: XCTestCase {
    func testNativeStagesReturnToFrozenSongAndPersistAcrossRelaunch() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "xyz.fanwai.app")
        let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let arguments = ["--ui-isolate-data", "--ui-state=U36Integration", "--ui-u36-integration",
                         "--ui-onboarding-done", "--ui-network=offline"]
        app.launchArguments = arguments + ["--ui-reset"]
        app.launch()
        XCTAssertTrue(app.buttons["开始离线验收"].waitForExistence(timeout: 10))
        app.buttons["开始离线验收"].tap()
        XCTAssertTrue(app.staticTexts["u36-state"].waitForExistence(timeout: 5))
        let job = app.staticTexts["u36-id"].label
        XCTAssertFalse(job.isEmpty)
        XCTAssertEqual(app.staticTexts["u36-subject"].label, "apple:song:1840141274")
        app.buttons["模拟切到下一首"].tap()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        spring.coordinate(withNormalizedOffset: CGVector(dx: 0.32, dy: 0.036)).press(forDuration: 1)
        XCTAssertTrue(spring.staticTexts["翻阅资料中"].waitForExistence(timeout: 4))
        save("U36-01-finding")
        Thread.sleep(forTimeInterval: 2)
        save("U36-02-same-stage-ticking")
        XCTAssertTrue(spring.staticTexts["交叉核对中"].waitForExistence(timeout: 15))
        save("U36-03-checking")
        spring.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(app.staticTexts["u36-opened-subject"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["u36-opened-subject"].label.contains("1840141274"))
        XCTAssertTrue(app.staticTexts["now-title"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["now-title"].label, "in the pool")
        Thread.sleep(forTimeInterval: 7)
        save("U36-04-opened-same-task")
        app.terminate()
        app.launchArguments = arguments + ["--ui-u36-resume"]
        app.launch()
        XCTAssertTrue(app.staticTexts["u36-opened-subject"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["u36-opened-subject"].label.contains("1840141274"))
        XCTAssertTrue(app.staticTexts["now-title"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["now-title"].label, "in the pool")
        save("U36-05-restored")
    }

    func testIslandStopCancelsTheActualWorker() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "xyz.fanwai.app")
        let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.launchArguments = ["--ui-isolate-data", "--ui-state=U36Cancel", "--ui-reset", "--ui-u36-integration",
                               "--ui-onboarding-done", "--ui-network=offline"]
        app.launch()
        XCTAssertTrue(app.buttons["开始离线验收"].waitForExistence(timeout: 10))
        app.buttons["开始离线验收"].tap()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 2)
        spring.coordinate(withNormalizedOffset: CGVector(dx: 0.32, dy: 0.036)).press(forDuration: 1)
        XCTAssertTrue(spring.buttons["停止查找"].waitForExistence(timeout: 5))
        spring.buttons["停止查找"].tap()
        Thread.sleep(forTimeInterval: 1)
        app.activate()
        let stopped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "stopped"),
                                                object: app.staticTexts["u36-state"])
        XCTAssertEqual(XCTWaiter.wait(for: [stopped], timeout: 5), .completed)
        save("U36-06-cancelled-worker")
    }
    private func save(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name; attachment.lifetime = .keepAlways; add(attachment)
    }

    func testOriginalVinylControlStartsTheLookup() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "xyz.fanwai.app")
        app.launchArguments = ["--ui-isolate-data", "--ui-state=U36Control", "--ui-reset", "--ui-u36-integration",
                               "--ui-onboarding-done", "--ui-network=offline"]
        app.launch()
        XCUIDevice.shared.press(.home)
        let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        spring.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.015))
            .press(forDuration: 0.1, thenDragTo: spring.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.65)))
        Thread.sleep(forTimeInterval: 1)
        if !spring.buttons["xyz.fanwai.app.lookup"].firstMatch.exists {
            XCTAssertTrue(spring.buttons["添加控制"].firstMatch.exists)
            spring.buttons["添加控制"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 1)
            let add = spring.buttons.matching(identifier: "添加控制")
            if add.count > 0 { add.element(boundBy: add.count - 1).tap() }
            let control = spring.buttons["xyz.fanwai.app.lookup"].firstMatch
            XCTAssertTrue(control.waitForExistence(timeout: 5))
            save("U36-control-gallery")
            control.tap()
            Thread.sleep(forTimeInterval: 1)
            spring.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.94)).tap()
            Thread.sleep(forTimeInterval: 1)
        }
        save("U36-control-installed")
        XCTAssertTrue(spring.buttons["xyz.fanwai.app.lookup"].firstMatch.waitForExistence(timeout: 5))
        spring.buttons["xyz.fanwai.app.lookup"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["u36-state"].waitForExistence(timeout: 10))
        let started = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "running"),
                                                object: app.staticTexts["u36-state"])
        XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 5), .completed)
        save("U36-control-opened-lookup")
        app.buttons["停止查找"].tap()
    }

    func testHomeWidgetStartsTheLookup() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "xyz.fanwai.app")
        app.launchArguments = ["--ui-isolate-data", "--ui-state=U36Widget", "--ui-reset", "--ui-u36-integration",
                               "--ui-onboarding-done", "--ui-network=offline"]
        app.launch()
        XCUIDevice.shared.press(.home)
        let spring = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        while spring.buttons["关闭"].firstMatch.exists { spring.buttons["关闭"].firstMatch.tap() }
        spring.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.82)).press(forDuration: 1.5)
        if spring.buttons["编辑"].firstMatch.waitForExistence(timeout: 3) { spring.buttons["编辑"].firstMatch.tap() }
        XCTAssertTrue(spring.buttons["添加小组件"].firstMatch.waitForExistence(timeout: 3))
        spring.buttons["添加小组件"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        let search = spring.searchFields.firstMatch.exists ? spring.searchFields.firstMatch : spring.textFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 3))
        search.tap(); search.typeText("番外")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(spring.staticTexts["番外"].firstMatch.waitForExistence(timeout: 3))
        spring.staticTexts["番外"].firstMatch.tap()
        save("U36-widget-gallery")
        let addWidget = spring.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "添加小组件")).firstMatch
        XCTAssertTrue(addWidget.waitForExistence(timeout: 3))
        addWidget.tap()
        if spring.buttons["完成"].firstMatch.waitForExistence(timeout: 3) { spring.buttons["完成"].firstMatch.tap() }
        save("U36-widget-installed")
        // A newly added small widget occupies this first grid slot. Do not tap
        // another installed design preview that has the same visible title.
        spring.coordinate(withNormalizedOffset: CGVector(dx: 0.22, dy: 0.20)).tap()
        XCTAssertTrue(app.staticTexts["u36-state"].waitForExistence(timeout: 10))
        let started = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "running"),
                                                object: app.staticTexts["u36-state"])
        XCTAssertEqual(XCTWaiter.wait(for: [started], timeout: 5), .completed)
        save("U36-widget-opened-lookup")
        app.buttons["停止查找"].tap()
    }
}
