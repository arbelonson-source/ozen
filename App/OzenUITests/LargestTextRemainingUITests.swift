import UIKit
import XCTest

extension OzenScreenshotUITests {
    private static let remainingScreenLanguages = [("english", "Settings"), ("german", "Einstellungen"), ("hebrew", "הגדרות")]

    func testRemainingScreensAtLargestText() throws {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: "/tmp/ozen-screenshots", withIntermediateDirectories: true)
        for (language, settingsWord) in Self.remainingScreenLanguages {
            checkSettingsWordInBar(language, settingsWord)
            checkSecureConnectionStatus(language)
            checkBackupQuestion(language)
        }
        for (language, _) in Self.remainingScreenLanguages {
            for spoken in ["amharic", "hindi", "arabic"] {
                checkModelPage(language, spoken: spoken)
            }
        }
    }

    private func launchAtLargestText(_ language: String, _ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "english", "-uiTestUILanguage", language,
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] + extra
        app.launch()
        return app
    }

    private func keepPicture(_ app: XCUIApplication, _ name: String) {
        try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/ozen-screenshots/\(name).png"))
    }

    private func textSize(_ text: String, style: UIFont.TextStyle, width: CGFloat = .greatestFiniteMagnitude) -> CGSize {
        let traits = UITraitCollection(preferredContentSizeCategory: .extraExtraExtraLarge)
        let font = UIFont.preferredFont(forTextStyle: style, compatibleWith: traits)
        return (text as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                               options: .usesLineFragmentOrigin, attributes: [.font: font], context: nil).size
    }

    private func assertInsideScreen(_ app: XCUIApplication, _ element: XCUIElement, _ what: String) {
        let window = app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1)
        XCTAssertTrue(element.exists && window.contains(element.frame), "\(what) is not wholly on screen (\(element.exists ? "\(element.frame)" : "missing") in \(window))")
    }

    private func checkSettingsWordInBar(_ language: String, _ word: String) {
        let app = launchAtLargestText(language, ["-uiTestPaused"])
        let button = app.buttons["settingsButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "\(language): no settings button")
        Thread.sleep(forTimeInterval: 1)
        keepPicture(app, "\(language)-largest-text-bar")
        let needed = textSize(word, style: .caption1).width
        XCTAssertGreaterThanOrEqual(button.frame.width, needed, "\(language): \"\(word)\" is cut off in the bar")
        let identifiers = ["micPickerButton", "typeToSpeakButton", "clearButton", "settingsButton"]
        for (index, identifier) in identifiers.enumerated() {
            assertInsideScreen(app, app.buttons[identifier], "\(language): \(identifier)")
            for other in identifiers.dropFirst(index + 1) {
                let shared = app.buttons[identifier].frame.intersection(app.buttons[other].frame)
                XCTAssertTrue(shared.isNull || shared.width <= 2 || shared.height <= 2, "\(language): \(identifier) and \(other) overlap")
            }
        }
        app.terminate()
    }

    private func checkSecureConnectionStatus(_ language: String) {
        let titles = ["english": "Can’t make a secure connection", "german": "Sichere Verbindung nicht möglich", "hebrew": "אי אפשר ליצור חיבור מאובטח"]
        let app = launchAtLargestText(language, ["-uiTestSecureLinkFailed"])
        let bar = app.descendants(matching: .any)["controlBar"]
        let text = bar.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", titles[language] ?? "")).firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 20), "\(language): no status line (bar texts: \(bar.staticTexts.allElementsBoundByIndex.map(\.label)))")
        Thread.sleep(forTimeInterval: 1)
        keepPicture(app, "\(language)-largest-text-secure-connection")
        if text.exists {
            assertInsideScreen(app, text, "\(language): the secure connection status line")
            let needed = textSize(text.label, style: .footnote, width: text.frame.width + 1).height
            XCTAssertGreaterThanOrEqual(text.frame.height, needed * 0.9, "\(language): the status line is shorter than its words need (\(text.label))")
        }
        app.terminate()
    }

    private func checkBackupQuestion(_ language: String) {
        let app = launchAtLargestText(language, ["-uiTestBackupQuestion"])
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 15), "\(language): the backup question never appeared")
        Thread.sleep(forTimeInterval: 1)
        keepPicture(app, "\(language)-largest-text-backup-question")
        assertInsideScreen(app, alert, "\(language): the backup question")
        let buttons = alert.buttons.allElementsBoundByIndex
        XCTAssertEqual(buttons.count, 2, "\(language): the question does not have two buttons")
        if buttons.count == 2 {
            let shared = buttons[0].frame.intersection(buttons[1].frame)
            XCTAssertTrue(shared.isNull || shared.width <= 2 || shared.height <= 2, "\(language): the question's buttons overlap (\(buttons[0].frame), \(buttons[1].frame))")
            for button in buttons {
                assertInsideScreen(app, button, "\(language): the button \(button.label)")
                XCTAssertTrue(button.isHittable, "\(language): the button \(button.label) cannot be tapped")
            }
        }
        alert.swipeUp()
        Thread.sleep(forTimeInterval: 1)
        keepPicture(app, "\(language)-largest-text-backup-question-end")
        app.terminate()
    }

    private func checkModelPage(_ language: String, spoken: String) {
        let name = "\(language)-\(spoken)"
        let app = launchAtLargestText(language, ["-uiTestSpokenLanguage", spoken])
        let settings = app.buttons["settingsButton"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "\(name): no settings button")
        Thread.sleep(forTimeInterval: 1)
        settings.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "\(name): settings never appeared")
        let row = app.buttons["modelManagerRow"]
        var swipes = 0
        while !(row.exists && row.isHittable), swipes < 45 {
            dragUpAtTheEdge(app)
            swipes += 1
        }
        guard row.exists && row.isHittable else {
            keepPicture(app, "\(name)-largest-text-settings-stuck")
            XCTFail("\(name): no way to the model page")
            app.terminate()
            return
        }
        if row.exists && row.frame.maxY > app.windows.firstMatch.frame.maxY - 60 { dragUpAtTheEdge(app) }
        row.tap()
        let screen = app.descendants(matching: .any)["modelManagerScreen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 10), "\(name): the model page never opened")
        let marks = ["amharic": ["אמהרית", "Amharic", "Amharisch"], "hindi": ["הינדית", "Hindi"]][spoken] ?? []
        let noted = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@ OR label CONTAINS[c] %@",
                                                                       marks.first ?? "—", marks.dropFirst().first ?? "—", marks.last ?? "—")).firstMatch
        var seen = false
        for page in 1...7 {
            keepPicture(app, "\(name)-largest-text-model-page\(page)")
            if !marks.isEmpty, noted.exists, noted.isHittable {
                seen = true
                let window = app.windows.firstMatch.frame
                XCTAssertTrue(noted.frame.minX >= window.minX - 1 && noted.frame.maxX <= window.maxX + 1, "\(name): the model note runs off the side (\(noted.frame))")
                XCTAssertFalse(noted.label.hasSuffix("…"), "\(name): the model note is cut off")
            }
            dragUpAtTheEdge(app)
        }
        XCTAssertTrue(marks.isEmpty || seen, "\(name): the note that this language is not written well never showed")
        app.terminate()
    }

    private func dragUpAtTheEdge(_ app: XCUIApplication) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.8))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.25))
        from.press(forDuration: 0, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
    }
}
