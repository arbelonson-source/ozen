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
        var viewport: CGRect?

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
    private func collectShown(_ node: XCUIElementSnapshot, inBar: Bool, scrolls: Bool, viewport: CGRect? = nil, into leaves: inout [ShownElement], keyboards: inout [CGRect]) -> Bool {
        if node.elementType == .keyboard {
            keyboards.append(node.frame)
            return true
        }
        let bar = inBar || [.navigationBar, .toolbar, .tabBar].contains(node.elementType)
        let scroll = scrolls || [.scrollView, .table, .collectionView].contains(node.elementType)
        let clip = node.elementType == .scrollView ? node.frame : viewport
        var hasShownChild = false
        for child in node.children {
            if collectShown(child, inBar: bar, scrolls: scroll, viewport: clip, into: &leaves, keyboards: &keyboards) {
                hasShownChild = true
            }
        }
        guard let kind = Self.shownKinds[node.elementType] else { return hasShownChild }
        if !hasShownChild {
            leaves.append(ShownElement(kind: kind, label: node.label.isEmpty ? node.identifier : node.label, frame: node.frame, inBar: bar, scrolls: scroll, viewport: clip))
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
        app.launchArguments = ["-uiTestScreenshots", variant, "-uiTestCaptionGallery"]
        app.launch()

        let transcript = app.descendants(matching: .any)["transcriptScroll"]
        XCTAssertTrue(transcript.waitForExistence(timeout: 10), "\(name): the transcript never appeared")
        capture(app, name: "\(name)-controls-visible")
        for banner in ["awayAlertsBlockedBanner", "listeningCutBanner"] {
            XCTAssertFalse(app.descendants(matching: .any)[banner].exists, "\(name): unexpected \(banner)")
        }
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

    private func fixWordSheet(variant: String, name: String, lineText: String, menuTitle: String, saveTitle: String,
                              hintField: String, wordButton: String, replacement: String, corrected: String) throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", variant, "-uiTestDelayBarRehide"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 10), "\(name): the captions never appeared")
        XCTAssertTrue(showControlBarFreshly(app), "The controls must settle before holding a line")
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
        let cancel = app.buttons[variant == "hebrewDefault" ? "ביטול" : "Cancel"].firstMatch
        XCTAssertTrue(cancel.isHittable)
        XCTAssertGreaterThanOrEqual(cancel.frame.width, 52)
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
        let always = app.switches.firstMatch
        XCTAssertTrue(always.waitForExistence(timeout: 5) && always.isHittable, "\(name): Fix it every time is out of reach")
        print("FIX-WORD-FRAMES \(name) open: word \(word.frame), save \(app.buttons[saveTitle].frame)")
        XCTAssertGreaterThanOrEqual(word.frame.height, 44, "\(name): the word button is \(word.frame.height) pt tall, under the 44-point touch target (\(word.frame))")
        XCTAssertGreaterThanOrEqual(word.frame.width, 44, "\(name): the word button is \(word.frame.width) pt wide, under the 44-point touch target (\(word.frame))")
        word.tap()
        Thread.sleep(forTimeInterval: 0.5)
        settle(word)
        print("FIX-WORD-FRAMES \(name) typing: word \(word.frame), save \(app.buttons[saveTitle].frame)")
        XCTAssertGreaterThanOrEqual(word.frame.height, 44, "\(name): with the keyboard up the word button is \(word.frame.height) pt tall, under the 44-point touch target (\(word.frame))")
        capture(app, name: name)

        // Type into the field the word selected. Tapping or scrolling to
        // the preview here would hide a regression on shorter screens.
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        app.typeText(replacement)
        let preview = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", corrected)).firstMatch
        guard preview.waitForExistence(timeout: 5) else {
            capture(app, name: "\(name)-missing-preview")
            return XCTFail("Missing corrected caption in \(name)")
        }
        settle(preview)
        capture(app, name: "\(name)-preview")
        XCTAssertTrue(keyboard.exists && preview.isHittable && app.buttons[saveTitle].isEnabled)
        XCTAssertGreaterThanOrEqual(preview.frame.minY, app.buttons[saveTitle].frame.maxY)
        XCTAssertLessThanOrEqual(preview.frame.maxY, keyboard.frame.minY)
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
        try fixWordSheet(variant: "hebrewDefault", name: "fix-word-sheet-hebrew", lineText: "בוקר טוב", menuTitle: "תיקון מילה", saveTitle: "שמירה", hintField: "או הקלידו את המילה השגויה", wordButton: "בוקר",
                         replacement: "יום", corrected: "יום טוב")
    }

    func testFixWordSheetEnglish() throws {
        try fixWordSheet(variant: "galleryDark", name: "fix-word-sheet-english", lineText: "Good morning", menuTitle: "Fix a word", saveTitle: "Save", hintField: "Or type the wrong word", wordButton: "morning",
                         replacement: "evening", corrected: "Good evening")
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

    func testOceanCaptions() throws {
        try run(variant: "galleryOcean", name: "english-ocean")
    }

    func testPaperCaptionsInHebrew() throws {
        try run(variant: "hebrewGalleryPaper", name: "hebrew-paper")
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
    func testNewestLineClearsRevealAtLargestText() throws {
        for language in ["hebrew", "english", "german"] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestScreenshots", "hebrewLargeText", "-uiTestUILanguage", language,
                                   "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
            app.launch()
            defer { app.terminate() }
            let reveal = app.buttons["showControlsButton"].firstMatch
            XCTAssertTrue(reveal.waitForExistence(timeout: 20))
            Thread.sleep(forTimeInterval: 1.5)
            let rows = app.descendants(matching: .any).matching(identifier: "captionRow").allElementsBoundByIndex
            let last = try XCTUnwrap(rows.last)
            XCTAssertTrue(app.windows.firstMatch.frame.intersects(last.frame))
            XCTAssertLessThanOrEqual(last.frame.maxY, reveal.frame.minY + 1, language)
            capture(XCUIScreen.main.screenshot(), name: "reveal-\(language)")
        }
    }

    func testNewestLineClearsTheBarWhenItComesBack() throws {
        let configs: [(name: String, category: String?, landscape: Bool)] = [
            ("portrait", nil, false),
            ("landscape-accessibility-text", "UICTContentSizeCategoryAccessibilityXXXL", true),
        ]
        for config in configs {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestScreenshots", "hebrewLargeText", "-uiTestDelayBarRehide"] + (config.category.map { ["-UIPreferredContentSizeCategoryName", $0] } ?? [])
            app.launch()
            defer {
                XCUIDevice.shared.orientation = .portrait
                app.terminate()
            }
            if config.landscape { XCUIDevice.shared.orientation = .landscapeLeft }

            let transcript = app.descendants(matching: .any)["transcriptScroll"]
            XCTAssertTrue(transcript.waitForExistence(timeout: 10), "\(config.name): the transcript never appeared")
            let reveal = app.descendants(matching: .any)["showControlsButton"]
            guard reveal.waitForExistence(timeout: 20) else {
                XCTFail("\(config.name): the control bar never auto-hid")
                continue
            }
            reveal.tap()
            // The slide and the scroll back to the newest line both animate.
            Thread.sleep(forTimeInterval: 1.5)
            // Read the line and the top of the whole bar in the same layout.
            func elements(_ node: XCUIElementSnapshot) -> [XCUIElementSnapshot] {
                [node] + node.children.flatMap { elements($0) }
            }
            let screen = try app.snapshot()
            XCTAssertEqual(screen.frame.width > screen.frame.height, config.landscape, config.name)
            let nodes = elements(screen)
            capture(XCUIScreen.main.screenshot(), name: "newest-line-\(config.name)")
            guard !nodes.contains(where: { $0.identifier == "showControlsButton" }),
                  let bar = nodes.first(where: { $0.identifier == "controlBar" }),
                  !bar.frame.isEmpty, screen.frame.contains(bar.frame) else {
                XCTFail("\(config.name): the bar did not stay on screen after the tap")
                continue
            }
            guard let last = nodes.first(where: { $0.identifier == "captionRow" && $0.label.contains("עוד לא ברור לי אם") }),
                  !last.frame.isEmpty, screen.frame.intersects(last.frame) else {
                XCTFail("\(config.name): the newest caption row is not on the screen")
                continue
            }
            // The bar background extends 12 points above its accessibility group.
            let top = bar.frame.minY - 12
            XCTAssertLessThanOrEqual(last.frame.maxY, top + 1, "\(config.name): the newest line (\(last.frame)) is under the bar (\(bar.frame))")
            let settings = app.descendants(matching: .any)["settingsButton"]
            tapBarButtonWhenReachable(app, settings, config.name, opens: "settingsScreen")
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

    func testAppStoreEnglish() throws {
        storeScreenshots(hebrew: false)
    }

    func testAppStoreHebrew() throws {
        storeScreenshots(hebrew: true)
    }

    private func storeScreenshots(hebrew: Bool) {
        let prefix = hebrew ? "store-he" : "store-en"
        let dark = hebrew ? "hebrewDefault" : "galleryDark"
        let light = hebrew ? "hebrewGalleryLight" : "galleryLight"
        let app = XCUIApplication()
        let pad = UIDevice.current.userInterfaceIdiom == .pad

        let reply = hebrew ? "אפשר לחזור על זה קצת יותר לאט?" : (pad ? "Could you say that again, a bit slower?" : "A little slower, please?")
        func launch(_ variant: String, doorbell: Bool = false, textSize: String? = nil) {
            app.launchArguments = ["-uiTestScreenshots", variant, "-uiTestCaptionGallery", "-uiTestStore"]
            if pad { app.launchArguments.append("-uiTestStorePad") }
            if doorbell { app.launchArguments.append("-uiTestDoorbell") }
            if let textSize { app.launchArguments += ["-uiTestStoreReply", "-UIPreferredContentSizeCategoryName", textSize] }
            app.launch()
            XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 10))
        }

        launch(dark)
        capture(app, name: "\(prefix)-1-captions")
        app.terminate()
        launch(light)
        capture(app, name: "\(prefix)-2-light")
        app.terminate()
        launch(dark, doorbell: true)
        let bell = hebrew ? "צלצול בדלת" : "Doorbell"
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", bell)).firstMatch.waitForExistence(timeout: 5))
        capture(app, name: "\(prefix)-3-doorbell")
        app.terminate()
        launch(dark, textSize: "UICTContentSizeCategoryXXL")
        let say = app.descendants(matching: .any)["typeToSpeakButton"]
        tapBarButtonWhenReachable(app, say, prefix, opens: "typeToSpeakScreen")
        XCTAssertTrue(app.descendants(matching: .any)["typeToSpeakScreen"].waitForExistence(timeout: 10))
        app.textFields.firstMatch.typeText(reply)
        let tip = app.buttons["Continue"]
        if tip.waitForExistence(timeout: 2) { tip.tap() }
        if hebrew {
            app.buttons["hideReplyKeyboard"].tap()
            XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
            if pad {
                let bar = app.navigationBars.firstMatch
                let grip = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
                grip.press(forDuration: 0.15, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.04)))
            } else {
                app.navigationBars.firstMatch.swipeUp()
            }
        }
        capture(app, name: "\(prefix)-4-reply")
        app.buttons["bigTextButton"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["bigTextScreen"].waitForExistence(timeout: 10))
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        if pad {
            app.buttons["bigTextClear"].tap()
            let message = hebrew
                ? "אפשר לחזור על זה\nקצת יותר לאט?\n\nהכתוביות מולי,\nתנו לי רגע לקרוא.\n\nואפשר לדבר\nאחד אחד?\n\nתודה!"
                : "Could you say that\na bit slower?\n\nI’m reading the captions.\nGive me a moment.\n\nCould we speak\none at a time?\n\nThank you!"
            editor.typeText(message)
        } else {
            let more = hebrew ? "רק רגע, עוד לא סיימתי לקרוא." : "Just a moment, I’m reading the captions."
            editor.typeText("\n\n" + more)
        }
        let start = editor.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
        start.press(forDuration: 0.05, thenDragTo: end)
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        capture(app, name: "\(prefix)-5-big-letters")
        app.terminate()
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
            for identifier in ["settingsButton", "typeToSpeakButton", "historyButton", "clearButton"] {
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
            for identifier in ["settingsButton", "typeToSpeakButton", "historyButton", "clearButton"] {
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
    func testRevealedSettingsButtonStaysInsideWindowAtLargestText() {
        assertRevealedSettingsButtonStaysInsideWindowAtLargestText()
    }

    func testRevealedSettingsButtonStaysInsideIPadWindowAfterRotationAtLargestText() {
        assertRevealedSettingsButtonStaysInsideWindowAtLargestText(rotateBeforeReveal: true)
    }

    private func assertRevealedSettingsButtonStaysInsideWindowAtLargestText(rotateBeforeReveal: Bool = false) {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "english"] + Self.largestText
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
        for identifier in ["settingsButton", "typeToSpeakButton", "historyButton", "clearButton", "transcriptScroll"] {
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

    func testShowCompletedVoiceImportOnOpeningSettings() {
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launchArguments = ["-uiTestScreenshots", "english", "-uiTestPaused", "-uiTestPendingVoiceImport"]
        app.launch()
        defer { app.terminate() }
        let settings = app.buttons["settingsButton"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        tapBarButtonWhenReachable(app, settings, "voice import", opens: "settingsScreen")
        let summary = app.alerts.staticTexts["Added: Dana"]
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(summary.waitForNonExistence(timeout: 5))
        barControl(app, named: "Close").tap()
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForNonExistence(timeout: 10))
        openSettings(app, "voice import acknowledged")
        let button = scrollDownUntilVisible(app, identifier: "importRecordingsButton", maxSwipes: 30)
        XCTAssertTrue(button.exists && button.isEnabled)
        XCTAssertFalse(summary.exists)
    }

    func testHideOnlyOneSavedSpeaker() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "galleryDark", "-uiTestWalk", "savedVoices"]
        app.launch()
        let form = app.descendants(matching: .any)["settingsScreen"]
        let names = ["Dana", "Dana Abrahami"]

        func check(_ control: XCUIElement, on: Bool) {
            let value = NSPredicate(format: "value == %@ OR value == %@", on ? "1" : "0", NSNumber(value: on))
            let state = XCTNSPredicateExpectation(predicate: value, object: control)
            XCTAssertEqual(XCTWaiter.wait(for: [state], timeout: 5), .completed,
                           "\(control.identifier) expected \(on ? "on" : "off"), got \(String(describing: control.value))")
        }

        for reopened in [false, true] {
            openSettings(app, "saved speakers")
            let rows = names.map { name in
                app.descendants(matching: .any).matching(identifier: "hideSpeakerToggle-\(name)").firstMatch
            }
            // Drag within the iPad sheet and hold before lifting so both rows stay in view.
            let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.78))
            let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.34))
            let bounds = form.frame.insetBy(dx: -1, dy: -1)
            func visible() -> Bool {
                rows.allSatisfy { $0.exists && bounds.contains($0.frame) && $0.isHittable }
            }
            for _ in 0..<30 {
                if visible() { break }
                start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.2)
            }
            guard visible() else {
                capture(app, name: "saved-speakers-not-found")
                XCTFail("Both saved speaker switches must be visible in Settings")
                return
            }

            let controls = zip(rows, names).map { row, name in
                let knob = row.switches.firstMatch
                let control = knob.exists ? knob : row
                XCTAssertTrue(control.elementType == .switch || control.elementType == .toggle)
                XCTAssertTrue(control.isEnabled && control.isHittable)
                XCTAssertTrue(row.label.contains(name) && row.label.contains("Don't caption this person"), row.label)
                return control
            }
            XCTAssertFalse(rows[0].label.contains("Abrahami"))
            check(controls[0], on: reopened)
            check(controls[1], on: false)
            capture(app, name: reopened ? "saved-speakers-dana-hidden" : "saved-speakers-default")
            if reopened { return }

            controls[0].tap()
            check(controls[0], on: true)
            check(controls[1], on: false)
            barControl(app, named: "Close").tap()
            XCTAssertTrue(form.waitForNonExistence(timeout: 10), "Settings did not close")
        }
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
        XCTAssertTrue(showControlBarFreshly(app))
        app.buttons["settingsButton"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10))
        let micPickerButton = app.descendants(matching: .any)["micPickerButton"]
        XCTAssertTrue(micPickerButton.waitForExistence(timeout: 10), "english: the mic picker button never appeared")
        XCTAssertTrue(micPickerButton.isHittable)
        XCTAssertGreaterThanOrEqual(micPickerButton.frame.height, 44)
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

    func testCaptionControlsKeepTheirPlacesDuringAReply() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "english", "-uiTestPaused", "-uiTestHoldReply",
                               "-UIPreferredContentSizeCategoryName", UIContentSizeCategory.large.rawValue]
        app.launch()
        let replyID = "typeToSpeakButton"
        let controls = ["settingsButton", replyID, "historyButton", "clearButton"]
            .map { app.descendants(matching: .any)[$0] }
        let say = controls[1]
        XCTAssertTrue(say.waitForExistence(timeout: 15))
        let before = controls.map(\.frame)
        let row = before.sorted { $0.minX < $1.minX }
        if app.windows.firstMatch.frame.width < 600 {
            for (left, right) in zip(row, row.dropFirst()) {
                XCTAssertEqual(left.width, right.width, accuracy: 1)
                XCTAssertEqual(right.minX - left.maxX, 8, accuracy: 1)
            }
        }
        for frame in row {
            XCTAssertGreaterThanOrEqual(min(frame.width, frame.height), 44)
        }
        capture(app, name: "reply-controls-before")

        say.tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(String(repeating: "Please give me a moment to read the rest of your message. ", count: 4))
        let composerStop = app.buttons["stopSpeakingButton"]
        XCTAssertFalse(composerStop.isEnabled)
        app.buttons["Play"].tap()
        XCTAssertTrue(composerStop.isEnabled)
        barControl(app, named: "Close").tap()
        let stop = app.buttons.matching(identifier: replyID)
            .matching(NSPredicate(format: "label == %@", "Stop speaking")).firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        XCTAssertEqual(controls.map(\.frame), before)
        capture(app, name: "reply-controls-speaking")

        stop.tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 5))
        XCTAssertEqual(say.label, "Say something out loud")
        XCTAssertEqual(controls.map(\.frame), before)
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

    func testOpeningTheHomeComputerGuideLeavesTheCodeAsADraft() throws {
        let app = XCUIApplication()
        continueAfterFailure = false
        app.launchArguments = ["-uiTestScreenshots", "homeServer", "-uiTestUILanguage", "english", "-uiTestPaused", "-uiTestFirstPairingWriteFails"]
        app.launch()
        defer { app.terminate() }
        let settings = app.buttons["settingsButton"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        tapBarButtonWhenReachable(app, settings, "home computer guide", opens: "settingsScreen")
        let form = app.descendants(matching: .any)["settingsScreen"].firstMatch
        XCTAssertTrue(form.waitForExistence(timeout: 10), "The Settings button did not open Settings")
        let guide = app.descendants(matching: .any)["homeServerGuideRow"].firstMatch
        try jumpToSettingsSection("Home computer", in: app, row: guide, picture: "before-code")
        let field = scrollDownUntilVisible(app, identifier: "homeServerCodeField")
        XCTAssertTrue(field.exists)
        bringOffBottomEdge(app, field)
        field.tap()
        field.typeText("123")
        let save = app.buttons["Save code"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        if !guide.isHittable {
            try jumpToSettingsSection("Home computer", in: app, row: guide, picture: "before-guide")
        }
        guide.tap()
        XCTAssertTrue(app.descendants(matching: .any)["homeServerGuideScreen"].waitForExistence(timeout: 10))
        barControl(app, named: "Settings").tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5), "Looking up the code must leave the unfinished entry unsaved")
        barControl(app, named: "Close").tap()
        let failure = app.alerts.staticTexts["The code wasn’t saved. Try again."]
        XCTAssertTrue(failure.waitForExistence(timeout: 5), "Close must be the first write and report its failure")
        let retry = app.alerts.buttons["Try again"]
        XCTAssertTrue(retry.exists)
        retry.tap()
        XCTAssertTrue(form.waitForNonExistence(timeout: 10), "Settings should close after a successful retry")
        XCTAssertTrue(settings.waitForExistence(timeout: 10), "Retry should return to captions")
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
        let summary = app.descendants(matching: .any)["historySummaryDisclosure"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        summary.tap()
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

        XCTAssertTrue(showControlBarFreshly(app))
        app.buttons["settingsButton"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10))
        let micPickerButton = app.descendants(matching: .any)["micPickerButton"]
        XCTAssertTrue(micPickerButton.waitForExistence(timeout: 10), "secondary screens: the mic picker button never appeared")
        XCTAssertTrue(micPickerButton.isHittable)
        XCTAssertGreaterThanOrEqual(micPickerButton.frame.height, 44)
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

    private func tapBarButtonWhenReachable(_ app: XCUIApplication, _ button: XCUIElement, _ prefix: String, opens screenIdentifier: String) {
        let revealControls = app.descendants(matching: .any)["showControlsButton"]
        let window = app.windows.firstMatch.frame
        for _ in 0..<3 {
            var reachable = false
            var last = CGRect.null
            for _ in 0..<20 {
                // Whole on screen and resting where it was half a second ago:
                // a bar still sliding in is hittable but moves under the tap. A
                // fixed margin from the bottom never held on an iPhone SE, whose
                // bar sits lower with no home indicator below it.
                // XCTest returned (-1, -1) even when a tap opened Settings
                // (run 52157657397). Tap the stable center and check the destination.
                let frame = button.exists ? button.frame : .null
                if !frame.isEmpty, window.contains(frame), frame == last, button.isEnabled {
                    reachable = true
                    break
                }
                last = frame
                if revealControls.exists, revealControls.isHittable { revealControls.tap() }
                Thread.sleep(forTimeInterval: 0.5)
            }
            guard reachable else {
                XCTFail("\(prefix): \(button.identifier) never settled on screen while enabled")
                return
            }
            // At its frame, not through the element: the bar can start hiding
            // between the check and the tap, and the element's own tap then
            // failed scrolling it back into view (iPhone Duo, run 46302217696).
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            // A tap that landed as the bar slid away opens nothing (the
            // Duo, run 46317911936: the picture showed the bar gone and the
            // captions unchanged): the bar is brought back and tapped again.
            if app.descendants(matching: .any)[screenIdentifier].waitForExistence(timeout: 3) { return }
        }
        XCTFail("\(prefix): tapping \(button.identifier) did not open \(screenIdentifier)")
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
            while swipes < 40 {
                let window = app.windows.firstMatch.frame
                let frame = target.exists ? target.frame : .zero
                let bar = app.navigationBars.firstMatch.frame
                let keyboard = app.keyboards.firstMatch
                let bottom = keyboard.exists ? keyboard.frame.minY : window.maxY
                let up: Bool
                // While rotating, the old accessibility element can still
                // exist with an empty frame. It has no valid hit point and
                // tells us nothing about the direction to scroll.
                if !frame.isEmpty {
                    if frame.maxY > bar.maxY, frame.minY < bottom, target.isHittable { return }
                    seen = true
                    recoverUp = nil
                    up = frame.midY >= (bar.maxY + bottom) / 2
                } else if seen {
                    if recoverUp == nil { recoverUp = !lastUp }
                    up = recoverUp ?? startUp
                } else {
                    up = startUp
                }
                dragSheet(up: up, slow: window.width > window.height)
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
        // Wait for the keyboard as well as the window to finish rotating.
        let wideKeyboard = NSPredicate { _, _ in
            let keyboard = app.keyboards.firstMatch
            return keyboard.exists && keyboard.frame.width > app.windows.firstMatch.frame.height
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: wideKeyboard, object: nil)], timeout: 10), .completed)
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

    func testCloudFallbackPauseOffersContinueAtLargestText() {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "cloudLanguageFallbackEnglish"] + Self.largestText
        app.launch()

        let pause = app.buttons["Pause captions"].firstMatch
        let resume = app.buttons["Resume, Continue captions"].firstMatch
        let window = app.windows.firstMatch
        guard showControlBarFreshly(app), pause.isHittable, window.frame.contains(pause.frame) else {
            XCTFail("Pause was outside the visible toolbar before the tap. Window: \(window.frame); Pause: \(pause.frame)")
            return
        }
        print("Pause frame before the tap: \(pause.frame)")
        capture(app, name: "cloud-fallback-before-pause")
        pause.tap()
        if !resume.isHittable { _ = showControlBarFreshly(app) }
        capture(app, name: "cloud-fallback-after-pause")
        XCTAssertTrue(resume.isHittable, "Continue was unavailable after one standard Pause tap. \(app.debugDescription)")
    }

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
                    // Lines behind a separate strip still have their full
                    // frames. Keep full bounds within each scroll view.
                    var shared = first.visible.intersection(second.visible)
                    if let a = first.viewport, let b = second.viewport, a != b {
                        shared = shared.intersection(a).intersection(b)
                    }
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
        let summary = app.descendants(matching: .any)["historySummaryDisclosure"].firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 10) && summary.isHittable)
        summary.tap()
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

    func testHomeServerUpdateNoticesAtLargestText() throws {
        for (variant, prefix) in [("homeServerOutOfDate", "english"), ("homeServerOutOfDateGerman", "german")] {
            let app = XCUIApplication()
            app.launchArguments = ["-uiTestScreenshots", variant] + Self.largestText
            app.launch()
            XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 10), "\(prefix): the transcript never appeared")
            let banner = app.descendants(matching: .any)["homeServerUpdateBanner"]
            XCTAssertTrue(banner.waitForExistence(timeout: 10), "\(prefix): the home computer update banner never appeared")
            Thread.sleep(forTimeInterval: 0.5)
            capture(app, name: "\(prefix)-largest-text-home-update-banner")
            let close = app.descendants(matching: .any)["homeServerUpdateBannerClose"]
            XCTAssertTrue(close.exists && close.isHittable && close.frame.width >= 44 && close.frame.height >= 44, "\(prefix): the banner's close button cannot be tapped (\(close.frame))")
            let window = app.windows.firstMatch
            var swipes = 0
            while banner.frame.maxY > window.frame.maxY * 0.55, swipes < 8 {
                let from = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.38))
                let to = window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.14))
                from.press(forDuration: 0.05, thenDragTo: to)
                swipes += 1
            }
            XCTAssertLessThanOrEqual(banner.frame.maxY, window.frame.maxY * 0.55, "\(prefix): the end of the update banner cannot be scrolled into view (\(banner.frame))")
            capture(app, name: "\(prefix)-largest-text-home-update-banner-end")

            let settingsButton = app.descendants(matching: .any)["settingsButton"]
            XCTAssertTrue(settingsButton.waitForExistence(timeout: 10), "\(prefix): the settings button never appeared")
            tapBarButtonWhenReachable(app, settingsButton, prefix, opens: "settingsScreen")
            XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "\(prefix): settings never appeared")
            let note = scrollDownUntilVisible(app, identifier: "homeServerUpdateNote", maxSwipes: 40)
            XCTAssertTrue(note.exists && note.isHittable, "\(prefix): the home computer update note cannot be reached by scrolling")
            checkLargestTextLayout(app, "\(prefix) settings with the home computer update note", picture: "\(prefix)-largest-text-home-update-note")
            XCTAssertTrue(note.label.hasSuffix("…") == false && note.frame.maxX <= app.windows.firstMatch.frame.maxX + 1, "\(prefix): the update note is cut off (\(note.frame))")
            app.terminate()
        }
    }

    func testEnglishOnboardingFirstPageAtLargestText() throws {
        try checkOnboardingFirstPageAtLargestText(variant: "onboardingEnglish", prefix: "english")
    }

    func testHebrewOnboardingFirstPageAtLargestText() throws {
        try checkOnboardingFirstPageAtLargestText(variant: "onboarding", prefix: "hebrew")
    }
}

/// The pieces added from 2026-12-16 on, at the largest text size, English
/// and Hebrew: the carbon monoxide alert, the camera light setting, sharing
/// a conversation as subtitles, and the home computer's busy and wrong-answer
/// notices.
extension OzenScreenshotUITests {
    private static let newPieceLanguages = ["english", "hebrew"]

    private func launchNewPiece(_ language: String, _ extra: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "english", "-uiTestUILanguage", language] + Self.largestText + extra
        app.launch()
        return app
    }

    private func openSettings(_ app: XCUIApplication, _ prefix: String) {
        let settingsButton = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 15), "\(prefix): the settings button never appeared")
        tapBarButtonWhenReachable(app, settingsButton, prefix, opens: "settingsScreen")
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "\(prefix): settings never appeared")
    }

    private func openSoundAlerts(_ app: XCUIApplication, _ prefix: String) {
        openSettings(app, prefix)
        let row = scrollDownUntilVisible(app, identifier: "soundAlertsRow", maxSwipes: 30)
        XCTAssertTrue(row.exists, "\(prefix): the sound alerts row never appeared")
        bringOffBottomEdge(app, row)
        row.tap()
        let screen = app.descendants(matching: .any)["soundAlertsScreen"]
        if !screen.waitForExistence(timeout: 3), row.exists { row.tap() }
        XCTAssertTrue(screen.waitForExistence(timeout: 10), "\(prefix): the sound alerts screen never opened")
    }

    func testCarbonMonoxideAlertAtLargestText() throws {
        for (language, name) in [("english", "Carbon monoxide alarm"), ("hebrew", "גלאי פחמן חד־חמצני")] {
            let app = launchNewPiece(language, ["-uiTestAwaySound", "carbon_monoxide_alarm"])
            let banner = app.descendants(matching: .any)["awaySoundBanner"]
            XCTAssertTrue(banner.waitForExistence(timeout: 20), "\(language): the carbon monoxide banner never appeared")
            let strip = app.scrollViews.containing(.any, identifier: "awaySoundBanner").firstMatch
            let captions = app.scrollViews.containing(.any, identifier: "transcriptScroll").firstMatch
            XCTAssertTrue(strip.exists && captions.exists)
            XCTAssertGreaterThan(strip.frame.height, 44)
            XCTAssertGreaterThan(captions.frame.height, 44)
            XCTAssertLessThanOrEqual(strip.frame.maxY, captions.frame.minY + 0.5)
            XCTAssertGreaterThan(banner.frame.intersection(strip.frame).height, 44)
            XCTAssertTrue(banner.isHittable)
            XCTAssertGreaterThanOrEqual(banner.frame.minY, strip.frame.minY - 1)
            XCTAssertLessThanOrEqual(banner.frame.maxY, strip.frame.maxY + 1)
            checkLargestTextLayout(app, "\(language) carbon monoxide banner", picture: "\(language)-largest-text-carbon-monoxide-banner")
            XCTAssertTrue(banner.label.contains(name), "\(language): the banner does not name the alarm (\(banner.label))")
            XCTAssertTrue(banner.frame.width <= app.windows.firstMatch.frame.width + 1, "\(language): the carbon monoxide banner runs off the side (\(banner.frame))")
            openSoundAlerts(app, language)
            let row = scrollDownUntilVisible(app, identifier: "soundRow-carbon_monoxide_alarm", maxSwipes: 30)
            XCTAssertTrue(row.exists, "\(language): the carbon monoxide row never appeared in the sound list")
            checkLargestTextLayout(app, "\(language) carbon monoxide row", picture: "\(language)-largest-text-carbon-monoxide-row")
            app.terminate()
        }
    }

    func testCameraLightSettingAndSamplesAtLargestText() throws {
        for language in Self.newPieceLanguages {
            for (suffix, extra) in [("no-light", [String]()), ("toggle", ["-uiTestCameraLight"])] {
                let app = launchNewPiece(language, ["-uiTestPaused"] + extra)
                openSoundAlerts(app, language)
                let toggle = app.descendants(matching: .any)["flashCameraLightToggle"]
                let words = language == "english" ? ["This phone has no camera light", "Flash the camera light"] : ["בטלפון הזה אין פנס מצלמה", "הבהוב בפנס המצלמה"]
                let shown = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words[suffix == "toggle" ? 1 : 0])).firstMatch
                var swipes = 0
                while !(shown.exists && shown.isHittable), swipes < 12 {
                    swipeUpAlongTheEdge(app)
                    swipes += 1
                }
                XCTAssertTrue(shown.exists, "\(language) \(suffix): the camera light line never appeared")
                if suffix == "toggle" { XCTAssertTrue(toggle.exists, "\(language): the camera light switch is missing") }
                checkLargestTextLayout(app, "\(language) camera light \(suffix)", picture: "\(language)-largest-text-camera-light-\(suffix)")
                if suffix == "toggle" {
                    let sample = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", language == "english" ? "Emergency: alarm" : "חירום: אזעקה")).firstMatch
                    var more = 0
                    while !(sample.exists && sample.isHittable), more < 12 {
                        swipeUpAlongTheEdge(app)
                        more += 1
                    }
                    XCTAssertTrue(sample.exists, "\(language): the vibration sample buttons never appeared")
                    checkLargestTextLayout(app, "\(language) vibration samples", picture: "\(language)-largest-text-vibration-samples")
                    swipeUpAlongTheEdge(app)
                    checkLargestTextLayout(app, "\(language) vibration samples, end", picture: "\(language)-largest-text-vibration-samples-end")
                }
                app.terminate()
            }
        }
    }

    func testShareAsSubtitlesEntryAtLargestText() throws {
        for (language, historyTitle, subtitles) in [("english", "History", "subtitles"), ("hebrew", "היסטוריה", "כתוביות")] {
            let app = launchNewPiece(language, [])
            XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 15), "\(language): the transcript never appeared")
            openSettings(app, language)
            let historyRow = scrollDownUntilVisible(app, identifier: "historyRow", maxSwipes: 30)
            XCTAssertTrue(historyRow.exists, "\(language): the history row never appeared")
            bringOffBottomEdge(app, historyRow)
            historyRow.tap()
            let historyScreen = app.descendants(matching: .any)["historyScreen"]
            if !historyScreen.waitForExistence(timeout: 3), historyRow.exists { historyRow.tap() }
            XCTAssertTrue(historyScreen.waitForExistence(timeout: 10), "\(language): history never appeared")
            let conversationRow = scrollDownUntilVisible(app, identifier: "conversationRow")
            XCTAssertTrue(conversationRow.exists, "\(language): the saved conversation has no row in history")
            bringOffBottomEdge(app, conversationRow)
            conversationRow.tap()
            let back = barControl(app, named: historyTitle)
            if !back.waitForExistence(timeout: 3), conversationRow.exists { conversationRow.tap() }
            XCTAssertTrue(back.waitForExistence(timeout: 10), "\(language): the conversation never opened")
            let more = app.navigationBars.buttons["More"].firstMatch
            XCTAssertTrue(more.waitForExistence(timeout: 10), "\(language): the conversation has no More menu: \(app.navigationBars.debugDescription)")
            more.tap()
            let entry = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", subtitles)).firstMatch
            XCTAssertTrue(entry.waitForExistence(timeout: 15), "\(language): the share as subtitles entry never appeared in the menu")
            capture(app, name: "\(language)-largest-text-share-as-subtitles-menu")
            XCTAssertTrue(app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1).contains(entry.frame), "\(language): the share as subtitles entry is not wholly on screen (\(entry.frame))")
            XCTAssertFalse(entry.label.hasSuffix("…"), "\(language): the entry is cut off (\(entry.label))")
            app.terminate()
        }
    }

    func testHomeComputerBusyAndWrongAnswerAtLargestText() throws {
        let notices = [
            ("english", "busy", "The home computer is busy with other phones"),
            ("english", "wrong", "The computer answered, but not as Ozen expected"),
            ("hebrew", "busy", "המחשב בבית עסוק עם טלפונים אחרים"),
            ("hebrew", "wrong", "המחשב ענה, אבל לא כפי שאוזן ציפתה"),
        ]
        for (language, problem, words) in notices {
            let name = "\(language)-\(problem)"
            let app = launchNewPiece(language, ["-uiTestHomeComputer", problem])
            let text = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
            XCTAssertTrue(text.waitForExistence(timeout: 25), "\(name): the notice never appeared on the caption screen")
            Thread.sleep(forTimeInterval: 1)
            checkLargestTextLayout(app, "\(name) notice on the caption screen", picture: "\(name)-largest-text-home-computer-notice")
            XCTAssertTrue(app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1).contains(text.frame), "\(name): the notice is not wholly on screen (\(text.frame))")
            openSettings(app, name)
            let test = scrollDownUntilVisible(app, identifier: "homeServerTestButton", maxSwipes: 40)
            XCTAssertTrue(test.exists, "\(name): the test connection button never appeared in Settings")
            bringOffBottomEdge(app, test)
            test.tap()
            let result = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
            XCTAssertTrue(result.waitForExistence(timeout: 15), "\(name): the test connection result never appeared")
            var swipes = 0
            while !result.isHittable, swipes < 6 {
                app.swipeUp()
                swipes += 1
            }
            checkLargestTextLayout(app, "\(name) result in Settings", picture: "\(name)-largest-text-home-computer-check")
            app.terminate()
        }
    }
}
