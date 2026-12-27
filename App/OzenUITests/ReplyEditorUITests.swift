import XCTest

extension OzenScreenshotUITests {
    func testQuickPhraseEditorReplacesPlaybackAndKeepsDraft() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "english", "-uiTestPaused"]
        app.launch()
        let open = app.descendants(matching: .any)["typeToSpeakButton"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        let draft = app.textFields.firstMatch
        XCTAssertTrue(draft.waitForExistence(timeout: 10))
        draft.typeText("Good morning")
        let tip = app.buttons["Continue"]
        if tip.exists { tip.tap() }

        let edit = app.buttons["Edit"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5))
        edit.tap()
        let phrase = app.buttons["Wait, I didn't catch that"]
        XCTAssertTrue(app.textFields["New phrase"].waitForExistence(timeout: 5))
        XCTAssertTrue(phrase.waitForNonExistence(timeout: 3), "A phrase can still be played while editing it")

        app.buttons["Done"].tap()
        XCTAssertTrue(phrase.waitForExistence(timeout: 5))
        XCTAssertEqual(draft.value as? String, "Good morning")
    }
}
