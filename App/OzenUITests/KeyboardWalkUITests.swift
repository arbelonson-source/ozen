import XCTest

@MainActor
final class KeyboardWalkUITests: XCTestCase {
    private nonisolated static let outputDirectory = URL(fileURLWithPath: "/tmp/ozen-screenshots", isDirectory: true)

    nonisolated override class func setUp() {
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    }

    private struct Focused: Equatable {
        let identifier: String
        let label: String
        var text: String { identifier.isEmpty ? "'\(label)'" : "\(identifier) '\(label)'" }
    }

    private func launch(_ variant: String = "english", walk: String = "", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", variant, "-uiTestHardwareKeyboard"] + (walk.isEmpty ? [] : ["-uiTestWalk", walk]) + extra
        app.launch()
        return app
    }

    private func hasFocus(_ node: XCUIElementSnapshot) -> Bool {
        if let object = node as? NSObject, object.responds(to: NSSelectorFromString("hasKeyboardFocus")) {
            return (object.value(forKey: "hasKeyboardFocus") as? Bool) == true
        }
        return node.hasFocus
    }

    private func find(_ node: XCUIElementSnapshot) -> Focused? {
        if node.elementType == .keyboard || node.elementType == .statusBar { return nil }
        if hasFocus(node), node.elementType != .application, node.elementType != .window {
            return Focused(identifier: node.identifier, label: node.label)
        }
        for child in node.children {
            if let found = find(child) { return found }
        }
        return nil
    }

    private func focused(_ app: XCUIApplication) -> Focused? {
        guard let snapshot = try? app.snapshot() else { return nil }
        return find(snapshot)
    }

    private func press(_ app: XCUIApplication, _ key: XCUIKeyboardKey) {
        app.typeKey(key, modifierFlags: [])
        Thread.sleep(forTimeInterval: 0.4)
    }

    private func tabs(_ app: XCUIApplication, up to: Int, stopAt: (Focused) -> Bool = { _ in false }) -> [Focused] {
        var seen: [Focused] = []
        for _ in 0..<to {
            press(app, .tab)
            guard let now = focused(app) else {
                seen.append(Focused(identifier: "", label: "(nothing has keyboard focus)"))
                continue
            }
            seen.append(now)
            if stopAt(now) { break }
        }
        return seen
    }

    private func record(_ seen: [Focused], _ name: String) {
        let text = seen.map(\.text).joined(separator: "\n")
        try? Data(text.utf8).write(to: Self.outputDirectory.appendingPathComponent("keyboard-\(name).txt"))
        print("KEYBOARD-WALK \(name)\n\(text)")
    }

    private func awaitBar(_ app: XCUIApplication) {
        XCTAssertTrue(app.descendants(matching: .any)["settingsButton"].waitForExistence(timeout: 20), "no control bar")
    }

    func testKeyboardKeepsTheBarFromHiding() {
        let app = launch()
        awaitBar(app)
        Thread.sleep(forTimeInterval: 10)
        XCTAssertFalse(app.descendants(matching: .any)["showControlsButton"].exists, "the bar hid itself with a keyboard connected")
        XCTAssertTrue(app.descendants(matching: .any)["settingsButton"].isHittable, "the bar is not reachable after the idle time")
    }

    func testKeyboardTabWalksTheControlBarInOrder() {
        let app = launch()
        awaitBar(app)
        let seen = tabs(app, up: 14)
        record(seen, "caption-bar")
        let wanted = ["settingsButton", "typeToSpeakButton", "historyButton", "micPickerButton"]
        let ids: [String] = seen.map { $0.identifier }
        let texts: [String] = seen.map { $0.text }
        var positions: [Int] = []
        for id in wanted {
            guard let position = ids.firstIndex(of: id) else {
                XCTFail("Tab never reached \(id): \(texts)")
                return
            }
            positions.append(position)
        }
        XCTAssertEqual(positions, positions.sorted(), "the bar's buttons are reached out of order: \(texts)")
        XCTAssertTrue(ids.contains("clearButton"), "Tab never reached clearButton: \(texts)")
        XCTAssertGreaterThan(Set(texts).count, 4, "Tab is stuck on a few controls: \(texts)")
    }

    func testKeyboardSpaceAndReturnOpenSettingsAndEscapeCloses() {
        let app = launch()
        awaitBar(app)
        let screen = app.descendants(matching: .any)["settingsScreen"]
        for key in [XCUIKeyboardKey.space, XCUIKeyboardKey.return] {
            let seen = tabs(app, up: 14) { $0.identifier == "settingsButton" }
            XCTAssertEqual(seen.last?.identifier, "settingsButton", "Tab never reached Settings: \(seen.map(\.text))")
            press(app, key)
            XCTAssertTrue(screen.waitForExistence(timeout: 10), "\(key.rawValue) did not open Settings")
            press(app, .escape)
            let gone = NSPredicate(format: "exists == false")
            wait(for: [expectation(for: gone, evaluatedWith: screen)], timeout: 10)
            XCTAssertFalse(screen.exists, "Escape did not close Settings")
        }
    }

    func testKeyboardTabWalksSettingsWithoutATrap() {
        let app = launch()
        awaitBar(app)
        _ = tabs(app, up: 14) { $0.identifier == "settingsButton" }
        press(app, .space)
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "Settings never opened")
        let seen = tabs(app, up: 40)
        record(seen, "settings")
        XCTAssertGreaterThan(Set(seen.map(\.text)).count, 8, "Tab stays on a few controls in Settings: \(seen.map(\.text))")
        XCTAssertTrue(seen.contains { $0.label == "Close" }, "Tab never reached Close in Settings: \(seen.map(\.text))")
        XCTAssertFalse(seen.contains { $0.label.contains("nothing has keyboard focus") }, "Tab lost focus in Settings: \(seen.map(\.text))")
    }

    func testKeyboardReturnOpensHistoryAndTabWalksIt() {
        let app = launch("english", walk: "longHistory")
        awaitBar(app)
        _ = tabs(app, up: 14) { $0.identifier == "settingsButton" }
        press(app, .space)
        XCTAssertTrue(app.descendants(matching: .any)["settingsScreen"].waitForExistence(timeout: 10), "Settings never opened")
        let toHistory = tabs(app, up: 80) { $0.identifier == "historyRow" }
        XCTAssertEqual(toHistory.last?.identifier, "historyRow", "Tab never reached History in Settings: \(toHistory.map(\.text))")
        press(app, .return)
        XCTAssertTrue(app.descendants(matching: .any)["historyScreen"].waitForExistence(timeout: 10), "Return did not open History")
        let seen = tabs(app, up: 20)
        record(seen, "history")
        XCTAssertTrue(seen.contains { $0.identifier == "conversationRow" }, "Tab never reached a conversation in History: \(seen.map(\.text))")
        XCTAssertFalse(seen.contains { $0.label.contains("nothing has keyboard focus") }, "Tab lost focus in History: \(seen.map(\.text))")
    }

    func testKeyboardReachesAndClosesABanner() {
        let app = launch("english", walk: "microphoneDrop")
        let close = app.descendants(matching: .any)["microphoneDropBannerClose"]
        XCTAssertTrue(close.waitForExistence(timeout: 20), "no microphone banner")
        let seen = tabs(app, up: 20) { $0.identifier == "microphoneDropBannerClose" }
        record(seen, "banner")
        XCTAssertEqual(seen.last?.identifier, "microphoneDropBannerClose", "Tab never reached the banner's Close: \(seen.map(\.text))")
        let reachedBanner = seen.contains { $0.identifier == "microphoneDropBanner" }
        XCTAssertTrue(reachedBanner, "Tab did not reach the banner itself before its Close: \(seen.map(\.text))")
        press(app, .space)
        let gone = NSPredicate(format: "exists == false")
        wait(for: [expectation(for: gone, evaluatedWith: close)], timeout: 10)
        XCTAssertFalse(close.exists, "Space on Close left the banner up")
    }
}
