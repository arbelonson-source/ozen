import XCTest

extension OzenScreenshotUITests {
    func testSettingsThemeSwatchesChangeSelectionAndMirror() throws {
        for (variant, firstName) in [("english", "White on black"), ("hebrewDefault", "לבן על שחור")] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestScreenshots", variant, "-uiTestPaused"]
            app.launch()
            defer { app.terminate() }
            let settings = app.buttons["settingsButton"]
            XCTAssertTrue(settings.waitForExistence(timeout: 15))
            settings.tap()

            let colors = app.descendants(matching: .any)["themePicker"].firstMatch
            XCTAssertTrue(colors.waitForExistence(timeout: 10))
            XCTAssertTrue(colors.isHittable)
            XCTAssertTrue(colors.label.contains(firstName) || (colors.value as? String)?.contains(firstName) == true)
            colors.tap()
            let dark = app.buttons["settingsTheme-dark"]
            let yellow = app.buttons["settingsTheme-highContrast"]
            XCTAssertTrue(dark.waitForExistence(timeout: 10))
            XCTAssertTrue(yellow.waitForExistence(timeout: 5))
            XCTAssertEqual(dark.label, firstName)
            XCTAssertTrue(dark.isSelected)
            XCTAssertFalse(yellow.isSelected)
            if abs(dark.frame.midY - yellow.frame.midY) >= 2 {
                XCTAssertLessThanOrEqual(dark.frame.maxY, yellow.frame.minY)
                XCTAssertEqual(dark.frame.minX, yellow.frame.minX, accuracy: 1)
                XCTAssertEqual(dark.frame.maxX, yellow.frame.maxX, accuracy: 1)
            } else if variant == "english" {
                XCTAssertLessThanOrEqual(dark.frame.maxX, yellow.frame.minX)
            } else {
                XCTAssertLessThanOrEqual(yellow.frame.maxX, dark.frame.minX)
            }

            for theme in ["highContrast", "light", "matchPhone", "ocean", "paper", "dark"] {
                let choice = app.buttons["settingsTheme-\(theme)"]
                XCTAssertTrue(choice.waitForExistence(timeout: 5))
                XCTAssertFalse(choice.label.isEmpty)
                XCTAssertGreaterThanOrEqual(choice.frame.width, 44)
                XCTAssertGreaterThanOrEqual(choice.frame.height, 44)
                for _ in 0..<3 where !choice.isHittable {
                    let form = app.descendants(matching: .any)["themeChoices"].firstMatch
                    let upward = choice.frame.midY > form.frame.midY
                    let from = form.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: upward ? 0.75 : 0.25))
                    let to = form.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: upward ? 0.55 : 0.45))
                    from.press(forDuration: 0, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
                }
                XCTAssertTrue(choice.isHittable)
                let originalFrame = choice.frame
                choice.tap()
                let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: choice)
                XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
                XCTAssertEqual(dark.isSelected, theme == "dark")
                XCTAssertEqual(choice.frame.height, originalFrame.height, accuracy: 1)
                XCTAssertEqual(choice.frame.width, originalFrame.width, accuracy: 1)
                let url = URL(fileURLWithPath: "/tmp/ozen-screenshots/\(variant)-theme-\(theme).png")
                try app.screenshot().pngRepresentation.write(to: url)
            }
        }
    }

    func testMicrophoneKeepsItsSpokenNameAtTheTopOfDisplay() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "english", "-uiTestPaused", "-uiTestPlainStrong"]
        app.launch()
        defer { app.terminate() }
        let settings = app.buttons["settingsButton"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        let microphone = app.buttons["micPickerButton"].firstMatch
        XCTAssertTrue(microphone.waitForExistence(timeout: 10))
        XCTAssertEqual(microphone.label, "Choose microphone")
        XCTAssertFalse((microphone.value as? String ?? "").isEmpty)
        XCTAssertTrue(microphone.isHittable)
        XCTAssertGreaterThanOrEqual(microphone.frame.height, 44)
        let size = app.descendants(matching: .any)["settingsTextSize"].firstMatch
        XCTAssertTrue(size.exists)
        XCTAssertLessThanOrEqual(microphone.frame.maxY, size.frame.minY)
        microphone.tap()
        XCTAssertTrue(app.descendants(matching: .any)["micPickerScreen"].waitForExistence(timeout: 10))
    }

    func testFourWholeCaptionsAboveControls() {
        for variant in ["galleryDark", "hebrewDefault"] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestScreenshots", variant, "-uiTestCaptionGallery", "-uiTestDelayBarRehide"]
            app.launch()
            let bar = app.descendants(matching: .any)["controlBar"].firstMatch
            XCTAssertTrue(bar.waitForExistence(timeout: 10))
            let rows = app.descendants(matching: .any).matching(identifier: "captionRow")
            XCTAssertTrue(rows.element(boundBy: 3).waitForExistence(timeout: 5))
            let window = app.windows.firstMatch.frame
            let bottom = bar.frame.minY
            if window.width >= 390 && window.height >= 844 {
                let visible = rows.allElementsBoundByIndex.filter { window.contains($0.frame) && $0.frame.maxY <= bottom }
                XCTAssertGreaterThanOrEqual(visible.count, 4, variant)
            }
            app.terminate()
        }
    }

    func testHistoryKeepsNavigationInsideTheScreen() {
        for language in ["english", "hebrew", "german", "arabic"] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestScreenshots", "galleryDark", "-uiTestUILanguage", language, "-uiTestPaused", "-uiTestPlainStrong"]
            app.launch()
            let history = app.buttons["historyButton"].firstMatch
            XCTAssertTrue(history.waitForExistence(timeout: 10))
            history.tap()
            XCTAssertTrue(app.descendants(matching: .any)["historyScreen"].firstMatch.waitForExistence(timeout: 10))
            let bounds = app.windows.firstMatch.frame
            let buttons = app.navigationBars.buttons.allElementsBoundByIndex.filter { $0.isHittable }
            XCTAssertGreaterThanOrEqual(buttons.count, 2, language)
            for button in buttons {
                XCTAssertGreaterThan(button.frame.minX, bounds.minX, language)
                XCTAssertLessThan(button.frame.maxX, bounds.maxX, language)
            }
            app.terminate()
        }
    }
}

extension OzenScreenshotUITests {
    func testLandscapePauseSharesTheBarRow() {
        let device = XCUIDevice.shared
        defer { device.orientation = .portrait }
        for strong in [false, true] {
            let app = XCUIApplication()
            device.orientation = .landscapeLeft
            app.launchArguments = ["-uiTestScreenshots", "hebrewDefault", "-uiTestCaptionGallery", "-uiTestDelayBarRehide"]
            if strong { app.launchArguments.append("-uiTestPlainStrong") }
            app.launch()
            defer { app.terminate() }
            let pause = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "השהיה")).firstMatch
            XCTAssertTrue(pause.waitForExistence(timeout: 12))
            XCTAssertGreaterThan(app.frame.width, app.frame.height)
            XCTAssertGreaterThanOrEqual(pause.frame.height, 60)
            for id in ["settingsButton", "typeToSpeakButton", "historyButton", "clearButton"] {
                let button = app.buttons[id].firstMatch
                XCTAssertTrue(button.isHittable)
                XCTAssertEqual(button.frame.height, pause.frame.height, accuracy: 0.5)
                XCTAssertEqual(button.frame.midY, pause.frame.midY, accuracy: 0.5)
            }
        }
    }

    func testAlarmKeepsNotificationWarningInset() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "galleryLight", "-uiTestUILanguage", "english", "-uiTestAwaySound", "smoke_detector", "-uiTestPlainStrong"]
        app.launch()
        defer { app.terminate() }
        let warning = app.buttons["awayAlertsBlockedBanner"].firstMatch
        XCTAssertTrue(warning.waitForExistence(timeout: 12))
        let alarm = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Smoke detector")).firstMatch
        XCTAssertTrue(alarm.waitForExistence(timeout: 5))
        XCTAssertEqual(alarm.frame.width, app.frame.width, accuracy: 1)
        XCTAssertGreaterThanOrEqual(warning.frame.minX - app.frame.minX, 16)
        XCTAssertGreaterThanOrEqual(app.frame.maxX - warning.frame.maxX, 16)
    }
}
