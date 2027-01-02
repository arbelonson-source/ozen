import XCTest

extension OzenScreenshotUITests {
    private func openHistory(step: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "english", "-uiTestWalk", step, "-uiTestPaused"]
        app.launch()
        let settings = app.buttons["settingsButton"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        let sections = app.descendants(matching: .any)["settingsSections"].firstMatch
        XCTAssertTrue(sections.waitForExistence(timeout: 10))
        sections.tap()
        let item = app.collectionViews.buttons["History"]
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        item.tap()
        let history = app.descendants(matching: .any)["historyRow"].firstMatch
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: history)
        XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 10), .completed)
        history.tap()
        return app
    }

    func testDeleteAllAsksBeforeRemovingAnUnreadableConversation() {
        let app = openHistory(step: "unreadableHistory")
        let warning = app.staticTexts["1 conversation could not be read"].firstMatch
        if !warning.waitForExistence(timeout: 3) { app.swipeUp() }
        XCTAssertTrue(warning.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Share all conversations"].firstMatch.exists)
        let delete = app.buttons["Delete all"].firstMatch
        guard delete.exists && delete.isEnabled else {
            XCTFail("Delete all must be available for the unreadable conversation.")
            return
        }
        delete.tap()
        let notice = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'newer version' AND label CONTAINS 'can’t be undone'")).firstMatch
        guard notice.waitForExistence(timeout: 5) else { return XCTFail("Missing warning about unreadable conversations.") }
        let cancel = app.descendants(matching: .any)["Cancel"].firstMatch
        if cancel.exists && cancel.isHittable {
            cancel.tap()
        } else {
            let y: CGFloat = notice.frame.midY > app.frame.midY ? 0.2 : 0.8
            let backdrop = app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: y))
            let destructive = app.buttons.matching(identifier: "Delete all").allElementsBoundByIndex
            guard !destructive.contains(where: { $0.frame.contains(backdrop.screenPoint) }) else {
                return XCTFail("Cannot safely dismiss the confirmation.")
            }
            backdrop.tap()
        }
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: notice)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed)
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        XCTAssertTrue(delete.isEnabled)
    }

    func testEmptyHistorySearchReturnsToAllSpeakersAndConversations() throws {
        let app = openHistory(step: "longHistory")
        let speaker = app.buttons["Dana"].firstMatch
        XCTAssertTrue(speaker.waitForExistence(timeout: 10))
        speaker.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: speaker)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 5), .completed)
        let search = app.searchFields.firstMatch
        if !search.exists { app.swipeDown() }
        if !search.exists, app.buttons["Search"].firstMatch.exists { app.buttons["Search"].firstMatch.tap() }
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        let keyboard = app.keyboards.firstMatch
        if !keyboard.waitForExistence(timeout: 5) { search.tap() }
        guard keyboard.waitForExistence(timeout: 10) else { return XCTFail("The History search keyboard did not open.") }
        app.typeText("zznomatcheszz")

        let explanation = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Nothing found' AND label CONTAINS[c] 'zznomatcheszz'")).firstMatch
        XCTAssertTrue(explanation.waitForExistence(timeout: 10))
        let restore = app.buttons["Show all conversations"].firstMatch
        XCTAssertTrue(restore.waitForExistence(timeout: 10))
        XCTAssertTrue(restore.isHittable)
        XCTAssertLessThanOrEqual(explanation.frame.maxY, restore.frame.minY)
        XCTAssertGreaterThanOrEqual(restore.frame.height, 44)
        try app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/ozen-screenshots/history-search-empty.png"))
        restore.tap()
        let row = app.descendants(matching: .any)["conversationRow"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertTrue(speaker.exists)
        XCTAssertFalse(speaker.isSelected)
        XCTAssertFalse(restore.exists)
    }
}
