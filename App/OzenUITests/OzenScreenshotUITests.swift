import UIKit
import XCTest

/// Launches the real app with a canned conversation (see
/// `ScreenshotFixtures`, DEBUG-only) and writes PNG screenshots of the
/// caption screen to `/tmp/ozen-screenshots/`, for a human or an agent to
/// actually look at rather than infer from source. The simulator's test
/// runner is a normal macOS process, so writing straight to `/tmp` (rather
/// than through an `.xcresult` attachment) is both simpler and easier to
/// pull out of CI.
///
/// Two moments of the same screen are captured on purpose: right after
/// launch (the bottom buttons visible) and a few seconds later (the
/// buttons auto-hidden) — the exact area a real bug once hid captions
/// under the buttons.
@MainActor
final class OzenScreenshotUITests: XCTestCase {
    // Also opted out of @MainActor: the nonisolated setUp() below reads it.
    private nonisolated static let outputDirectory = URL(fileURLWithPath: "/tmp/ozen-screenshots", isDirectory: true)

    // XCTestCase's class-level setUp isn't main-actor isolated, and this
    // one touches nothing UI-related, so it stays outside the class's own
    // @MainActor default rather than fighting the override's isolation.
    nonisolated override class func setUp() {
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    }

    private func capture(_ app: XCUIApplication, name: String) {
        capture(app.screenshot(), name: name)
        recordOverlaps(app, name: name)
    }

    /// Texts, buttons and pictures drawn over each other, found from the
    /// frames the accessibility tree reports, so a pass over hundreds of
    /// pictures doesn't rest on spotting each one by eye. Written to
    /// overlaps.txt beside the pictures rather than failed on: a picture
    /// taken mid-animation can catch two things crossing for a moment, and
    /// only the picture tells that apart from a real overlap.
    private func recordOverlaps(_ app: XCUIApplication, name: String) {
        let report = Self.outputDirectory.appendingPathComponent("overlaps.txt")
        var lines: [String] = []
        do {
            let root = try app.snapshot()
            let window = root.frame
            var leaves: [ShownElement] = []
            var keyboards: [CGRect] = []
            collectShown(root, inBar: false, scrolls: false, into: &leaves, keyboards: &keyboards)
            let onScreen = leaves.compactMap { leaf -> ShownElement? in
                let visible = leaf.frame.intersection(window)
                guard !visible.isNull, visible.width >= 1, visible.height >= 1 else { return nil }
                // Under the keyboard is hidden, not overlapped.
                guard !keyboards.contains(where: { $0.intersects(visible) }) else { return nil }
                var shown = leaf
                shown.visible = visible
                return shown
            }
            for (index, first) in onScreen.enumerated() {
                if !first.scrolls, first.frame.minX < window.minX - 1 || first.frame.maxX > window.maxX + 1 {
                    lines.append("\(name)\toff the side\t\(first)")
                }
                for second in onScreen[(index + 1)...] {
                    // A list scrolled under a bar passes beneath it by design.
                    if first.inBar != second.inBar, first.scrolls || second.scrolls { continue }
                    let shared = first.visible.intersection(second.visible)
                    if shared.width > 2, shared.height > 2 {
                        lines.append("\(name)\toverlap\t\(first)\t\(second)")
                    }
                }
            }
        } catch {
            lines.append("\(name)\tno snapshot\t\(error)")
        }
        if lines.isEmpty { lines.append("\(name)\tclean") }
        let text = Data((lines.joined(separator: "\n") + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: report) {
            handle.seekToEndOfFile()
            handle.write(text)
            try? handle.close()
        } else {
            try? text.write(to: report)
        }
    }

    private struct ShownElement: CustomStringConvertible {
        let kind: String
        let label: String
        let frame: CGRect
        var visible: CGRect = .null
        let inBar: Bool
        let scrolls: Bool

        var description: String {
            "\(kind) '\(label.prefix(50))' \(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
        }
    }

    private static let shownKinds: [XCUIElement.ElementType: String] = [
        .staticText: "text", .button: "button", .image: "image", .switch: "switch", .toggle: "switch",
        .textField: "field", .secureTextField: "field", .textView: "field", .link: "link",
        .slider: "slider", .stepper: "stepper", .segmentedControl: "segments", .picker: "picker",
    ]

    /// The innermost texts, buttons and pictures: a button's own label is
    /// its child, not a second thing on top of it.
    @discardableResult
    private func collectShown(_ node: XCUIElementSnapshot, inBar: Bool, scrolls: Bool, into leaves: inout [ShownElement], keyboards: inout [CGRect]) -> Bool {
        if node.elementType == .keyboard {
            keyboards.append(node.frame)
            return true
        }
        let bar = inBar || [.navigationBar, .toolbar, .tabBar].contains(node.elementType)
        let scroll = scrolls || [.scrollView, .table, .collectionView].contains(node.elementType)
        var hasShownChild = false
        for child in node.children {
            if collectShown(child, inBar: bar, scrolls: scroll, into: &leaves, keyboards: &keyboards) {
                hasShownChild = true
            }
        }
        guard let kind = Self.shownKinds[node.elementType] else { return hasShownChild }
        if !hasShownChild {
            leaves.append(ShownElement(kind: kind, label: node.label.isEmpty ? node.identifier : node.label, frame: node.frame, inBar: bar, scrolls: scroll))
        }
        return true
    }

    private func capture(_ screenshot: XCUIScreenshot, name: String) {
        let data = screenshot.pngRepresentation
        let url = Self.outputDirectory.appendingPathComponent("\(name).png")
        // A screenshot that silently isn't written leaves the job green
        // with nothing to look at, which is the one thing it exists for.
        do {
            try data.write(to: url)
        } catch {
            XCTFail("\(name): could not write the screenshot to \(url.path): \(error)")
        }
    }

    private func run(variant: String, name: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", variant]
        app.launch()

        let transcript = app.descendants(matching: .any)["transcriptScroll"]
        XCTAssertTrue(transcript.waitForExistence(timeout: 10), "\(name): the transcript never appeared")
        capture(app, name: "\(name)-controls-visible")
        // No banner is up, so the strip for them above the captions takes
        // no room: an empty one, half the screen tall, once pushed the
        // captions down under the buttons.
        let captions = app.scrollViews.containing(.any, identifier: "transcriptScroll").firstMatch
        let window = app.windows.firstMatch.frame
        XCTAssertLessThan(captions.frame.minY, window.minY + window.height * 0.25, "\(name): the captions start \(captions.frame.minY) points down, under an empty banner strip")

        let revealChevron = app.descendants(matching: .any)["showControlsButton"]
        XCTAssertTrue(revealChevron.waitForExistence(timeout: 15), "\(name): the control bar never auto-hid")
        capture(app, name: "\(name)-controls-hidden")
    }

    func testBackupShortcutLeavesOrdinarySettingsAtTheTop() {
        assertBackupShortcutReopensSettings(
            variant: "homeServerBackup", statusTitle: "Can’t reach the home computer",
            downloadTitle: "Download a backup to the phone", displayTitle: "Display", closeTitle: "Close"
        )
    }

    func testBackupShortcutKeepsSettingsReachableAcrossRotation() {
        assertBackupShortcutReopensSettings(
            variant: "homeServerBackup", statusTitle: "Can’t reach the home computer",
            downloadTitle: "Download a backup to the phone", displayTitle: "Display", closeTitle: "Close",
            rotateBackupSheet: true
        )
    }

    func testHebrewBackupShortcutLeavesOrdinarySettingsAtTheTop() {
        assertHebrewBackupShortcut()
    }

    func testHebrewBackupShortcutRemainsReachableAtAccessibilityTextSize() {
        assertHebrewBackupShortcut(launchArguments: Self.largestText)
    }

    func testHebrewBackupShortcutRemainsReachableAcrossRotationAtAccessibilityTextSize() {
        assertHebrewBackupShortcut(launchArguments: Self.largestText, rotateBackupSheet: true)
    }

    func testChangingAppLanguageKeepsTheBackupShortcutDestination() {
        assertBackupShortcutReopensSettings(
            variant: "homeServerBackup", statusTitle: "אין חיבור למחשב בבית",
            downloadTitle: "הורדת גיבוי לטלפון", displayTitle: "תצוגה", closeTitle: "סגירה",
            switchToHebrew: true
        )
    }

    func testChangingAppLanguageKeepsTheBackupShortcutDestinationAtLargestText() {
        assertBackupShortcutReopensSettings(
            variant: "homeServerBackup", statusTitle: "אין חיבור למחשב בבית",
            downloadTitle: "הורדת גיבוי לטלפון", displayTitle: "תצוגה", closeTitle: "סגירה",
            launchArguments: Self.largestText, switchToHebrew: true
        )
    }

    func testDismissingAppLanguagePickerKeepsTheBackupShortcutInEnglish() {
        assertBackupShortcutReopensSettings(
            variant: "homeServerBackup", statusTitle: "Can’t reach the home computer",
            downloadTitle: "Download a backup to the phone", displayTitle: "Display", closeTitle: "Close",
            dismissLanguagePicker: true
        )
    }

    func testHebrewBackupShortcutSurvivesRelaunchAfterChangingAppLanguage() {
        assertBackupShortcutReopensSettings(
            variant: "homeServerBackup", statusTitle: "אין חיבור למחשב בבית",
            downloadTitle: "הורדת גיבוי לטלפון", displayTitle: "תצוגה", closeTitle: "סגירה",
            switchToHebrew: true, relaunchAfterLanguageSwitch: true
        )
    }

    func testDismissingAppLanguagePickerKeepsTheBackupShortcutInHebrew() {
        assertBackupShortcutReopensSettings(
            variant: "homeServerBackupHebrew", statusTitle: "אין חיבור למחשב בבית",
            downloadTitle: "הורדת גיבוי לטלפון", displayTitle: "תצוגה", closeTitle: "סגירה",
            dismissLanguagePicker: true
        )
    }

    func testDismissingHebrewAppLanguagePickerKeepsTheBackupShortcutAtLargestText() {
        assertBackupShortcutReopensSettings(
            variant: "homeServerBackupHebrew", statusTitle: "אין חיבור למחשב בבית",
            downloadTitle: "הורדת גיבוי לטלפון", displayTitle: "תצוגה", closeTitle: "סגירה",
            launchArguments: Self.largestText, dismissLanguagePicker: true
        )
    }

    func testPersistentBackupSettingsDoNotAffectFreshFixtures() {
        let app = XCUIApplication()
        let fixtureArguments = ["-uiTestScreenshots", "homeServerBackup"]
        let persistentArguments = fixtureArguments + ["-uiTestSettingsID", UUID().uuidString]
        let settings = app.buttons.matching(identifier: "settingsButton")
        app.launchArguments = persistentArguments
        app.launch()
        guard switchAppLanguageToHebrew(app) else { return }

        app.terminate()
        app.launchArguments = fixtureArguments
        app.launch()
        _ = showControlBarFreshly(app)
        XCTAssertTrue(settings.matching(NSPredicate(format: "label == %@", "Settings")).firstMatch
            .waitForExistence(timeout: 10), app.debugDescription)

        app.terminate()
        app.launchArguments = persistentArguments
        app.launch()
        _ = showControlBarFreshly(app)
        XCTAssertTrue(settings.matching(NSPredicate(format: "label == %@", "הגדרות")).firstMatch
            .waitForExistence(timeout: 10), app.debugDescription)
    }

    func testChangingAppLanguageKeepsEnglishAsTheSpokenLanguage() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "homeServerBackup"]
        app.launch()
        guard switchAppLanguageToHebrew(app) else { return }

        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        let spokenLanguage = scrollDownUntilVisible(app, identifier: "spokenLanguagePicker")
        XCTAssertTrue(spokenLanguage.isHittable, app.debugDescription)
        let spokenLanguageValue = spokenLanguage.value as? String ?? ""
        XCTAssertTrue(
            spokenLanguageValue.contains("English") || spokenLanguage.label.contains("English"),
            app.debugDescription
        )

        let code = scrollDownUntilVisible(app, identifier: "קוד הצימוד מהמחשב", type: .secureTextField)
        XCTAssertTrue(code.isHittable, app.debugDescription)
        let download = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "הורדת גיבוי לטלפון")).firstMatch
        for _ in 0..<3 where !download.isHittable { swipeUpAlongTheEdge(app) }
        XCTAssertTrue(download.isHittable, app.debugDescription)
        let close = app.buttons["סגירה"].firstMatch
        XCTAssertTrue(close.isHittable)
        close.tap()
    }

    func testChangingSpokenLanguageKeepsSettingsInHebrew() {
        assertSpokenLanguageChangeKeepsSettingsInHebrew()
    }

    func testAppAndSpokenLanguagesPersistIndependentlyAfterRelaunch() {
        assertSpokenLanguageChangeKeepsSettingsInHebrew(relaunch: true)
    }

    private func assertSpokenLanguageChangeKeepsSettingsInHebrew(relaunch: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "homeServerBackupHebrew"]
        if relaunch { app.launchArguments += ["-uiTestSettingsID", UUID().uuidString] }
        app.launch()

        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        let spokenLanguage = scrollDownUntilVisible(app, identifier: "spokenLanguagePicker")
        guard spokenLanguage.isHittable else {
            XCTFail("The spoken language picker was not reached. \(app.debugDescription)")
            return
        }
        spokenLanguage.tap()
        let spanish = app.buttons["Español"].firstMatch
        guard spanish.waitForExistence(timeout: 5) else {
            XCTFail("Spanish was not offered in the spoken language picker. \(app.debugDescription)")
            return
        }
        spanish.tap()

        let selectedSpanish = NSPredicate { _, _ in
            let value = spokenLanguage.value as? String ?? ""
            return value.contains("Español") || spokenLanguage.label.contains("Español")
        }
        let selection = XCTNSPredicateExpectation(predicate: selectedSpanish, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [selection], timeout: 10), .completed, app.debugDescription)

        let close = app.buttons["סגירה"].firstMatch
        XCTAssertTrue(close.isHittable, app.debugDescription)
        close.tap()
        if relaunch {
            app.terminate()
            app.launch()
        }
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        XCTAssertTrue(app.staticTexts["תצוגה"].firstMatch.isHittable, app.debugDescription)
        if relaunch {
            _ = scrollDownUntilVisible(app, identifier: "spokenLanguagePicker")
            let persistedSelection = XCTNSPredicateExpectation(predicate: selectedSpanish, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [persistedSelection], timeout: 10), .completed, app.debugDescription)
        }
        XCTAssertTrue(close.isHittable, app.debugDescription)
        close.tap()
    }

    func testQuietHoursRemainsReachableAfterRelaunchingInHebrew() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "homeServerBackup", "-uiTestSettingsID", UUID().uuidString]
        app.launch()
        guard switchAppLanguageToHebrew(app) else { return }

        app.terminate()
        app.launch()
        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        XCTAssertTrue(app.staticTexts["תצוגה"].firstMatch.isHittable, app.debugDescription)
        let quietHours = scrollDownUntilVisible(app, identifier: "quietHoursToggle", type: .switch, maxSwipes: 30)
        XCTAssertTrue(quietHours.isHittable, app.debugDescription)
        let close = app.buttons["סגירה"].firstMatch
        XCTAssertTrue(close.isHittable, app.debugDescription)
        close.tap()
    }

    func testQuietHoursScheduleSurvivesChangingAppLanguage() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "quietHoursEnabledEnglish"]
        app.launch()
        guard switchAppLanguageToHebrew(app) else { return }

        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        let toggle = scrollDownUntilVisible(app, identifier: "quietHoursToggle")
        XCTAssertTrue(toggle.isHittable, app.debugDescription)
        XCTAssertEqual(toggle.value as? String, "1")

        let footnote = scrollDownUntilVisible(app, identifier: "quietHoursFootnote", type: .staticText)
        XCTAssertTrue(footnote.isHittable, app.debugDescription)
        for (label, hour) in [("מתחילות", "22:00"), ("מסתיימות", "07:00")] {
            let stepper = app.steppers.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch
            XCTAssertTrue(stepper.exists, app.debugDescription)
            let time = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", label, hour)
            ).firstMatch
            XCTAssertTrue(time.exists, app.debugDescription)
        }
        let close = app.buttons["סגירה"].firstMatch
        XCTAssertTrue(close.isHittable, app.debugDescription)
        close.tap()
    }

    func testQuietHoursStaysOffAfterRelaunch() {
        assertQuietHoursOffStateAfterRelaunch()
    }

    func testReenablingQuietHoursRestoresThePreviousSchedule() {
        assertQuietHoursOffStateAfterRelaunch(restoreSchedule: true)
    }

    func testSettingsButtonOpensAfterRelaunchAtLargestText() {
        assertSettingsButtonOpensAfterRelaunchAtLargestText()
    }

    func testSettingsButtonOpensAfterRelaunchWithQuietHoursOffAtLargestText() {
        assertSettingsButtonOpensAfterRelaunchAtLargestText(disableQuietHours: true)
    }

    func testRevealedSettingsButtonStaysInsideIPadWindowAtLargestText() {
        assertRevealedSettingsButtonStaysInsideWindowAtLargestText()
    }

    func testRevealedSettingsButtonStaysInsideIPadWindowAfterRotationAtLargestText() {
        assertRevealedSettingsButtonStaysInsideWindowAtLargestText(rotateBeforeReveal: true)
    }

    private func assertRevealedSettingsButtonStaysInsideWindowAtLargestText(rotateBeforeReveal: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "quietHoursEnabledEnglish", "-uiTestSettingsID", UUID().uuidString] + Self.largestText
        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        let reveal = app.buttons["showControlsButton"].firstMatch
        let sheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
        let window = app.windows.firstMatch

        defer {
            if rotateBeforeReveal { XCUIDevice.shared.orientation = .portrait }
        }
        for launch in ["cold launch", "relaunch"] {
            if rotateBeforeReveal { XCUIDevice.shared.orientation = .portrait }
            app.launch()
            guard reveal.waitForExistence(timeout: 25) else {
                XCTFail("Show the buttons did not appear after \(launch). \(app.debugDescription)")
                return
            }
            if rotateBeforeReveal {
                XCUIDevice.shared.orientation = .landscapeLeft
                let landscape = NSPredicate { _, _ in
                    let frame = window.frame
                    return !frame.isEmpty && frame.width > frame.height
                }
                let rotated = XCTNSPredicateExpectation(predicate: landscape, object: nil)
                guard XCTWaiter.wait(for: [rotated], timeout: 10) == .completed, reveal.isHittable else {
                    XCTFail("The hidden toolbar could not be revealed in landscape after \(launch). \(app.debugDescription)")
                    return
                }
            }
            let hiddenFrame = settings.exists ? String(describing: settings.frame) : "absent"
            print("Settings toolbar \(launch) before reveal: window \(window.frame), button \(hiddenFrame)")
            let revealed = showControlBarFreshly(app)
            let revealedFrame = settings.exists ? settings.frame : .null
            print("Settings toolbar \(launch) after reveal: window \(window.frame), button \(revealedFrame)")
            guard revealed, !revealedFrame.isEmpty, window.frame.contains(revealedFrame), settings.isHittable else {
                XCTFail("The revealed Settings button was not reachable after \(launch). \(app.debugDescription)")
                return
            }
            settings.tap()
            guard sheet.waitForExistence(timeout: 5) else {
                XCTFail("The revealed Settings button did not open Settings after \(launch). \(app.debugDescription)")
                return
            }
            app.buttons["Close"].firstMatch.tap()
            app.terminate()
        }
    }

    private func assertSettingsButtonOpensAfterRelaunchAtLargestText(disableQuietHours: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "quietHoursEnabledEnglish", "-uiTestSettingsID", UUID().uuidString] + Self.largestText
        app.launch()
        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        if disableQuietHours {
            tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
            let toggle = reachSettingsSwitch(app, identifier: "quietHoursToggle", maxSwipes: 30)
            guard toggle.isHittable, toggle.value as? String == "1" else {
                XCTFail("Quiet Hours was not reachable and enabled before relaunch. \(app.debugDescription)")
                return
            }
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            let disabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "0"), object: toggle)
            guard XCTWaiter.wait(for: [disabled], timeout: 5) == .completed else {
                XCTFail("Quiet Hours did not switch off. \(app.debugDescription)")
                return
            }
            app.buttons["Close"].firstMatch.tap()
        }
        app.terminate()
        app.launch()
        print("Settings after relaunch (Quiet Hours off: \(disableQuietHours)): window \(app.windows.firstMatch.frame), button \(settings.frame)")
        tapBarButtonWhenReachable(app, settings, "largest-text settings after relaunch", opens: "settingsScreen", tapAttempts: 1)
        let sheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
        XCTAssertTrue(sheet.exists, app.debugDescription)
    }

    func testQuietHoursCanBeTurnedOffAndBackOnAtLargestText() {
        assertQuietHoursOffStateAfterRelaunch(restoreSchedule: true, launchArguments: Self.largestText)
    }

    private func assertQuietHoursOffStateAfterRelaunch(
        restoreSchedule: Bool = false, launchArguments: [String] = []
    ) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "quietHoursEnabledEnglish", "-uiTestSettingsID", UUID().uuidString] + launchArguments
        app.launch()

        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        let toggle = reachSettingsSwitch(app, identifier: "quietHoursToggle", maxSwipes: launchArguments.isEmpty ? 15 : 30)
        guard toggle.isHittable, toggle.value as? String == "1" else {
            XCTFail("Quiet Hours did not start enabled. \(app.debugDescription)")
            return
        }
        // SwiftUI exposes the full row as a switch, but tapping its center
        // can miss the actual switch control on the trailing edge.
        let switchPosition = CGVector(dx: 0.93, dy: 0.5)
        toggle.coordinate(withNormalizedOffset: switchPosition).tap()
        let disabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "0"), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [disabled], timeout: 5), .completed, app.debugDescription)
        let close = app.buttons["Close"].firstMatch
        close.tap()

        app.terminate()
        app.launch()
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        let savedToggle = reachSettingsSwitch(app, identifier: "quietHoursToggle", maxSwipes: launchArguments.isEmpty ? 15 : 30)
        guard savedToggle.isHittable else {
            XCTFail("Quiet Hours was not reachable after relaunch. \(app.debugDescription)")
            return
        }
        XCTAssertEqual(savedToggle.value as? String, "0", app.debugDescription)
        if restoreSchedule {
            savedToggle.coordinate(withNormalizedOffset: switchPosition).tap()
            let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "1"), object: savedToggle)
            XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 5), .completed, app.debugDescription)
            for (label, hour) in [("Starts", "22:00"), ("Ends", "07:00")] {
                let time = app.descendants(matching: .any).matching(
                    NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", label, hour)
                ).firstMatch
                if !launchArguments.isEmpty, UIDevice.current.userInterfaceIdiom == .pad {
                    let sheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
                    for _ in 0..<12 where !time.isHittable && sheet.exists {
                        swipeUpInsideSettings(sheet)
                    }
                } else {
                    for _ in 0..<4 where !time.isHittable { swipeUpAlongTheEdge(app) }
                }
                XCTAssertTrue(time.isHittable, app.debugDescription)
            }
        }
        XCTAssertTrue(close.isHittable)
        close.tap()
        if restoreSchedule {
            tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
            let reopenedToggle = reachSettingsSwitch(app, identifier: "quietHoursToggle", maxSwipes: launchArguments.isEmpty ? 15 : 30)
            XCTAssertTrue(reopenedToggle.isHittable, app.debugDescription)
            XCTAssertEqual(reopenedToggle.value as? String, "1")
            XCTAssertTrue(close.isHittable)
            close.tap()
        }
    }

    func testQuietHoursStartAndEndHaveSeparateAdjustmentControls() {
        assertQuietHoursStartChangesIndependently()
    }

    func testEditedQuietHoursScheduleSurvivesRelaunch() {
        assertQuietHoursStartChangesIndependently(relaunch: true)
    }

    func testHebrewQuietHoursStartChangesIndependently() {
        assertQuietHoursStartChangesIndependently(hebrew: true)
    }

    func testEditedQuietHoursScheduleSurvivesRelaunchAtLargestText() {
        assertQuietHoursStartChangesIndependently(relaunch: true, launchArguments: Self.largestText)
    }

    func testHebrewQuietHoursStartChangesIndependentlyAtLargestText() {
        assertQuietHoursStartChangesIndependently(hebrew: true, launchArguments: Self.largestText)
    }

    private func assertQuietHoursStartChangesIndependently(relaunch: Bool = false, hebrew: Bool = false, launchArguments: [String] = []) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", hebrew ? "quietHoursEnabled" : "quietHoursEnabledEnglish"] + launchArguments
        let maxSwipes = launchArguments.isEmpty ? 15 : 30
        if relaunch { app.launchArguments += ["-uiTestSettingsID", UUID().uuidString] }
        app.launch()

        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        let footnote = scrollDownUntilVisible(app, identifier: "quietHoursFootnote", type: .staticText, maxSwipes: maxSwipes)
        XCTAssertTrue(footnote.isHittable, app.debugDescription)
        let startLabel = hebrew ? "מתחילות" : "Starts"
        let endLabel = hebrew ? "מסתיימות" : "Ends"
        let start = app.steppers.matching(NSPredicate(format: "label CONTAINS %@", startLabel)).firstMatch
        let end = app.steppers.matching(NSPredicate(format: "label CONTAINS %@", endLabel)).firstMatch
        guard start.exists, end.exists else {
            XCTFail("Quiet Hours did not expose separate start and end steppers. \(app.debugDescription)")
            return
        }
        let increment = start.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Increment")).firstMatch
        if hebrew, increment.exists, !increment.isHittable {
            // The footnote can be visible with Starts just above the viewport.
            let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.35))
            let destination = app.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.55))
            edge.press(forDuration: 0, thenDragTo: destination)
        }
        guard increment.isHittable else {
            XCTFail("The start-hour increment was not reachable. Starts: \(start.debugDescription)")
            return
        }
        increment.tap()
        if hebrew {
            let scheduleFootnote = scrollDownUntilVisible(app, identifier: "quietHoursFootnote", type: .staticText, maxSwipes: maxSwipes)
            XCTAssertTrue(scheduleFootnote.isHittable, app.debugDescription)
        }
        let laterStart = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", startLabel, "23:00")
        ).firstMatch
        let unchangedEnd = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", endLabel, "07:00")
        ).firstMatch
        XCTAssertTrue(laterStart.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(unchangedEnd.exists, app.debugDescription)

        if hebrew {
            let close = app.buttons["סגירה"].firstMatch
            XCTAssertTrue(close.isHittable, app.debugDescription)
            close.tap()
        }

        if relaunch {
            app.buttons["Close"].firstMatch.tap()
            app.terminate()
            app.launch()
            tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
            let toggle = reachSettingsSwitch(app, identifier: "quietHoursToggle", maxSwipes: maxSwipes)
            XCTAssertTrue(toggle.isHittable, app.debugDescription)
            XCTAssertEqual(toggle.value as? String, "1")
            let savedFootnote = scrollDownUntilVisible(app, identifier: "quietHoursFootnote", type: .staticText, maxSwipes: maxSwipes)
            XCTAssertTrue(savedFootnote.isHittable, app.debugDescription)
            XCTAssertTrue(laterStart.exists, app.debugDescription)
            XCTAssertTrue(unchangedEnd.exists, app.debugDescription)
            let close = app.buttons["Close"].firstMatch
            XCTAssertTrue(close.isHittable, app.debugDescription)
            close.tap()
        }
    }

    func testQuietHoursAdjustmentControlsStopAtTheHourLimits() {
        assertQuietHoursAdjustmentLimits()
    }

    func testQuietHoursAdjustmentLimitsAtLargestText() {
        assertQuietHoursAdjustmentLimits(launchArguments: Self.largestText, maxSwipes: 30)
    }

    private func assertQuietHoursAdjustmentLimits(launchArguments: [String] = [], maxSwipes: Int = 15) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "quietHoursEnabledEnglish"] + launchArguments
        app.launch()
        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        let footnote = scrollDownUntilVisible(app, identifier: "quietHoursFootnote", type: .staticText, maxSwipes: maxSwipes)
        XCTAssertTrue(footnote.isHittable, app.debugDescription)

        let start = app.steppers.matching(NSPredicate(format: "label CONTAINS %@", "Starts")).firstMatch
        let end = app.steppers.matching(NSPredicate(format: "label CONTAINS %@", "Ends")).firstMatch
        let startUp = start.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Increment")).firstMatch
        let startDown = start.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Decrement")).firstMatch
        let endUp = end.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Increment")).firstMatch
        let endDown = end.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Decrement")).firstMatch

        startUp.tap()
        for _ in 0..<7 { endDown.tap() }

        func assertHour(_ label: String, _ hour: String) {
            let time = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", label, hour)
            ).firstMatch
            XCTAssertTrue(time.waitForExistence(timeout: 5), app.debugDescription)
        }

        assertHour("Starts", "23:00")
        assertHour("Ends", "00:00")
        XCTAssertFalse(startUp.exists && startUp.isEnabled, app.debugDescription)
        XCTAssertFalse(endDown.exists && endDown.isEnabled, app.debugDescription)

        startDown.tap()
        assertHour("Starts", "22:00")
        assertHour("Ends", "00:00")
        endUp.tap()
        assertHour("Starts", "22:00")
        assertHour("Ends", "01:00")
    }

    func testQuietHoursExplanationChangesWhenTheHoursMatch() {
        assertQuietHoursExplanationChangesWhenTheHoursMatch()
    }

    func testEqualQuietHoursStayEqualAfterSwitchingToHebrew() {
        assertQuietHoursExplanationChangesWhenTheHoursMatch(switchToHebrew: true)
    }

    func testAllDayQuietHoursExplanationSurvivesRelaunch() {
        assertQuietHoursExplanationChangesWhenTheHoursMatch(relaunch: true)
    }

    func testQuietHoursExplanationUpdatesInLandscape() {
        assertQuietHoursExplanationChangesWhenTheHoursMatch(landscape: true)
    }

    private func assertQuietHoursExplanationChangesWhenTheHoursMatch(switchToHebrew: Bool = false, relaunch: Bool = false, landscape: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "quietHoursEnabledEnglish"]
        if relaunch { app.launchArguments += ["-uiTestSettingsID", UUID().uuidString] }
        app.launch()
        defer {
            if landscape { XCUIDevice.shared.orientation = .portrait }
        }
        if landscape {
            XCUIDevice.shared.orientation = .landscapeLeft
            let rotated = NSPredicate { _, _ in
                let frame = app.windows.firstMatch.frame
                return !frame.isEmpty && frame.width > frame.height
            }
            let expectation = XCTNSPredicateExpectation(predicate: rotated, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed)
        }
        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        let footnote = scrollDownUntilVisible(app, identifier: "quietHoursFootnote", type: .staticText)
        XCTAssertTrue(footnote.isHittable, app.debugDescription)
        let usualExplanation = footnote.label
        XCTAssertTrue(usualExplanation.contains("Urgent sounds"), app.debugDescription)

        let end = app.steppers.matching(NSPredicate(format: "label CONTAINS %@", "Ends")).firstMatch
        let endUp = end.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Increment")).firstMatch
        for _ in 0..<15 { endUp.tap() }

        let allDay = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "last all day"), object: footnote)
        XCTAssertEqual(XCTWaiter.wait(for: [allDay], timeout: 5), .completed, app.debugDescription)
        XCTAssertTrue(footnote.isHittable, app.debugDescription)

        if switchToHebrew || relaunch {
            app.buttons["Close"].firstMatch.tap()
            if switchToHebrew, !switchAppLanguageToHebrew(app) { return }
            if relaunch {
                app.terminate()
                app.launch()
            }
            let reopenedSettings = switchToHebrew
                ? app.buttons.matching(identifier: "settingsButton")
                    .matching(NSPredicate(format: "label == %@", "הגדרות")).firstMatch
                : settings
            tapBarButtonWhenReachable(app, reopenedSettings, "settings", opens: "settingsScreen")
            let display = app.staticTexts[switchToHebrew ? "תצוגה" : "Display"].firstMatch
            guard display.waitForExistence(timeout: 5), display.isHittable else {
                XCTFail("Ordinary Settings did not reopen at Display. \(app.debugDescription)")
                return
            }
            _ = scrollDownUntilVisible(app, identifier: "quietHoursFootnote", type: .staticText, maxSwipes: 30)
            guard footnote.isHittable else {
                XCTFail("The Quiet Hours explanation did not come into view after reopening Settings. \(app.debugDescription)")
                return
            }
            XCTAssertTrue(footnote.label.contains(switchToHebrew ? "כל היום" : "last all day"), app.debugDescription)
            for label in switchToHebrew ? ["מתחילות", "מסתיימות"] : ["Starts", "Ends"] {
                let time = app.descendants(matching: .any).matching(
                    NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", label, "22:00")
                ).firstMatch
                XCTAssertTrue(time.exists, app.debugDescription)
            }
        }

        let endLabel = switchToHebrew ? "מסתיימות" : "Ends"
        let localizedEnd = app.steppers.matching(NSPredicate(format: "label CONTAINS %@", endLabel)).firstMatch
        let endDown = localizedEnd.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Decrement")).firstMatch
        endDown.tap()
        let normalExplanation = switchToHebrew ? "על צלילים דחופים" : usualExplanation
        let overnight = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", normalExplanation), object: footnote)
        XCTAssertEqual(XCTWaiter.wait(for: [overnight], timeout: 5), .completed, app.debugDescription)
        XCTAssertTrue(footnote.isHittable, app.debugDescription)
        if landscape {
            let close = app.buttons["Close"].firstMatch
            XCTAssertTrue(close.isHittable, app.debugDescription)
            close.tap()
        }
    }

    func testReenablingBackgroundAlertsRestoresTheQuietHoursSchedule() {
        assertReenablingBackgroundAlertsRestoresQuietHours()
    }

    func testQuietHoursScheduleSurvivesRelaunchWithBackgroundAlertsOff() {
        assertReenablingBackgroundAlertsRestoresQuietHours(relaunchWithAlertsOff: true)
    }

    func testSavedBackgroundAlertsOffKeepsQuietHoursHiddenAtColdLaunch() {
        assertReenablingBackgroundAlertsRestoresQuietHours(startWithAlertsOff: true)
    }

    func testBackgroundAlertsOffKeepsTheControlReachable() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "quietHoursEnabledEnglish", "-uiTestSettingsID", UUID().uuidString]
        app.launch()
        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        let sheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
        let alerts = reachSettingsSwitch(app, identifier: "backgroundAlertsToggle")
        let matchingAlerts = app.descendants(matching: .any).matching(identifier: "backgroundAlertsToggle")
        let quietHours = app.descendants(matching: .any)["quietHoursToggle"].firstMatch

        func snapshot() -> String {
            let controls = matchingAlerts.allElementsBoundByIndex.map {
                "type=\($0.elementType) label=\($0.label) value=\(String(describing: $0.value)) frame=\($0.frame)"
            }
            return "Settings present: \(sheet.exists), alert controls: \(controls), Quiet Hours present: \(quietHours.exists)"
        }

        guard alerts.isHittable, alerts.value as? String == "1" else {
            XCTFail("Background alerts did not start enabled. \(snapshot())")
            return
        }
        let before = snapshot()
        alerts.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        let after = snapshot()
        let evidence = XCTAttachment(string: "Before tap: \(before)\nAfter tap: \(after)")
        evidence.name = "Background alerts accessibility state"
        evidence.lifetime = .keepAlways
        add(evidence)

        let off = matchingAlerts.matching(NSPredicate(format: "value == %@", "0")).firstMatch
        XCTAssertTrue(off.waitForExistence(timeout: 5), "Before tap: \(before)\nAfter tap: \(after)\nFinal: \(snapshot())")
        XCTAssertTrue(sheet.exists, after)
        XCTAssertFalse(quietHours.exists, after)
    }

    private func assertReenablingBackgroundAlertsRestoresQuietHours(relaunchWithAlertsOff: Bool = false, startWithAlertsOff: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "quietHoursEnabledEnglish", "-uiTestSettingsID", UUID().uuidString]
        if startWithAlertsOff { app.launchArguments.append("-uiTestBackgroundAlertsOff") }
        app.launch()
        if startWithAlertsOff {
            app.terminate()
            app.launchArguments.removeLast()
            app.launch()
        }

        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        let alerts = reachSettingsSwitch(app, identifier: "backgroundAlertsToggle")
        let switchPosition = CGVector(dx: 0.93, dy: 0.5)
        if !startWithAlertsOff {
            guard alerts.isHittable, alerts.value as? String == "1" else {
                XCTFail("Background alerts did not start enabled. \(app.debugDescription)")
                return
            }
            alerts.coordinate(withNormalizedOffset: switchPosition).tap()
            let off = NSPredicate(format: "value == %@", "0")
            let initialTap = XCTNSPredicateExpectation(predicate: off, object: alerts)
            if XCTWaiter.wait(for: [initialTap], timeout: 5) != .completed {
                // Some simulator layouts expose only the switch itself, so its
                // trailing edge can miss the tappable area.
                alerts.tap()
                let fallbackTap = XCTNSPredicateExpectation(predicate: off, object: alerts)
                guard XCTWaiter.wait(for: [fallbackTap], timeout: 5) == .completed else {
                    XCTFail("Background alerts did not turn off before relaunch. \(alerts.debugDescription)")
                    return
                }
            }
        }
        guard alerts.isHittable, alerts.value as? String == "0" else {
            XCTFail("Background alerts were not off. \(app.debugDescription)")
            return
        }
        XCTAssertFalse(app.switches["quietHoursToggle"].exists, app.debugDescription)

        if relaunchWithAlertsOff {
            app.buttons["Close"].firstMatch.tap()
            app.terminate()
            app.launch()
            tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
            let savedAlerts = reachSettingsSwitch(app, identifier: "backgroundAlertsToggle")
            guard savedAlerts.isHittable, savedAlerts.value as? String == "0" else {
                XCTFail("Background alerts did not stay off after relaunch. \(app.debugDescription)")
                return
            }
            XCTAssertFalse(app.switches["quietHoursToggle"].exists, app.debugDescription)
        }

        alerts.coordinate(withNormalizedOffset: switchPosition).tap()
        // The test checks the saved schedule even when system permission is denied.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deny = springboard.alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Don")).firstMatch
        if deny.waitForExistence(timeout: 5) { deny.tap() }

        let quietHours = scrollDownUntilVisible(app, identifier: "quietHoursToggle", type: .switch)
        XCTAssertTrue(quietHours.isHittable, app.debugDescription)
        XCTAssertEqual(quietHours.value as? String, "1")
        let footnote = scrollDownUntilVisible(app, identifier: "quietHoursFootnote", type: .staticText)
        XCTAssertTrue(footnote.isHittable, app.debugDescription)
        for (label, hour) in [("Starts", "22:00"), ("Ends", "07:00")] {
            let time = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", label, hour)
            ).firstMatch
            XCTAssertTrue(time.exists, app.debugDescription)
        }
    }

    private func swipeUpInsideSettings(_ sheet: XCUIElement) {
        let start = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.78))
        let end = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.25))
        start.press(forDuration: 0, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }

    private func reachSettingsSwitch(_ app: XCUIApplication, identifier: String, maxSwipes: Int = 15) -> XCUIElement {
        let toggle: XCUIElement
        if maxSwipes > 15, UIDevice.current.userInterfaceIdiom == .pad {
            let sheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
            toggle = sheet.switches[identifier].firstMatch
            for _ in 0..<maxSwipes where !toggle.isHittable {
                guard sheet.exists else { break }
                swipeUpInsideSettings(sheet)
            }
        } else {
            toggle = scrollDownUntilVisible(app, identifier: identifier, type: .switch, maxSwipes: maxSwipes)
        }
        let close = app.buttons["Close"].firstMatch
        // XCTest can mark the row hittable even when its center is behind the navigation bar.
        for _ in 0..<3 where toggle.exists && close.exists && toggle.frame.midY <= close.frame.maxY {
            let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.42))
            let destination = app.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.55))
            edge.press(forDuration: 0, thenDragTo: destination, withVelocity: .slow, thenHoldForDuration: 0)
        }
        return toggle
    }

    func testQuietHoursScheduleRemainsReachableAcrossSettingsRotation() {
        assertQuietHoursScheduleAcrossSettingsRotation()
    }

    func testEditedQuietHoursStartSurvivesSettingsRotation() {
        assertQuietHoursScheduleAcrossSettingsRotation(editStart: true)
    }

    func testEditedQuietHoursStartSurvivesSettingsRotationAtLargestText() {
        assertQuietHoursScheduleAcrossSettingsRotation(editStart: true, launchArguments: Self.largestText)
    }

    func testQuietHoursControlFramesAcrossSettingsRotationAtLargestText() {
        assertQuietHoursScheduleAcrossSettingsRotation(
            editStart: true, launchArguments: Self.largestText, recordFrames: true
        )
    }

    func testQuietHoursEndCanBeEditedInLandscapeAtLargestText() {
        assertQuietHoursScheduleAcrossSettingsRotation(launchArguments: Self.largestText, editEndInLandscape: true)
    }

    func testSettingsReopensAtDisplayAfterRotatingQuietHours() {
        assertQuietHoursScheduleAcrossSettingsRotation(reopenSettings: true)
    }

    func testSettingsReopensAtDisplayAfterRotatingQuietHoursAtLargestText() {
        assertQuietHoursScheduleAcrossSettingsRotation(launchArguments: Self.largestText, reopenSettings: true)
    }

    func testHebrewAllDayQuietHoursExplanationIsVisibleInLandscapeAtLargestText() {
        assertQuietHoursScheduleAcrossSettingsRotation(launchArguments: Self.largestText, allDayHebrew: true)
    }

    func testQuietHoursControlFramesWhenScrollingFromDisplayAfterRotationAtLargestText() {
        assertQuietHoursScrollFramesAtLargestText(hebrewPortrait: false)
    }

    func testQuietHoursControlFramesWhenScrollingFromDisplayInHebrewPortraitAtLargestText() {
        assertQuietHoursScrollFramesAtLargestText(hebrewPortrait: true)
    }

    func testQuietHoursControlFramesWhenEditingAfterShortScrollsInLandscapeAtLargestText() {
        assertQuietHoursScrollFramesAtLargestText(hebrewPortrait: false, checkInteraction: true)
    }

    func testQuietHoursControlFramesWhenScrollingFromDisplayDirectlyInLandscapeAtLargestText() {
        assertQuietHoursScrollFramesAtLargestText(hebrewPortrait: false, openInLandscape: true)
    }

    func testQuietHoursSavedEndWhenSettingsReopensInLandscapeAtLargestText() {
        assertQuietHoursScrollFramesAtLargestText(hebrewPortrait: false, checkInteraction: true, checkReopen: true)
    }

    func testQuietHoursRestoresSavedScheduleWhenReenabledAfterReopeningSettings() {
        assertQuietHoursScrollFramesAtLargestText(
            hebrewPortrait: false, checkInteraction: true, checkReopen: true, reenableAfterReopen: true
        )
    }

    func testQuietHoursRestoresEditedScheduleWhenReenabledAfterRelaunch() {
        assertQuietHoursScrollFramesAtLargestText(
            hebrewPortrait: false, checkInteraction: true, checkReopen: true,
            reenableAfterReopen: true, relaunchBeforeReopen: true
        )
    }

    private func assertQuietHoursScrollFramesAtLargestText(hebrewPortrait: Bool, checkInteraction: Bool = false, openInLandscape: Bool = false, checkReopen: Bool = false, reenableAfterReopen: Bool = false, relaunchBeforeReopen: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", hebrewPortrait ? "quietHoursAllDayHebrew" : "quietHoursEnabledEnglish"] + Self.largestText
        if relaunchBeforeReopen {
            app.launchArguments += ["-uiTestSettingsID", UUID().uuidString]
        }
        XCUIDevice.shared.orientation = openInLandscape ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()

        let window = app.windows.firstMatch
        func waitForLandscape() -> Bool {
            let landscape = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                let frame = window.frame
                return !frame.isEmpty && frame.width > frame.height
            }, object: nil)
            return XCTWaiter.wait(for: [landscape], timeout: 10) == .completed
        }
        if openInLandscape {
            guard waitForLandscape() else {
                XCTFail("The captions window did not open in landscape.")
                return
            }
        }

        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "largest-text Settings", opens: "settingsScreen")
        let sheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
        guard sheet.exists else {
            XCTFail("Settings did not open. \(app.debugDescription)")
            return
        }

        if !hebrewPortrait, !openInLandscape {
            XCUIDevice.shared.orientation = .landscapeLeft
            guard waitForLandscape() else {
                XCTFail("Settings did not rotate to landscape.")
                return
            }
        }

        let explanation = sheet.staticTexts["quietHoursFootnote"].firstMatch
        let toggle = sheet.switches["quietHoursToggle"].firstMatch
        let rows = [
            ("Display", sheet.staticTexts[hebrewPortrait ? "תצוגה" : "Display"].firstMatch),
            ("switch", toggle),
            ("Starts", sheet.steppers.matching(NSPredicate(format: "label BEGINSWITH %@", hebrewPortrait ? "מתחילות" : "Starts")).firstMatch),
            ("Ends", sheet.steppers.matching(NSPredicate(format: "label BEGINSWITH %@", hebrewPortrait ? "מסתיימות" : "Ends")).firstMatch),
            ("explanation", explanation),
        ]
        let from = sheet.coordinate(withNormalizedOffset: CGVector(dx: hebrewPortrait ? 0.88 : 0.12, dy: 0.64))
        let to = sheet.coordinate(withNormalizedOffset: CGVector(dx: hebrewPortrait ? 0.88 : 0.12, dy: 0.48))
        func scrollToSchedule(switchOnly: Bool = false) -> CGRect? {
            for step in 0..<24 {
                let viewport = sheet.frame.intersection(window.frame)
                print("Quiet Hours scroll step \(step): viewport \(viewport)")
                for (name, row) in rows {
                    let frame = row.exists ? String(describing: row.frame) : "absent"
                    print("Quiet Hours scroll step \(step): \(name) \(frame)")
                }
                let explanationVisible = explanation.exists &&
                    viewport.contains(CGPoint(x: explanation.frame.midX, y: explanation.frame.midY))
                let scheduleVisible = !openInLandscape || rows.dropFirst().allSatisfy { _, row in
                    row.exists && !row.frame.isEmpty && viewport.contains(row.frame)
                }
                let switchVisible = toggle.exists && !toggle.frame.isEmpty && viewport.contains(toggle.frame)
                if switchOnly ? switchVisible : (explanationVisible && scheduleVisible) {
                    return viewport
                }
                from.press(forDuration: 0, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0)
            }
            XCTFail("The expected Quiet Hours rows did not enter the viewport during the scroll trace.")
            return nil
        }
        guard let viewport = scrollToSchedule(), checkInteraction else { return }
        let end = sheet.steppers.matching(NSPredicate(format: "label BEGINSWITH %@", "Ends")).firstMatch
        let increment = end.buttons["Increment"].firstMatch
        guard increment.exists, toggle.exists,
              viewport.contains(increment.frame), viewport.contains(toggle.frame) else {
            XCTFail("The end increment and switch did not both enter the viewport. \(app.debugDescription)")
            return
        }
        XCTAssertTrue(end.label.contains("07:00"), app.debugDescription)
        increment.tap()
        let adjusted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "08:00"), object: end)
        XCTAssertEqual(XCTWaiter.wait(for: [adjusted], timeout: 5), .completed, app.debugDescription)
        XCTAssertEqual(toggle.value as? String, "1")
        func setQuietHours(_ enabled: Bool) {
            // SwiftUI exposes the full-width row, with a fixed-size switch at its trailing edge.
            let trailingEdge = toggle.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            trailingEdge.withOffset(CGVector(dx: -26, dy: 0)).tap()
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", enabled ? "1" : "0"), object: toggle)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed, app.debugDescription)
        }
        if !checkReopen || reenableAfterReopen { setQuietHours(false) }
        let close = app.buttons["Close"].firstMatch
        XCTAssertTrue(close.isHittable, app.debugDescription)
        close.tap()
        guard checkReopen else { return }
        if relaunchBeforeReopen {
            app.terminate()
            XCUIDevice.shared.orientation = .landscapeLeft
            app.launch()
            guard waitForLandscape() else {
                XCTFail("Captions did not relaunch in landscape.")
                return
            }
        }

        tapBarButtonWhenReachable(app, settings, "largest-text Settings", opens: "settingsScreen")
        guard sheet.exists, waitForLandscape(), scrollToSchedule(switchOnly: reenableAfterReopen) != nil else {
            XCTFail("Settings did not reopen to the Quiet Hours scroll path in landscape.")
            return
        }
        if reenableAfterReopen {
            XCTAssertEqual(toggle.value as? String, "0", app.debugDescription)
            setQuietHours(true)
            guard scrollToSchedule() != nil else { return }
        }
        let start = sheet.steppers.matching(NSPredicate(format: "label BEGINSWITH %@", "Starts")).firstMatch
        XCTAssertTrue(start.label.contains("22:00"), app.debugDescription)
        XCTAssertTrue(end.label.contains("08:00"), app.debugDescription)
        XCTAssertEqual(toggle.value as? String, "1")
        XCTAssertTrue(close.isHittable, app.debugDescription)
        close.tap()
    }

    func testQuietHoursControlFramesWhenSettingsOpensDirectlyInLandscapeAtLargestText() {
        assertQuietHoursScheduleAcrossSettingsRotation(
            launchArguments: Self.largestText, recordFrames: true, startInLandscape: true, compareLandscapeEntry: true
        )
    }

    func testQuietHoursControlFramesWhenOpenSettingsRotatesToLandscapeAtLargestText() {
        assertQuietHoursScheduleAcrossSettingsRotation(
            launchArguments: Self.largestText, recordFrames: true, compareLandscapeEntry: true
        )
    }

    func testQuietHoursControlFramesWhenHebrewAllDaySettingsStaysInPortraitAtLargestText() {
        assertQuietHoursScheduleAcrossSettingsRotation(
            launchArguments: Self.largestText, recordFrames: true, allDayHebrew: true, stayInPortrait: true
        )
    }

    private func assertQuietHoursScheduleAcrossSettingsRotation(editStart: Bool = false, launchArguments: [String] = [], recordFrames: Bool = false, editEndInLandscape: Bool = false, reopenSettings: Bool = false, allDayHebrew: Bool = false, startInLandscape: Bool = false, compareLandscapeEntry: Bool = false, stayInPortrait: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", allDayHebrew ? "quietHoursAllDayHebrew" : "quietHoursEnabledEnglish"] + launchArguments
        let maxSwipes = launchArguments.isEmpty ? 15 : 30
        XCUIDevice.shared.orientation = startInLandscape ? .landscapeLeft : .portrait
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()

        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        let quietHours = reachSettingsSwitch(app, identifier: "quietHoursToggle", maxSwipes: maxSwipes)
        guard quietHours.isHittable else {
            XCTFail("Quiet Hours was not reachable before rotation. \(app.debugDescription)")
            return
        }
        if editStart {
            if launchArguments.isEmpty {
                let footnote = scrollDownUntilVisible(app, identifier: "quietHoursFootnote", type: .staticText)
                XCTAssertTrue(footnote.isHittable, app.debugDescription)
            }
            let start = app.steppers.matching(NSPredicate(format: "label CONTAINS %@", "Starts")).firstMatch
            let increment = start.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "Increment")).firstMatch
            if !launchArguments.isEmpty, UIDevice.current.userInterfaceIdiom == .pad {
                let settingsSheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
                for _ in 0..<4 where !increment.isHittable && settingsSheet.exists {
                    let lower = settingsSheet.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.57))
                    let upper = settingsSheet.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.40))
                    lower.press(forDuration: 0, thenDragTo: upper, withVelocity: .slow, thenHoldForDuration: 0)
                }
            }
            guard increment.isHittable else {
                XCTFail("The start-hour increment was not reachable. \(app.debugDescription)")
                return
            }
            increment.tap()
        }
        let expectedStart = editStart ? "23:00" : "22:00"
        let close = app.buttons[allDayHebrew ? "סגירה" : "Close"].firstMatch
        let largestTextOnIPad = !launchArguments.isEmpty && UIDevice.current.userInterfaceIdiom == .pad
        let sheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
        func explanationIsVisible(_ explanation: XCUIElement) -> Bool {
            guard sheet.exists, explanation.exists else { return false }
            var viewport = sheet.frame.intersection(app.windows.firstMatch.frame)
            if close.exists {
                let top = max(viewport.minY, close.frame.maxY)
                viewport = CGRect(x: viewport.minX, y: top, width: viewport.width, height: max(0, viewport.maxY - top))
            }
            let frame = explanation.frame
            return !frame.isEmpty && viewport.contains(CGPoint(x: frame.midX, y: frame.midY))
        }

        func logFrames(_ stage: String) {
            guard recordFrames else { return }
            let controls = [
                ("window", app.windows.firstMatch),
                ("sheet", sheet),
                ("switch", quietHours),
                ("start", sheet.steppers.matching(NSPredicate(format: "label BEGINSWITH %@", "Starts")).firstMatch),
                ("end", sheet.steppers.matching(NSPredicate(format: "label BEGINSWITH %@", "Ends")).firstMatch),
                ("explanation", sheet.staticTexts["quietHoursFootnote"].firstMatch),
            ]
            for (name, control) in controls {
                let state = control.exists ? "\(control.frame)" : "absent"
                print("Quiet Hours rotation \(stage): \(name) \(state)")
            }
        }

        logFrames(startInLandscape ? "direct landscape after opening" : "portrait before rotation")
        let orientations: [UIDeviceOrientation]
        if stayInPortrait {
            orientations = [.portrait]
        } else {
            orientations = compareLandscapeEntry ? [.landscapeLeft] : [.landscapeLeft, .portrait]
        }
        for orientation in orientations {
            XCUIDevice.shared.orientation = orientation
            let rotated = NSPredicate { _, _ in
                let frame = app.windows.firstMatch.frame
                return !frame.isEmpty && (frame.width > frame.height) == (orientation == .landscapeLeft)
            }
            let expectation = XCTNSPredicateExpectation(predicate: rotated, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed)
            logFrames("\(orientation) before scroll")
            let footnote: XCUIElement
            if largestTextOnIPad {
                footnote = sheet.staticTexts["quietHoursFootnote"].firstMatch
                if sheet.exists {
                    // A fast swipe can skip the explanation and land on About in landscape.
                    let upper = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.37))
                    let lower = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.65))
                    for (start, end) in [(lower, upper), (upper, lower)] where !explanationIsVisible(footnote) {
                        for _ in 0..<maxSwipes where !explanationIsVisible(footnote) && sheet.exists {
                            start.press(forDuration: 0, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
                        }
                    }
                }
            } else {
                footnote = scrollDownUntilVisible(app, identifier: "quietHoursFootnote", type: .staticText, maxSwipes: maxSwipes)
            }
            logFrames("\(orientation) at explanation")
            guard largestTextOnIPad ? explanationIsVisible(footnote) : footnote.isHittable else {
                XCTFail("Quiet Hours explanation was not visible after rotating to \(orientation). \(app.debugDescription)")
                return
            }
            if largestTextOnIPad {
                let upper = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.40))
                let lower = sheet.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.57))
                // The explanation can be at the top while the earlier rows are offscreen.
                if allDayHebrew {
                    XCTAssertTrue(footnote.label.contains("נמשכות כל היום"), app.debugDescription)
                }
                let expectedEnd = editEndInLandscape && orientation == .portrait ? "08:00" : "07:00"
                for (label, hour) in [(allDayHebrew ? "מסתיימות" : "Ends", allDayHebrew ? "22:00" : expectedEnd), (allDayHebrew ? "מתחילות" : "Starts", expectedStart)] {
                    let time = sheet.steppers.matching(
                        NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", label, hour)
                    ).firstMatch
                    for _ in 0..<12 where !time.isHittable && sheet.exists {
                        upper.press(forDuration: 0, thenDragTo: lower, withVelocity: .slow, thenHoldForDuration: 0)
                    }
                    XCTAssertTrue(time.isHittable, app.debugDescription)
                    if compareLandscapeEntry {
                        XCTAssertTrue(time.buttons["Increment"].firstMatch.isHittable, app.debugDescription)
                    }
                    if editEndInLandscape, orientation == .landscapeLeft, label == "Ends" {
                        let increment = time.buttons["Increment"].firstMatch
                        guard increment.isHittable else {
                            XCTFail("The end-hour increment was not reachable in landscape. \(app.debugDescription)")
                            return
                        }
                        increment.tap()
                        let editedEnd = sheet.steppers.matching(
                            NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Ends", "08:00")
                        ).firstMatch
                        XCTAssertTrue(editedEnd.waitForExistence(timeout: 5), app.debugDescription)
                    }
                }
                for _ in 0..<12 where !quietHours.isHittable && sheet.exists {
                    upper.press(forDuration: 0, thenDragTo: lower, withVelocity: .slow, thenHoldForDuration: 0)
                }
                logFrames("\(orientation) after scrolling to switch")
                guard quietHours.isHittable else {
                    XCTFail("Quiet Hours switch was not reachable after rotating. \(app.debugDescription)")
                    return
                }
                XCTAssertEqual(quietHours.value as? String, "1")
                XCTAssertTrue(close.isHittable, app.debugDescription)
                continue
            }
            for (label, hour) in [("Starts", expectedStart), ("Ends", "07:00")] {
                let time = app.descendants(matching: .any).matching(
                    NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", label, hour)
                ).firstMatch
                XCTAssertTrue(time.exists, app.debugDescription)
            }
            // Rotation can keep the schedule in view while moving its switch above it.
            for _ in 0..<4 where !quietHours.isHittable {
                let start = footnote.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                let destination = start.withOffset(CGVector(dx: 0, dy: 90))
                start.press(forDuration: 0, thenDragTo: destination, withVelocity: .slow, thenHoldForDuration: 0)
            }
            XCTAssertTrue(quietHours.isHittable, app.debugDescription)
            XCTAssertEqual(quietHours.value as? String, "1")
            XCTAssertTrue(close.isHittable, app.debugDescription)
        }
        close.tap()
        if reopenSettings {
            let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheet)
            guard XCTWaiter.wait(for: [dismissed], timeout: 10) == .completed else {
                XCTFail("Settings did not close after rotation. \(app.debugDescription)")
                return
            }
            tapBarButtonWhenReachable(app, settings, "settings after rotation", opens: "settingsScreen")
            XCTAssertTrue(app.staticTexts["Display"].firstMatch.isHittable, app.debugDescription)
            XCTAssertTrue(close.isHittable, app.debugDescription)
            close.tap()
        }
    }

    private func assertHebrewBackupShortcut(launchArguments: [String] = [], rotateBackupSheet: Bool = false) {
        assertBackupShortcutReopensSettings(
            variant: "homeServerBackupHebrew", statusTitle: "אין חיבור למחשב בבית",
            downloadTitle: "הורדת גיבוי לטלפון", displayTitle: "תצוגה", closeTitle: "סגירה",
            launchArguments: launchArguments, rotateBackupSheet: rotateBackupSheet
        )
    }

    private func assertBackupShortcutReopensSettings(
        variant: String, statusTitle: String, downloadTitle: String, displayTitle: String, closeTitle: String,
        launchArguments: [String] = [], rotateBackupSheet: Bool = false,
        switchToHebrew: Bool = false, dismissLanguagePicker: Bool = false, relaunchAfterLanguageSwitch: Bool = false
    ) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", variant] + launchArguments
        if relaunchAfterLanguageSwitch { app.launchArguments += ["-uiTestSettingsID", UUID().uuidString] }
        app.launch()
        defer {
            if rotateBackupSheet { XCUIDevice.shared.orientation = .portrait }
        }

        let statusButtons = app.buttons.matching(identifier: "captionStatusButton")
        let status = statusButtons.firstMatch
        let sheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
        let downloadBackup = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", downloadTitle)).firstMatch

        func openBackupSettings() -> Bool {
            _ = showControlBarFreshly(app)
            guard status.waitForExistence(timeout: 10) else {
                XCTFail("The caption status action never appeared. \(app.debugDescription)")
                return false
            }
            XCTAssertEqual(statusButtons.count, 1)
            // On a compact phone, the status accessibility frame also covers the
            // detail beneath it. Tap the visible button title above that detail.
            let title = status.staticTexts[statusTitle].firstMatch
            guard title.waitForExistence(timeout: 5) else {
                XCTFail("The home computer status title never appeared. \(app.debugDescription)")
                return false
            }
            title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            guard sheet.waitForExistence(timeout: 10) else {
                XCTFail("The home computer status did not open Settings. \(app.debugDescription)")
                return false
            }
            let backupVisible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: downloadBackup)
            XCTAssertEqual(XCTWaiter.wait(for: [backupVisible], timeout: 10), .completed, app.debugDescription)

            return downloadBackup.isHittable
        }

        let captionText = variant == "homeServerBackupHebrew" ? "הכתובית נשארת על המסך." : "The caption stays on the screen."
        let caption = app.descendants(matching: .any).matching(identifier: "captionRow")
            .matching(NSPredicate(format: "label CONTAINS %@", captionText)).firstMatch
        XCTAssertTrue(caption.waitForExistence(timeout: 10))
        XCTAssertTrue(caption.isHittable)

        if switchToHebrew, !switchAppLanguageToHebrew(app) { return }
        if relaunchAfterLanguageSwitch {
            app.terminate()
            app.launch()
            _ = showControlBarFreshly(app)
            let settings = app.buttons.matching(identifier: "settingsButton")
                .matching(NSPredicate(format: "label == %@", "הגדרות")).firstMatch
            XCTAssertTrue(settings.waitForExistence(timeout: 10), app.debugDescription)
        }
        if dismissLanguagePicker {
            let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
            tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
            let language = scrollDownUntilVisible(
                app, identifier: "appLanguagePicker", maxSwipes: launchArguments.isEmpty ? 15 : 30
            )
            guard language.isHittable else {
                XCTFail("The app language picker was not reached. \(app.debugDescription)")
                return
            }
            language.tap()
            let otherLanguage = app.buttons[variant == "homeServerBackupHebrew" ? "English" : "עברית"].firstMatch
            guard otherLanguage.waitForExistence(timeout: 5) else {
                XCTFail("The app language picker did not open. \(app.debugDescription)")
                return
            }
            let back = app.navigationBars.buttons["BackButton"].firstMatch
            if back.exists, back.isHittable {
                back.tap()
            } else {
                // Compact menus dismiss with a tap outside the language choices.
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04)).tap()
            }
            let pickerDismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: otherLanguage)
            guard XCTWaiter.wait(for: [pickerDismissed], timeout: 5) == .completed else {
                XCTFail("The app language picker did not dismiss. \(app.debugDescription)")
                return
            }
            let close = app.buttons[closeTitle].firstMatch
            XCTAssertTrue(close.isHittable, app.debugDescription)
            close.tap()
        }

        guard openBackupSettings() else { return }

        let close = app.buttons[closeTitle].firstMatch
        if rotateBackupSheet {
            for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
                XCUIDevice.shared.orientation = orientation
                let expectedLandscape = orientation == .landscapeLeft
                let rotated = NSPredicate { _, _ in
                    let frame = app.windows.firstMatch.frame
                    return (frame.width > frame.height) == expectedLandscape && !frame.isEmpty
                }
                let expectation = XCTNSPredicateExpectation(predicate: rotated, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [expectation], timeout: 10), .completed)
                for _ in 0..<3 where !downloadBackup.isHittable { swipeUpAlongTheEdge(app) }
                XCTAssertTrue(downloadBackup.isHittable, app.debugDescription)
                XCTAssertTrue(close.isHittable)
            }
        }
        XCTAssertTrue(close.isHittable)
        close.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheet)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        XCTAssertTrue(caption.isHittable)
        XCTAssertEqual(statusButtons.count, 1)
        XCTAssertTrue(status.staticTexts[statusTitle].firstMatch.isHittable)
        let settingsButton = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        XCTAssertTrue(app.staticTexts[displayTitle].firstMatch.isHittable)
        XCTAssertFalse(downloadBackup.exists && downloadBackup.isHittable)
        if relaunchAfterLanguageSwitch {
            XCTAssertTrue(close.isHittable)
            close.tap()
            return
        }
        let quietHours = scrollDownUntilVisible(app, identifier: "quietHoursToggle")
        XCTAssertTrue(quietHours.exists && quietHours.isHittable, app.debugDescription)
        XCTAssertTrue(close.isHittable)
        close.tap()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheet)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed)
        guard openBackupSettings() else { return }
        XCTAssertTrue(close.isHittable)
        close.tap()
        let backupDismissed = NSPredicate(format: "exists == false")
        var dismissal = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: backupDismissed, object: sheet)], timeout: 5)
        if dismissal == .timedOut, close.isHittable, sheet.exists {
            // The first tap can stop the final backup scroll while the sheet is still moving.
            close.tap()
            dismissal = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: backupDismissed, object: sheet)], timeout: 5)
        }
        guard dismissal == .completed else {
            XCTFail("Backup Settings did not close. \(app.debugDescription)")
            return
        }
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        XCTAssertTrue(app.staticTexts[displayTitle].firstMatch.isHittable)
        XCTAssertTrue(close.isHittable)
        close.tap()
    }

    private func switchAppLanguageToHebrew(_ app: XCUIApplication) -> Bool {
        let sheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        let language = scrollDownUntilVisible(app, identifier: "appLanguagePicker")
        guard language.isHittable else {
            XCTFail("The app language picker was not reached. \(app.debugDescription)")
            return false
        }
        language.tap()
        let hebrew = app.buttons["עברית"].firstMatch
        guard hebrew.waitForExistence(timeout: 5) else {
            XCTFail("Hebrew was not offered in the app language picker. \(app.debugDescription)")
            return false
        }
        hebrew.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: sheet)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed, app.debugDescription)
        let localizedSettings = app.buttons.matching(identifier: "settingsButton")
            .matching(NSPredicate(format: "label == %@", "הגדרות")).firstMatch
        guard localizedSettings.waitForExistence(timeout: 5) else {
            XCTFail("The caption controls did not switch to Hebrew. \(app.debugDescription)")
            return false
        }
        return true
    }

    func testWrappedBackupStatusTitleAndDetailBothOpenSettings() {
        assertWrappedBackupStatusOpensSettings(
            variant: "homeServerBackup", statusTitle: "Can’t reach the home computer",
            detailPhrase: "Tap to add a backup on the phone", downloadTitle: "Download a backup to the phone",
            displayTitle: "Display", closeTitle: "Close"
        )
    }

    func testWrappedHebrewBackupStatusTitleAndDetailBothOpenSettings() {
        assertWrappedBackupStatusOpensSettings(
            variant: "homeServerBackupHebrew", statusTitle: "אין חיבור למחשב בבית",
            detailPhrase: "הקישו כדי להוסיף גיבוי בטלפון", downloadTitle: "הורדת גיבוי לטלפון",
            displayTitle: "תצוגה", closeTitle: "סגירה"
        )
    }

    private func assertWrappedBackupStatusOpensSettings(
        variant: String, statusTitle: String, detailPhrase: String, downloadTitle: String, displayTitle: String, closeTitle: String
    ) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", variant] + Self.largestText

        for tapTitle in [false, true] {
            app.launch()
            _ = showControlBarFreshly(app)
            let status = app.descendants(matching: .any)["captionStatusButton"].firstMatch
            let title = status.staticTexts[statusTitle].firstMatch
            let detail = app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS %@", detailPhrase)
            ).firstMatch
            let target = tapTitle ? title : detail
            guard target.waitForExistence(timeout: 10) else {
                XCTFail("The backup status touch target never appeared. \(app.debugDescription)")
                return
            }

            print("Backup status frame \(status.frame), title \(title.frame), detail \(detail.frame)")
            target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            let sheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
            guard sheet.waitForExistence(timeout: 10) else {
                XCTFail("The backup status touch did not open Settings. \(app.debugDescription)")
                return
            }
            let download = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", downloadTitle)).firstMatch
            let visible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: download)
            XCTAssertEqual(XCTWaiter.wait(for: [visible], timeout: 10), .completed, app.debugDescription)
            let close = app.buttons[closeTitle].firstMatch
            XCTAssertTrue(close.isHittable)
            close.tap()
            let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
            tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
            XCTAssertTrue(app.staticTexts[displayTitle].firstMatch.isHittable)
            XCTAssertTrue(close.isHittable)
            close.tap()
            app.terminate()
        }
    }

    func testInstalledPhoneBackupRetryDetailDoesNotOpenSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "homeServerBackupReady"] + Self.largestText
        app.launch()

        _ = showControlBarFreshly(app)
        let statusButtons = app.buttons.matching(identifier: "captionStatusButton")
        let status = statusButtons.firstMatch
        guard status.waitForExistence(timeout: 10) else {
            XCTFail("The Retry status action never appeared. \(app.debugDescription)")
            return
        }
        XCTAssertEqual(statusButtons.count, 1)
        XCTAssertEqual(status.label, "Can’t reach the home computer")
        let detail = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Tap to try again")).firstMatch
        guard detail.waitForExistence(timeout: 5) else {
            XCTFail("The installed-backup Retry detail never appeared. \(app.debugDescription)")
            return
        }
        detail.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let sheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
        XCTAssertFalse(sheet.waitForExistence(timeout: 3))
        XCTAssertEqual(statusButtons.count, 1)
        XCTAssertTrue(status.isHittable)
    }

    func testInstalledPhoneBackupDoesNotOfferAnotherDownload() {
        assertInstalledPhoneBackupIsReady()
    }

    func testInstalledPhoneBackupReadyLabelIsReachableAtAccessibilityTextSize() {
        assertInstalledPhoneBackupIsReady(launchArguments: Self.largestText)
    }

    func testHebrewInstalledPhoneBackupDoesNotOfferAnotherDownload() {
        assertInstalledPhoneBackupIsReady(hebrew: true)
    }

    func testHebrewInstalledPhoneBackupReadyLabelIsReachableAtAccessibilityTextSize() {
        assertInstalledPhoneBackupIsReady(launchArguments: Self.largestText, hebrew: true)
    }

    func testHebrewInstalledBackupRemainsReadyAfterReturningToTheApp() {
        assertInstalledPhoneBackupIsReady(hebrew: true, backgroundApp: true)
    }

    func testInstalledBackupStaysReadyAfterChangingAppLanguage() {
        assertInstalledPhoneBackupIsReady(hebrew: true, switchToHebrew: true)
    }

    private func assertInstalledPhoneBackupIsReady(
        launchArguments: [String] = [], hebrew: Bool = false, backgroundApp: Bool = false, switchToHebrew: Bool = false
    ) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", hebrew && !switchToHebrew ? "homeServerBackupReadyHebrew" : "homeServerBackupReady"] + launchArguments
        app.launch()

        _ = showControlBarFreshly(app)
        let status = app.descendants(matching: .any)["captionStatusButton"].firstMatch
        let title = status.staticTexts[hebrew && !switchToHebrew ? "אין חיבור למחשב בבית" : "Can’t reach the home computer"].firstMatch
        guard title.waitForExistence(timeout: 10) else {
            XCTFail("The offline home computer status never appeared. \(app.debugDescription)")
            return
        }
        title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let sheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
        XCTAssertFalse(sheet.waitForExistence(timeout: 3))

        if switchToHebrew, !switchAppLanguageToHebrew(app) { return }
        guard reachBackupInOrdinarySettings(app, maxSwipes: launchArguments.isEmpty ? 15 : 45, hebrew: hebrew) else { return }
        let ready = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", hebrew ? "הגיבוי בטלפון מוכן" : "Backup on the phone is ready")
        ).firstMatch
        for _ in 0..<3 where !ready.isHittable { swipeUpAlongTheEdge(app) }
        XCTAssertTrue(ready.exists && ready.isHittable, app.debugDescription)
        if backgroundApp {
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
            app.activate()
            XCTAssertTrue(ready.waitForExistence(timeout: 10) && ready.isHittable, app.debugDescription)
        }
        let download = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", hebrew ? "הורדת גיבוי לטלפון" : "Download a backup to the phone"))
        XCTAssertEqual(download.count, 0)
        let close = app.buttons[hebrew ? "סגירה" : "Close"].firstMatch
        XCTAssertTrue(close.isHittable)
        close.tap()
        if backgroundApp {
            let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
            tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
            XCTAssertTrue(app.staticTexts[hebrew ? "תצוגה" : "Display"].firstMatch.isHittable, app.debugDescription)
            XCTAssertTrue(close.isHittable)
            close.tap()
        }
    }

    func testMissingPhoneBackupOffersDownloadInOrdinarySettings() {
        assertMissingPhoneBackupOffersDownload()
    }

    func testMissingPhoneBackupDownloadIsReachableAtAccessibilityTextSize() {
        assertMissingPhoneBackupOffersDownload(launchArguments: Self.largestText)
    }

    func testHebrewMissingPhoneBackupDownloadIsReachableAtAccessibilityTextSize() {
        assertMissingPhoneBackupOffersDownload(launchArguments: Self.largestText, hebrew: true)
    }

    func testSwitchingToOnDeviceCaptionsRemovesTheHomeComputerBackupOffer() {
        assertSwitchingToOnDeviceCaptions()
    }

    func testOrdinarySettingsReopensAtDisplayAfterSwitchingToOnDeviceCaptionsFromBackupShortcut() {
        assertSwitchingToOnDeviceCaptions(openBackupShortcut: true)
    }

    func testSwitchingBackToHomeComputerRestoresTheBackupOffer() {
        assertSwitchingToOnDeviceCaptions(switchBackToHomeComputer: true)
    }

    func testSwitchingBackToHomeComputerKeepsInstalledBackupReady() {
        assertSwitchingToOnDeviceCaptions(switchBackToHomeComputer: true, installedBackup: true)
    }

    func testBackupOfferRemainsHiddenAfterRelaunchingWithOnDeviceCaptions() {
        assertSwitchingToOnDeviceCaptions(relaunchAfterSwitch: true)
    }

    func testHomeComputerBackupOfferReturnsAfterSwitchingBackAndRelaunching() {
        assertSwitchingToOnDeviceCaptions(switchBackToHomeComputer: true, relaunchAfterSwitch: true)
    }

    func testOnDeviceModelIsReachableAfterSwitchingAtAccessibilityTextSize() {
        assertSwitchingToOnDeviceCaptions(launchArguments: Self.largestText)
    }

    private func assertSwitchingToOnDeviceCaptions(
        openBackupShortcut: Bool = false, switchBackToHomeComputer: Bool = false,
        installedBackup: Bool = false, relaunchAfterSwitch: Bool = false,
        launchArguments: [String] = []
    ) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", installedBackup ? "homeServerBackupReady" : "homeServerBackup"] + launchArguments
        let maxSwipes = launchArguments.isEmpty ? 15 : 45
        if relaunchAfterSwitch { app.launchArguments += ["-uiTestSettingsID", UUID().uuidString] }
        app.launch()
        if openBackupShortcut {
            _ = showControlBarFreshly(app)
            let status = app.descendants(matching: .any)["captionStatusButton"].firstMatch
            let title = status.staticTexts["Can’t reach the home computer"].firstMatch
            guard title.waitForExistence(timeout: 10) else {
                XCTFail("The backup shortcut did not appear. \(app.debugDescription)")
                return
            }
            title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].firstMatch.waitForExistence(timeout: 10))
        } else {
            guard reachBackupInOrdinarySettings(app, maxSwipes: maxSwipes) else { return }
        }

        let download = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Download a backup to the phone")).firstMatch
        let ready = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "Backup on the phone is ready")
        ).firstMatch
        let backup = installedBackup ? ready : download
        for _ in 0..<3 where !backup.isHittable { swipeUpAlongTheEdge(app) }
        XCTAssertTrue(backup.isHittable, app.debugDescription)
        if installedBackup { XCTAssertFalse(download.exists, app.debugDescription) }

        let close = app.buttons["Close"].firstMatch
        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        close.tap()
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")

        let whisper = scrollDownUntilVisible(app, identifier: "Whisper (on device)", type: .staticText, maxSwipes: maxSwipes)
        guard whisper.isHittable else {
            XCTFail("The on-device engine choice was not reached. \(app.debugDescription)")
            return
        }
        whisper.tap()
        let model = scrollDownUntilVisible(app, identifier: "modelManagerRow", maxSwipes: launchArguments.isEmpty ? 6 : 15)
        guard model.isHittable else {
            XCTFail("The on-device model row did not replace the Home computer settings. \(app.debugDescription)")
            return
        }

        close.tap()
        if relaunchAfterSwitch, !switchBackToHomeComputer {
            app.terminate()
            app.launch()
        }
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        if openBackupShortcut {
            XCTAssertTrue(app.staticTexts["Display"].firstMatch.isHittable, app.debugDescription)
            XCTAssertFalse(download.isHittable)
        }
        let reopenedModel = scrollDownUntilVisible(app, identifier: "modelManagerRow", maxSwipes: maxSwipes)
        XCTAssertTrue(reopenedModel.isHittable, app.debugDescription)
        XCTAssertFalse(download.exists, app.debugDescription)
        if installedBackup { XCTAssertFalse(ready.exists, app.debugDescription) }
        XCTAssertTrue(close.isHittable)
        close.tap()
        if switchBackToHomeComputer {
            tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
            let homeComputer = scrollDownUntilVisible(app, identifier: "Home computer", type: .staticText)
            guard homeComputer.isHittable else {
                XCTFail("The Home computer engine choice was not reached. \(app.debugDescription)")
                return
            }
            homeComputer.tap()
            let code = scrollDownUntilVisible(app, identifier: "The pairing code from the computer", type: .secureTextField)
            XCTAssertTrue(code.isHittable, app.debugDescription)
            if relaunchAfterSwitch {
                close.tap()
                app.terminate()
                app.launch()
                guard reachBackupInOrdinarySettings(app, maxSwipes: maxSwipes) else { return }
                XCTAssertEqual(code.value as? String, code.placeholderValue)
            }
            for _ in 0..<3 where !backup.isHittable { swipeUpAlongTheEdge(app) }
            XCTAssertTrue(backup.isHittable, app.debugDescription)
            if installedBackup { XCTAssertFalse(download.exists, app.debugDescription) }
            XCTAssertTrue(close.isHittable)
            close.tap()
        }
    }

    func testMissingPhoneBackupRemainsReachableAfterReturningToTheApp() {
        assertMissingPhoneBackupOffersDownload(launchArguments: Self.largestText, backgroundApp: true)
    }

    private func assertMissingPhoneBackupOffersDownload(
        launchArguments: [String] = [], hebrew: Bool = false, backgroundApp: Bool = false
    ) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", hebrew ? "homeServerBackupHebrew" : "homeServerBackup"] + launchArguments
        app.launch()
        guard reachBackupInOrdinarySettings(app, maxSwipes: launchArguments.isEmpty ? 15 : 45, hebrew: hebrew) else { return }

        let download = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", hebrew ? "הורדת גיבוי לטלפון" : "Download a backup to the phone")).firstMatch
        for _ in 0..<3 where !download.isHittable { swipeUpAlongTheEdge(app) }
        XCTAssertTrue(download.exists && download.isHittable, app.debugDescription)
        if backgroundApp {
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
            app.activate()
            XCTAssertTrue(download.waitForExistence(timeout: 10) && download.isHittable, app.debugDescription)
        }
        let ready = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", hebrew ? "הגיבוי בטלפון מוכן" : "Backup on the phone is ready")
        )
        XCTAssertEqual(ready.count, 0)
        let close = app.buttons[hebrew ? "סגירה" : "Close"].firstMatch
        XCTAssertTrue(close.isHittable)
        close.tap()
        if backgroundApp {
            let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
            tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
            XCTAssertTrue(app.staticTexts["Display"].firstMatch.isHittable, app.debugDescription)
            XCTAssertFalse(download.isHittable)
            XCTAssertTrue(close.isHittable)
            close.tap()
        }
    }

    private func reachBackupInOrdinarySettings(_ app: XCUIApplication, maxSwipes: Int, hebrew: Bool = false) -> Bool {
        let settings = app.descendants(matching: .any)["settingsButton"].firstMatch
        tapBarButtonWhenReachable(app, settings, "settings", opens: "settingsScreen")
        let code = scrollDownUntilVisible(
            app, identifier: hebrew ? "קוד הצימוד מהמחשב" : "The pairing code from the computer",
            type: .secureTextField, maxSwipes: maxSwipes
        )
        guard code.exists && code.isHittable else {
            XCTFail("The home computer pairing code field was not reached. \(app.debugDescription)")
            return false
        }
        return true
    }

    /// A banner sits above the captions and pushes them down: drawn over
    /// them, a banner's words and the lines' words ran into each other.
    func testCaptionScreenBannerSitsAboveTheCaptions() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "banner"]
        app.launch()

        let transcript = app.descendants(matching: .any)["transcriptScroll"]
        XCTAssertTrue(transcript.waitForExistence(timeout: 10), "banner: the transcript never appeared")
        let banner = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Saving on the phone failed")).firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 10), "banner: the saving-failed banner never appeared")
        capture(app, name: "caption-screen-banner")

        let captions = app.scrollViews.containing(.any, identifier: "transcriptScroll").firstMatch
        let window = app.windows.firstMatch.frame
        // The banners sit in a strip of their own that scrolls when they
        // are taller than it: the strip, not a banner cut off inside it,
        // must end where the captions begin.
        let strip = app.scrollViews.containing(NSPredicate(format: "label BEGINSWITH %@", "Saving on the phone failed")).firstMatch
        XCTAssertTrue(strip.exists, "banner: the banner is not in its strip")
        XCTAssertLessThan(banner.frame.minY, captions.frame.minY, "banner: the banner starts below the top of the captions (banner \(banner.frame), captions \(captions.frame))")
        XCTAssertLessThanOrEqual(strip.frame.maxY, captions.frame.minY + 1, "banner: the banner covers the captions (strip \(strip.frame), banner \(banner.frame), captions \(captions.frame))")
        XCTAssertGreaterThan(captions.frame.height, window.height * 0.3, "banner: the banner left the captions too little room (\(captions.frame))")
    }

    /// A tap on a warning's words is the tap that brings the hidden buttons
    /// back, so it leaves the warning up; only its own close button puts it
    /// away. The whole card used to be a close button, and the saving
    /// warning was gone before the helper it names had seen it.
    func testWarningCardStaysUpUntilItsCloseButton() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "banner"]
        app.launch()

        let card = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Saving on the phone failed")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "warning card: the saving-failed warning never appeared")
        let close = app.buttons["savingTroubleClose"]
        XCTAssertTrue(close.exists, "warning card: no close button")
        XCTAssertEqual(close.label, "Close", "warning card: the close button says \(close.label)")
        XCTAssertGreaterThanOrEqual(close.frame.width, 44, "warning card: the close button is \(close.frame.width) points wide")

        card.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(card.exists, "warning card: a tap on its words put it away")
        capture(app, name: "warning-card-after-tap")

        close.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5), "warning card: the close button left it there")
    }

    /// A doorbell heard while the app was away: back on the screen, it is
    /// there with the time it was heard, above the captions, until closed.
    func testSoundHeardWhileAwayShowsOnReturn() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "awaySound"]
        app.launch()

        let transcript = app.descendants(matching: .any)["transcriptScroll"]
        XCTAssertTrue(transcript.waitForExistence(timeout: 10), "away sound: the transcript never appeared")
        let banner = app.descendants(matching: .any)["awaySoundBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 10), "away sound: the banner never appeared")
        XCTAssertTrue(banner.label.hasPrefix("Doorbell. Heard at "), "away sound: the banner says \(banner.label)")
        Thread.sleep(forTimeInterval: 10)
        XCTAssertTrue(banner.exists, "away sound: the banner went by itself, like a sound heard just now")
        capture(app, name: "away-sound")

        let captions = app.scrollViews.containing(.any, identifier: "transcriptScroll").firstMatch
        XCTAssertLessThanOrEqual(banner.frame.maxY, captions.frame.minY + 1, "away sound: the banner covers the captions (banner \(banner.frame), captions \(captions.frame))")
        banner.tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 5), "away sound: closing it left it there")
    }

    private func fixWordSheet(variant: String, name: String, lineText: String, menuTitle: String, saveTitle: String, hintField: String, wordButton: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", variant]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 10), "\(name): the captions never appeared")
        let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", lineText)).firstMatch
        if !line.waitForExistence(timeout: 10) { print("TREE-DUMP", app.debugDescription) }
        XCTAssertTrue(line.exists, "\(name): the finished line never appeared")
        let menuItem = app.buttons[menuTitle]
        // The full runs on the iPhone SE and the Duo (46317909459,
        // 46317911936) tapped the menu's item and the menu stayed, no
        // sheet; the same test alone passed (46317914229). A menu left
        // standing is closed and the hold made again, and the screen as it
        // was goes to the pictures.
        var opened = false
        for attempt in 0..<3 where !opened {
            line.press(forDuration: 1.2)
            XCTAssertTrue(menuItem.waitForExistence(timeout: 10), "\(name): the hold menu has no \(menuTitle)")
            menuItem.tap()
            if app.buttons[saveTitle].waitForExistence(timeout: 6) {
                opened = true
            } else {
                capture(app, name: "debug-\(name)-menu-item-did-nothing-\(attempt)")
                print("FIX-WORD-MENU-STUCK \(name) attempt \(attempt): \(app.debugDescription)")
                if menuItem.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap() }
                Thread.sleep(forTimeInterval: 1)
            }
        }
        XCTAssertTrue(app.buttons[saveTitle].exists, "\(name): the sheet has no \(saveTitle) button")
        XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 5), "\(name): the sheet has no every-time switch")
        XCTAssertTrue(app.textFields[hintField].exists, "\(name): the sheet has no \(hintField) field")
        let word = app.buttons.matching(NSPredicate(format: "label == %@", wordButton)).firstMatch
        if !word.waitForExistence(timeout: 5) { print("TREE-DUMP", app.debugDescription) }
        XCTAssertTrue(word.exists, "\(name): no word button reads exactly \(wordButton), without the punctuation after it")
        // The sheet slides up as it appears, so its size is read once it
        // stops moving. Settled, a 44-point word still read 42.25 by 75.86
        // (79 by 44 drawn at 386/402): iOS 26 draws the sheet at its
        // seven-tenths height floating inside the screen's edges, scaled
        // down, so the target is checked where the finger lands, again once
        // the keyboard has moved the sheet.
        settle(word)
        print("FIX-WORD-FRAMES \(name) open: word \(word.frame), save \(app.buttons[saveTitle].frame)")
        XCTAssertGreaterThanOrEqual(word.frame.height, 44, "\(name): the word button is \(word.frame.height) pt tall, under the 44-point touch target (\(word.frame))")
        XCTAssertGreaterThanOrEqual(word.frame.width, 44, "\(name): the word button is \(word.frame.width) pt wide, under the 44-point touch target (\(word.frame))")
        word.tap()
        Thread.sleep(forTimeInterval: 0.5)
        settle(word)
        print("FIX-WORD-FRAMES \(name) typing: word \(word.frame), save \(app.buttons[saveTitle].frame)")
        XCTAssertGreaterThanOrEqual(word.frame.height, 44, "\(name): with the keyboard up the word button is \(word.frame.height) pt tall, under the 44-point touch target (\(word.frame))")
        capture(app, name: name)
    }

    private func settle(_ element: XCUIElement) {
        var settled = element.frame
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.25)
            let now = element.frame
            if now == settled { break }
            settled = now
        }
    }

    func testFixWordSheetHebrew() throws {
        try fixWordSheet(variant: "hebrewDefault", name: "fix-word-sheet-hebrew", lineText: "בוקר טוב", menuTitle: "תיקון מילה", saveTitle: "שמירה", hintField: "או הקלידו את המילה השגויה", wordButton: "בוקר")
    }

    func testFixWordSheetEnglish() throws {
        try fixWordSheet(variant: "galleryDark", name: "fix-word-sheet-english", lineText: "Good morning", menuTitle: "Fix a word", saveTitle: "Save", hintField: "Or type the wrong word", wordButton: "morning")
    }

    func testWordFixesSettingsHebrew() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "wordFixes"]
        app.launch()
        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "word fixes: the settings button never appeared")
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "word fixes: settings never appeared")
        let row = scrollDownUntilVisible(app, identifier: "vocabularyRow")
        XCTAssertTrue(row.exists, "word fixes: the names and words row never appeared")
        bringOffBottomEdge(app, row)
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["vocabularyScreen"].waitForExistence(timeout: 10), "word fixes: the names and words screen never appeared")
        let fix = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "דנה אברמי")).firstMatch
        var swipes = 0
        while !fix.isHittable, swipes < 10 {
            swipeUpAlongTheEdge(app)
            swipes += 1
        }
        if !fix.isHittable { print("TREE-DUMP", app.debugDescription) }
        XCTAssertTrue(fix.isHittable, "word fixes: the saved fix is not on screen")
        XCTAssertTrue(app.buttons["הוספת תיקון"].exists, "word fixes: the add-fix button is missing")
        capture(app, name: "word-fixes-settings-hebrew")
    }

    private func modelFitCard(variant: String, name: String, switchTitle: String, notNowTitle: String, lightName: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", variant]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 10), "\(name): the captions never appeared")
        let switchButton = app.descendants(matching: .any)["modelFitOfferSwitch"]
        if !switchButton.waitForExistence(timeout: 10) { print("TREE-DUMP", app.debugDescription) }
        XCTAssertTrue(switchButton.exists, "\(name): the lighter-model card has no Switch button")
        XCTAssertTrue(app.descendants(matching: .any)["modelFitOfferNotNow"].exists, "\(name): the lighter-model card has no Not now button")
        XCTAssertEqual(switchButton.label, switchTitle, "\(name): the Switch button is labelled wrongly")
        XCTAssertEqual(app.descendants(matching: .any)["modelFitOfferNotNow"].label, notNowTitle, "\(name): the Not now button is labelled wrongly")
        let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", lightName)).firstMatch
        XCTAssertTrue(text.exists, "\(name): the card does not name the lighter model \(lightName)")
        capture(app, name: name)
    }

    func testModelFitCardHebrew() throws {
        try modelFitCard(variant: "modelFit", name: "model-fit-card-hebrew", switchTitle: "החלפה", notNowTitle: "לא עכשיו", lightName: "קטן")
    }

    func testModelFitCardEnglish() throws {
        try modelFitCard(variant: "modelFitEnglish", name: "model-fit-card-english", switchTitle: "Switch", notNowTitle: "Not now", lightName: "Small")
    }

    func testHebrewDefault() throws {
        try run(variant: "hebrewDefault", name: "hebrew-default")
    }

    func testHebrewLargeText() throws {
        try run(variant: "hebrewLargeText", name: "hebrew-large-text")
    }

    func testHebrewLightTheme() throws {
        try run(variant: "hebrewLightTheme", name: "hebrew-light-theme")
    }

    func testEnglish() throws {
        try run(variant: "english", name: "english")
    }

    /// iOS ended Ozen in the night while it was listening; the next launch
    /// says so once. A killed app is simulated by a record left in the
    /// phone's storage (see `-uiTestListeningCut` in `ScreenshotFixtures`),
    /// five hours old. Launching again without it finds nothing to say.
    func testListeningCutIsToldOnceAfterTheAppWasEnded() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "english", "-uiTestListeningCut"]
        app.launch()

        let text = app.staticTexts["listeningCutText"]
        XCTAssertTrue(text.waitForExistence(timeout: 15), "no listening-cut card after launching with a leftover record")
        XCTAssertTrue(text.label.contains("Listening stopped at about"), "card text was: \(text.label)")
        XCTAssertTrue(text.label.contains("5 hours"), "card text was: \(text.label)")
        XCTAssertTrue(text.label.contains("No alerts could come through during that time."), "card text was: \(text.label)")
        capture(app, name: "listening-cut-card")

        let ok = app.buttons["listeningCutDismiss"]
        XCTAssertTrue(ok.exists, "the card has no OK button")
        ok.tap()
        XCTAssertTrue(text.waitForNonExistence(timeout: 5), "the card stayed after OK")

        app.terminate()
        let again = XCUIApplication()
        again.launchArguments = ["-uiTestScreenshots", "english"]
        again.launch()
        XCTAssertTrue(again.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 15), "the caption screen never appeared")
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(again.staticTexts["listeningCutText"].exists, "the card came back after it was dismissed")
    }

    /// Past the screen's line limit, a line she scrolled back to must hold
    /// still while new ones arrive: each new one used to take the top line
    /// away, moving everything she read up a row.
    func testReadingBackHoldsStillWhileLinesArrive() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "readingBack"]
        app.launch()
        let transcript = app.descendants(matching: .any)["transcriptScroll"]
        XCTAssertTrue(transcript.waitForExistence(timeout: 10), "the transcript never appeared")
        Thread.sleep(forTimeInterval: 2)
        // New lines keep the captions following the newest one; a swipe
        // made just as one arrived could leave them following.
        let jump = app.buttons.matching(NSPredicate(format: "label CONTAINS 'new line' OR label CONTAINS 'To the last line'")).firstMatch
        // A drag on the lines: the transcript's own element is all of
        // them, most off screen, and a swipe at its middle left the
        // captions following on an iPhone SE and the Duo (runs
        // 46261694507, 46254711127).
        let captions = app.scrollViews.containing(.any, identifier: "transcriptScroll").firstMatch
        for drag in 0..<4 where !jump.exists {
            let from = captions.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            from.press(forDuration: 0.05, thenDragTo: captions.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)), withVelocity: .fast, thenHoldForDuration: 0)
            if !jump.waitForExistence(timeout: 2) { capture(app.screenshot(), name: "debug-reading-back-still-following-\(drag)") }
        }
        XCTAssertTrue(jump.exists, "scrolling up never stopped the captions following the newest line")
        // The swipe's glide comes to rest.
        Thread.sleep(forTimeInterval: 1.5)
        let lines = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'of a long evening'"))
        let screen = transcript.frame
        guard let read = lines.allElementsBoundByIndex.first(where: { $0.frame.minY > screen.minY + screen.height * 0.3 && $0.frame.maxY < screen.minY + screen.height * 0.6 }) else {
            XCTFail("no line in the middle of the screen after scrolling up")
            return
        }
        let label = read.label
        let before = read.frame.minY
        capture(app, name: "reading-back-before")
        // Two or three lines arrive meanwhile: each used to move it up a row.
        Thread.sleep(forTimeInterval: 1.2)
        let same = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
        capture(app, name: "reading-back-after")
        XCTAssertTrue(same.exists, "the line read (\(label)) went off the screen")
        XCTAssertEqual(same.frame.minY, before, accuracy: 2, "the line read (\(label)) moved from \(before) to \(same.frame.minY)")
    }

    /// The bar slides away and comes back: the newest line must end above
    /// it, not under it, in portrait and turned at the largest text size.
    func testNewestLineClearsTheBarWhenItComesBack() throws {
        let configs: [(name: String, category: String?, landscape: Bool)] = [
            ("portrait", nil, false),
            ("landscape-accessibility-text", "UICTContentSizeCategoryAccessibilityXXXL", true),
        ]
        for config in configs {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestScreenshots", "hebrewLargeText"] + (config.category.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
            app.launch()
            if config.landscape { XCUIDevice.shared.orientation = .landscapeLeft }

            let transcript = app.descendants(matching: .any)["transcriptScroll"]
            XCTAssertTrue(transcript.waitForExistence(timeout: 10), "\(config.name): the transcript never appeared")
            let reveal = app.descendants(matching: .any)["showControlsButton"]
            XCTAssertTrue(reveal.waitForExistence(timeout: 20), "\(config.name): the control bar never auto-hid")
            let settings = app.descendants(matching: .any)["settingsButton"]
            for _ in 0..<20 {
                if settings.isHittable { break }
                if reveal.exists, reveal.isHittable { reveal.tap() }
                Thread.sleep(forTimeInterval: 0.3)
            }
            XCTAssertTrue(settings.isHittable, "\(config.name): the bar never came back")
            // The slide and the scroll back to the newest line both animate.
            Thread.sleep(forTimeInterval: 1.5)
            let rows = app.descendants(matching: .any).matching(identifier: "captionRow").allElementsBoundByIndex
            guard let last = rows.first(where: { $0.label.contains("עוד לא ברור לי אם") }) else {
                XCTFail("\(config.name): the newest caption row is not on the screen")
                return
            }
            capture(XCUIScreen.main.screenshot(), name: "newest-line-\(config.name)")
            XCTAssertTrue(settings.isHittable, "\(config.name): the bar went away again before the check")
            XCTAssertLessThanOrEqual(last.frame.maxY, settings.frame.minY + 1, "\(config.name): the newest line (\(last.frame)) is under the bar (settings button \(settings.frame))")
            XCUIDevice.shared.orientation = .portrait
            app.terminate()
        }
    }

    /// The Dynamic Island while captions run and she has gone to another
    /// app: beside the camera, then held open. It belongs to the system,
    /// not to the app's window, so only the device's screenshot shows it.
    func testDynamicIsland() throws {
        for (variant, name) in [("galleryDark", "english"), ("hebrewDefault", "hebrew")] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestScreenshots", variant]
            app.launch()
            let transcript = app.descendants(matching: .any)["transcriptScroll"]
            XCTAssertTrue(transcript.waitForExistence(timeout: 10), "\(name): the transcript never appeared")
            // The seeded captions count as running, so the app starts its
            // Live Activity once it is in front.
            Thread.sleep(forTimeInterval: 2)
            XCUIDevice.shared.press(.home)
            // At 3 seconds one run caught the island before its contents
            // had faded in: an empty black pill.
            Thread.sleep(forTimeInterval: 6)
            capture(XCUIScreen.main.screenshot(), name: "dynamic-island-\(name)-compact")
            let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.035)).press(forDuration: 1.2)
            Thread.sleep(forTimeInterval: 1.5)
            capture(XCUIScreen.main.screenshot(), name: "dynamic-island-\(name)-expanded")
            app.terminate()
        }
    }

    /// The App Store's pictures, one set per store language: the captions
    /// dark and light, a typed reply and the same reply in big letters, and
    /// the sound alerts. Run on the 6.9-inch iPhone and the 13-inch iPad,
    /// the two sizes the store asks for.
    func testAppStoreEnglish() throws {
        storeScreenshots(prefix: "store-en", dark: "galleryDark", light: "galleryLight", reply: "Could you say that again, a bit slower?", settingsTitle: "Settings")
    }

    func testAppStoreHebrew() throws {
        storeScreenshots(prefix: "store-he", dark: "hebrewDefault", light: "hebrewGalleryLight", reply: "אפשר לחזור על זה, קצת יותר לאט?", settingsTitle: "הגדרות")
    }

    private func storeScreenshots(prefix: String, dark: String, light: String, reply: String, settingsTitle: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", dark]
        app.launch()
        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "\(prefix): the caption screen never appeared")
        capture(app, name: "\(prefix)-1-captions")

        // While captions run the bar slides away after a few seconds, and
        // the reply button was then below the screen's edge (a 6.9-inch
        // iPhone in Hebrew, a 13-inch iPad in English); a tap while the bar
        // was still sliding back in missed it too (the iPad in Hebrew).
        let typeToSpeakButton = app.descendants(matching: .any)["typeToSpeakButton"]
        XCTAssertTrue(typeToSpeakButton.waitForExistence(timeout: 10), "\(prefix): the reply button never appeared")
        tapBarButtonWhenReachable(app, typeToSpeakButton, prefix, opens: "typeToSpeakScreen")
        XCTAssertTrue(app.descendants(matching: .any)["typeToSpeakScreen"].waitForExistence(timeout: 10), "\(prefix): the reply screen never appeared")
        app.textFields.firstMatch.typeText(reply)
        // A fresh simulator's keyboard covers its lower half with a
        // one-time "slide to type" tip the first time it opens.
        let keyboardTip = app.buttons["Continue"]
        if keyboardTip.waitForExistence(timeout: 2) {
            keyboardTip.tap()
        }
        capture(app, name: "\(prefix)-3-reply")
        let bigTextButton = app.descendants(matching: .any)["bigTextButton"]
        XCTAssertTrue(bigTextButton.waitForExistence(timeout: 10), "\(prefix): the big letters button never appeared")
        bigTextButton.tap()
        XCTAssertTrue(app.descendants(matching: .any)["bigTextScreen"].waitForExistence(timeout: 10), "\(prefix): big letters never appeared")
        capture(app, name: "\(prefix)-4-big-letters")
        app.terminate()

        app.launch()
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "\(prefix): the caption screen never came back")
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "\(prefix): settings never appeared")
        openSettingsRow(app, rowIdentifier: "soundAlertsRow", screenIdentifier: "soundAlertsScreen", captureName: "\(prefix)-5-sound-alerts", back: settingsTitle)
        app.terminate()

        app.launchArguments = ["-uiTestScreenshots", light]
        app.launch()
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "\(prefix): the light caption screen never appeared")
        capture(app, name: "\(prefix)-2-light")
    }

    /// A phone turned on its side was never in a screenshot (#261). On a
    /// 375-point iPhone 13 mini that leaves the captions and the bar 375
    /// points of height between them, at the largest text size too.
    func testCaptionScreenLandscape() throws {
        let sizes: [(category: String?, name: String)] = [
            (nil, "landscape"),
            ("UICTContentSizeCategoryAccessibilityXXXL", "landscape-accessibility-text"),
        ]
        for size in sizes {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestScreenshots", "hebrewDefault"] + (size.category.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
            app.launch()
            XCUIDevice.shared.orientation = .landscapeLeft

            let transcript = app.descendants(matching: .any)["transcriptScroll"]
            XCTAssertTrue(transcript.waitForExistence(timeout: 10), "\(size.name): the transcript never appeared")
            let settings = app.descendants(matching: .any)["settingsButton"]
            let reveal = app.descendants(matching: .any)["showControlsButton"]
            // The turn and the bar sliding up both animate; a bar that came
            // up near the end of its five idle seconds was hiding again by
            // the picture (iPhone SE, run 46302215293), so it is brought
            // back until it is still up after the wait.
            for _ in 0..<4 {
                for _ in 0..<20 {
                    if settings.isHittable { break }
                    if reveal.exists, reveal.isHittable { reveal.tap() }
                    Thread.sleep(forTimeInterval: 0.25)
                }
                Thread.sleep(forTimeInterval: 0.5)
                if settings.isHittable { break }
            }
            // Hittable while still sliding up: the buttons then ran 4
            // points past the screen's bottom edge (iPhone, run
            // 46760245312). Measured once the bar rests.
            var barFrame = settings.frame
            for _ in 0..<20 {
                Thread.sleep(forTimeInterval: 0.25)
                if !settings.isHittable, reveal.exists, reveal.isHittable { reveal.tap() }
                let now = settings.frame
                if now == barFrame, now.maxY <= app.windows.firstMatch.frame.maxY + 1 { break }
                barFrame = now
            }
            // The app's own screenshot, turned, kept a portrait-shaped slice
            // of the screen (run 37720563770); the device's has all of it.
            capture(XCUIScreen.main.screenshot(), name: "\(size.name)-controls-visible")
            let screen = app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1)
            for identifier in ["settingsButton", "micPickerButton"] {
                let frame = app.descendants(matching: .any)[identifier].firstMatch.frame
                XCTAssertTrue(screen.contains(frame), "\(size.name): \(identifier) runs off the screen (\(frame) in \(screen))")
            }
            // The transcript's content scrolls up and down past the edges
            // by design; only its width has to fit.
            let transcriptFrame = transcript.frame
            XCTAssertTrue(transcriptFrame.minX >= screen.minX && transcriptFrame.maxX <= screen.maxX, "\(size.name): the transcript runs off the side (\(transcriptFrame) in \(screen))")
            XCUIDevice.shared.orientation = .portrait
            app.terminate()
        }
    }

    /// A foldable phone changes the screen's shape in the middle of a
    /// session, and the simulator cannot fold one mid-run: turning the
    /// phone is the nearest change of shape it can drive. The lines, the
    /// buttons and Settings must all still be there and on the screen
    /// after each change, as on the 5.4-inch outer screen.
    func testCaptionScreenKeepsItsLinesWhenTheScreenChangesShape() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "galleryDark"]
        app.launch()
        let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Good morning")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 10), "fold: the first line never appeared")
        let settings = app.descendants(matching: .any)["settingsButton"]
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait, .landscapeRight, .portrait] {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: 1)
            XCTAssertTrue(line.exists, "fold: the first line was lost turning to \(orientation.rawValue)")
            XCTAssertTrue(showControlBarFreshly(app), "fold: the buttons cannot be reached after turning to \(orientation.rawValue)")
            let screen = app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1)
            for identifier in ["settingsButton", "micPickerButton"] {
                let frame = app.descendants(matching: .any)[identifier].firstMatch.frame
                XCTAssertTrue(screen.contains(frame), "fold: \(identifier) runs off the screen after turning to \(orientation.rawValue) (\(frame) in \(screen))")
            }
        }
        XCTAssertTrue(showControlBarFreshly(app), "fold: the buttons cannot be reached to open Settings")
        settings.tap()
        let sheet = app.descendants(matching: .any)["settingsScreen"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 10), "fold: Settings never opened")
        let screen = app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1)
        XCTAssertTrue(sheet.frame.minX >= screen.minX && sheet.frame.maxX <= screen.maxX, "fold: Settings run off the side (\(sheet.frame) in \(screen))")
        capture(app, name: "fold-settings")
    }

    /// Turning the screen brings the control bar up for a moment, and it
    /// then hides itself again on its idle timer (the iPad, runs
    /// 47291663963, 47301045823): a check that reads the bar's buttons one
    /// after the other can land as it slides away. Waiting for it to hide,
    /// then bringing it back with the reveal button, starts its five idle
    /// seconds at a known moment, as a person's tap does.
    private func showControlBarFreshly(_ app: XCUIApplication) -> Bool {
        let settings = app.descendants(matching: .any)["settingsButton"]
        let reveal = app.descendants(matching: .any)["showControlsButton"]
        for _ in 0..<40 where !reveal.exists { Thread.sleep(forTimeInterval: 0.25) }
        for _ in 0..<20 {
            if reveal.exists, reveal.isHittable { reveal.tap() }
            if settings.isHittable { break }
            Thread.sleep(forTimeInterval: 0.25)
        }
        var last = settings.frame
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.25)
            if reveal.exists, reveal.isHittable {
                reveal.tap()
                last = CGRect.null
                continue
            }
            let now = settings.frame
            if now == last, settings.isHittable { return true }
            last = now
        }
        return false
    }

    /// The caption screen's own control bar at the largest system text
    /// size: every other screen was checked this way, not the one she
    /// spends her time on.
    func testCaptionScreenAccessibilityText() throws {
        try checkCaptionScreenAtLargestText(variant: "hebrewDefault", pictures: "caption-screen-accessibility-text")
    }

    /// The blank stretch came and went from one launch to the next (it
    /// showed in run 46775284438 and not in 46795746835), so one launch
    /// proves nothing: the lines have to show on each of eight, and still
    /// show a few seconds later.
    func testCaptionScreenShowsItsLinesOnEveryLaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        var blank: [String] = []
        for launch in 1...8 {
            app.launch()
            XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 10), "launch \(launch): the transcript never appeared")
            var showing = false
            for _ in 0..<16 where !showing {
                showing = captionRowShowing(app)
                if !showing { Thread.sleep(forTimeInterval: 0.25) }
            }
            if showing {
                Thread.sleep(forTimeInterval: 3)
                showing = captionRowShowing(app)
            }
            if !showing {
                capture(app, name: "launch-\(launch)-blank")
                blank.append("\(launch)")
            }
            app.terminate()
        }
        XCTAssertTrue(blank.isEmpty, "no caption line showed between the warning and the bar on launch \(blank.joined(separator: ", ")) of 8")
    }

    /// Sixty lines, past what a short transcript draws all at once: the
    /// same screen has to show the newest ones above the bar.
    func testCaptionScreenAccessibilityTextLongTranscript() throws {
        try checkCaptionScreenAtLargestText(variant: "hebrewLongTranscript", pictures: "caption-screen-long-transcript")
    }

    private func captionRowShowing(_ app: XCUIApplication) -> Bool {
        let captions = app.scrollViews.containing(.any, identifier: "transcriptScroll").firstMatch
        guard captions.exists else { return false }
        let bar = app.descendants(matching: .any)["controlBar"]
        let top = captions.frame.minY
        let bottom = bar.exists ? min(bar.frame.minY, app.windows.firstMatch.frame.maxY) : app.windows.firstMatch.frame.maxY
        let rows = app.descendants(matching: .any).matching(identifier: "captionRow").allElementsBoundByIndex.map(\.frame).filter { !$0.isEmpty }
        return rows.contains { min($0.maxY, bottom) - max($0.minY, top) >= 20 }
    }

    private func checkCaptionScreenAtLargestText(variant: String, pictures: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", variant, "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        let transcript = app.descendants(matching: .any)["transcriptScroll"]
        XCTAssertTrue(transcript.waitForExistence(timeout: 10), "caption screen: the transcript never appeared")
        // A person opening the screen sees the captions at once, not a
        // black stretch under the warning (iPhone SE, run 46775284438 and
        // the first seconds of a long transcript, run 46789905897).
        var showing = false
        for _ in 0..<16 where !showing {
            showing = captionRowShowing(app)
            if !showing { Thread.sleep(forTimeInterval: 0.25) }
        }
        capture(app, name: pictures)
        XCTAssertTrue(showing, "\(pictures): no caption line showed between the warning and the bar within 4 s of the screen appearing")
        let reveal = app.descendants(matching: .any)["showControlsButton"]
        if reveal.exists { reveal.tap() }
        let settings = app.descendants(matching: .any)["settingsButton"]
        // A hidden bar's buttons still exist, just off screen: wait until
        // one can be tapped, so the picture and the checks see it shown.
        XCTAssertTrue(settings.waitForExistence(timeout: 5), "caption screen: the control bar never showed")
        // A `where` clause here only skipped the wait: all 20 checks still
        // ran once the bar was up, and on the iPad run (37703744124) they
        // took long enough for its five idle seconds to hide it again
        // before the check below. Stop at the first hittable one.
        //
        // And keep that answer instead of asking again: on the iPhone 13
        // mini run (37723032549) the bar shown at launch was hittable in
        // the loop and, its five seconds up, hidden 1.1 s later when the
        // check asked again. The waits below bring a hidden bar back.
        var cameOnScreen = false
        for _ in 0..<20 {
            if settings.isHittable { cameOnScreen = true; break }
            if reveal.exists, reveal.isHittable { reveal.tap() }
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(cameOnScreen, "caption screen: the control bar never came on screen")
        let screen = app.windows.firstMatch.frame
        // Hittable already while the bar is still sliding up: measured then,
        // its buttons sat below the screen's edge. Wait until it stops.
        // The bar hides itself after five idle seconds, and a slow
        // simulator (the iPad run) spends that long getting here: bring
        // it back instead of measuring a hidden bar below the screen.
        var last = settings.frame
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.25)
            if !settings.isHittable, reveal.exists, reveal.isHittable { reveal.tap() }
            let now = settings.frame
            if now == last && now.maxY <= screen.maxY + 1 { break }
            last = now
        }
        capture(app, name: "\(pictures)-controls")
        checkCaptionsShowBetweenWarningAndBar(app, "caption screen")
        for identifier in ["settingsButton", "micPickerButton", "transcriptScroll"] {
            // "transcriptScroll" names the captions inside the scroll view,
            // which at this size run longer than an iPhone SE's screen; the
            // scroll view holding them is what has to fit.
            let element = identifier == "transcriptScroll"
                ? app.scrollViews.containing(.any, identifier: identifier).firstMatch
                : app.descendants(matching: .any)[identifier].firstMatch
            XCTAssertTrue(element.exists, "caption screen: \(identifier) is missing")
            let onScreen = { (frame: CGRect) in
                frame.minX >= screen.minX - 1 && frame.maxX <= screen.maxX + 1 && frame.minY >= screen.minY - 1 && frame.maxY <= screen.maxY + 1
            }
            // The picture above takes long enough for the bar's five idle
            // seconds to run out, and a hiding bar slides its buttons below
            // the edge: bring it back before deciding one doesn't fit.
            var frame = element.frame
            for _ in 0..<12 where !onScreen(frame) {
                if reveal.exists, reveal.isHittable { reveal.tap() }
                Thread.sleep(forTimeInterval: 0.25)
                frame = element.frame
            }
            XCTAssertTrue(onScreen(frame), "caption screen: \(identifier) runs off the screen at this text size (\(frame) in \(screen))")
        }
    }

    /// At the largest text a warning over the captions and the control bar
    /// under them left no caption line in between: on an iPhone SE in
    /// Arabic and in Hebrew, and on the iPhone Duo (runs 46272079225,
    /// 46261694507, 46254711127). With the bar up, the newest line has to
    /// end above the bar and show at least two rows' worth (or all of it,
    /// if shorter) below the warnings.
    private func checkCaptionsShowBetweenWarningAndBar(_ app: XCUIApplication, _ prefix: String) {
        let bar = app.descendants(matching: .any)["controlBar"]
        let settings = app.descendants(matching: .any)["settingsButton"]
        let reveal = app.descendants(matching: .any)["showControlsButton"]
        let captions = app.scrollViews.containing(.any, identifier: "transcriptScroll").firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 10), "\(prefix): the control bar is missing")
        // The bar hides after five idle seconds, and on a slow simulator
        // the wait below can outlast them (iPhone Duo, run 46302217696):
        // bring it back and wait again.
        // The measures count only when the bar was up and where it is now
        // before and after them: asked as its idle five seconds ran out,
        // the lines measured were those of the hidden bar's layout against
        // the shown bar's top (iPhone, run 46760245312).
        var barTop = CGFloat.zero
        var captionsTop = CGFloat.zero
        var rows: [CGRect] = []
        var settled = false
        for _ in 0..<4 where !settled {
            var last = CGRect.null
            for _ in 0..<30 {
                if !settings.isHittable, reveal.exists, reveal.isHittable { reveal.tap() }
                Thread.sleep(forTimeInterval: 0.3)
                let now = bar.frame
                if settings.isHittable, now == last { break }
                last = now
            }
            // The captions scroll back to the newest line after the bar is up.
            Thread.sleep(forTimeInterval: 1.5)
            guard settings.isHittable else { continue }
            barTop = bar.frame.minY
            captionsTop = captions.frame.minY
            rows = app.descendants(matching: .any).matching(identifier: "captionRow").allElementsBoundByIndex.map(\.frame).filter { !$0.isEmpty }
            settled = settings.isHittable && bar.frame.minY == barTop
        }
        XCTAssertTrue(settled, "\(prefix): the control bar never stayed on screen for the check")
        capture(app, name: "\(prefix)-captions-between-warning-and-bar")
        guard let newest = rows.max(by: { $0.maxY < $1.maxY }) else {
            XCTFail("\(prefix): no caption line on the screen")
            return
        }
        XCTAssertLessThanOrEqual(newest.maxY, barTop + 1, "\(prefix): the newest line (\(newest)) runs under the bar, which starts at \(barTop)")
        let shown = min(newest.maxY, barTop) - max(newest.minY, captionsTop)
        XCTAssertGreaterThanOrEqual(shown, min(newest.height, 150) - 1, "\(prefix): only \(shown) points of the newest line (\(newest)) show between the warnings (ending at \(captionsTop)) and the bar (from \(barTop))")
    }

    /// A warning taller than the strip it sits in is cut off at the
    /// strip's bottom; the rest has to come up with a drag.
    private func checkWarningTextIsNotClipped(_ app: XCUIApplication, _ prefix: String, identifier: String) {
        let text = app.descendants(matching: .any)[identifier]
        XCTAssertTrue(text.waitForExistence(timeout: 10), "\(prefix): the warning text \(identifier) is missing")
        XCTAssertFalse(text.label.isEmpty, "\(prefix): the warning text \(identifier) is empty")
        let window = app.windows.firstMatch.frame
        let frame = text.frame
        XCTAssertGreaterThan(frame.height, 0, "\(prefix): the warning text \(identifier) has no height")
        XCTAssertGreaterThanOrEqual(frame.minX, window.minX - 1, "\(prefix): the warning text (\(frame)) runs off the left edge")
        XCTAssertLessThanOrEqual(frame.maxX, window.maxX + 1, "\(prefix): the warning text (\(frame)) runs off the right edge")
        let captions = app.scrollViews.containing(.any, identifier: "transcriptScroll").firstMatch
        let stripBottom = captions.frame.minY
        if frame.maxY > stripBottom + 1 {
            checkCutOffWarningScrolls(app, prefix, identifier: identifier)
            XCTAssertLessThanOrEqual(text.frame.maxY, stripBottom + 1, "\(prefix): scrolled to its end, the warning text (\(text.frame)) still runs under the captions, which start at \(stripBottom)")
        }
    }

    private func checkCutOffWarningScrolls(_ app: XCUIApplication, _ prefix: String, identifier: String = "awayAlertsBlockedBanner") {
        let banner = app.descendants(matching: .any)[identifier]
        let captions = app.scrollViews.containing(.any, identifier: "transcriptScroll").firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 10), "\(prefix): the notifications warning is missing")
        let stripBottom = captions.frame.minY
        let before = banner.frame
        guard before.maxY > stripBottom + 1 else { return }
        let window = app.windows.firstMatch.frame
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: (stripBottom - 20) / window.height))
        from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: (before.minY + 10) / window.height)))
        Thread.sleep(forTimeInterval: 0.5)
        capture(app, name: "\(prefix)-cut-off-warning-scrolled")
        XCTAssertLessThan(banner.frame.minY, before.minY - 20, "\(prefix): the cut-off warning (\(before), strip ending at \(stripBottom)) did not scroll")
    }

    /// Onboarding at the largest accessibility text size iOS offers: a
    /// real setting for exactly the low-vision reader this app is built
    /// for, and a screen no earlier screenshot pass has ever looked at.
    func testOnboardingOffersPhoneSettingsAfterNotificationsRefused() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "onboardingEnglish", "-uiTestNotificationsDenied"]
        app.launch()

        let next = app.descendants(matching: .any)["onboardingNextButton"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "onboarding: no Next button")
        for _ in 0..<5 {
            next.tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
        let button = app.descendants(matching: .any)["onboardingOpenNotificationSettings"]
        XCTAssertTrue(button.waitForExistence(timeout: 10), "onboarding: no 'Open phone settings' button after notifications were refused")
        capture(app, name: "onboarding-notifications-refused")
    }

    /// App Review rejected 0.2.0 under guideline 5.1.1(iv) (2026-10-21):
    /// the microphone page's own button read "Approve the microphone", and
    /// Next moved on without asking. Now, after the explanation, the only
    /// way forward is iOS's own question: Skip waits, a swipe asks instead
    /// of skipping, Next then asks for notifications, and only after both
    /// answers does it move on. Screenshot runs answer yes for iOS.
    func testMicrophonePageAlwaysAsksBeforeMovingOn() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "onboardingEnglish"]
        app.launch()

        let next = app.descendants(matching: .any)["onboardingNextButton"]
        let skip = app.descendants(matching: .any)["onboardingSkipButton"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "permissions: no Next button")
        for _ in 0..<5 {
            next.tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
        let explanation = app.staticTexts["To caption the conversation, Ozen needs to listen through the microphone."]
        XCTAssertTrue(explanation.waitForExistence(timeout: 10), "permissions: five Nexts did not reach the microphone page")
        XCTAssertFalse(skip.exists, "permissions: Skip offered a way past the microphone question")
        XCTAssertFalse(app.buttons["Approve the microphone"].exists, "permissions: the microphone page still has its own Approve button")
        capture(app, name: "onboarding-microphone-before-asking")

        app.swipeLeft()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(app.descendants(matching: .any)["onboardingMicrophoneApproved"].waitForExistence(timeout: 10), "permissions: a swipe past the microphone page did not ask for the microphone")
        XCTAssertTrue(explanation.isHittable, "permissions: a swipe left the microphone page before notifications were asked")
        XCTAssertFalse(skip.exists, "permissions: Skip offered a way past the notifications question")

        next.tap()
        XCTAssertTrue(app.descendants(matching: .any)["onboardingNotificationsAnswered"].waitForExistence(timeout: 10), "permissions: Next did not ask for notifications")
        XCTAssertTrue(skip.waitForExistence(timeout: 5), "permissions: Skip did not come back once both questions were answered")
        capture(app, name: "onboarding-microphone-answered")

        next.tap()
        let nameTitle = app.staticTexts["When you’re called"].firstMatch
        for _ in 0..<20 where !(nameTitle.exists && nameTitle.isHittable) {
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(nameTitle.exists && nameTitle.isHittable, "permissions: Next did not move on after both answers")
        XCTAssertFalse(explanation.isHittable, "permissions: the microphone page is still showing after both answers")
    }

    /// Next on the microphone page asks for the microphone, then for
    /// notifications, and only then moves on; screenshot runs answer both.
    private func answerPermissionQuestions(_ app: XCUIApplication, next: XCUIElement) {
        next.tap()
        XCTAssertTrue(app.descendants(matching: .any)["onboardingMicrophoneApproved"].waitForExistence(timeout: 10), "onboarding: Next on the microphone page did not ask for the microphone")
        next.tap()
        XCTAssertTrue(app.descendants(matching: .any)["onboardingNotificationsAnswered"].waitForExistence(timeout: 10), "onboarding: Next after the microphone did not ask for notifications")
    }

    /// The speech model is chosen on its own page: the models for this
    /// phone are listed, the recommended one is already selected, another
    /// can be picked, and "Keep the recommended model" puts it back.
    func testOnboardingModelChoice() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "onboardingEnglish"]
        app.launch()

        let next = app.descendants(matching: .any)["onboardingNextButton"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "model choice: no Next button")
        for _ in 0..<4 {
            next.tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'modelChoiceRow-'"))
        let recommended = rows.matching(NSPredicate(format: "label CONTAINS 'Recommended for this phone'")).firstMatch
        XCTAssertTrue(recommended.waitForExistence(timeout: 20), "model choice: no model is marked 'Recommended for this phone'")
        XCTAssertTrue(recommended.isSelected, "model choice: the recommended model is not selected when the page opens")
        XCTAssertGreaterThan(rows.count, 1, "model choice: the page offers only one model")
        XCTAssertTrue(app.descendants(matching: .any)["onboardingModelTestPhone"].exists, "model choice: no 'Test this phone' button")
        capture(app, name: "onboarding-model-choice")

        let other = rows.matching(NSPredicate(format: "NOT (label CONTAINS 'Recommended for this phone')")).firstMatch
        scrollUntilHittable(other, in: app)
        other.tap()
        XCTAssertTrue(other.isSelected, "model choice: tapping another model did not select it")
        XCTAssertFalse(recommended.isSelected, "model choice: two models look selected")
        capture(app, name: "onboarding-model-choice-other")

        let keep = app.descendants(matching: .any)["onboardingModelKeepRecommended"]
        scrollUntilHittable(keep, in: app)
        keep.tap()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertFalse(rows.firstMatch.isHittable, "model choice: 'Keep the recommended model' did not move on")
        app.swipeRight()
        Thread.sleep(forTimeInterval: 0.8)
        XCTAssertTrue(recommended.waitForExistence(timeout: 10), "model choice: the model page did not come back")
        XCTAssertTrue(recommended.isSelected, "model choice: keeping the recommended model did not select it")
        XCTAssertFalse(other.isSelected, "model choice: the other model stayed selected after keeping the recommended one")
    }

    private func scrollUntilHittable(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<14 where !element.isHittable {
            app.swipeUp()
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(element.isHittable, "model choice: \(element) never scrolled into reach")
    }

    func testOnboardingAccessibilityText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "onboarding", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        let screen = app.descendants(matching: .any)["onboardingScreen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 10), "onboarding: the first page never appeared")
        capture(app, name: "onboarding-accessibility-text-page1-welcome")

        // Hebrew's two short words still fit side by side at this size.
        let next = app.descendants(matching: .any)["onboardingNextButton"]
        let skip = app.descendants(matching: .any)["onboardingSkipButton"]
        XCTAssertTrue(skip.exists && next.exists, "onboarding: no Skip or Next on page 1")
        XCTAssertLessThan(abs(skip.frame.midY - next.frame.midY), next.frame.height / 2, "onboarding: Skip left Next's row though both fit beside it (Skip \(skip.frame), Next \(next.frame))")

        for (index, name) in ["page2-how-it-works", "page3-language", "page4-engine", "page5-model", "page6-microphone", "page7-name", "page8-ready"].enumerated() {
            XCTAssertTrue(next.waitForExistence(timeout: 10), "onboarding: no Next button on page \(index + 1)")
            if name == "page7-name" {
                answerPermissionQuestions(app, next: next)
                // The page scrolls to each answer as it arrives: at this
                // size both used to land below the screen's edge.
                let answer = app.descendants(matching: .any)["onboardingNotificationsAnswered"]
                Thread.sleep(forTimeInterval: 0.5)
                XCTAssertTrue(app.windows.firstMatch.frame.contains(answer.frame), "onboarding: the notification answer is off screen at this text size (\(answer.frame))")
                capture(app, name: "onboarding-accessibility-text-page6-microphone-answered")
            }
            next.tap()
            // The footer's own content (Skip/Next vs. the last page's lone
            // Start button) animates along with the page change; without
            // this, a capture taken mid-crossfade can look like a layout
            // bug that isn't there once the animation settles.
            Thread.sleep(forTimeInterval: 0.5)
            capture(app, name: "onboarding-accessibility-text-\(name)")

            if name == "page6-microphone" {
                // The explanation runs below the fold at this text size;
                // scroll to see all of it before Next asks the question.
                app.swipeUp()
                capture(app, name: "onboarding-accessibility-text-page6-microphone-button-scrolled")
            }

            if name == "page7-name" {
                // NameAlertForm's TextField and "Add" button sit below the
                // fold at this text size -- scroll to actually see whether
                // that fixed-direction HStack holds up at the widest word
                // shapes get, rather than assuming it does.
                app.swipeUp()
                capture(app, name: "onboarding-accessibility-text-page7-name-form-scrolled")
            }
        }
    }

    /// Picking Amharic on the walkthrough's language page says its
    /// captions are often wrong for now (Whisper barely knows it), and
    /// another language takes the note away again.
    func testOnboardingAmharicSaysCaptionsAreOftenWrong() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "onboardingEnglish"]
        app.launch()

        let next = app.descendants(matching: .any)["onboardingNextButton"]
        XCTAssertTrue(next.waitForExistence(timeout: 10), "amharic note: the walkthrough never appeared")
        next.tap()
        Thread.sleep(forTimeInterval: 0.5)
        next.tap()
        Thread.sleep(forTimeInterval: 0.5)

        let amharic = app.buttons["አማርኛ"]
        XCTAssertTrue(amharic.waitForExistence(timeout: 10), "amharic note: the language page has no Amharic")
        if !amharic.isHittable { app.swipeUp() }
        amharic.tap()
        let note = app.descendants(matching: .any)["spokenLanguageNote"]
        XCTAssertTrue(note.waitForExistence(timeout: 5), "amharic note: picking Amharic said nothing about its captions")
        XCTAssertEqual(note.label, "Captions in Amharic are often wrong for now. Check anything important with the person speaking.")
        capture(app, name: "onboarding-amharic-note")
        XCTAssertTrue(next.isHittable, "amharic note: Next went out of reach")

        let english = app.buttons["English"]
        if !english.isHittable { app.swipeDown() }
        english.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5), "amharic note: the note stayed after English was picked")
    }

    /// German's words run longest of Ozen's languages. On Android at the
    /// largest text, "Weiter" broke in the middle beside "Überspringen" and
    /// "Hinzufügen" left the name field a few letters wide.
    func testOnboardingGermanAccessibilityText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "onboardingGerman", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        let screen = app.descendants(matching: .any)["onboardingScreen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 10), "onboarding: the first page never appeared")
        capture(app, name: "onboarding-german-accessibility-text-page1-welcome")

        // Side by side at this size on a phone, "Weiter" broke inside the
        // word ("Weit", "er") and "Überspringen" took three lines. Next
        // across the screen with Skip under it keeps both words whole. An
        // iPad has room for both whole in one row, and keeps the row.
        let next = app.descendants(matching: .any)["onboardingNextButton"]
        let skip = app.descendants(matching: .any)["onboardingSkipButton"]
        XCTAssertTrue(skip.exists && next.exists, "onboarding: no Skip or Next on page 1")
        let window = app.windows.firstMatch.frame
        let sideBySide = skip.frame.minY < next.frame.maxY && next.frame.minY < skip.frame.maxY
        if window.width < 600 {
            XCTAssertGreaterThanOrEqual(skip.frame.minY, next.frame.maxY, "onboarding: Skip beside Next breaks their German words at this size (Skip \(skip.frame), Next \(next.frame))")
        } else if sideBySide {
            XCTAssertLessThanOrEqual(skip.frame.maxX, next.frame.minX, "onboarding: Skip and Next run into each other (Skip \(skip.frame), Next \(next.frame))")
            XCTAssertTrue(window.contains(skip.frame) && window.contains(next.frame), "onboarding: Skip or Next runs off the screen (Skip \(skip.frame), Next \(next.frame))")
        }

        for (index, name) in ["page2-how-it-works", "page3-language", "page4-engine", "page5-model", "page6-microphone", "page7-name"].enumerated() {
            XCTAssertTrue(next.waitForExistence(timeout: 10), "onboarding: no Next button on page \(index + 1)")
            if name == "page7-name" {
                answerPermissionQuestions(app, next: next)
            }
            next.tap()
            Thread.sleep(forTimeInterval: 0.5)
            capture(app, name: "onboarding-german-accessibility-text-\(name)")
        }
        app.swipeUp()
        capture(app, name: "onboarding-german-accessibility-text-page7-name-form-scrolled")
    }

    /// This simulator's own language is English and the fixture sets Ozen
    /// to Hebrew, as on a phone set to English with Ozen chosen in Hebrew.
    /// A sheet took the phone's direction, not Ozen's: Settings came out
    /// left to right, its Hebrew headings and labels against the left edge,
    /// while the caption screen behind it read right to left.
    func testHebrewSettingsReadRightToLeft() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault"]
        app.launch()

        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "settings direction: the button to open it never appeared")
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        let screen = app.descendants(matching: .any)["settingsScreen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 10), "settings direction: the screen never appeared")

        // A row's own element spans the whole row, centred whichever way it
        // reads; the switch inside it doesn't. Without one, the row is
        // measured and the check fails rather than passing by accident.
        let row = app.switches.firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10), "settings direction: no switch appeared")
        capture(app, name: "hebrew-settings-direction")
        let knob = row.switches.firstMatch.exists ? row.switches.firstMatch : row
        let width = app.windows.firstMatch.frame.width
        XCTAssertLessThan(knob.frame.midX, width / 2, "settings direction: a switch sits on the right, so Settings is laid out left to right")
    }

    /// Settings is a long Form with over a dozen sections -- rows pairing a
    /// label with a value, a segmented picker, sliders -- none of it ever
    /// seen at the largest accessibility text size before.
    func testSettingsAccessibilityText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "settings: the button to open it never appeared")
        settingsButton.tap()

        let screen = app.descendants(matching: .any)["settingsScreen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 10), "settings: the screen never appeared")
        capture(app, name: "settings-accessibility-text-page1")

        // To the end of Settings: eleven pages stopped at the alerts, and
        // the rows below them were never seen at this size.
        swipeToTheEndOfSettings(app, pictures: "settings-accessibility-text")
    }

    func testAmharicAndHindiAtTheLargestCaptionSize() throws {
        for (variant, name) in [("amharicBigCaptions", "amharic"), ("hindiBigCaptions", "hindi")] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestScreenshots", variant]
            app.launch()
            XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 10), "\(name): the transcript never appeared")
            capture(app, name: "\(name)-big-captions")
            checkCaptionsShowBetweenWarningAndBar(app, name)
            checkWarningTextIsNotClipped(app, name, identifier: "savingTroubleCloseText")
            app.terminate()
        }
    }

    /// Arabic at the largest accessibility text size: the caption screen,
    /// then Settings to its end. Every other right-to-left picture here is
    /// Hebrew, and Arabic's words run longer.
    func testArabicAccessibilityText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "arabic", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 10), "arabic: the transcript never appeared")
        capture(app, name: "arabic-accessibility-text-captions")
        checkCaptionsShowBetweenWarningAndBar(app, "arabic")
        checkCutOffWarningScrolls(app, "arabic")

        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "arabic: the settings button never appeared")
        // The picture above takes long enough for the bar to hide itself.
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "arabic: settings never appeared")
        capture(app, name: "arabic-accessibility-text-settings-page1")
        swipeToTheEndOfSettings(app, pictures: "arabic-accessibility-text-settings")
    }

    /// Ozen in English throughout, page by page: the gallery's fixture
    /// (English words over an English conversation, names and alert
    /// words), so any Hebrew left on these pages is the app's own. Asked
    /// for on 2026-10-07: no Hebrew in any other language.
    func testEnglishThroughout() throws {
        let walkthrough = XCUIApplication()
        walkthrough.launchArguments = ["-uiTestScreenshots", "onboardingEnglish"]
        walkthrough.launch()
        XCTAssertTrue(walkthrough.descendants(matching: .any)["onboardingScreen"].waitForExistence(timeout: 10), "english: the walkthrough never appeared")
        capture(walkthrough, name: "english-walkthrough-page1")
        let next = walkthrough.descendants(matching: .any)["onboardingNextButton"]
        for page in 2...8 {
            XCTAssertTrue(next.waitForExistence(timeout: 10), "english: no Next button on page \(page - 1)")
            if page == 7 {
                answerPermissionQuestions(walkthrough, next: next)
            }
            next.tap()
            Thread.sleep(forTimeInterval: 0.5)
            capture(walkthrough, name: "english-walkthrough-page\(page)")
        }
        walkthrough.terminate()

        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "galleryDark"]
        app.launch()
        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "english: the settings button never appeared")
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "english: settings never appeared")
        capture(app, name: "english-settings-page1")
        openSettingsRow(app, rowIdentifier: "keywordAlertsRow", screenIdentifier: "keywordAlertsScreen", captureName: "english-keyword-alerts", back: "Settings")
        openSettingsRow(app, rowIdentifier: "soundAlertsRow", screenIdentifier: "soundAlertsScreen", captureName: "english-sound-alerts", back: "Settings")
        for index in 2...10 {
            app.swipeUp()
            capture(app, name: "english-settings-page\(index)")
        }
    }

    /// The walkthrough and Settings in Hebrew at the phone's default text
    /// size. Every other Hebrew page here is taken at the largest
    /// accessibility size, and the English walk at this size found the
    /// setup page's last line under the page dots (#208).
    func testHebrewDefaultSize() throws {
        let walkthrough = XCUIApplication()
        walkthrough.launchArguments = ["-uiTestScreenshots", "onboarding"]
        walkthrough.launch()
        XCTAssertTrue(walkthrough.descendants(matching: .any)["onboardingScreen"].waitForExistence(timeout: 10), "hebrew default: the walkthrough never appeared")
        capture(walkthrough, name: "hebrew-walkthrough-page1")
        let next = walkthrough.descendants(matching: .any)["onboardingNextButton"]
        for page in 2...8 {
            XCTAssertTrue(next.waitForExistence(timeout: 10), "hebrew default: no Next button on page \(page - 1)")
            if page == 7 {
                answerPermissionQuestions(walkthrough, next: next)
            }
            next.tap()
            Thread.sleep(forTimeInterval: 0.5)
            capture(walkthrough, name: "hebrew-walkthrough-page\(page)")
        }
        walkthrough.terminate()

        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault"]
        app.launch()
        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "hebrew default: the settings button never appeared")
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "hebrew default: settings never appeared")
        capture(app, name: "hebrew-settings-page1")
        for index in 2...10 {
            app.swipeUp()
            capture(app, name: "hebrew-settings-page\(index)")
        }
    }

    /// The screens behind Settings' rows and the microphone button, in
    /// English, the same way `testSecondaryScreensAccessibilityText`
    /// walks them in Hebrew.
    func testEnglishSecondaryScreens() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "galleryDark"]
        app.launch()
        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "english: the settings button never appeared")
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "english: settings never appeared")

        openSettingsRow(app, rowIdentifier: "modelManagerRow", screenIdentifier: "modelManagerScreen", captureName: "english-model-manager", back: "Settings")
        openSettingsRow(app, rowIdentifier: "vocabularyRow", screenIdentifier: "vocabularyScreen", captureName: "english-vocabulary", back: "Settings")

        let addSpeaker = scrollDownUntilVisible(app, identifier: "addSpeakerButton")
        XCTAssertTrue(addSpeaker.exists, "english: the add-speaker button never appeared")
        bringOffBottomEdge(app, addSpeaker)
        addSpeaker.tap()
        XCTAssertTrue(app.descendants(matching: .any)["speakerEnrollmentScreen"].waitForExistence(timeout: 10), "english: speaker enrollment never appeared")
        capture(app, name: "english-speaker-enrollment")
        app.buttons["Cancel"].tap()

        openSettingsRow(app, rowIdentifier: "diagnosticsRow", screenIdentifier: "diagnosticsScreen", captureName: "english-diagnostics", back: "Settings")
        app.buttons["Close"].firstMatch.tap()

        let revealControls = app.descendants(matching: .any)["showControlsButton"]
        if revealControls.waitForExistence(timeout: 2) {
            revealControls.tap()
        }
        let micPickerButton = app.descendants(matching: .any)["micPickerButton"]
        XCTAssertTrue(micPickerButton.waitForExistence(timeout: 10), "english: the mic picker button never appeared")
        micPickerButton.tap()
        XCTAssertTrue(app.descendants(matching: .any)["micPickerScreen"].waitForExistence(timeout: 10), "english: mic picker never appeared")
        capture(app, name: "english-mic-picker")
    }

    /// The home computer guide sits inside Settings and ends with "scan the
    /// code with the Camera and tap the Ozen link": the link comes back
    /// with Settings still open, and the question it asks must not wait
    /// unseen behind the sheet.
    func testPairingLinkWhileSettingsIsOpen() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault"]
        app.launch()

        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "pairing: the settings button never appeared")
        // The control bar hides itself after a while: a tap on a bar sliding
        // away failed to scroll it into view (iPhone SE, run 46284114185).
        tapBarButtonWhenReachable(app, settingsButton, "pairing", opens: "settingsScreen")
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "pairing: settings never appeared")

        let link = try XCTUnwrap(URL(string: "ozen://pair?address=wss://desktop.tail0example.ts.net&code=example-code-123"))
        let prompt = app.alerts.firstMatch
        openInRunningApp(link, until: prompt)
        let shown = prompt.waitForExistence(timeout: 10)
        capture(app, name: "pairing-over-settings")
        XCTAssertTrue(shown, "pairing: 'Connect to the home computer?' never appeared with Settings open")
    }

    /// Hands a link to the app already running, as a scan with the Camera
    /// does. `XCUIApplication.open` launched the app afresh with the link,
    /// which closed every screen first, so this test never had Settings
    /// open. Handed over this way, iOS 18 and 26 alike close Settings
    /// before the question shows (runs 42810691161, 42818483985).
    /// iOS may ask "Open in Ozen?" first, and on a busy runner the question
    /// can take a while: it is watched for until the app shows `landed`.
    private func openInRunningApp(_ url: URL, until landed: XCUIElement) {
        XCUIDevice.shared.system.open(url)
        let confirm = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        for _ in 0..<60 {
            if landed.exists { return }
            if confirm.exists {
                confirm.tap()
                return
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    /// The steppers quiet hours reveals once enabled, at this text size --
    /// seeded on at launch (see ScreenshotFixtures.Variant.quietHoursEnabled)
    /// rather than flipped live by the test, since tapping the toggle
    /// itself reliably failed to reveal them across several attempts.
    /// Anchored on the plain Text footnote below the steppers, not a
    /// Stepper itself: a Stepper paired with a LabeledContent label
    /// apparently doesn't expose a single element under its own
    /// accessibilityIdentifier the way a Toggle or Text does -- scrolling
    /// for one by identifier never found it, seeded or not.
    func testQuietHoursEnabledAccessibilityText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "quietHoursEnabled", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "quiet hours: the settings button never appeared")
        settingsButton.tap()

        let footnote = scrollDownUntilVisible(app, identifier: "quietHoursFootnote", type: .staticText)
        XCTAssertTrue(footnote.exists, "quiet hours: the steppers' footnote never appeared")
        capture(app, name: "quiet-hours-on-accessibility-text")
    }

    /// The reply sheet: a composer with a Stop/Play pair sharing an HStack,
    /// a typed phrase's replay row pairing a full-width button with a
    /// fixed-size "add" button, and a scrollable quick-phrases list below
    /// -- all unseen at the largest accessibility text size before.
    func testTypeToSpeakAccessibilityText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        let typeToSpeakButton = app.descendants(matching: .any)["typeToSpeakButton"]
        XCTAssertTrue(typeToSpeakButton.waitForExistence(timeout: 10), "type to speak: the button to open it never appeared")
        typeToSpeakButton.tap()

        let screen = app.descendants(matching: .any)["typeToSpeakScreen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 10), "type to speak: the screen never appeared")
        capture(app, name: "type-to-speak-accessibility-text-empty")

        app.textFields.firstMatch.typeText("תזכירי לי לקחת תרופות")
        capture(app, name: "type-to-speak-accessibility-text-typed")

        // The button that just got fixed for wrapping at this same text
        // size opens a screen built entirely around showing text as big
        // as possible -- exactly where a rendering mistake here would
        // show up worst, and never checked before.
        let bigTextButton = app.descendants(matching: .any)["bigTextButton"]
        XCTAssertTrue(bigTextButton.waitForExistence(timeout: 10), "big text: the button to open it never appeared")
        bigTextButton.tap()

        let bigTextScreen = app.descendants(matching: .any)["bigTextScreen"]
        XCTAssertTrue(bigTextScreen.waitForExistence(timeout: 10), "big text: the screen never appeared")
        capture(app, name: "big-text-accessibility-text")

        // The "hebrewDefault" fixture always sets the UI language to
        // Hebrew, regardless of the test runner's own locale.
        let flipButton = app.descendants(matching: .any).buttons["היפוך"]
        if flipButton.waitForExistence(timeout: 5) {
            flipButton.tap()
            capture(app, name: "big-text-accessibility-text-flipped")
        }
    }

    /// Stop used to appear where Play had been the moment the phone began
    /// to talk, so a second tap on Play, by someone who can't hear that it
    /// had started, cut the sentence off. Stop is there from the start,
    /// dimmed, and Play never moves.
    func testSayStopIsThereBeforePlayAndPlayStaysPut() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault"]
        app.launch()

        let typeToSpeakButton = app.descendants(matching: .any)["typeToSpeakButton"]
        XCTAssertTrue(typeToSpeakButton.waitForExistence(timeout: 10), "say stop: the button to open it never appeared")
        // The control bar hides itself after a while: a tap on a bar sliding
        // away failed to scroll it into view (iPhone SE, run 46261694507).
        tapBarButtonWhenReachable(app, typeToSpeakButton, "say stop", opens: "typeToSpeakScreen")
        XCTAssertTrue(app.descendants(matching: .any)["typeToSpeakScreen"].waitForExistence(timeout: 10), "say stop: the screen never appeared")

        let stop = app.buttons["stopSpeakingButton"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5), "say stop: Stop isn't there before anything is said")
        XCTAssertFalse(stop.isEnabled, "say stop: Stop is live with nothing being said")

        app.textFields.firstMatch.typeText("תזכירי לי לקחת תרופות")
        let play = app.buttons["השמעה"]
        XCTAssertTrue(play.waitForExistence(timeout: 5), "say stop: no Play button")
        let before = play.frame
        play.tap()
        // Checked while the phone is talking: Stop comes on only then.
        var talking = false
        for _ in 0..<40 where !talking {
            talking = stop.isEnabled
            if !talking { Thread.sleep(forTimeInterval: 0.1) }
        }
        XCTAssertTrue(talking, "say stop: Stop never came on after Play")
        XCTAssertEqual(play.frame, before, "say stop: Play moved once the phone started talking")
        capture(app, name: "say-while-speaking")
    }

    /// Clear in the big letters pad can be undone: a mis-tap must not
    /// lose a long message.
    func testBigTextClearCanBeRestored() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault"]
        app.launch()

        let typeToSpeakButton = app.descendants(matching: .any)["typeToSpeakButton"]
        XCTAssertTrue(typeToSpeakButton.waitForExistence(timeout: 10), "restore: the type to speak button never appeared")
        tapBarButtonWhenReachable(app, typeToSpeakButton, "restore", opens: "typeToSpeakScreen")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "restore: the field never appeared")
        field.tap()
        field.typeText("hello there")

        let bigTextButton = app.descendants(matching: .any)["bigTextButton"]
        XCTAssertTrue(bigTextButton.waitForExistence(timeout: 10), "restore: the big letters button never appeared")
        bigTextButton.tap()

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "restore: the editor never appeared")
        XCTAssertEqual(editor.value as? String, "hello there")

        let clear = app.descendants(matching: .any)["bigTextClear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "restore: Clear never appeared")
        clear.tap()

        let restore = app.descendants(matching: .any)["bigTextRestore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5), "restore: the Restore button never appeared after Clear")
        XCTAssertNotEqual(editor.value as? String, "hello there")
        restore.tap()
        XCTAssertEqual(app.textViews.firstMatch.value as? String, "hello there")
        XCTAssertFalse(restore.waitForExistence(timeout: 1), "restore: the button should go once the text is back")
    }

    /// After Clear the Restore button joins the controls; at the largest
    /// text size the editor must still have room to type in and Restore
    /// must be reachable with the keyboard up.
    func testBigTextRestoreKeepsEditorRoomAtLargestText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        let typeToSpeakButton = app.descendants(matching: .any)["typeToSpeakButton"]
        XCTAssertTrue(typeToSpeakButton.waitForExistence(timeout: 10), "restore room: the type to speak button never appeared")
        tapBarButtonWhenReachable(app, typeToSpeakButton, "restore room", opens: "typeToSpeakScreen")
        let composerScreen = app.descendants(matching: .any)["typeToSpeakScreen"]
        XCTAssertTrue(composerScreen.waitForExistence(timeout: 10), "restore room: the type to speak screen never appeared")
        capture(app, name: "big-text-restore-room-composer")
        let typedField = app.textFields.firstMatch
        let typedView = app.textViews.firstMatch
        XCTAssertTrue(typedField.waitForExistence(timeout: 10) || typedView.exists, "restore room: the field never appeared: \(app.debugDescription)")
        let field = typedField.exists ? typedField : typedView
        field.tap()
        field.typeText("hello there")

        let bigTextButton = app.descendants(matching: .any)["bigTextButton"]
        XCTAssertTrue(bigTextButton.waitForExistence(timeout: 10), "restore room: the big letters button never appeared")
        bigTextButton.tap()

        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 10), "restore room: the editor never appeared")
        let heightBefore = editor.frame.height
        capture(app, name: "big-text-restore-room-before-clear")

        let clear = app.descendants(matching: .any)["bigTextClear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 5), "restore room: Clear never appeared")
        clear.tap()

        let restore = app.descendants(matching: .any)["bigTextRestore"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5), "restore room: Restore never appeared after Clear")
        capture(app, name: "big-text-restore-room-after-clear")
        XCTAssertTrue(restore.isHittable, "restore room: Restore is not reachable at the largest text size")
        let heightAfter = app.textViews.firstMatch.frame.height
        XCTAssertGreaterThanOrEqual(heightAfter, 100, "restore room: the editor is \(heightAfter) pt tall after Clear (\(heightBefore) pt before), too little to type in")
        XCTAssertGreaterThanOrEqual(heightAfter, heightBefore - 20, "restore room: Restore took \(heightBefore - heightAfter) pt from the editor (\(heightBefore) pt before Clear, \(heightAfter) pt after)")
    }

    /// The home computer setup guide, reached from Settings, at the
    /// largest text size: four steps of long Hebrew text and a share
    /// button, never screenshotted before.
    func testHomeServerGuideAccessibilityText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "homeServer", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "home server guide: the settings button never appeared")
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        let screen = app.descendants(matching: .any)["settingsScreen"]
        XCTAssertTrue(screen.waitForExistence(timeout: 10), "home server guide: settings never appeared")
        capture(app, name: "home-server-guide-settings-top")

        openSettingsRow(app, rowIdentifier: "homeServerGuideRow", screenIdentifier: "homeServerGuideScreen", captureName: "home-server-guide-accessibility-text-top", maxSwipes: 40)
        app.descendants(matching: .any)["homeServerGuideRow"].tap()
        let share = scrollDownUntilVisible(app, identifier: "shareSetupLink")
        capture(app, name: "home-server-guide-accessibility-text-bottom")
        XCTAssertTrue(share.exists, "home server guide: the share button never appeared")
    }

    /// The cloud service settings, never screenshotted since seven
    /// services were added: the open list of services, the key field and
    /// the footer saying what is sent where and what it costs, at the
    /// default and the largest text size in Hebrew, and in English.
    func testCloudSettings() throws {
        let runs: [(variant: String, size: String?, name: String, pages: Int)] = [
            ("cloud", nil, "cloud-settings", 2),
            ("cloud", "UICTContentSizeCategoryAccessibilityXXXL", "cloud-settings-accessibility-text", 6),
            ("cloudEnglish", nil, "english-cloud-settings", 2),
        ]
        for run in runs {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestScreenshots", run.variant] + (run.size.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
            app.launch()
            let settingsButton = app.descendants(matching: .any)["settingsButton"]
            XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "\(run.name): the settings button never appeared")
            tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
            XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "\(run.name): settings never appeared")
            let picker = scrollDownUntilVisible(app, identifier: "cloudServicePicker", maxSwipes: 40)
            if !picker.exists { capture(app, name: "debug-\(run.name)-no-picker") }
            XCTAssertTrue(picker.exists, "\(run.name): the cloud service picker never appeared")
            bringOffBottomEdge(app, picker)
            capture(app, name: "\(run.name)-1")
            picker.tap()
            let menuItem = app.buttons["Speechmatics"]
            // At the largest text the choices are a page of their own, and on
            // a 375-point phone its last, Speechmatics, starts below the
            // bottom edge (iPhone 13 mini, run 38516152248): the first choice
            // shows the page opened, and the last is scrolled to.
            let opened = (run.size == nil ? menuItem : app.buttons["Soniox"]).waitForExistence(timeout: 5)
            // What was on screen instead, in the raw log the job keeps.
            if !opened { print(app.debugDescription) }
            XCTAssertTrue(opened, "\(run.name): the service menu never opened")
            if run.size != nil {
                _ = scrollDownUntilVisible(app, identifier: "Speechmatics", type: .button, maxSwipes: 6)
                XCTAssertTrue(menuItem.exists, "\(run.name): Speechmatics is missing from the list of services")
            }
            capture(app, name: "\(run.name)-services")
            if run.size == nil {
                // A tap on the status bar left the menu open over every later
                // page; the navigation bar's middle is outside it.
                app.navigationBars.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            } else {
                // At the largest text the choices are a page of their own.
                let back = barControl(app, named: "הגדרות")
                XCTAssertTrue(back.exists, "\(run.name): no way back from the list of services")
                back.tap()
            }
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: menuItem)
            XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 3), .completed, "\(run.name): the service menu never closed")
            for page in 2...run.pages {
                app.swipeUp()
                capture(app, name: "\(run.name)-\(page)")
            }
            app.terminate()
        }
    }

    /// A cloud key pasted but never saved with Return or the button was
    /// dropped without a word as Settings closed, and she believed the
    /// cloud was set up. Close now asks the question Save asks, with the
    /// key field still on screen or not, and Cancel closes without it.
    func testCloudKeyLeftInTheFieldIsAskedAboutOnClose() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "cloudEnglish"]
        app.launch()
        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "the settings button never appeared")
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        let settings = app.descendants(matching: .any)["settingsScreen"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "settings never appeared")
        let field = scrollDownUntilVisible(app, identifier: "cloudKeyField", maxSwipes: 40)
        XCTAssertTrue(field.exists, "the cloud key field never appeared")
        bringOffBottomEdge(app, field)
        field.tap()
        field.typeText("example-code-123")
        barControl(app, named: "Close").tap()
        let question = app.alerts.element(matching: NSPredicate(format: "label BEGINSWITH 'Send the audio to'"))
        let asked = question.waitForExistence(timeout: 5)
        capture(app, name: "cloud-key-asked-on-close")
        XCTAssertTrue(asked, "Close dropped the pasted key without asking")
        XCTAssertTrue(settings.exists, "Settings closed under the question")
        question.buttons["Cancel"].tap()
        let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: settings)
        XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed, "Cancel left Settings open")
    }

    /// "Edit" on the quick phrases must show real delete and move handles.
    /// Before, it only listed the phrases: moving one needed a hidden
    /// long-press drag and VoiceOver could not move them at all.
    func testQuickPhraseEditorShowsHandles() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault"]
        app.launch()

        let typeToSpeakButton = app.descendants(matching: .any)["typeToSpeakButton"]
        XCTAssertTrue(typeToSpeakButton.waitForExistence(timeout: 10), "type to speak: the button to open it never appeared")
        typeToSpeakButton.tap()

        let editButton = app.buttons["עריכה"]
        XCTAssertTrue(editButton.waitForExistence(timeout: 10), "quick phrases: the Edit button never appeared")
        editButton.tap()

        let handles = NSPredicate(format: "label BEGINSWITH[c] 'Delete' OR label BEGINSWITH[c] 'Remove' OR label BEGINSWITH 'מחיקה' OR label BEGINSWITH 'מחק' OR label BEGINSWITH 'הסר' OR label BEGINSWITH[c] 'Reorder' OR label BEGINSWITH 'סידור'")
        let handle = app.buttons.matching(handles).firstMatch
        // The keyboard (and its first-run typing tip) covers the lower half
        // of the sheet, where the editor rows are: close both, then scroll.
        let tip = app.buttons["Continue"]
        if tip.exists { tip.tap() }
        let list = app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.tables.firstMatch
        var found = handle.waitForExistence(timeout: 3)
        for _ in 0..<6 where !found {
            list.swipeUp()
            found = handle.waitForExistence(timeout: 2)
        }
        capture(app, name: "quick-phrases-editing")
        XCTAssertTrue(found, "quick phrases: Edit showed no delete or move handles; buttons: \(app.buttons.allElementsBoundByIndex.prefix(40).map(\.label))")
    }

    /// Screens reached only through Settings' navigation links, or from
    /// the microphone picker's own entry point on the caption screen --
    /// none of them ever screenshotted at the largest accessibility text
    /// size before. The `hebrewDefault` fixture also seeds one saved
    /// conversation, with a starred line, so History and Starred lines
    /// show real content instead of their empty states.
    /// Starred lines offered only Copy on a held line: the star could come
    /// off only from inside its conversation.
    func testStarRemovedFromStarredLines() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault"]
        app.launch()

        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "unstar: the settings button never appeared")
        // Asked while the bar slid away, "is it hittable" itself failed the
        // test ("Activation point invalid", iPhone SE, run 46284114185).
        tapBarButtonWhenReachable(app, settingsButton, "unstar", opens: "settingsScreen")
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "unstar: settings never appeared")
        let historyRow = scrollDownUntilVisible(app, identifier: "historyRow")
        XCTAssertTrue(historyRow.exists, "unstar: the history row never appeared")
        bringOffBottomEdge(app, historyRow)
        historyRow.tap()
        // A tap while the swipe that brought the row up still coasts only
        // stops it; the swipes meant for History then ran in Settings (run
        // 46261694507).
        let historyScreen = app.descendants(matching: .any)["historyScreen"]
        if !historyScreen.waitForExistence(timeout: 3), historyRow.exists { historyRow.tap() }
        if !historyScreen.waitForExistence(timeout: 10) { capture(app, name: "debug-unstar-no-history") }
        XCTAssertTrue(historyScreen.exists, "unstar: history never appeared")
        let starredRow = scrollDownUntilVisible(app, identifier: "starredLinesRow")
        XCTAssertTrue(starredRow.exists, "unstar: the seeded star never reached history")
        bringOffBottomEdge(app, starredRow)
        starredRow.tap()
        let starredScreen = app.descendants(matching: .any)["starredLinesScreen"]
        XCTAssertTrue(starredScreen.waitForExistence(timeout: 10), "unstar: starred lines never appeared")

        let saidFirst = NSPredicate(format: "label CONTAINS %@", "בוקר טוב")
        var line = starredScreen.buttons.matching(saidFirst).firstMatch
        if !line.waitForExistence(timeout: 5) { line = starredScreen.descendants(matching: .any).matching(saidFirst).firstMatch }
        XCTAssertTrue(line.waitForExistence(timeout: 10), "unstar: the starred line isn't listed")
        line.press(forDuration: 1.2)
        let remove = app.buttons["הסרת הסימון"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5), "unstar: holding the line offers no 'Remove the star'")
        capture(app, name: "starred-line-menu")
        remove.tap()
        XCTAssertTrue(app.staticTexts["אין שורות מסומנות"].waitForExistence(timeout: 10), "unstar: the line stayed in Starred lines")
        capture(app, name: "starred-lines-after-unstar")
    }

    func testSecondaryScreensAccessibilityText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "secondary screens: the settings button never appeared")
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        let settingsScreen = app.descendants(matching: .any)["settingsScreen"]
        XCTAssertTrue(settingsScreen.waitForExistence(timeout: 10), "secondary screens: settings never appeared")

        // Checked in the same top-to-bottom order the Form declares its
        // sections, and never re-fetched from the top in between: at this
        // text size a single Form row can be most of a screen tall, so a
        // row several sections down doesn't exist in the accessibility
        // tree at all -- not merely off-screen -- until scrolled near it
        // (see scrollDownUntilVisible). Going in declaration order means
        // every scroll only ever needs to move forward.
        // Scrolling further into this screen to also capture the
        // "Recently heard" section (an unbounded-length matched phrase
        // sharing a row with a timestamp -- the same shape that overlapped
        // in the model manager's rating dots) reliably broke the add-
        // speaker step much later in this same test, for reasons that
        // didn't repay chasing: keyword phrases are short by the
        // feature's own design (the UI itself asks for single words), so
        // the theoretical risk here is far lower than the rating dots
        // case actually was.
        openSettingsRow(app, rowIdentifier: "keywordAlertsRow", screenIdentifier: "keywordAlertsScreen", captureName: "keyword-alerts-accessibility-text")
        openSettingsRow(app, rowIdentifier: "soundAlertsRow", screenIdentifier: "soundAlertsScreen", captureName: "sound-alerts-accessibility-text") {
            // A menu here showed only the start and end of the chosen
            // choice at this size; like the colors in Settings, each choice
            // gets a row of its own.
            XCTAssertTrue(app.descendants(matching: .any)["חירום בלבד"].exists, "sound alerts: the alert-for choices aren't rows of their own at the largest text size")
            // A sound the classifier knows by two labels is one switch; it
            // was listed once per label, two identical rows in Hebrew. The
            // second label sits right after the first in the catalog.
            let shout = self.scrollDownUntilVisible(app, identifier: "soundRow-shout", maxSwipes: 40)
            XCTAssertTrue(shout.exists, "sound alerts: the shout row never appeared")
            // A symbol held to 28 points spilled over the sound's name at
            // this size ("צעקה" under the shouting figure).
            let symbol = shout.descendants(matching: .image).firstMatch
            let name = shout.staticTexts["צעקה"]
            XCTAssertTrue(symbol.exists && name.exists, "sound alerts: the shout row has no symbol or no name")
            let shared = symbol.frame.intersection(name.frame)
            XCTAssertFalse(shared.width > 2 && shared.height > 2, "sound alerts: the symbol covers the name (\(symbol.frame) over \(name.frame))")
            self.capture(app, name: "sound-alerts-important-accessibility-text")
            XCTAssertFalse(app.descendants(matching: .any)["soundRow-yell"].exists, "sound alerts: one sound is listed twice")
        }

        // notifyWhenInBackground is seeded on in ScreenshotFixtures, so
        // this inline toggle (unlike the rows above) is already visible
        // rather than reached through a NavigationLink. The enabled state
        // (with its revealed steppers) is covered separately by
        // testQuietHoursEnabledAccessibilityText, seeded from launch
        // rather than flipped live here -- tapping this toggle mid-test
        // reliably failed to reveal the steppers across several attempts,
        // most likely an XCUITest quirk specific to this Toggle at this
        // extreme text size rather than anything wrong with the toggle
        // itself.
        let quietHoursToggle = scrollDownUntilVisible(app, identifier: "quietHoursToggle")
        XCTAssertTrue(quietHoursToggle.exists, "secondary screens: quiet hours toggle never appeared")
        capture(app, name: "quiet-hours-off-accessibility-text")

        let historyRow = scrollDownUntilVisible(app, identifier: "historyRow")
        XCTAssertTrue(historyRow.exists, "secondary screens: the history row never appeared")
        bringOffBottomEdge(app, historyRow)
        historyRow.tap()
        let historyScreen = app.descendants(matching: .any)["historyScreen"]
        if !historyScreen.waitForExistence(timeout: 3), historyRow.exists { historyRow.tap() }
        XCTAssertTrue(historyScreen.waitForExistence(timeout: 10), "secondary screens: history never appeared")
        // The capture below comes after scrolling to the starred row, past
        // the saving switch and the automatic deletion choice at the top.
        capture(app, name: "history-top-accessibility-text")
        let starredRow = scrollDownUntilVisible(app, identifier: "starredLinesRow")
        XCTAssertTrue(starredRow.exists, "secondary screens: the seeded conversation never reached history")
        capture(app, name: "history-accessibility-text")
        bringOffBottomEdge(app, starredRow)
        starredRow.tap()
        let starredScreen = app.descendants(matching: .any)["starredLinesScreen"]
        XCTAssertTrue(starredScreen.waitForExistence(timeout: 10), "secondary screens: starred lines never appeared")
        capture(app, name: "starred-lines-accessibility-text")
        let backToHistory = barControl(app, named: "היסטוריה")
        XCTAssertTrue(backToHistory.waitForExistence(timeout: 10), "secondary screens: no way back from starred lines")
        backToHistory.tap()
        // One saved conversation: its summary (speaking pace, the longest
        // turn) is label-and-value rows, never seen at this size before.
        let conversationRow = scrollDownUntilVisible(app, identifier: "conversationRow")
        XCTAssertTrue(conversationRow.exists, "secondary screens: the seeded conversation has no row in history")
        bringOffBottomEdge(app, conversationRow)
        conversationRow.tap()
        let backFromConversation = barControl(app, named: "היסטוריה")
        if !backFromConversation.waitForExistence(timeout: 3), conversationRow.exists { conversationRow.tap() }
        XCTAssertTrue(backFromConversation.waitForExistence(timeout: 10), "secondary screens: the conversation never opened")
        capture(app, name: "conversation-accessibility-text")
        // At this size the summary's rows start at the bottom edge.
        app.swipeUp()
        capture(app, name: "conversation-accessibility-text-summary")
        backFromConversation.tap()
        let backToSettingsFromHistory = barControl(app, named: "הגדרות")
        XCTAssertTrue(backToSettingsFromHistory.waitForExistence(timeout: 10), "secondary screens: no way back from history")
        backToSettingsFromHistory.tap()

        // Her own settings (alerts, quiet hours) come first; the model
        // manager is in the part for whoever set up the phone, below them.
        openSettingsRow(app, rowIdentifier: "modelManagerRow", screenIdentifier: "modelManagerScreen", captureName: "model-manager-accessibility-text")

        openSettingsRow(app, rowIdentifier: "vocabularyRow", screenIdentifier: "vocabularyScreen", captureName: "vocabulary-accessibility-text")

        // Settings run 23 pages at this size on an iPhone SE (run 46302215293).
        let addSpeaker = scrollDownUntilVisible(app, identifier: "addSpeakerButton", maxSwipes: 30)
        XCTAssertTrue(addSpeaker.exists, "secondary screens: the add-speaker button never appeared")
        bringOffBottomEdge(app, addSpeaker)
        addSpeaker.tap()
        let enrollmentScreen = app.descendants(matching: .any)["speakerEnrollmentScreen"]
        XCTAssertTrue(enrollmentScreen.waitForExistence(timeout: 10), "secondary screens: speaker enrollment never appeared")
        capture(app, name: "speaker-enrollment-accessibility-text")
        app.buttons["ביטול"].tap()

        openSettingsRow(app, rowIdentifier: "diagnosticsRow", screenIdentifier: "diagnosticsScreen", captureName: "diagnostics-accessibility-text") {
            let label = app.staticTexts["diagnosticsWhisperModelLabel"]
            let value = app.staticTexts["diagnosticsWhisperModelValue"]
            // "Send report" comes first, so at this size the row starts
            // below the screen. Slow drags along the edge (no coasting)
            // bring it up a quarter screen at a time without passing it.
            var drags = 0
            while !(label.exists && label.isHittable && value.exists && value.isHittable), drags < 8 {
                let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.7))
                from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.45)))
                drags += 1
            }
            self.capture(app, name: "diagnostics-accessibility-text-status")
            XCTAssertTrue(label.waitForExistence(timeout: 10) && value.exists, "secondary screens: the Whisper model row is missing from diagnostics")
            // A selectable value's frame reaches above its letters: on the
            // iPhone SE the value began 12 points above the label's bottom
            // while drawn wholly under it (run 46261694507). Beside the
            // label, its middle would be level with the label's.
            XCTAssertGreaterThanOrEqual(value.frame.midY, label.frame.maxY, "secondary screens: diagnostics value sits beside its label at the largest text size (label \(label.frame), value \(value.frame))")
            XCTAssertGreaterThanOrEqual(value.frame.width, app.windows.firstMatch.frame.width * 0.6, "secondary screens: diagnostics value is squeezed into a narrow column")
        }

        barControl(app, named: "סגירה").tap()

        // A settle delay here didn't help, and the failure this produced
        // was deterministic, not flaky: the same "kAXErrorCannotComplete
        // performing AXAction kAXScrollToVisibleAction" at the same
        // coordinates every run. By now this test has spent minutes
        // navigating eight screens, well past ControlBarAutoHide's own
        // timeout -- the control bar has almost certainly slid off-screen
        // by then (see LiveCaptionView's `hidingControlBar`, which moves
        // it with a plain offset, not a real scroll), so there is nothing
        // for the system's own "scroll to visible" to scroll. Revealing
        // the bar first, the same way `run(variant:name:)` above waits
        // for it to auto-hide in the first place, avoids tapping an
        // element that still exists but has been offset out of view.
        let revealControls = app.descendants(matching: .any)["showControlsButton"]
        if revealControls.waitForExistence(timeout: 2) {
            revealControls.tap()
        }

        let micPickerButton = app.descendants(matching: .any)["micPickerButton"]
        XCTAssertTrue(micPickerButton.waitForExistence(timeout: 10), "secondary screens: the mic picker button never appeared")
        micPickerButton.tap()
        let micPickerScreen = app.descendants(matching: .any)["micPickerScreen"]
        XCTAssertTrue(micPickerScreen.waitForExistence(timeout: 10), "secondary screens: mic picker never appeared")
        capture(app, name: "mic-picker-accessibility-text")
    }

    /// Settings' Form renders lazily like any List: a row several sections
    /// below the current scroll position isn't merely off-screen, it
    /// doesn't exist in the accessibility tree at all until scrolled near
    /// it. Three earlier fixes chased text-matching and element-merging
    /// red herrings on the very first row checked here before a look at
    /// `settings-accessibility-text-page1.png` showed the real cause: at
    /// this text size, a single picker option already fills most of the
    /// screen, so the actual row is nowhere close to visible yet.
    ///
    /// `type` narrows the query: matching `.any` walks every element on
    /// every check, and at the largest text size a long Form took XCTest
    /// past its own query timeout ("Timed out while evaluating UI query").
    private func scrollDownUntilVisible(_ app: XCUIApplication, identifier: String, type: XCUIElement.ElementType = .any, maxSwipes: Int = 15) -> XCUIElement {
        let element = app.descendants(matching: type)[identifier]
        var attempts = 0
        while !(element.exists && element.isHittable), attempts < maxSwipes {
            swipeUpAlongTheEdge(app)
            attempts += 1
        }
        return element
    }

    /// `swipeUp()` starts in the middle of the screen. On a 375-point
    /// iPhone 13 mini at the largest text size that was the speech rate
    /// slider's knob, which took every one of 40 swipes and Settings never
    /// moved (#258). A phone's edge, outside the rows, holds no control. On
    /// an iPad a sheet is a card in the middle with the dimmed screen
    /// around it, so there the swipe stays in the middle.
    private func swipeUpAlongTheEdge(_ app: XCUIApplication) {
        let x = UIDevice.current.userInterfaceIdiom == .pad ? 0.5 : 0.02
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.8))
        let to = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.2))
        from.press(forDuration: 0, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
    }

    /// A picture of each page of Settings from page 2 on, then more pages
    /// while the last row, the link to the engine's page under About, is
    /// not on the screen: thirty swipes were once taken as the end without
    /// looking.
    private func swipeToTheEndOfSettings(_ app: XCUIApplication, pictures: String) {
        let lastRow = app.links.matching(NSPredicate(format: "label CONTAINS 'WhisperKit'")).firstMatch
        var index = 2
        while index <= 30 || (!(lastRow.exists && lastRow.isHittable) && index <= 45) {
            swipeUpAlongTheEdge(app)
            capture(app, name: "\(pictures)-page\(index)")
            index += 1
        }
        XCTAssertTrue(lastRow.exists && lastRow.isHittable, "\(pictures): \(index - 2) swipes never reached the last row of Settings")
    }

    private func tapBarButtonWhenReachable(_ app: XCUIApplication, _ button: XCUIElement, _ prefix: String, opens screenIdentifier: String? = nil, tapAttempts: Int = 3) {
        let revealControls = app.descendants(matching: .any)["showControlsButton"]
        let windowBottom = app.windows.firstMatch.frame.maxY
        for _ in 0..<tapAttempts {
            var reachable = false
            var last = CGRect.null
            for _ in 0..<20 {
                // Whole on screen and resting where it was half a second ago:
                // a bar still sliding in is hittable but moves under the tap. A
                // fixed margin from the bottom never held on an iPhone SE, whose
                // bar sits lower with no home indicator below it.
                // The frame first: asked while the bar slides, "is it hittable"
                // itself failed the test ("Activation point invalid", the Duo's
                // store pictures, run 46254711127).
                let frame = button.exists ? button.frame : .null
                if !frame.isEmpty, frame.minY >= 0, frame.maxY <= windowBottom, frame == last, button.isHittable {
                    reachable = true
                    break
                }
                last = frame
                if revealControls.exists, revealControls.isHittable { revealControls.tap() }
                Thread.sleep(forTimeInterval: 0.5)
            }
            guard reachable else {
                XCTFail("\(prefix): \(button.identifier) never became hittable on screen")
                return
            }
            // At its frame, not through the element: the bar can start hiding
            // between the check and the tap, and the element's own tap then
            // failed scrolling it back into view (iPhone Duo, run 46302217696).
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            // A tap that landed as the bar slid away opens nothing (the
            // Duo, run 46317911936: the picture showed the bar gone and the
            // captions unchanged): the bar is brought back and tapped again.
            guard let screenIdentifier else { return }
            if app.descendants(matching: .any)[screenIdentifier].waitForExistence(timeout: 3) { return }
        }
    }

    private func bringOffBottomEdge(_ app: XCUIApplication, _ element: XCUIElement) {
        if element.frame.midY > app.windows.firstMatch.frame.maxY - 200 {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)))
        }
    }

    /// Taps a Settings row by its own accessibility identifier, scrolling
    /// down until it exists first (see `scrollDownUntilVisible`).
    private func openSettingsRow(_ app: XCUIApplication, rowIdentifier: String, screenIdentifier: String, captureName: String, maxSwipes: Int = 15, back backTitle: String = "הגדרות", whileOpen: (() -> Void)? = nil) {
        let row = scrollDownUntilVisible(app, identifier: rowIdentifier, maxSwipes: maxSwipes)
        if !row.exists { capture(app, name: "debug-\(rowIdentifier)-not-found") }
        XCTAssertTrue(row.exists, "secondary screens: \(rowIdentifier) never appeared")
        // At the largest text size a row counts as hittable while only its
        // top edge shows above the home indicator, and a tap at its middle
        // lands on nothing. A slow drag (no coasting) brings it up first.
        bringOffBottomEdge(app, row)
        row.tap()
        let screen = app.descendants(matching: .any)[screenIdentifier]
        // A tap that lands while the swipe that brought the row up is
        // still coasting only stops the scroll; the row then needs a
        // second tap to open.
        if !screen.waitForExistence(timeout: 3), row.exists {
            capture(app, name: "debug-\(rowIdentifier)-after-first-tap")
            row.tap()
        }
        if !screen.waitForExistence(timeout: 10) {
            capture(app, name: "debug-\(rowIdentifier)-never-opened")
            XCTFail("secondary screens: \(screenIdentifier) never appeared")
        }
        capture(app, name: captureName)
        whileOpen?()
        let back = barControl(app, named: backTitle)
        XCTAssertTrue(back.waitForExistence(timeout: 10), "secondary screens: no way back from \(screenIdentifier)")
        back.tap()
    }

    /// A button in the navigation bar or its toolbar: the way back, Close.
    /// On the iPhone Duo with iOS 27.1 the back chevron sits beside the
    /// side status bar, outside the navigation bar's element, as a button
    /// with no label and the system's "BackButton" identifier (run
    /// 46292903411); a query for the page's name in the bar found nothing
    /// although the chevron was on the screen. XCTest also reported the
    /// bar's own buttons as "Other" there ("Automation type mismatch",
    /// run 46254711127). Whatever was there instead goes to the raw log.
    private func barControl(_ app: XCUIApplication, named name: String) -> XCUIElement {
        let isClose = name == "Close" || name == "סגירה"
        let button = (isClose ? app.buttons : app.navigationBars.buttons)[name].firstMatch
        if button.waitForExistence(timeout: 2) { return button }
        // With a page of Settings scrolled down on the iPhone Duo the
        // navigation bar, Close with it, is gone from the screen and from
        // the tree (run 46317911936); a drag the other way brings it back.
        if isClose {
            for _ in 0..<4 where !button.exists {
                let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
                from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
                _ = button.waitForExistence(timeout: 1.5)
            }
            if button.exists { return button }
        }
        let control = isClose
            ? app.descendants(matching: .any).matching(NSPredicate(format: "(label == %@ OR identifier == %@) AND elementType != %d", name, name, XCUIElement.ElementType.key.rawValue)).firstMatch
            : app.buttons.matching(identifier: "BackButton").firstMatch
        if !control.waitForExistence(timeout: 3) {
            print("no \(name) control on the screen: \(app.debugDescription)")
            return control
        }
        // A page under the one on top keeps its own way back in the tree.
        return isClose ? control : app.buttons.matching(identifier: "BackButton").allElementsBoundByIndex.last(where: \.isHittable) ?? control
    }

    /// At the largest text size, a conversation opened from a search keeps
    /// its "Next match" button in the bottom bar on screen, so the person can
    /// step to the next place the words were said.
    func testSearchResultNextMatchAtAccessibilityText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()

        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "search result: the settings button never appeared")
        // On an iPhone SE the bar had already slid below the screen's edge.
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        // At the largest text an iPhone SE's Settings run 23 pages, and 15
        // swipes stopped in the languages just above History (run
        // 46261694507).
        let historyRow = scrollDownUntilVisible(app, identifier: "historyRow", maxSwipes: 30)
        XCTAssertTrue(historyRow.exists, "search result: the history row never appeared")
        bringOffBottomEdge(app, historyRow)
        historyRow.tap()
        let historyScreen = app.descendants(matching: .any)["historyScreen"]
        if !historyScreen.waitForExistence(timeout: 3), historyRow.exists { historyRow.tap() }
        XCTAssertTrue(historyScreen.waitForExistence(timeout: 10), "search result: history never appeared")

        // The seeded conversation says "to take" (lakachat) twice.
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 3) { app.swipeDown() }
        // On the iPhone Duo the search field folds into a Search button in
        // the column beside the side status bar (run 46302217696).
        let searchButton = app.buttons["Search"].firstMatch
        if !search.waitForExistence(timeout: 3), searchButton.exists { searchButton.tap() }
        if !search.waitForExistence(timeout: 10) {
            capture(app, name: "debug-search-no-field")
            print("search result: no search field on the screen: \(app.debugDescription)")
        }
        XCTAssertTrue(search.exists, "search result: history has no search field")
        search.tap()
        search.typeText("לקחת\n")
        let result = app.descendants(matching: .any)["conversationRow"].firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 10), "search result: the seeded conversation was not found")
        bringOffBottomEdge(app, result)
        result.tap()
        let first = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "התוצאה הבאה (1")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10), "search result: the conversation has no Next match button")
        capture(app, name: "conversation-search-accessibility-text")
        XCTAssertTrue(first.isHittable, "search result: Next match is off the screen")
        first.tap()
        let second = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "התוצאה הבאה (2")).firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 10), "search result: Next match did not step to the second place")
        capture(app, name: "conversation-search-next-accessibility-text")
    }

    /// At the largest text size, with the keyboard up, the Say sheet's
    /// composer used to fill the sheet and leave the quick phrases no
    /// height. The whole sheet must scroll to them, in portrait and in
    /// landscape.
    func testTypeToSpeakQuickPhrasesReachableAtLargeText() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        let typeToSpeakButton = app.descendants(matching: .any)["typeToSpeakButton"]
        let revealControls = app.descendants(matching: .any)["showControlsButton"]
        // On a cold simulator the control bar can hide itself before the
        // first tap and the Say button then stays reported below the screen
        // edge, although the bar is drawn. Starting the app again gets it
        // back; a person would do the same.
        var tapped = false
        for _ in 0..<3 where !tapped {
            app.launch()
            _ = typeToSpeakButton.waitForExistence(timeout: 10)
            for _ in 0..<30 where !tapped {
                if typeToSpeakButton.isHittable {
                    typeToSpeakButton.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
                    tapped = true
                } else if revealControls.exists, revealControls.isHittable {
                    revealControls.tap()
                }
                if !tapped { Thread.sleep(forTimeInterval: 0.3) }
            }
            if !tapped { app.terminate() }
        }
        XCTAssertTrue(tapped, "say sheet: the button to open it never became tappable in three launches")
        let sayScreen = app.descendants(matching: .any)["typeToSpeakScreen"]
        if !sayScreen.waitForExistence(timeout: 4), typeToSpeakButton.exists {
            typeToSpeakButton.tap()
        }
        XCTAssertTrue(sayScreen.waitForExistence(timeout: 10), "say sheet: the screen never appeared")

        app.textFields.firstMatch.typeText("שלום")
        let header = app.descendants(matching: .any)["quickPhrasesHeader"]
        // Drags start in the gap between the navigation bar and the first
        // control, which is above the keyboard (a downward drag stops short
        // of it, as one that ends on it dismisses it) and never on the text
        // field: at the largest text size the field sits right under the
        // bar, and a drag that starts on it moves the cursor, not the sheet.
        func dragSheet(up: Bool, slow: Bool = false) {
            let bar = app.navigationBars.firstMatch.frame
            let window = app.windows.firstMatch.frame
            let startY = (bar.maxY + 12) / window.height
            var travel: CGFloat = up ? -50 : 50
            let keyboard = app.keyboards.firstMatch
            if !up, keyboard.exists {
                travel = max(10, min(travel, keyboard.frame.minY - 6 - (bar.maxY + 12)))
            }
            let endY = (bar.maxY + 12 + travel) / window.height
            // Where the field sits under that point, as it does at the top
            // of the sheet on the iPhone Duo (run 46317911936: 38 drags
            // that moved only the cursor), the drag starts in the margin
            // beside it.
            var startX: CGFloat = 0.5
            let field = app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch
            if field.exists, field.frame.minX > 12, field.frame.insetBy(dx: -2, dy: -2).contains(CGPoint(x: window.width / 2, y: bar.maxY + 12)) {
                startX = field.frame.minX / 2 / window.width
            }
            let end = app.coordinate(withNormalizedOffset: CGVector(dx: startX, dy: endY))
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: startX, dy: startY))
            if slow {
                start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
            } else {
                start.press(forDuration: 0.1, thenDragTo: end)
            }
        }
        // A fast swipe can flick the target past the top of the sheet in
        // landscape, where little of the sheet shows above the keyboard.
        // Once the target is in view there the swipes are slow and leave no flick.
        // A target that was seen and is gone again was swiped past: the swipe
        // that lost it is remembered, and the swipes go the other way until it
        // is back in view, so recovery swipes never cancel against forward ones.
        func reach(_ target: XCUIElement, startUp: Bool) {
            var seen = false
            var recoverUp: Bool?
            var lastUp = startUp
            var swipes = 0
            while !(target.exists && target.isHittable) && swipes < 40 {
                let up: Bool
                if target.exists {
                    seen = true
                    recoverUp = nil
                    up = target.frame.maxY >= app.navigationBars.firstMatch.frame.maxY
                } else if seen {
                    if recoverUp == nil { recoverUp = !lastUp }
                    up = recoverUp ?? startUp
                } else {
                    up = startUp
                }
                let window = app.windows.firstMatch.frame
                dragSheet(up: up, slow: target.exists && window.width > window.height)
                lastUp = up
                swipes += 1
            }
        }
        reach(header, startUp: true)
        capture(app, name: "type-to-speak-accessibility-text-phrases-reached")
        XCTAssertTrue(header.exists && header.isHittable, "say sheet: the quick phrases could not be scrolled into reach in portrait")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "say sheet: the keyboard went away before the quick phrases were reached in portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        defer {
            XCUIDevice.shared.orientation = .portrait
            let upright = NSPredicate { _, _ in
                let frame = app.windows.firstMatch.frame
                return frame.height > frame.width
            }
            _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: upright, object: nil)], timeout: 10)
            app.terminate()
        }
        let rotated = NSPredicate { _, _ in
            let frame = app.windows.firstMatch.frame
            return frame.width > frame.height
        }
        // The iPhone Duo stays upright when asked to turn (run 46254711127):
        // there the landscape part is skipped by name, never passed upright.
        try XCTSkipUnless(
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: rotated, object: nil)], timeout: 10) == .completed,
            "say sheet: this phone stayed upright when asked to turn, so there is no landscape to check"
        )
        let play = app.buttons["השמעה"].firstMatch
        reach(play, startUp: false)
        capture(app, name: "type-to-speak-accessibility-text-landscape")
        XCTAssertTrue(play.exists && play.isHittable, "say sheet: the Play button could not be reached in landscape")

        reach(header, startUp: true)
        capture(app, name: "type-to-speak-accessibility-text-landscape-phrases")
        XCTAssertTrue(header.exists && header.isHittable, "say sheet: the quick phrases could not be scrolled into reach in landscape")
        XCTAssertTrue(app.keyboards.firstMatch.exists, "say sheet: the keyboard is not showing where the quick phrases are reached in landscape")
    }

    private func nightAlerts(extraArguments: [String], name: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "hebrewDefault"] + extraArguments
        app.launch()
        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "\(name): the settings button never appeared")
        tapBarButtonWhenReachable(app, settingsButton, "settings", opens: "settingsScreen")
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "\(name): settings never appeared")
        openSettingsRow(app, rowIdentifier: "soundAlertsRow", screenIdentifier: "soundAlertsScreen", captureName: "\(name)-sound-alerts") {
            let row = self.scrollDownUntilVisible(app, identifier: "nightAlertsRow", maxSwipes: 20)
            XCTAssertTrue(row.exists, "\(name): the alerts-through-the-night row never appeared")
            XCTAssertTrue(row.label.contains("התראות במהלך הלילה"), "\(name): the row has the wrong name (\(row.label))")
            self.bringOffBottomEdge(app, row)
            row.tap()
            let screen = app.descendants(matching: .any)["nightAlertsScreen"]
            if !screen.waitForExistence(timeout: 3), row.exists { row.tap() }
            XCTAssertTrue(screen.waitForExistence(timeout: 10), "\(name): the page never opened")
            self.capture(app, name: "\(name)-top")
            let test = self.scrollDownUntilVisible(app, identifier: "nightAlertsTest", maxSwipes: 20)
            XCTAssertTrue(test.exists, "\(name): the test notification button never appeared")
            self.capture(app, name: "\(name)-bottom")
            let back = self.barControl(app, named: "צלילים בבית")
            XCTAssertTrue(back.waitForExistence(timeout: 10), "\(name): no way back to sound alerts")
            back.tap()
        }
    }

    func testNightAlertsDefaultText() throws {
        nightAlerts(extraArguments: [], name: "night-alerts")
    }

    func testNightAlertsAccessibilityText() throws {
        nightAlerts(extraArguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"], name: "night-alerts-accessibility-text")
    }
}

/// The main screens at the largest accessibility text size, English and
/// Hebrew, checked from the frames the accessibility tree reports: nothing
/// drawn off the side, no text or button over another, no label cut off
/// with an ellipsis, and the controls that matter reachable by scrolling.
extension OzenScreenshotUITests {
    private static let largestText = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

    private func largestTextProblems(_ app: XCUIApplication) -> [String] {
        let textual: Set<String> = ["text", "button", "field", "switch", "link", "segments", "picker", "slider", "stepper"]
        var found: [String] = []
        for attempt in 0..<2 {
            found = []
            guard let root = try? app.snapshot() else { return ["no accessibility snapshot"] }
            let window = root.frame
            var leaves: [ShownElement] = []
            var keyboards: [CGRect] = []
            collectShown(root, inBar: false, scrolls: false, into: &leaves, keyboards: &keyboards)
            let onScreen = leaves.compactMap { leaf -> ShownElement? in
                guard textual.contains(leaf.kind) else { return nil }
                let visible = leaf.frame.intersection(window)
                guard !visible.isNull, visible.width >= 1, visible.height >= 1 else { return nil }
                guard !keyboards.contains(where: { $0.intersects(visible) }) else { return nil }
                var shown = leaf
                shown.visible = visible
                return shown
            }
            for (index, first) in onScreen.enumerated() {
                if !first.scrolls, first.frame.minX < window.minX - 1 || first.frame.maxX > window.maxX + 1 {
                    found.append("off the side: \(first)")
                }
                if first.label.hasSuffix("…") || first.label.hasSuffix("...") {
                    found.append("cut off with an ellipsis: \(first)")
                }
                for second in onScreen[(index + 1)...] {
                    if first.scrolls != second.scrolls { continue }
                    if first.frame.contains(second.frame) || second.frame.contains(first.frame) { continue }
                    let shared = first.visible.intersection(second.visible)
                    if shared.width > 2, shared.height > 2 {
                        found.append("overlap: \(first) over \(second)")
                    }
                }
            }
            if found.isEmpty || attempt == 1 { break }
            Thread.sleep(forTimeInterval: 0.8)
        }
        return found
    }

    private func checkLargestTextLayout(_ app: XCUIApplication, _ screen: String, picture: String) {
        capture(app, name: picture)
        let problems = largestTextProblems(app)
        XCTAssertTrue(problems.isEmpty, "\(screen) at the largest text size:\n" + problems.joined(separator: "\n"))
    }

    private func reachByScrolling(_ app: XCUIApplication, _ element: XCUIElement, _ what: String) {
        var swipes = 0
        while !(element.exists && element.isHittable), swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(element.exists && element.isHittable, "\(what) cannot be reached by scrolling at the largest text size")
    }

    private func walkMainScreensAtLargestText(variant: String, prefix: String, historyTitle: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", variant] + Self.largestText
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 10), "\(prefix): the transcript never appeared")

        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "\(prefix): the settings button never appeared")
        tapBarButtonWhenReachable(app, settingsButton, prefix, opens: "settingsScreen")
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "\(prefix): settings never appeared")
        checkLargestTextLayout(app, "\(prefix) settings, top", picture: "\(prefix)-largest-text-settings-top")

        let quietHours = scrollDownUntilVisible(app, identifier: "quietHoursToggle")
        XCTAssertTrue(quietHours.exists && quietHours.isHittable, "\(prefix): the quiet hours switch cannot be reached by scrolling")
        checkLargestTextLayout(app, "\(prefix) settings, quiet hours", picture: "\(prefix)-largest-text-settings-quiet-hours")

        let historyRow = scrollDownUntilVisible(app, identifier: "historyRow")
        XCTAssertTrue(historyRow.exists, "\(prefix): the history row never appeared")
        checkLargestTextLayout(app, "\(prefix) settings, history row", picture: "\(prefix)-largest-text-settings-deep")
        bringOffBottomEdge(app, historyRow)
        historyRow.tap()
        let historyScreen = app.descendants(matching: .any)["historyScreen"]
        if !historyScreen.waitForExistence(timeout: 3), historyRow.exists { historyRow.tap() }
        XCTAssertTrue(historyScreen.waitForExistence(timeout: 10), "\(prefix): history never appeared")
        checkLargestTextLayout(app, "\(prefix) history, top", picture: "\(prefix)-largest-text-history-top")

        let conversationRow = scrollDownUntilVisible(app, identifier: "conversationRow")
        XCTAssertTrue(conversationRow.exists, "\(prefix): the saved conversation has no row in history")
        checkLargestTextLayout(app, "\(prefix) history, conversation list", picture: "\(prefix)-largest-text-history-list")
        bringOffBottomEdge(app, conversationRow)
        conversationRow.tap()
        let back = barControl(app, named: historyTitle)
        if !back.waitForExistence(timeout: 3), conversationRow.exists { conversationRow.tap() }
        XCTAssertTrue(back.waitForExistence(timeout: 10), "\(prefix): the conversation never opened")
        checkLargestTextLayout(app, "\(prefix) conversation, top", picture: "\(prefix)-largest-text-conversation-top")
        app.swipeUp()
        checkLargestTextLayout(app, "\(prefix) conversation, summary", picture: "\(prefix)-largest-text-conversation-summary")
        XCTAssertTrue(back.exists, "\(prefix): the way back from the conversation is gone")
    }

    func testEnglishCaptionScreenAtLargestText() throws {
        try checkCaptionScreenAtLargestText(variant: "galleryDark", pictures: "english-largest-text-captions")
    }

    func testEnglishMainScreensAtLargestText() throws {
        try walkMainScreensAtLargestText(variant: "galleryDark", prefix: "english", historyTitle: "History")
    }

    func testHebrewMainScreensAtLargestText() throws {
        try walkMainScreensAtLargestText(variant: "hebrewDefault", prefix: "hebrew", historyTitle: "היסטוריה")
    }

    private func checkOnboardingFirstPageAtLargestText(variant: String, prefix: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", variant] + Self.largestText
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["onboardingScreen"].waitForExistence(timeout: 10), "\(prefix): the first page never appeared")
        Thread.sleep(forTimeInterval: 0.5)
        checkLargestTextLayout(app, "\(prefix) onboarding, first page", picture: "\(prefix)-largest-text-onboarding-page1")
        let next = app.descendants(matching: .any)["onboardingNextButton"]
        let skip = app.descendants(matching: .any)["onboardingSkipButton"]
        XCTAssertTrue(next.waitForExistence(timeout: 5) && skip.exists, "\(prefix): no Next or Skip on the first page")
        reachByScrolling(app, next, "\(prefix): Next")
        reachByScrolling(app, skip, "\(prefix): Skip")
        let window = app.windows.firstMatch.frame
        for (name, button) in [("Next", next), ("Skip", skip)] {
            XCTAssertTrue(window.insetBy(dx: -1, dy: -1).contains(button.frame), "\(prefix): \(name) runs off the screen (\(button.frame) in \(window))")
        }
        app.swipeUp()
        Thread.sleep(forTimeInterval: 0.5)
        checkLargestTextLayout(app, "\(prefix) onboarding, first page scrolled", picture: "\(prefix)-largest-text-onboarding-page1-scrolled")
        let lastText = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'What' OR label BEGINSWITH 'מה שאומרים'")).firstMatch
        XCTAssertTrue(lastText.exists, "\(prefix): the first page's explanation is missing")
        XCTAssertLessThanOrEqual(lastText.frame.maxY, next.frame.minY + 1, "\(prefix): the first page's explanation still runs under Next after scrolling to its end (text \(lastText.frame), Next \(next.frame))")
    }

    func testEnglishOnboardingFirstPageAtLargestText() throws {
        try checkOnboardingFirstPageAtLargestText(variant: "onboardingEnglish", prefix: "english")
    }

    func testHebrewOnboardingFirstPageAtLargestText() throws {
        try checkOnboardingFirstPageAtLargestText(variant: "onboarding", prefix: "hebrew")
    }
}
