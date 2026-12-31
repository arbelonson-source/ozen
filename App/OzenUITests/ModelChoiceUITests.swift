import XCTest

@MainActor
final class ModelChoiceUITests: XCTestCase {
    func testSetCaptionSizeBeforeGivingMicrophoneAccess() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "onboardingEnglish"]
        app.launch()
        defer { app.terminate() }
        let start = app.buttons["onboardingNextButton"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        start.tap()
        let size = app.sliders["onboardingTextSize"]
        XCTAssertTrue(size.waitForExistence(timeout: 15))
        for _ in 0..<3 where !size.isHittable { app.swipeUp() }
        XCTAssertTrue(size.isHittable)
        let initial = size.normalizedSliderPosition
        let target: CGFloat = initial < 0.5 ? 0.7 : 0.25
        size.adjust(toNormalizedSliderPosition: target)
        XCTAssertEqual(size.normalizedSliderPosition, target, accuracy: 0.07)
        let next = app.descendants(matching: .any)["onboardingNextButton"]
        XCTAssertTrue(next.isHittable)
        next.tap()
        XCTAssertTrue(app.buttons["English"].waitForExistence(timeout: 5))
    }

    func testEnglishSpeechExplainsAndDisablesHebrewOnlyModels() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "onboardingEnglish"]
        app.launch()

        let next = app.descendants(matching: .any)["onboardingNextButton"]
        XCTAssertTrue(next.waitForExistence(timeout: 15))
        next.tap()
        next.tap()
        let english = app.buttons["English"].firstMatch
        XCTAssertTrue(english.waitForExistence(timeout: 10))
        english.tap()
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: english)
        XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed)
        next.tap()
        let choice = app.buttons["onboardingModelChoice"]
        XCTAssertTrue(choice.waitForExistence(timeout: 10))
        if !choice.isHittable { app.swipeUp() }
        choice.tap()

        let general = app.buttons["modelChoiceRow-small"]
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'modelChoiceRow-'"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15))
        for _ in 0..<8 where !general.exists { app.swipeUp() }
        XCTAssertTrue(general.exists)
        XCTAssertTrue(general.isEnabled)
        for variant in ["ozen-turbo-hebrew-a3-8bit", "ivrit-large-v3-turbo-8bit"] {
            let row = app.buttons["modelChoiceRow-\(variant)"]
            for _ in 0..<10 where !row.exists { app.swipeUp() }
            XCTAssertTrue(row.exists)
            XCTAssertFalse(row.isEnabled)
            XCTAssertFalse(row.isSelected)
            XCTAssertTrue(row.label.contains("For Hebrew only"))
            XCTAssertFalse(row.label.contains("Recommended"))
        }
    }
}
