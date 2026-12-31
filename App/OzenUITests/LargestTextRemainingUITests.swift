import UIKit
import XCTest

extension OzenScreenshotUITests {
    private static let remainingScreenLanguages = [
        ("english", ["Settings", "Say", "History", "Microphone", "Clear"]),
        ("german", ["Einstellungen", "Sagen", "Verlauf", "Mikrofon", "Löschen"]),
        ("hebrew", ["הגדרות", "להגיד", "היסטוריה", "מיקרופון", "ניקוי"]),
    ]

    func testRemainingScreensAtLargestText() throws {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: "/tmp/ozen-screenshots", withIntermediateDirectories: true)
        for (language, barWords) in Self.remainingScreenLanguages {
            checkWordsInBar(language, barWords)
            checkSecureConnectionStatus(language)
            checkBackupQuestion(language)
        }
        checkBackupQuestionAfterPairing()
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

    private func checkWordsInBar(_ language: String, _ words: [String]) {
        let app = launchAtLargestText(language, ["-uiTestPaused"])
        let button = app.buttons["settingsButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "\(language): no settings button")
        Thread.sleep(forTimeInterval: 1)
        keepPicture(app, "\(language)-largest-text-bar")
        let identifiers = ["settingsButton", "typeToSpeakButton", "historyButton", "micPickerButton", "clearButton"]
        for (index, identifier) in identifiers.enumerated() {
            assertInsideScreen(app, app.buttons[identifier], "\(language): \(identifier)")
            let needed = textSize(words[index], style: .caption1).width
            XCTAssertGreaterThanOrEqual(app.buttons[identifier].frame.width, needed, "\(language): \"\(words[index])\" is cut off in the bar")
            for other in identifiers.dropFirst(index + 1) {
                let shared = app.buttons[identifier].frame.intersection(app.buttons[other].frame)
                XCTAssertTrue(shared.isNull || shared.width <= 2 || shared.height <= 2, "\(language): \(identifier) and \(other) overlap")
            }
        }
        app.terminate()
    }

    private func checkSecureConnectionStatus(_ language: String) {
        let words = [
            "english": ("Can’t make a secure connection", "The network may need a sign-in or be blocking the service"),
            "german": ("Sichere Verbindung nicht möglich", "Das Netzwerk verlangt vielleicht eine Anmeldung oder blockiert den Dienst"),
            "hebrew": ("אי אפשר ליצור חיבור מאובטח", "ייתכן שהרשת דורשת התחברות או חוסמת את השירות"),
        ]
        guard let (title, reason) = words[language] else { return XCTFail("\(language): no words to look for") }
        let app = launchAtLargestText(language, ["-uiTestSecureLinkFailed"])
        let bar = app.descendants(matching: .any)["controlBar"]
        // At this size the state stands beside the round button and is part of it.
        let status = bar.buttons.matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", title, title)).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 20), "\(language): the bar does not say that the connection failed (its buttons: \(bar.buttons.allElementsBoundByIndex.map { "\($0.label) / \($0.value ?? "")" }))")
        Thread.sleep(forTimeInterval: 1)
        keepPicture(app, "\(language)-largest-text-secure-connection")
        assertInsideScreen(app, status, "\(language): the secure connection status")
        let titleNeeds = textSize(title, style: .subheadline, width: status.frame.width - 74 - 14).height
        XCTAssertGreaterThanOrEqual(status.frame.height, titleNeeds * 0.9, "\(language): the status is shorter than its words need")
        let settings = app.buttons["settingsButton"]
        assertInsideScreen(app, settings, "\(language): Settings below the reason")
        let reasonNeeds = textSize(reason, style: .footnote, width: app.windows.firstMatch.frame.width - 32).height
        XCTAssertGreaterThanOrEqual(settings.frame.minY - status.frame.maxY, reasonNeeds * 0.9, "\(language): there is no room for the reason between the status and the buttons")
        app.terminate()
    }

    private func checkBackupQuestion(_ language: String) {
        let app = launchAtLargestText(language, ["-uiTestBackupQuestion"])
        let alert = app.descendants(matching: .any)["backupQuestion"]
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
        let message = alert.staticTexts.allElementsBoundByIndex.max { $0.label.count < $1.label.count }
        XCTAssertNotNil(message?.label.range(of: "[0-9]+.{0,3}(MB|GB)", options: .regularExpression), "\(language): the message gives no download size (\(message?.label ?? "missing"))")
        if let message, let buttonsTop = buttons.map(\.frame.minY).min() {
            let origin = app.coordinate(withNormalizedOffset: .zero)
            for _ in 0..<6 where message.frame.maxY > buttonsTop {
                let from = origin.withOffset(CGVector(dx: alert.frame.midX, dy: buttonsTop - 12))
                let to = origin.withOffset(CGVector(dx: alert.frame.midX, dy: alert.frame.minY + 40))
                from.press(forDuration: 0.05, thenDragTo: to)
            }
            Thread.sleep(forTimeInterval: 1)
            keepPicture(app, "\(language)-largest-text-backup-question-end")
            XCTAssertLessThanOrEqual(message.frame.maxY, (alert.buttons.allElementsBoundByIndex.map(\.frame.minY).min() ?? 0) + 2, "\(language): the end of the question's message cannot be read (\(message.frame))")
        }
        if let notNow = buttons.max(by: { $0.frame.minY < $1.frame.minY }) {
            notNow.tap()
            XCTAssertTrue(alert.waitForNonExistence(timeout: 10), "\(language): the question stays after its second button")
        }
        app.terminate()
    }

    private func checkBackupQuestionAfterPairing() {
        let app = launchAtLargestText("english", ["-uiTestPairingLink"])
        let connect = app.alerts.buttons["Connect"]
        XCTAssertTrue(connect.waitForExistence(timeout: 15), "pairing: the question about connecting never appeared")
        connect.tap()
        let question = app.descendants(matching: .any)["backupQuestion"]
        XCTAssertTrue(question.waitForExistence(timeout: 15), "pairing: the backup question did not follow Connect")
        Thread.sleep(forTimeInterval: 1)
        keepPicture(app, "english-largest-text-backup-question-after-pairing")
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
