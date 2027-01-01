import XCTest

/// Walks each screen changed since 0.4.0 the way VoiceOver meets it: the
/// elements of the accessibility tree in order, with their labels, values
/// and traits. Every walk is written beside the screenshots, so the order
/// can be read as well as asserted.
@MainActor
final class VoiceOverWalkUITests: XCTestCase {
    private nonisolated static let outputDirectory = URL(fileURLWithPath: "/tmp/ozen-screenshots", isDirectory: true)

    nonisolated override class func setUp() {
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    }

    private struct Spoken {
        let type: XCUIElement.ElementType
        let label: String
        let value: String
        let identifier: String
        let selected: Bool
        let traits: UInt64?
        let frame: CGRect

        var isHeader: Bool { (traits ?? 0) & (1 << 16) != 0 }
        var isButton: Bool { type == .button || (traits ?? 0) & 1 != 0 }

        var line: String {
            "\(type.rawValue)\t'\(label)'\tvalue='\(value)'\tid=\(identifier)\tselected=\(selected)\ttraits=\(traits.map { String($0, radix: 16) } ?? "?")\t\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))"
        }
    }

    private static let controls: Set<XCUIElement.ElementType> = [.button, .switch, .toggle, .link, .textField, .secureTextField, .searchField, .slider, .stepper]

    private var stepFile = URL(fileURLWithPath: "/tmp/ozen-screenshots/step.txt")
    private var announcementLog = URL(fileURLWithPath: "/tmp/ozen-screenshots/announcements.txt")

    private func launch(_ variant: String, walk: String = "", name: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", variant] + (walk.isEmpty ? [] : ["-uiTestWalk", walk]) + extra
        announcementLog = Self.outputDirectory.appendingPathComponent("announcements-\(name).txt")
        try? FileManager.default.removeItem(at: announcementLog)
        app.launchEnvironment["OZEN_ANNOUNCEMENT_LOG"] = announcementLog.path
        stepFile = Self.outputDirectory.appendingPathComponent("step-\(name).txt")
        try? FileManager.default.removeItem(at: stepFile)
        app.launchEnvironment["OZEN_STEP_FILE"] = stepFile.path
        app.launch()
        return app
    }

    /// Has the running app take a step (see `takeStepsOnDemand`), and waits
    /// until it has.
    private func take(_ step: String, _ name: String) {
        XCTAssertNoThrow(try step.write(to: stepFile, atomically: true, encoding: .utf8), "\(name): the step '\(step)' could not be asked for")
        for _ in 0..<40 where FileManager.default.fileExists(atPath: stepFile.path) { Thread.sleep(forTimeInterval: 0.25) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: stepFile.path), "\(name): the app never took the step '\(step)'")
    }

    private func announced() -> String {
        (try? String(contentsOf: announcementLog, encoding: .utf8)) ?? ""
    }

    /// Alerts and heard words are posted only while VoiceOver runs, which it
    /// doesn't here: `gated` expects the app to have got as far as that check.
    private func expectAnnouncement(_ text: String, _ name: String, gated: Bool = false) {
        let prefix = gated ? "skipped, VoiceOver off: " : "posted: "
        func logged(_ log: String) -> Bool {
            log.split(separator: "\n").contains { $0.hasPrefix(prefix) && $0.contains(text) }
        }
        var heard = announced()
        for _ in 0..<20 where !logged(heard) {
            Thread.sleep(forTimeInterval: 0.25)
            heard = announced()
        }
        XCTAssertTrue(logged(heard), "\(name): no '\(prefix)\(text)' in the log: \(heard)")
    }

    private func expectFocus(_ text: String, _ name: String) {
        func moved(_ log: String) -> Bool {
            log.split(separator: "\n").contains { $0.hasPrefix("focused: ") && $0.contains(text) }
        }
        var heard = announced()
        for _ in 0..<20 where !moved(heard) {
            Thread.sleep(forTimeInterval: 0.25)
            heard = announced()
        }
        XCTAssertTrue(moved(heard), "\(name): focus did not move to the first line ('\(text)') when the conversation arrived: \(heard)")
    }

    private func spoken(_ node: XCUIElementSnapshot) -> Spoken {
        var traits: UInt64?
        if let object = node as? NSObject, object.responds(to: NSSelectorFromString("traits")) {
            traits = (object.value(forKey: "traits") as? NSNumber)?.uint64Value
        }
        return Spoken(
            type: node.elementType, label: node.label, value: node.value.map { "\($0)" } ?? "",
            identifier: node.identifier, selected: node.isSelected, traits: traits, frame: node.frame
        )
    }

    private func collect(_ node: XCUIElementSnapshot, into found: inout [Spoken]) {
        if node.elementType == .keyboard || node.elementType == .statusBar { return }
        if Self.controls.contains(node.elementType) {
            found.append(spoken(node))
            return
        }
        if node.children.isEmpty {
            if !node.label.isEmpty || node.elementType == .image { found.append(spoken(node)) }
            return
        }
        if !node.label.isEmpty, node.elementType != .application, node.elementType != .window, node.elementType != .navigationBar {
            found.append(spoken(node))
        }
        for child in node.children { collect(child, into: &found) }
    }

    @discardableResult
    private func walk(_ app: XCUIApplication, _ name: String) -> [Spoken] {
        var found: [Spoken] = []
        do {
            collect(try app.snapshot(), into: &found)
        } catch {
            XCTFail("\(name): no accessibility snapshot: \(error)")
        }
        let window = app.windows.firstMatch.frame
        let keyboard = app.keyboards.firstMatch
        let bottom = keyboard.exists ? keyboard.frame.minY - 60 : window.maxY
        found = found.filter { $0.frame.intersects(window) && $0.frame.minY < bottom }
        let text = found.map(\.line).joined(separator: "\n")
        try? Data(text.utf8).write(to: Self.outputDirectory.appendingPathComponent("voiceover-\(name).txt"))
        print("VOICEOVER-WALK \(name)\n\(text)")
        try? app.screenshot().pngRepresentation.write(to: Self.outputDirectory.appendingPathComponent("walk-\(name).png"))
        audit(found, name)
        return found
    }

    private func audit(_ found: [Spoken], _ name: String) {
        for element in found {
            let label = element.label
            if Self.controls.contains(element.type), element.type != .textField, element.type != .searchField {
                XCTAssertFalse(label.isEmpty, "\(name): a control with no label: \(element.line)")
            }
            XCTAssertNil(label.range(of: "^[a-z][a-z0-9]*(\\.[a-z0-9]+)+$", options: .regularExpression), "\(name): a symbol name is read: \(element.line)")
            XCTAssertNil(label.range(of: "\\.(wav|m4a|json|png|mp4|caf)\\b", options: .regularExpression), "\(name): a file name is read: \(element.line)")
        }
    }

    private func index(_ found: [Spoken], _ name: String, _ what: String, _ match: (Spoken) -> Bool) -> Int {
        guard let index = found.firstIndex(where: match) else {
            XCTFail("\(name): nothing reads as \(what)")
            return -1
        }
        return index
    }

    private func element(_ found: [Spoken], id: String, _ name: String) -> Spoken? {
        let element = found.first { $0.identifier == id && !$0.label.isEmpty }
        XCTAssertNotNil(element, "\(name): no element \(id)")
        return element
    }

    private func expectInOrder(_ found: [Spoken], _ labels: [String], _ name: String) {
        var last = -1
        for label in labels {
            let at = index(found, name, "'\(label)'") { $0.label == label }
            XCTAssertGreaterThan(at, last, "\(name): '\(label)' is read out of order")
            last = max(last, at)
        }
    }

    private func expectBanner(_ app: XCUIApplication, content: String, label: String, close: String, closeLabel: String, rightToLeft: Bool, _ name: String) {
        XCTAssertTrue(app.descendants(matching: .any)[content].waitForExistence(timeout: 20), "\(name): no \(content)")
        Thread.sleep(forTimeInterval: 1)
        let found = walk(app, name)
        guard let words = element(found, id: content, name), let button = element(found, id: close, name) else { return }
        XCTAssertEqual(words.label, label, "\(name): the banner reads wrongly")
        XCTAssertTrue(words.isHeader, "\(name): the banner is not a heading")
        XCTAssertEqual(button.label, closeLabel, "\(name): the close button reads wrongly")
        XCTAssertTrue(button.isButton, "\(name): close is not a button")
        let first = index(found, name, content) { $0.identifier == content }
        let second = index(found, name, close) { $0.identifier == close }
        XCTAssertLessThan(first, second, "\(name): close is read before the banner")
        if rightToLeft {
            XCTAssertLessThan(button.frame.midX, words.frame.midX, "\(name): close is not on the left in a right-to-left layout")
        } else {
            XCTAssertGreaterThan(button.frame.midX, words.frame.midX, "\(name): close is not on the right")
        }
        XCTAssertEqual(found.filter { $0.label == label }.count, 1, "\(name): the banner is read twice")
    }

    private struct Words {
        let variant: String
        let rightToLeft: Bool
        let close: String
        let ok: String
        let updateSpoken: String
        let updateTitle: String
        let updateHelp: String
        let micTitle: String
        let alarm: String
        let alarmAnnounced: String
        let pill: String
        let settingsRowHistory: String
        let search: String
        let dana: String
        let noam: String
        let summary: String
        let numbers: String
    }

    private static let english = Words(
        variant: "english", rightToLeft: false, close: "Close", ok: "OK",
        updateSpoken: "Your home computer’s Ozen is out of date. Download the setup again and run it. If someone else set it up, ask them. On Linux, get the newer files first.",
        updateTitle: "Your home computer’s Ozen is out of date. Download the setup again and run it.",
        updateHelp: "How to update the computer", micTitle: "disconnected",
        alarm: "Attention! Smoke detector, Close", alarmAnnounced: "Attention! Smoke detector", pill: "Speaker 1 said: שני כדורים",
        settingsRowHistory: "historyRow", search: "10:30", dana: "Dana", noam: "Dana Abrahami", summary: "Summary", numbers: "Numbers mentioned"
    )

    private static let hebrew = Words(
        variant: "hebrewDefault", rightToLeft: true, close: "סגירה", ok: "אישור",
        updateSpoken: "התוכנה של אוזן במחשב בבית לא מעודכנת. צריך להוריד שוב את קובץ ההתקנה ולהריץ אותו. אם מישהו עזר בהתקנה, כדאי לבקש עזרה שוב. ב־Linux מורידים קודם את הקבצים החדשים.",
        updateTitle: "התוכנה של אוזן במחשב בבית לא מעודכנת. צריך להוריד שוב את קובץ ההתקנה ולהריץ אותו.",
        updateHelp: "איך מעדכנים את המחשב", micTitle: "התנתק",
        alarm: "שימו לב! גלאי עשן, סגירה", alarmAnnounced: "שימו לב! גלאי עשן", pill: "דובר 1 — נאמר: שני כדורים",
        settingsRowHistory: "historyRow", search: "10:30", dana: "דנה", noam: "דנה אברהמי", summary: "סיכום", numbers: "מספרים שנאמרו"
    )

    private func homeBanner(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "homeOutOfDate", name: name)
        expectBanner(app, content: "homeServerUpdateBanner", label: words.updateSpoken, close: "homeServerUpdateBannerClose", closeLabel: words.close, rightToLeft: words.rightToLeft, name)
        expectAnnouncement(words.updateSpoken, name)
    }

    func testWalkHomeComputerBannerEnglish() { homeBanner(Self.english, name: "home-banner-en") }
    func testWalkHomeComputerBannerHebrew() { homeBanner(Self.hebrew, name: "home-banner-he") }

    private func microphoneBanner(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "microphoneDrop", name: name)
        let banner = app.descendants(matching: .any)["microphoneDropBanner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 20), "\(name): no microphone banner")
        Thread.sleep(forTimeInterval: 1)
        let found = walk(app, name)
        guard let message = element(found, id: "microphoneDropBanner", name), let close = element(found, id: "microphoneDropBannerClose", name) else { return }
        XCTAssertTrue(message.isButton, "\(name): the banner is not a button")
        XCTAssertTrue(message.isHeader, "\(name): the banner is not a heading")
        XCTAssertTrue(message.label.hasPrefix(words.rightToLeft ? "המיקרופון" : "USB mic"), "\(name): something is read before the banner's words: \(message.label)")
        XCTAssertEqual(close.label, words.close)
        expectAnnouncement(words.micTitle, name)
    }

    func testWalkMicrophoneBannerEnglish() { microphoneBanner(Self.english, name: "mic-banner-en") }
    func testWalkMicrophoneBannerHebrew() { microphoneBanner(Self.hebrew, name: "mic-banner-he") }

    private func noticeCard(_ words: Words, walk step: String, extra: [String] = [], text: String, dismiss: String, name: String) {
        let app = launch(words.variant, walk: step, name: name, extra: extra)
        XCTAssertTrue(app.descendants(matching: .any)[dismiss].waitForExistence(timeout: 20), "\(name): no card")
        Thread.sleep(forTimeInterval: 1)
        let found = walk(app, name)
        guard let message = element(found, id: text, name), let button = element(found, id: dismiss, name) else { return }
        XCTAssertEqual(button.label, words.ok)
        XCTAssertTrue(button.isButton)
        XCTAssertLessThan(index(found, name, text) { $0.identifier == text }, index(found, name, dismiss) { $0.identifier == dismiss }, "\(name): OK is read before the words")
        expectAnnouncement(message.label, name)
    }

    func testWalkRepeatNotHeardEnglish() { noticeCard(Self.english, walk: "repeatNotHeard", text: "repeatNotHeardText", dismiss: "repeatNotHeardDismiss", name: "repeat-en") }
    func testWalkRepeatNotHeardHebrew() { noticeCard(Self.hebrew, walk: "repeatNotHeard", text: "repeatNotHeardText", dismiss: "repeatNotHeardDismiss", name: "repeat-he") }
    func testWalkListeningCutEnglish() { noticeCard(Self.english, walk: "", extra: ["-uiTestListeningCut"], text: "listeningCutText", dismiss: "listeningCutDismiss", name: "cut-en") }
    func testWalkListeningCutHebrew() { noticeCard(Self.hebrew, walk: "", extra: ["-uiTestListeningCut"], text: "listeningCutText", dismiss: "listeningCutDismiss", name: "cut-he") }

    private func installBanner(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "installExpiry", name: name)
        XCTAssertTrue(app.descendants(matching: .any)["installExpiryClose"].waitForExistence(timeout: 20), "\(name): no expiry banner")
        Thread.sleep(forTimeInterval: 1)
        let found = walk(app, name)
        guard let message = element(found, id: "installExpiryCloseText", name), let close = element(found, id: "installExpiryClose", name) else { return }
        XCTAssertEqual(close.label, words.close)
        XCTAssertTrue(message.isHeader, "\(name): the banner is not a heading")
        XCTAssertLessThan(index(found, name, "banner") { $0.identifier == "installExpiryCloseText" }, index(found, name, "close") { $0.identifier == "installExpiryClose" })
        expectAnnouncement(message.label, name)
    }

    func testWalkInstallExpiryEnglish() { installBanner(Self.english, name: "expiry-en") }
    func testWalkInstallExpiryHebrew() { installBanner(Self.hebrew, name: "expiry-he") }

    private func alarm(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "alarm", name: name)
        let banner = app.buttons[words.alarm]
        XCTAssertTrue(banner.waitForExistence(timeout: 20), "\(name): no alarm banner reads '\(words.alarm)'")
        let found = walk(app, name)
        XCTAssertEqual(found.filter { $0.label == words.alarm }.count, 1, "\(name): the alarm is read twice")
        expectAnnouncement(words.alarmAnnounced, name, gated: true)
    }

    func testWalkAlarmEnglish() { alarm(Self.english, name: "alarm-en") }
    func testWalkAlarmHebrew() { alarm(Self.hebrew, name: "alarm-he") }

    private func keywordPill(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "keyword", name: name)
        let pill = app.buttons["keywordHitPill"]
        XCTAssertTrue(pill.waitForExistence(timeout: 20), "\(name): no keyword pill")
        let found = walk(app, name)
        guard let heard = element(found, id: "keywordHitPill", name) else { return }
        XCTAssertEqual(heard.label, words.pill, "\(name): the pill reads wrongly")
        XCTAssertTrue(heard.isButton)
        let rows = found.filter { $0.identifier == "captionRow" }
        XCTAssertFalse(rows.isEmpty, "\(name): no caption lines are read")
        XCTAssertEqual(rows.map(\.frame.minY), rows.map(\.frame.minY).sorted(), "\(name): the lines are read out of order")
        XCTAssertLessThan(index(found, name, "pill") { $0.identifier == "keywordHitPill" }, index(found, name, "a line") { $0.identifier == "captionRow" }, "\(name): the pill above the lines is read after them")
        expectAnnouncement(words.pill, name, gated: true)
    }

    func testWalkKeywordPillEnglish() { keywordPill(Self.english, name: "keyword-en") }
    func testWalkKeywordPillHebrew() { keywordPill(Self.hebrew, name: "keyword-he") }

    private func numberBoxes(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "yellowTheme", name: name)
        XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 2)
        let found = walk(app, name)
        let numbered = found.filter { $0.identifier == "captionRow" && $0.label.contains("10:30") }
        XCTAssertEqual(numbered.count, 1, "\(name): the line with the boxed number is not read as one line")
    }

    func testWalkNumberBoxesEnglish() { numberBoxes(Self.english, name: "numbers-en") }
    func testWalkNumberBoxesHebrew() { numberBoxes(Self.hebrew, name: "numbers-he") }

    private func swipeUpAlongTheEdge(_ app: XCUIApplication) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.8))
        from.press(forDuration: 0, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.25)), withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    private func scrollTo(_ app: XCUIApplication, _ element: XCUIElement) {
        for _ in 0..<20 where !(element.exists && element.isHittable && element.frame.maxY < app.windows.firstMatch.frame.maxY - 60) {
            swipeUpAlongTheEdge(app)
        }
        XCTAssertTrue(element.exists, "\(element) never appeared")
    }

    private func openSettings(_ app: XCUIApplication) {
        let button = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 20), "no settings button")
        let screen = app.descendants(matching: .any)["settingsScreen"]
        let reveal = app.descendants(matching: .any)["showControlsButton"]
        let windowBottom = app.windows.firstMatch.frame.maxY
        for _ in 0..<4 where !screen.exists {
            var last = CGRect.null
            for _ in 0..<20 {
                let frame = button.exists ? button.frame : .null
                if !frame.isEmpty, frame.maxY <= windowBottom, frame == last, button.isHittable { break }
                last = frame
                if reveal.exists, reveal.isHittable { reveal.tap() }
                Thread.sleep(forTimeInterval: 0.5)
            }
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            _ = screen.waitForExistence(timeout: 10)
        }
        if !screen.exists {
            try? app.screenshot().pngRepresentation.write(to: Self.outputDirectory.appendingPathComponent("debug-settings-never-opened-\(UUID().uuidString).png"))
            print("SETTINGS-NEVER-OPENED \(app.debugDescription)")
        }
        XCTAssertTrue(screen.exists, "settings never opened")
    }

    private func open(_ app: XCUIApplication, row: String, screen: String) {
        let element = app.descendants(matching: .any)[row].firstMatch
        scrollTo(app, element)
        let opened = app.descendants(matching: .any)[screen].firstMatch
        element.tap()
        if !opened.waitForExistence(timeout: 5), element.exists { element.tap() }
        XCTAssertTrue(opened.waitForExistence(timeout: 10), "\(screen) never opened")
        Thread.sleep(forTimeInterval: 1)
    }

    private func homeSettings(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "homeOutOfDate", name: name)
        openSettings(app)
        let link = app.descendants(matching: .any)[words.updateHelp].firstMatch
        scrollTo(app, link)
        let found = walk(app, name)
        let address = words.rightToLeft ? "כתובת המחשב" : "Computer address"
        XCTAssertTrue(found.contains { $0.type == .textField && $0.label == address }, "\(name): the filled address field has no name")
        guard let note = element(found, id: "homeServerUpdateNote", name) else { return }
        XCTAssertTrue(note.label.hasPrefix(words.updateTitle), "\(name): something is read before the note's words: \(note.label)")
        XCTAssertEqual(note.label.components(separatedBy: words.updateTitle).count, 2, "\(name): \(note.label)")
        XCTAssertLessThan(index(found, name, "note") { $0.identifier == "homeServerUpdateNote" }, index(found, name, "link") { $0.label == words.updateHelp })
    }

    func testWalkHomeComputerSettingsEnglish() { homeSettings(Self.english, name: "home-settings-en") }
    func testWalkHomeComputerSettingsHebrew() { homeSettings(Self.hebrew, name: "home-settings-he") }

    private func history(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "longHistory", name: name)
        openSettings(app)
        open(app, row: words.settingsRowHistory, screen: "historyScreen")
        let first = walk(app, "\(name)-list")
        for chip in [words.dana, words.noam] {
            let found = first.first { $0.label == chip && $0.isButton }
            XCTAssertNotNil(found, "\(name): no speaker chip \(chip)")
            XCTAssertEqual(found?.selected, false)
        }
        app.buttons[words.noam].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        let filtered = walk(app, "\(name)-filtered")
        XCTAssertEqual(filtered.first { $0.label == words.noam && $0.isButton }?.selected, true, "\(name): the chosen chip is not selected")
        app.buttons[words.noam].firstMatch.tap()

        let field = app.searchFields.firstMatch
        if !field.exists { app.swipeDown() }
        XCTAssertTrue(field.waitForExistence(timeout: 5), "\(name): no search field")
        field.tap()
        field.typeText(words.search)
        Thread.sleep(forTimeInterval: 2)
        let results = walk(app, "\(name)-search")
        XCTAssertTrue(results.contains { $0.isButton && $0.label.contains(words.search) && $0.label.contains("10:30") }, "\(name): no search result is a button")
        let row = app.descendants(matching: .any).matching(identifier: "conversationRow").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "\(name): no result row")
        row.tap()
        Thread.sleep(forTimeInterval: 3)
        let opened = walk(app, "\(name)-opened-search")
        XCTAssertTrue(opened.contains { $0.label.contains(words.search) }, "\(name): the match is not read")
    }

    func testWalkHistorySearchEnglish() { history(Self.english, name: "history-en") }
    func testWalkHistorySearchHebrew() { history(Self.hebrew, name: "history-he") }

    private func longConversation(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "longHistory", name: name)
        openSettings(app)
        open(app, row: words.settingsRowHistory, screen: "historyScreen")
        let row = app.descendants(matching: .any).matching(identifier: "conversationRow").matching(NSPredicate(format: "label CONTAINS %@", words.noam)).firstMatch
        scrollTo(app, row)
        row.tap()
        Thread.sleep(forTimeInterval: 3)
        let found = walk(app, name)
        let summary = found.first { $0.label.caseInsensitiveCompare(words.summary) == .orderedSame }
        XCTAssertNotNil(summary, "\(name): no summary heading")
        XCTAssertEqual(summary?.isHeader, true, "\(name): the summary heading is not a header")
        let numbers = app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] %@", words.numbers)).firstMatch
        scrollTo(app, numbers)
        let lower = walk(app, "\(name)-numbers")
        XCTAssertEqual(lower.first { $0.label.caseInsensitiveCompare(words.numbers) == .orderedSame }?.isHeader, true, "\(name): the numbers heading is not a header")
        XCTAssertTrue(lower.contains { $0.isButton && $0.label.contains("10:30") }, "\(name): no number line is a button")
    }

    func testWalkLongConversationEnglish() { longConversation(Self.english, name: "long-en") }
    func testWalkLongConversationHebrew() { longConversation(Self.hebrew, name: "long-he") }

    private func recording(_ words: Words, partway: Bool, name: String) {
        let app = launch(words.variant, walk: partway ? "recordingPartway" : "recording", name: name)
        XCTAssertTrue(app.buttons["transcribeCloseButton"].waitForExistence(timeout: 20), "\(name): no result screen")
        Thread.sleep(forTimeInterval: 1)
        let found = walk(app, name)
        let title = words.rightToLeft
            ? (partway ? "רק חלק מההקלטה" : "ההקלטה הומרה לטקסט")
            : (partway ? "Only part of the recording" : "Recording turned into text")
        let heading = found.first { $0.label.hasPrefix(title) }
        XCTAssertNotNil(heading, "\(name): no result heading beginning '\(title)'")
        XCTAssertEqual(heading?.isHeader, true, "\(name): the result heading is not a header")
        let minute = words.rightToLeft ? "דקה" : "minute"
        XCTAssertTrue(found.contains { $0.label.contains("10:30") && $0.label.contains(minute) }, "\(name): no line of the text is read with its time")
        XCTAssertFalse(found.contains { $0.label.contains(".,") }, "\(name): a full stop is read before the comma after a time")
    }

    func testWalkRecordingResultEnglish() { recording(Self.english, partway: false, name: "recording-en") }
    func testWalkRecordingResultHebrew() { recording(Self.hebrew, partway: false, name: "recording-he") }
    func testWalkRecordingPartwayEnglish() { recording(Self.english, partway: true, name: "recording-partway-en") }

    private func modelPage(language: String, noteStart: String, name: String, variant: String = "onboardingEnglish", expectsRecommendation: Bool) {
        let app = launch(variant, name: name)
        let next = app.descendants(matching: .any)["onboardingNextButton"]
        XCTAssertTrue(next.waitForExistence(timeout: 20), "\(name): no walkthrough")
        next.tap()
        Thread.sleep(forTimeInterval: 0.7)
        next.tap()
        Thread.sleep(forTimeInterval: 0.7)
        let choice = app.buttons[language].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 10), "\(name): no \(language)")
        if !choice.isHittable { app.swipeUp() }
        choice.tap()
        Thread.sleep(forTimeInterval: 0.7)
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'modelChoiceRow-'"))
        for _ in 0..<3 where !(rows.firstMatch.exists && rows.firstMatch.isHittable) {
            next.tap()
            Thread.sleep(forTimeInterval: 1)
        }
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20), "\(name): the model page never came")
        Thread.sleep(forTimeInterval: 2)
        let found = walk(app, name)
        let models = found.filter { $0.identifier.hasPrefix("modelChoiceRow-") }
        XCTAssertFalse(models.isEmpty)
        for model in models {
            XCTAssertTrue(model.isButton, "\(name): \(model.identifier) is not a button")
        }
        XCTAssertLessThanOrEqual(models.filter(\.selected).count, 1, "\(name): two models are selected")
        if !noteStart.isEmpty {
            let note = found.first { $0.label.hasPrefix(noteStart) }
            XCTAssertNotNil(note, "\(name): the note about the language is not read")
            XCTAssertLessThan(index(found, name, "note") { $0.label.hasPrefix(noteStart) }, index(found, name, "a model") { $0.identifier.hasPrefix("modelChoiceRow-") }, "\(name): the note is read after the models")
        }
        XCTAssertTrue(found.first?.isHeader == true || found.contains { $0.isHeader }, "\(name): the page has no header")
        if !expectsRecommendation {
            XCTAssertFalse(models.contains { $0.label.contains("Recommended") }, "\(name): a model that can't write the language is recommended")
        }
    }

    func testWalkModelPageAmharic() { modelPage(language: "አማርኛ", noteStart: "Phone models can’t write Amharic", name: "model-am", expectsRecommendation: false) }
    func testWalkModelPageHindi() { modelPage(language: "हिन्दी", noteStart: "", name: "model-hi", expectsRecommendation: true) }
    func testWalkModelPageHebrewAmharic() { modelPage(language: "አማርኛ", noteStart: "המודלים שבטלפון", name: "model-he-am", variant: "onboarding", expectsRecommendation: false) }
    func testWalkModelPageArabic() { modelPage(language: "العربية", noteStart: "", name: "model-ar", expectsRecommendation: true) }

    private func modelManager(_ words: Words, name: String) {
        let app = launch(words.variant, name: name)
        openSettings(app)
        open(app, row: "modelManagerRow", screen: "modelManagerScreen")
        let top = walk(app, "\(name)-top")
        let fits = words.rightToLeft ? ["עומד בקצב", "מתעכב קצת", "איטי מדי בטלפון הזה"] : ["Keeps up", "A little behind", "Too slow on this phone"]
        XCTAssertFalse(top.contains { fits.contains($0.label) }, "\(name): a speed verdict is read without its model's name")
        XCTAssertTrue(top.contains { element in !element.isButton && (element.label.contains("Turbo") || element.label.contains("טורבו")) && fits.contains { element.label.hasSuffix($0) } }, "\(name): the chosen model's verdict does not name it")
        let selected = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Turbo' OR label CONTAINS %@", "טורבו")).firstMatch
        scrollTo(app, selected)
        let found = walk(app, name)
        XCTAssertTrue(found.contains { $0.selected && $0.isButton }, "\(name): no model row is selected")
    }

    func testWalkModelManagerEnglish() { modelManager(Self.english, name: "manager-en") }
    func testWalkModelManagerHebrew() { modelManager(Self.hebrew, name: "manager-he") }

    private func diagnostics(_ words: Words, name: String) {
        let app = launch(words.variant, name: name)
        openSettings(app)
        open(app, row: "diagnosticsRow", screen: "diagnosticsScreen")
        let found = walk(app, name)
        XCTAssertTrue(found.contains { $0.isHeader }, "\(name): no headers")
        XCTAssertTrue(found.contains { $0.isButton })
        let language = words.rightToLeft ? "שפה" : "Language"
        let spoken = words.rightToLeft ? "עברית" : "Hebrew"
        XCTAssertTrue(found.contains { $0.label == language && $0.value == spoken }, "\(name): the language row does not name the language")
        let stage = words.rightToLeft ? "שלב" : "Stage"
        let listening = words.rightToLeft ? "מאזינה" : "Listening"
        XCTAssertEqual(found.first { $0.label == stage }?.value, listening, "\(name): the stage is not in the app's language")
        let model = found.first { $0.label == (words.rightToLeft ? "מודל Whisper" : "Whisper model") }?.value ?? ""
        XCTAssertTrue(model.contains("Turbo") || model.contains("טורבו"), "\(name): the model row does not name the model: '\(model)'")
        for page in 2...5 {
            swipeUpAlongTheEdge(app)
            walk(app, "\(name)-\(page)")
        }
    }

    func testWalkDiagnosticsEnglish() { diagnostics(Self.english, name: "diagnostics-en") }
    func testWalkDiagnosticsHebrew() { diagnostics(Self.hebrew, name: "diagnostics-he") }

    private func namingSheet(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "savedVoices", name: name)
        let line = app.descendants(matching: .any).matching(identifier: "captionRow").matching(NSPredicate(format: "label CONTAINS %@", "10:30")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 20), "\(name): no caption line")
        let item = app.buttons[words.rightToLeft ? "מי מדבר?" : "Who is speaking?"]
        let saved = words.noam
        let voice = app.buttons[saved]
        for _ in 0..<3 where !voice.exists {
            line.press(forDuration: 1.2)
            XCTAssertTrue(item.waitForExistence(timeout: 10), "\(name): no menu item")
            item.tap()
            _ = voice.waitForExistence(timeout: 8)
        }
        XCTAssertTrue(voice.exists, "\(name): no saved voice button reads '\(saved)'")
        Thread.sleep(forTimeInterval: 1)
        let found = walk(app, name)
        for chip in [words.dana, saved] {
            let button = found.first { $0.isButton && $0.label == chip }
            XCTAssertNotNil(button, "\(name): no saved voice '\(chip)'")
            XCTAssertEqual(button?.selected, false)
        }
        voice.tap()
        Thread.sleep(forTimeInterval: 1)
        let chosen = walk(app, "\(name)-chosen")
        XCTAssertEqual(chosen.first { $0.isButton && $0.label == saved }?.selected, true, "\(name): the chosen voice is not selected")
        XCTAssertEqual(chosen.first { $0.type == .textField && $0.value == saved }?.label, words.rightToLeft ? "שם" : "Name", "\(name): the filled name field has no name of its own")
        let save = words.rightToLeft ? "שמירה" : "Save"
        XCTAssertTrue(chosen.contains { $0.isButton && $0.label == save }, "\(name): no save button")
    }

    func testWalkNamingSheetEnglish() { namingSheet(Self.english, name: "naming-en") }
    func testWalkNamingSheetHebrew() { namingSheet(Self.hebrew, name: "naming-he") }

    private func backupOffer(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "backupOffer", name: name)
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 20), "\(name): no offer")
        Thread.sleep(forTimeInterval: 1)
        let found = walk(app, name)
        let title = words.rightToLeft ? "לשמור גיבוי גם בטלפון?" : "Keep a backup on the phone too?"
        let download = words.rightToLeft ? "להוריד גיבוי" : "Download the backup"
        let later = words.rightToLeft ? "לא עכשיו" : "Not now"
        let at = index(found, name, "title") { $0.label == title }
        XCTAssertLessThan(at, index(found, name, "download") { $0.isButton && $0.label == download }, "\(name): a button is read before the title")
        XCTAssertLessThan(at, index(found, name, "later") { $0.isButton && $0.label == later }, "\(name): a button is read before the title")
        XCTAssertTrue(found.contains { $0.label.contains("MB") || $0.label.contains("GB") || $0.label.contains("מ״ב") || $0.label.contains("ג״ב") }, "\(name): the size is not read")
    }

    func testWalkBackupOfferEnglish() { backupOffer(Self.english, name: "backup-offer-en") }
    func testWalkBackupOfferHebrew() { backupOffer(Self.hebrew, name: "backup-offer-he") }

    private func secureLink(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "secureLinkFailed", name: name)
        let title = words.rightToLeft ? "אי אפשר ליצור חיבור מאובטח" : "Can’t make a secure connection"
        XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 20), "\(name): no error button")
        Thread.sleep(forTimeInterval: 1)
        let found = walk(app, name)
        let why = words.rightToLeft ? "ייתכן שהרשת דורשת התחברות" : "The network may need a sign-in"
        XCTAssertTrue(found.first { $0.isButton && $0.label == title }?.value.contains(why) == true, "\(name): the reason is only in a hint, which can be turned off")
    }

    func testWalkSecureLinkErrorEnglish() { secureLink(Self.english, name: "secure-link-en") }
    func testWalkSecureLinkErrorHebrew() { secureLink(Self.hebrew, name: "secure-link-he") }

    /// The language note under the Whisper settings and in the model list:
    /// `inRows` for a note each model row carries, else one above the list.
    private func languageNotes(_ words: Words, step: String, note: String, inRows: Bool, name: String) {
        let app = launch(words.variant, walk: step, name: name)
        openSettings(app)
        let footer = app.descendants(matching: .any)["modelLanguageNote"].firstMatch
        if !note.isEmpty {
            scrollTo(app, footer)
            let found = walk(app, "\(name)-settings")
            XCTAssertEqual(found.filter { $0.label.hasPrefix(note) }.count, 1, "\(name): the note in Settings is not read once, on its own")
        }
        open(app, row: "modelManagerRow", screen: "modelManagerScreen")
        let models = words.rightToLeft ? "מודלים" : "Models"
        for _ in 0..<12 where !app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", models)).firstMatch.isHittable {
            swipeUpAlongTheEdge(app)
        }
        var found = walk(app, "\(name)-list")
        for page in 2...4 {
            swipeUpAlongTheEdge(app)
            found += walk(app, "\(name)-list-\(page)")
        }
        if note.isEmpty {
            let hebrewOnly = "For Hebrew only"
            XCTAssertTrue(found.contains { $0.isButton && $0.label.contains(hebrewOnly) }, "\(name): a model that is off limits does not say why")
        } else if inRows {
            XCTAssertTrue(found.contains { $0.isButton && $0.label.contains(note) }, "\(name): no model row reads its note")
        } else {
            XCTAssertTrue(found.contains { !$0.isButton && $0.label.hasPrefix(note) }, "\(name): the note above the models is not read")
        }
    }

    func testWalkAmharicNotesHebrew() { languageNotes(Self.hebrew, step: "spokenAmharic", note: "המודלים שבטלפון עדיין לא כותבים אמהרית", inRows: false, name: "notes-am-he") }
    func testWalkHindiNotesHebrew() { languageNotes(Self.hebrew, step: "spokenHindi", note: "המודל הזה עדיין לא כותב הינדית", inRows: true, name: "notes-hi-he") }
    func testWalkAmharicNotes() { languageNotes(Self.english, step: "spokenAmharic", note: "Phone models can’t write Amharic", inRows: false, name: "notes-am") }
    func testWalkHindiNotes() { languageNotes(Self.english, step: "spokenHindi", note: "This model can’t write Hindi", inRows: true, name: "notes-hi") }
    func testWalkArabicNotes() { languageNotes(Self.english, step: "spokenArabic", note: "", inRows: false, name: "notes-ar") }

    private func loadingConversation(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "longHistory,slowHistory,focusOnWait", name: name)
        openSettings(app)
        open(app, row: words.settingsRowHistory, screen: "historyScreen")
        let row = app.descendants(matching: .any).matching(identifier: "conversationRow").matching(NSPredicate(format: "label CONTAINS %@", words.noam)).firstMatch
        scrollTo(app, row)
        row.tap()
        let spinner = app.activityIndicators.firstMatch
        XCTAssertTrue(spinner.waitForExistence(timeout: 5), "\(name): nothing shows while the conversation loads")
        let opening = words.rightToLeft ? "פותחים את השיחה" : "Opening the conversation"
        XCTAssertEqual(spinner.label, opening, "\(name): the wait is not named")
        walk(app, "\(name)-loading")
        let summary = app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] %@", words.summary)).firstMatch
        XCTAssertTrue(summary.waitForExistence(timeout: 30), "\(name): the conversation never arrived")
        walk(app, "\(name)-loaded")
        expectFocus(words.rightToLeft ? "די טוב, תודה" : "Pretty good, thanks", name)
    }

    func testWalkLoadingConversationEnglish() { loadingConversation(Self.english, name: "loading-en") }
    func testWalkLoadingConversationHebrew() { loadingConversation(Self.hebrew, name: "loading-he") }

    private func monoxideAlarm(_ words: Words, name: String) {
        let announcement = words.rightToLeft ? "שימו לב! גלאי פחמן חד-חמצני" : "Attention! Carbon monoxide alarm"
        let label = announcement + ", " + words.close
        let app = launch(words.variant, walk: "monoxideAlarm", name: name)
        XCTAssertTrue(app.buttons[label].waitForExistence(timeout: 20), "\(name): no alarm banner reads '\(label)'")
        let found = walk(app, name)
        XCTAssertEqual(found.filter { $0.label == label }.count, 1, "\(name): the alarm is not read once")
        XCTAssertTrue(found.first { $0.label == label }?.isButton == true, "\(name): the alarm banner is not a button")
        expectAnnouncement(announcement, name, gated: true)
    }

    func testWalkMonoxideAlarmEnglish() { monoxideAlarm(Self.english, name: "monoxide-en") }
    func testWalkMonoxideAlarmHebrew() { monoxideAlarm(Self.hebrew, name: "monoxide-he") }

    private func cameraLight(_ words: Words, hasLight: Bool, name: String) {
        let app = launch(words.variant, name: name, extra: hasLight ? ["-uiTestCameraLight"] : [])
        openSettings(app)
        open(app, row: "soundAlertsRow", screen: "soundAlertsScreen")
        if hasLight {
            scrollTo(app, app.descendants(matching: .any)["flashCameraLightToggle"].firstMatch)
            let found = walk(app, "\(name)-setting")
            guard let toggle = element(found, id: "flashCameraLightToggle", name) else { return }
            XCTAssertEqual(toggle.label, words.rightToLeft ? "הבהוב בפנס המצלמה" : "Flash the camera light", "\(name): the switch reads wrongly")
            XCTAssertTrue(toggle.type == .switch || toggle.type == .toggle, "\(name): the camera light is not a switch: \(toggle.line)")
        } else {
            let none = words.rightToLeft ? "בטלפון הזה אין פנס מצלמה" : "This phone has no camera light"
            scrollTo(app, app.descendants(matching: .any)[none].firstMatch)
            XCTAssertTrue(walk(app, "\(name)-setting").contains { $0.label == none }, "\(name): a phone without a light does not say so")
        }
        let samples = words.rightToLeft
            ? ["חירום: אזעקה, גלאי עשן", "חשוב: צלצול בדלת, דפיקה בדלת, בכי של תינוק"]
            : ["Emergency: alarm, smoke detector", "Important: doorbell, knock at the door, baby crying"]
        for sample in samples {
            scrollTo(app, app.buttons[sample].firstMatch)
            let found = walk(app, "\(name)-sample")
            XCTAssertTrue(found.contains { $0.isButton && $0.label == sample }, "\(name): '\(sample)' is not read as a button")
        }
    }

    func testWalkCameraLightEnglish() { cameraLight(Self.english, hasLight: true, name: "camera-light-en") }
    func testWalkCameraLightHebrew() { cameraLight(Self.hebrew, hasLight: true, name: "camera-light-he") }
    func testWalkNoCameraLightEnglish() { cameraLight(Self.english, hasLight: false, name: "no-camera-light-en") }
    func testWalkNoCameraLightHebrew() { cameraLight(Self.hebrew, hasLight: false, name: "no-camera-light-he") }

    private func subtitlesShare(_ words: Words, name: String) {
        let app = launch(words.variant, walk: "longHistory", name: name)
        openSettings(app)
        open(app, row: words.settingsRowHistory, screen: "historyScreen")
        let row = app.descendants(matching: .any).matching(identifier: "conversationRow").matching(NSPredicate(format: "label CONTAINS %@", words.noam)).firstMatch
        scrollTo(app, row)
        row.tap()
        Thread.sleep(forTimeInterval: 3)
        let label = words.rightToLeft ? "שיתוף ככתוביות (SRT)" : "Share as subtitles (.srt)"
        let item = app.buttons[label].firstMatch
        let more = app.navigationBars.buttons.matching(NSPredicate(format: "identifier IN {'ellipsis','ellipsis.circle'} OR label IN {'More','עוד'}")).firstMatch
        for _ in 0..<10 where !item.exists {
            if more.exists { more.tap() }
            _ = item.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(item.exists, "\(name): no '\(label)' in the menu: \(app.debugDescription)")
        let found = walk(app, name)
        XCTAssertTrue(found.contains { $0.isButton && $0.label == label }, "\(name): '\(label)' is not read as a button")
    }

    func testWalkSubtitlesShareEnglish() { subtitlesShare(Self.english, name: "srt-en") }
    func testWalkSubtitlesShareHebrew() { subtitlesShare(Self.hebrew, name: "srt-he") }

    private func homeBusy(_ words: Words, name: String) {
        let title = words.rightToLeft ? "המחשב בבית עסוק עם טלפונים אחרים. אוזן תנסה שוב בעוד רגע." : "The home computer is busy with other phones. Ozen tries again in a moment."
        let app = launch(words.variant, walk: "homeBusy", name: name)
        XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 20), "\(name): no notice reads '\(title)'")
        Thread.sleep(forTimeInterval: 1)
        let found = walk(app, name)
        let again = words.rightToLeft ? "הקישו כדי לנסות שוב" : "Tap to try again"
        let notice = found.first { $0.isButton && $0.label == title }
        XCTAssertNotNil(notice, "\(name): the busy notice is not a button")
        XCTAssertTrue(notice?.value.contains(again) == true, "\(name): the notice does not say what a tap does")
    }

    func testWalkHomeComputerBusyEnglish() { homeBusy(Self.english, name: "home-busy-en") }
    func testWalkHomeComputerBusyHebrew() { homeBusy(Self.hebrew, name: "home-busy-he") }

    /// The lighter-model card with captions already on the screen, where it
    /// comes most often: the model fell behind while people talked.
    func testWalkLateCaptionsCardIsAnnouncedOverLines() {
        let name = "model-fit-lines"
        let app = launch("modelFitEnglish", name: name)
        XCTAssertTrue(app.descendants(matching: .any)["modelFitOfferSwitch"].waitForExistence(timeout: 20), "\(name): no card")
        expectAnnouncement("Captions ran late on this phone", name)
        let times = announced().split(separator: "\n").filter { $0.contains("Captions ran late on this phone") }.count
        XCTAssertEqual(times, 1, "\(name): the card is announced \(times) times")
    }

    /// A recording shared from another app opens over the captions while
    /// Ozen keeps listening for sounds.
    func testWalkAlarmOverASharedRecording() {
        let name = "alarm-over-recording"
        let app = launch(Self.english.variant, name: name)
        XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 20), "\(name): no captions")
        take("sharedRecording", name)
        XCTAssertTrue(app.buttons["transcribeCloseButton"].waitForExistence(timeout: 10), "\(name): no recording screen")
        Thread.sleep(forTimeInterval: 1)
        let start = ContinuousClock.now
        take("alarm", name)
        let banner = app.buttons[Self.english.alarm].firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 5))
        let found = walk(app, name)
        XCTAssertEqual(found.filter { $0.label == Self.english.alarm }.count, 1, "\(name): the alarm is not read once")
        // The sheet's navigation bar shares these coordinates. XCTest can
        // report the banner as unhittable even when it receives the tap.
        // Tap the visible Close end and verify which control responded.
        let frame = banner.frame
        XCTAssertTrue(app.frame.contains(frame))
        XCTAssertGreaterThanOrEqual(frame.height, 44)
        XCTAssertGreaterThanOrEqual(frame.width, 44)
        let point = CGVector(dx: frame.maxX - app.frame.minX - 32, dy: frame.midY - app.frame.minY)
        app.coordinate(withNormalizedOffset: .zero).withOffset(point).tap()
        XCTAssertTrue(banner.waitForNonExistence(timeout: 2), "Tapping the alarm must dismiss it")
        XCTAssertLessThan(start.duration(to: .now), .seconds(10), "Dismiss before the 24-second timeout")
        let close = app.buttons["transcribeCloseButton"]
        XCTAssertTrue(close.exists && close.isHittable, "The recording must stay open")
    }

    /// "Start captions" from the lock screen, Control Center or Siri, with
    /// Ozen left on Settings.
    func testWalkStartCaptionsFromOutsideBringsThemToTheFront() {
        let name = "start-from-outside"
        let app = launch(Self.english.variant, name: name)
        openSettings(app)
        take("startCaptions", name)
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForNonExistence(timeout: 10), "\(name): Settings still cover the captions")
    }

    /// The same, over a recording whose text is saved nowhere else.
    func testWalkStartCaptionsFromOutsideKeepsUnsavedText() {
        let name = "start-over-recording"
        let app = launch(Self.english.variant, name: name)
        XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 20), "\(name): no captions")
        take("sharedRecording", name)
        let close = app.buttons["transcribeCloseButton"]
        XCTAssertTrue(close.waitForExistence(timeout: 10), "\(name): no recording screen")
        take("startCaptions", name)
        Thread.sleep(forTimeInterval: 3)
        XCTAssertTrue(close.exists, "\(name): the recording's unsaved text was thrown away")
    }

    // Pause first so a bar change cannot scroll the words into view.
    private func speakerReflowApp(_ name: String) -> XCUIApplication {
        launch("galleryDark", walk: "speakerReflow", name: name, extra: ["-uiTestPaused", "-uiTestCaptionGallery"])
    }

    func testWalkNewestLineClearsControlsAfterSpeakerIsNamed() {
        let name = "speaker-following"
        let app = speakerReflowApp(name)
        let bar = app.descendants(matching: .any)["controlBar"].firstMatch
        let rows = app.descendants(matching: .any).matching(identifier: "captionRow")
        let newest = rows.matching(NSPredicate(format: "label CONTAINS %@", "Please wait here.")).firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 20))
        let top = bar.frame.minY
        func clearsBar(_ row: XCUIElement) -> Bool {
            guard row.waitForExistence(timeout: 10) else { return false }
            let deadline = Date().addingTimeInterval(10)
            repeat {
                let frame = row.frame
                if !frame.isEmpty && frame.maxY > 0 && frame.maxY <= top + 2 { return true }
                Thread.sleep(forTimeInterval: 0.1)
            } while Date() < deadline
            return false
        }
        guard clearsBar(newest) else {
            XCTFail("The newest caption must start above the controls")
            return
        }
        let before = newest.frame
        take("nameLastSpeaker", name)
        let renamed = rows.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Main entrance", "Please wait here.")).firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 10), "The same words must now carry the name")
        XCTAssertTrue(clearsBar(renamed), "The speaker's name pushed the newest words under the controls")
        XCTAssertEqual(bar.frame.minY, top, accuracy: 1)
        XCTAssertGreaterThan(renamed.frame.height - before.height, top - before.maxY + 2, "The heading must grow past the original clearance")
        XCTAssertFalse(app.buttons["To the last line"].exists)
    }

    func testWalkNamingTheSpeakerRespectsReadingBack() throws {
        let name = "speaker-reading-back"
        let app = speakerReflowApp(name)
        let captions = app.scrollViews.containing(.any, identifier: "transcriptScroll").firstMatch
        let bar = app.descendants(matching: .any)["controlBar"].firstMatch
        XCTAssertTrue(captions.waitForExistence(timeout: 20) && bar.exists)
        let from = captions.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25))
        let to = captions.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.5)
        let jump = app.buttons["To the last line"]
        XCTAssertTrue(jump.waitForExistence(timeout: 5), "The drag must stop following")
        let top = captions.frame.minY
        let bottom = bar.frame.minY
        let middle = (top + bottom) / 2
        var rows: [Spoken] = []
        collect(try app.snapshot(), into: &rows)
        let earlier = rows.filter {
            $0.identifier == "captionRow" && $0.label.contains("Now serving") && $0.frame.maxY > top && $0.frame.minY < bottom
        }
        let read = try XCTUnwrap(earlier.min { abs($0.frame.midY - middle) < abs($1.frame.midY - middle) })
        take("nameLastSpeaker", name)
        XCTAssertTrue(announced().contains("named last speaker"))
        let captionsAfterRename = app.descendants(matching: .any).matching(identifier: "captionRow")
        let renamed = captionsAfterRename.matching(NSPredicate(format: "label CONTAINS %@", "Main entrance")).firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 10))
        let same = captionsAfterRename.matching(NSPredicate(format: "label == %@", read.label)).firstMatch
        XCTAssertTrue(same.exists && jump.exists, "Naming the speaker restarted following")
        XCTAssertEqual(same.frame.minY, read.frame.minY, accuracy: 2)
    }

    /// Paused, so the buttons stay put: hiding or showing them follows the
    /// newest line by itself and would hide the fault.
    func testWalkNewestLineStaysInViewWhenTurned() {
        let name = "newest-line-turned"
        let app = launch("hebrewLongTranscript", name: name, extra: ["-uiTestPaused"])
        defer { XCUIDevice.shared.orientation = .portrait }
        let newest = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Line number 60 of")).firstMatch
        let bar = app.descendants(matching: .any)["controlBar"].firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 20) && bar.exists, "\(name): the newest line or the buttons never appeared")
        for orientation in [UIDeviceOrientation.landscapeLeft, .portrait] {
            XCUIDevice.shared.orientation = orientation
            Thread.sleep(forTimeInterval: 3)
            XCTAssertTrue(newest.exists, "\(name): the newest line is gone after turning to \(orientation.rawValue)")
            if newest.exists {
                XCTAssertLessThanOrEqual(newest.frame.maxY, bar.frame.minY + 2, "\(name): the newest line is below the visible part after turning to \(orientation.rawValue)")
            }
        }
    }

    /// "Write to me" over a recording whose text is saved nowhere else: the
    /// text stays, a message says why no pad opened, and the next press,
    /// with nothing in the way, opens it.
    func testWalkBigLettersOverUnsavedTextSaysWhy() {
        let name = "big-letters-over-recording"
        let app = launch(Self.english.variant, name: name)
        XCTAssertTrue(app.descendants(matching: .any)["transcriptScroll"].waitForExistence(timeout: 20), "\(name): no captions")
        take("sharedRecording", name)
        let close = app.buttons["transcribeCloseButton"]
        XCTAssertTrue(close.waitForExistence(timeout: 10), "\(name): no recording screen")
        Thread.sleep(forTimeInterval: 1)
        take("showBigText", name)
        let message = app.alerts.firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5), "\(name): nothing on the screen says why the pad did not open")
        XCTAssertTrue(message.staticTexts.allElementsBoundByIndex.contains { $0.label.hasPrefix("Big letters can’t open") }, "\(name): the message says something else")
        message.buttons.firstMatch.tap()
        XCTAssertTrue(message.waitForNonExistence(timeout: 5) && close.exists, "\(name): the recording's unsaved text was thrown away")
        close.tap()
        let discard = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", "Close", "transcribeCloseButton")).firstMatch
        XCTAssertTrue(discard.waitForExistence(timeout: 5), "\(name): closing did not ask first")
        discard.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10), "\(name): the recording never closed")
        Thread.sleep(forTimeInterval: 1)
        take("showBigText", name)
        XCTAssertTrue(app.textViews.firstMatch.waitForExistence(timeout: 10), "\(name): the pad does not open once nothing is in the way")
    }
}

extension VoiceOverWalkUITests {
    /// A button with a custom spoken name can still have visible text
    /// children. Check the words themselves, including in right-to-left UI.
    private func checkButtonWords(_ app: XCUIApplication, _ language: String) throws {
        let root = try app.snapshot()
        var buttons = 0
        func visit(_ node: XCUIElementSnapshot, button: XCUIElementSnapshot? = nil) {
            if node.elementType == .keyboard || node.elementType == .statusBar { return }
            guard node.frame.intersects(root.frame) else { return }
            var owner = button
            // The toolbar can nest an unnamed system button inside the
            // named control. Its text belongs to the enclosing button.
            if node.elementType == .button, !node.label.isEmpty {
                buttons += 1
                owner = node
            } else if node.elementType == .staticText, let button, !node.label.isEmpty {
                let spoken = button.label + " " + (button.value as? String ?? "")
                XCTAssertTrue(spoken.localizedCaseInsensitiveContains(node.label),
                              "\(language) \(button.identifier) shows ‘\(node.label)’ but says ‘\(spoken)’")
            }
            for child in node.children { visit(child, button: owner) }
        }
        visit(root)
        XCTAssertGreaterThan(buttons, 0, language)
    }

    // One walk, batched to stay inside the simulator's per-test timeout.
    func testButtonWordsGroup1() throws { try checkLanguages(["german", "hebrew", "english"]) }
    func testButtonWordsGroup2() throws { try checkLanguages(["arabic", "russian", "amharic"]) }
    func testButtonWordsGroup3() throws { try checkLanguages(["french", "spanish", "ukrainian"]) }
    func testButtonWordsGroup4() throws { try checkLanguages(["portuguese", "chineseSimplified", "hindi"]) }

    private func checkLanguages(_ languages: [String]) throws {
        executionTimeAllowance = 240
        for language in languages {
            let app = launch("english", walk: "searchControls,savedVoices", name: "words-\(language)", extra: [
                "-uiTestUILanguage", language, "-uiTestAwaySound", "carbon_monoxide_alarm", "-uiTestDelayBarRehide", "-uiTestPaused"
            ])
            defer { app.terminate() }
            let alarm = app.buttons["awaySoundBanner"].firstMatch
            XCTAssertTrue(alarm.waitForExistence(timeout: 10))
            try checkButtonWords(app, language)
            openSettings(app)
            let menu = app.buttons["settingsSections"].firstMatch
            XCTAssertTrue(menu.waitForExistence(timeout: 5))
            try checkButtonWords(app, language)
            menu.tap()
            app.buttons["settingsSection-speakers"].firstMatch.tap()
            XCTAssertTrue(app.buttons["addSpeakerButton"].firstMatch.waitForExistence(timeout: 5))
            try checkButtonWords(app, language)
            menu.tap()
            app.buttons["settingsSection-history"].firstMatch.tap()
            app.descendants(matching: .any)["historyRow"].firstMatch.tap()
            XCTAssertTrue(app.descendants(matching: .any)["historyScreen"].firstMatch.waitForExistence(timeout: 5))
            try checkButtonWords(app, language)
            let search = app.searchFields.firstMatch
            if !search.exists { app.swipeDown() }
            search.tap()
            search.typeText("714")
            let row = app.descendants(matching: .any).matching(identifier: "conversationRow")
                .matching(NSPredicate(format: "label CONTAINS '714'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            row.tap()
            XCTAssertTrue(app.buttons["previousMatchButton"].firstMatch.waitForExistence(timeout: 8))
            try checkButtonWords(app, language)
        }
    }
}
