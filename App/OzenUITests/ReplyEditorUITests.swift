import XCTest

extension OzenScreenshotUITests {
    func testQuickPhraseEditorReplacesPlaybackAndKeepsDraft() {
        let app = openReplyComposer()
        let edit = app.buttons["Edit"]
        revealReplyControl(edit, in: app)
        edit.tap()
        let phrase = app.buttons["Wait, I didn't catch that"]
        revealReplyControl(app.textFields["New phrase"], in: app)
        XCTAssertTrue(phrase.waitForNonExistence(timeout: 3), "A phrase can still be played while editing it")

        let done = app.buttons["Done"]
        revealReplyControl(done, in: app, towardTop: true)
        XCTAssertTrue(phrase.waitForNonExistence(timeout: 3), "Playback is still available below the edit header")
        done.tap()
        revealReplyControl(phrase, in: app)
        assertReplyDraftPreserved(in: app)
    }
}
