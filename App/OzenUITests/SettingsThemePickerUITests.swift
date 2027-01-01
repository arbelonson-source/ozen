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
                    let form = app.descendants(matching: .any)["settingsScreen"].firstMatch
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
        XCTAssertTrue(microphone.isHittable)
        XCTAssertGreaterThanOrEqual(microphone.frame.height, 44)
        let size = app.descendants(matching: .any)["settingsTextSize"].firstMatch
        XCTAssertTrue(size.exists)
        XCTAssertLessThanOrEqual(microphone.frame.maxY, size.frame.minY)
        microphone.tap()
        XCTAssertTrue(app.descendants(matching: .any)["micPickerScreen"].waitForExistence(timeout: 10))
    }
}
