import XCTest

extension OzenScreenshotUITests {
    func openReplyComposer() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "english", "-uiTestPaused"]
        app.launch()
        let open = app.descendants(matching: .any)["typeToSpeakButton"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        let draft = app.textFields["Type what to say…"]
        XCTAssertTrue(draft.waitForExistence(timeout: 10))
        draft.typeText("Good morning")
        let tip = app.buttons["Continue"]
        if tip.exists { tip.tap() }
        return app
    }

    func revealReplyControl(_ control: XCUIElement, in app: XCUIApplication, towardTop: Bool = false) {
        let keyboard = app.keyboards.firstMatch
        let origin = app.coordinate(withNormalizedOffset: .zero)
        for _ in 0..<8 where !(control.exists && control.isHittable) {
            let bar = app.navigationBars.firstMatch.frame
            let bottom = keyboard.exists ? keyboard.frame.minY : app.frame.maxY
            let travel = min(100, max(20, (bottom - bar.maxY - 24) * 0.5))
            let start = origin.withOffset(CGVector(dx: bar.minX + 12, dy: bar.maxY + 12 + (towardTop ? 0 : travel)))
            let end = start.withOffset(CGVector(dx: 0, dy: towardTop ? travel : -travel))
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        XCTAssertTrue(control.isHittable)
    }

    func assertReplyDraftPreserved(in app: XCUIApplication) {
        let draft = app.textFields["Type what to say…"]
        if !draft.exists { revealReplyControl(draft, in: app, towardTop: true) }
        XCTAssertEqual(draft.value as? String, "Good morning")
    }

    func testHidingReplyKeyboardKeepsBothDrafts() {
        let app = openReplyComposer()
        let hide = app.buttons["hideReplyKeyboard"]
        let keyboard = app.keyboards.firstMatch
        func hideKeyboard() {
            XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
            XCTAssertTrue(hide.waitForExistence(timeout: 5))
            XCTAssertEqual(hide.label, "Hide keyboard")
            hide.tap()
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
            XCTAssertTrue(hide.waitForNonExistence(timeout: 5))
        }
        hideKeyboard()
        assertReplyDraftPreserved(in: app)

        let edit = app.buttons["Edit"]
        revealReplyControl(edit, in: app)
        edit.tap()
        let phrase = app.textFields["New phrase"]
        revealReplyControl(phrase, in: app)
        phrase.tap()
        phrase.typeText("Meet tomorrow")
        hideKeyboard()
        if !phrase.exists { revealReplyControl(phrase, in: app) }
        XCTAssertEqual(phrase.value as? String, "Meet tomorrow")
        assertReplyDraftPreserved(in: app)
    }

    func testReplayAppearsBelowTheMainReplyActions() {
        let app = openReplyComposer()
        let play = app.buttons["Play"]
        let stop = app.buttons["stopSpeakingButton"]
        let large = app.buttons["bigTextButton"]
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        XCTAssertTrue(large.waitForExistence(timeout: 5))
        let actions = [play, stop, large]
        let before = actions.map(\.frame)
        play.tap()
        let replay = app.buttons["Play again: Good morning"]
        XCTAssertTrue(replay.waitForExistence(timeout: 5))
        XCTAssertEqual(actions.map(\.frame), before)
        XCTAssertGreaterThanOrEqual(replay.frame.minY, large.frame.maxY + 4)
        assertReplyDraftPreserved(in: app)
    }
}
