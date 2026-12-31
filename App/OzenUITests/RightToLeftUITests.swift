import XCTest

@MainActor
final class RightToLeftUITests: XCTestCase {
    private func launch(_ variant: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", variant]
        app.launch()
        return app
    }

    private func drag(_ element: XCUIElement, from: CGFloat, to: CGFloat) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: element.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5)))
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let folder = URL(fileURLWithPath: "/tmp/ozen-screenshots", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? app.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("rtl-\(name).png"))
    }

    private func pageValue(_ app: XCUIApplication) -> String {
        let progress = app.descendants(matching: .any)["onboardingProgress"]
        return progress.exists ? progress.label : app.buttons["onboardingNextButton"].label
    }

    private func openSettings(_ app: XCUIApplication, _ name: String) {
        let button = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 15), "\(name): no settings button")
        let reveal = app.descendants(matching: .any)["showControlsButton"]
        for _ in 0..<20 where !button.isHittable {
            if reveal.exists, reveal.isHittable { reveal.tap() }
            Thread.sleep(forTimeInterval: 0.5)
        }
        button.tap()
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "\(name): settings never opened")
    }

    func testHebrewOnboardingFooterAndSwipeMirror() throws {
        let app = launch("onboarding")
        let screen = app.descendants(matching: .any)["onboardingScreen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 10), "onboarding: no first page")
        let skip = app.descendants(matching: .any)["onboardingSkipButton"]
        let next = app.descendants(matching: .any)["onboardingNextButton"]
        XCTAssertTrue(skip.exists && next.exists, "onboarding: no Skip or Next")
        XCTAssertLessThan(skip.frame.midX, next.frame.midX, "onboarding: Skip should be on the trailing side in Hebrew (Skip \(skip.frame), Next \(next.frame))")

        let first = pageValue(app)
        XCTAssertFalse(first.isEmpty, "onboarding: the current page has no label")
        app.windows.firstMatch.swipeLeft()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(pageValue(app), first, "onboarding: a swipe to the left went on to the next page in Hebrew")
        app.windows.firstMatch.swipeRight()
        Thread.sleep(forTimeInterval: 1)
        let back = app.buttons["onboardingBack"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(back.frame.midX, skip.frame.midX)
        XCTAssertFalse(app.descendants(matching: .any)["onboardingProgress"].label.isEmpty)
        XCTAssertNotEqual(pageValue(app), first, "onboarding: a swipe to the right did not go on to the next page in Hebrew")
    }

    func testSettingsAndHistoryMirrorInHebrewAndArabic() throws {
        for variant in ["hebrewDefault", "arabic"] {
            let app = launch(variant)
            openSettings(app, variant)
            let width = app.windows.firstMatch.frame.width
            let row = app.switches.firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), "\(variant): no switch in Settings")
            let knob = row.switches.firstMatch
            XCTAssertTrue(knob.exists, "\(variant): the switch row shows no switch of its own")
            XCTAssertLessThan(knob.frame.midX, width / 2, "\(variant): a switch sits on the right in Settings")

            let history = app.descendants(matching: .any)["historyRow"]
            let window = app.windows.firstMatch.frame
            for _ in 0..<20 where !(history.exists && history.frame.minY > 0 && history.frame.maxY < window.maxY - 120) {
                let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.8))
                from.press(forDuration: 0, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)), withVelocity: .slow, thenHoldForDuration: 0)
            }
            XCTAssertTrue(history.exists, "\(variant): no history row")
            Thread.sleep(forTimeInterval: 1)
            history.tap()
            XCTAssertTrue(app.descendants(matching: .any)["historyScreen"].waitForExistence(timeout: 10), "\(variant): history never opened")
            let back = app.navigationBars.buttons.firstMatch
            XCTAssertTrue(back.waitForExistence(timeout: 5), "\(variant): no back button in History")
            XCTAssertGreaterThan(back.frame.midX, width / 2, "\(variant): the back button sits on the left in History (\(back.frame))")

            let conversation = app.descendants(matching: .any)["conversationRow"].firstMatch
            XCTAssertTrue(conversation.waitForExistence(timeout: 10), "\(variant): no saved conversation")
            drag(conversation, from: 0.35, to: 0.7)
            capture(app, "\(variant)-history-after-drag-right")
            XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@ OR label == %@", "מחיקה", "حذف")).firstMatch.waitForExistence(timeout: 5), "\(variant): a swipe to the right showed no Delete")
            app.terminate()
        }
    }
}
