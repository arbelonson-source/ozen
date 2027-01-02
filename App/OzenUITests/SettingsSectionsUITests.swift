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
            ("english", "Menu, Settings sections", "Alerts", "Display"),
            ("hebrew", "תפריט, חלקי ההגדרות", "התראות", "תצוגה"),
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

    func testAddSpeakerRespondsAtFarEndOfRow() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "english", "-uiTestPaused", "-uiTestPlainStrong"]
        app.launch()
        defer { app.terminate() }
        let settings = app.buttons["settingsButton"]
        XCTAssertTrue(settings.waitForExistence(timeout: 12))
        settings.tap()
        let row = app.descendants(matching: .any)["addSpeakerButton"].firstMatch
        try jumpToSettingsSection("Saved speakers", in: app, row: row, picture: "add-speaker-row")
        XCTAssertGreaterThan(row.frame.width, app.windows.firstMatch.frame.width * 0.65)
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["speakerEnrollmentScreen"].waitForExistence(timeout: 8))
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
