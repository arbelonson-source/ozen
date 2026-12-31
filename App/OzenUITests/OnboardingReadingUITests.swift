import UIKit
import XCTest

@MainActor
final class OnboardingReadingUITests: XCTestCase {
    func testCaptionSizeControlIsVisibleAtLargerTextAfterWelcome() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "onboardingEnglish",
                               "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.extraExtraExtraLarge.rawValue]
        app.launch()
        defer { app.terminate() }

        let help = app.buttons["How it works"]
        XCTAssertTrue(help.waitForExistence(timeout: 15))
        help.tap()
        XCTAssertTrue(app.staticTexts["How it works"].waitForExistence(timeout: 5))
        app.buttons["onboardingDetailDone"].tap()
        let next = app.buttons["onboardingNextButton"]
        XCTAssertTrue(next.waitForExistence(timeout: 15))
        next.tap()
        let slider = app.sliders["onboardingTextSize"]
        let progress = app.descendants(matching: .any)["onboardingProgress"]
        XCTAssertTrue(slider.waitForExistence(timeout: 15))
        XCTAssertTrue(progress.exists)
        XCTAssertTrue(slider.isHittable)
        XCTAssertLessThanOrEqual(progress.frame.maxY, slider.frame.minY)
        XCTAssertLessThanOrEqual(slider.frame.maxY, next.frame.minY)
    }

    func testLanguageWarningAppearsBesideSelectionBeforeContinuing() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "onboardingEnglish",
                               "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.accessibilityMedium.rawValue]
        app.launch()
        defer { app.terminate() }

        let next = app.descendants(matching: .any)["onboardingNextButton"]
        XCTAssertTrue(next.waitForExistence(timeout: 15))
        next.tap()
        XCTAssertTrue(app.sliders["onboardingTextSize"].waitForExistence(timeout: 5))
        next.tap()

        XCTAssertTrue(app.buttons["English"].waitForExistence(timeout: 5))
        let language = app.buttons["አማርኛ"]
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.62))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.4))
        for _ in 0..<5 where !(language.exists && language.isHittable) {
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        guard language.exists && language.isHittable else {
            XCTFail("The language choice is unreachable at larger text")
            return
        }
        language.tap()

        let warning = app.descendants(matching: .any)["spokenLanguageNote"]
        XCTAssertTrue(warning.waitForExistence(timeout: 5))
        XCTAssertTrue(language.isSelected)
        let gap = warning.frame.minY - language.frame.maxY
        XCTAssertGreaterThanOrEqual(gap, 0)
        XCTAssertLessThan(gap, language.frame.height / 2, "Another language separates the warning from its selection")
        let progress = app.descendants(matching: .any)["onboardingProgress"]
        XCTAssertTrue(progress.exists)
        XCTAssertLessThanOrEqual(progress.frame.maxY, language.frame.minY)
        XCTAssertLessThanOrEqual(warning.frame.maxY, next.frame.minY, "Next covers the warning")
        XCTAssertTrue(next.isHittable)
    }

    func testSkipOnAPhoneInAnUnsupportedLanguageShowsHebrewStillSelected() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "onboardingFromPhone", "-AppleLanguages", "(it-IT)", "-AppleLocale", "it_IT"]
        app.launch()
        defer { app.terminate() }

        let skip = app.descendants(matching: .any)["onboardingSkipButton"]
        XCTAssertTrue(skip.waitForExistence(timeout: 15))
        skip.tap()

        let english = app.buttons["English"]
        let hebrew = app.buttons["עברית"]
        XCTAssertTrue(english.waitForExistence(timeout: 5), "Skip did not stop at the language page")
        XCTAssertFalse(english.waitForSelection(timeout: 3), "Skip changed the speech language by itself")
        XCTAssertTrue(hebrew.isSelected)
    }
}

private extension XCUIElement {
    func waitForSelection(timeout: TimeInterval) -> Bool {
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: self)
        return XCTWaiter.wait(for: [selected], timeout: timeout) == .completed
    }
}
