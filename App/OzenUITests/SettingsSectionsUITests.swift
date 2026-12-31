import XCTest

extension OzenScreenshotUITests {
    func jumpToSettingsSection(_ title: String, in app: XCUIApplication, row: XCUIElement, picture: String) throws {
        let menu = app.descendants(matching: .any)["settingsSections"].firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10) && menu.isHittable)
        menu.tap()
        let item = app.buttons[title]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        let visible = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hittable == true"),
            object: row
        )
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 10), .completed, picture)
        let destination = URL(fileURLWithPath: "/tmp/ozen-screenshots/\(picture).png")
        try app.screenshot().pngRepresentation.write(to: destination)
    }

    func testSettingsSectionsJumpToAlertsAndBackAtLargestText() throws {
        for (language, menuTitle, alerts, display) in [
            ("english", "Settings sections", "Alerts", "Display"),
            ("hebrew", "חלקי ההגדרות", "התראות", "תצוגה"),
        ] {
            let app = XCUIApplication()
            app.launchArguments = [
                "-uiTestScreenshots", "english", "-uiTestUILanguage", language, "-uiTestPaused",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
            ]
            app.launch()
            defer { app.terminate() }
            let settings = app.buttons["settingsButton"]
            XCTAssertTrue(settings.waitForExistence(timeout: 15))
            settings.tap()

            let menu = app.descendants(matching: .any)["settingsSections"].firstMatch
            let size = app.sliders["settingsTextSize"]
            let words = app.descendants(matching: .any)["keywordAlertsRow"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 10))
            XCTAssertEqual(menu.label, menuTitle)
            XCTAssertTrue(size.waitForExistence(timeout: 10) && size.isHittable)
            XCTAssertFalse(words.exists && words.isHittable)

            try jumpToSettingsSection(alerts, in: app, row: words, picture: "\(language)-settings-jump-alerts")
            try jumpToSettingsSection(display, in: app, row: size, picture: "\(language)-settings-jump-display")
        }
    }

    func testSettingsSectionsJumpToCurrentEngine() throws {
        for (variant, title, identifier) in [
            ("cloudEnglish", "Cloud transcription", "cloudServicePicker"),
            ("homeServer", "Home computer", "homeServerGuideRow"),
        ] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestScreenshots", variant, "-uiTestUILanguage", "english", "-uiTestPaused"]
            app.launch()
            defer { app.terminate() }
            let settings = app.buttons["settingsButton"]
            XCTAssertTrue(settings.waitForExistence(timeout: 15))
            settings.tap()

            let row = app.descendants(matching: .any)[identifier].firstMatch
            XCTAssertFalse(row.exists && row.isHittable)
            try jumpToSettingsSection(title, in: app, row: row, picture: "\(variant)-settings-jump-engine")
        }
    }
}

@MainActor
extension XCUIApplication {
    func returnToSettingsIndex() {
        let display = buttons["settingsGroup-display"].firstMatch
        if display.exists { return }
        let back = navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(display.waitForExistence(timeout: 10))
    }

    func openSettingsGroup(_ group: String) {
        returnToSettingsIndex()
        let button = buttons["settingsGroup-\(group)"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        let screen = descendants(matching: .any)["settingsScreen"].firstMatch
        for _ in 0..<15 where !button.isHittable || !screen.frame.contains(button.frame) {
            let down = button.frame.midY < screen.frame.midY
            let start = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: down ? 0.25 : 0.75))
            let end = screen.coordinate(withNormalizedOffset: CGVector(dx: 0.04, dy: down ? 0.65 : 0.35))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(button.isHittable)
        button.tap()
        XCTAssertTrue(descendants(matching: .any)["settingsPage-\(group)"].firstMatch.waitForExistence(timeout: 10))
    }
}
