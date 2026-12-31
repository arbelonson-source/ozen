import UIKit
import XCTest

@MainActor
final class OnboardingReadingUITests: XCTestCase {
    func testCaptionSizeControlIsVisibleAtLargerTextOnLaunch() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "onboardingEnglish",
                               "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.extraExtraExtraLarge.rawValue]
        app.launch()
        defer { app.terminate() }

        let slider = app.sliders["onboardingTextSize"]
        let dots = app.pageIndicators.firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 15))
        XCTAssertTrue(dots.exists)
        XCTAssertTrue(slider.isHittable)
        XCTAssertLessThanOrEqual(slider.frame.maxY, dots.frame.minY, "The page control covers the text size slider")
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
        XCTAssertTrue(app.staticTexts["How it works"].waitForExistence(timeout: 5))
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
        let dots = app.pageIndicators.firstMatch
        XCTAssertTrue(dots.exists)
        XCTAssertLessThanOrEqual(warning.frame.maxY, dots.frame.minY, "The page control covers the warning")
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
