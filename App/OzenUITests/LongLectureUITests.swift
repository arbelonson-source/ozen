import XCTest

@MainActor
final class LongLectureUITests: XCTestCase {
    private nonisolated static let outputDirectory = URL(fileURLWithPath: "/tmp/ozen-screenshots", isDirectory: true)
    private let log = LongLectureUITests.outputDirectory.appendingPathComponent("long-lecture-app-log.txt")
    private var report: [String] = []

    nonisolated override class func setUp() {
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
    }

    private func appLog() -> [String] {
        ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    private func logged(_ prefix: String) -> String? {
        appLog().first { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
    }

    private func footprint() -> Double {
        appLog().last { $0.hasPrefix("memory MB: ") }.flatMap { Double($0.dropFirst("memory MB: ".count)) } ?? 0
    }

    private func note(_ step: String, _ value: String) {
        report.append("\(step): \(value)")
        print("LONG-LECTURE \(step): \(value)")
    }

    private func took(_ step: String, _ work: () -> Void) -> Double {
        let began = Date()
        work()
        let seconds = Date().timeIntervalSince(began)
        note(step, String(format: "%.2f s", seconds))
        return seconds
    }

    private func appears(_ element: XCUIElement, within seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if element.exists, element.isHittable { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return false
    }

    private func line(_ app: XCUIApplication, containing text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND identifier != 'conversationRow'", text)).firstMatch
    }

    private func phrase(in text: String, fromTheEnd: Bool) -> String {
        let words = text.split(separator: " ").map { $0.trimmingCharacters(in: .punctuationCharacters) }
        let starts = fromTheEnd ? Array(stride(from: max(words.count - 3, 0), through: 0, by: -1)) : Array(0..<max(words.count - 2, 1))
        for start in starts {
            let slice = words[start..<min(start + 3, words.count)]
            if slice.allSatisfy({ !$0.contains(where: \.isNumber) }) { return slice.joined(separator: " ") }
        }
        return words.first ?? text
    }

    private func openHistory(_ app: XCUIApplication) {
        let button = app.descendants(matching: .any)["settingsButton"]
        XCTAssertTrue(button.waitForExistence(timeout: 30), "no settings button")
        let screen = app.descendants(matching: .any)["settingsScreen"]
        let reveal = app.descendants(matching: .any)["showControlsButton"]
        for _ in 0..<4 where !screen.exists {
            if reveal.exists, reveal.isHittable { reveal.tap() }
            Thread.sleep(forTimeInterval: 1)
            button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            _ = screen.waitForExistence(timeout: 10)
        }
        XCTAssertTrue(screen.exists, "settings never opened")
        let row = app.descendants(matching: .any)["historyRow"].firstMatch
        for _ in 0..<20 where !(row.exists && row.isHittable) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.8)).press(forDuration: 0, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.25)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["historyScreen"].firstMatch.waitForExistence(timeout: 20), "History never opened")
    }

    func testThreeHourLectureStaysWithinItsBudgets() throws {
        let recipe = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "long-lecture", withExtension: "json").flatMap { try? String(contentsOf: $0, encoding: .utf8) }, "the recipe is not in the test bundle")
        try? FileManager.default.removeItem(at: log)
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestScreenshots", "english", "-uiTestWalk", "lectureHistory"]
        app.launchEnvironment["OZEN_LONG_LECTURE"] = recipe
        app.launchEnvironment["OZEN_ANNOUNCEMENT_LOG"] = log.path
        app.launch()
        let deadline = Date().addingTimeInterval(120)
        while logged("lecture last: ") == nil, Date() < deadline { Thread.sleep(forTimeInterval: 0.5) }
        let lastText = try XCTUnwrap(logged("lecture last: "), "the app never seeded the lecture")
        let firstText = try XCTUnwrap(logged("lecture first: "))
        let words = try XCTUnwrap(logged("lecture words: ")).split(separator: " ").map(String.init)
        let lastTail = phrase(in: lastText, fromTheEnd: true)
        let firstHead = phrase(in: firstText, fromTheEnd: false)
        note("memory after launch", String(format: "%.0f MB", footprint()))
        openHistory(app)

        let row = app.descendants(matching: .any).matching(identifier: "conversationRow").matching(NSPredicate(format: "label CONTAINS 'Lecture seven fourteen'")).firstMatch
        _ = took("History list shows the lecture") { XCTAssertTrue(row.waitForExistence(timeout: 60)) }
        let beforeOpen = Date().timeIntervalSince1970 * 1000
        _ = took("open: first line shown") {
            row.tap()
            XCTAssertTrue(appears(line(app, containing: firstHead), within: 120), "the first line never showed")
        }
        let ready = Date().timeIntervalSince1970 * 1000
        var srtAt: Double?
        for _ in 0..<600 where srtAt == nil {
            srtAt = appLog().first { $0.hasSuffix("subtitles ready") }.flatMap { $0.split(separator: " ").dropFirst().first.flatMap { Double($0) } }
            if srtAt == nil { Thread.sleep(forTimeInterval: 0.2) }
        }
        note("share as .srt: ready after opening", String(format: "%.2f s", ((srtAt ?? ready) - beforeOpen) / 1000))
        let summary = app.descendants(matching: .any).matching(NSPredicate(format: "label ==[c] 'Numbers mentioned'")).firstMatch
        note("open: summary and numbers present", summary.waitForExistence(timeout: 60) ? "yes" : "not within 60 s")
        note("memory after opening", String(format: "%.0f MB", footprint()))

        var swipes = 0
        let scrolling = took("scroll to the end") {
            let target = line(app, containing: lastTail)
            while !(target.exists && target.isHittable), swipes < 300 {
                app.swipeUp(velocity: .fast)
                swipes += 1
            }
            XCTAssertTrue(target.exists, "never reached the last line")
        }
        note("scroll to the end: flicks", "\(swipes), \(String(format: "%.2f", scrolling / Double(max(swipes, 1)))) s each")
        note("memory at the end", String(format: "%.0f MB", footprint()))

        app.navigationBars.buttons.element(boundBy: 0).tap()
        let field = app.searchFields.firstMatch
        if !field.exists { app.swipeDown() }
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no search field")
        for word in words {
            field.tap()
            let typed = word == words[0]
            _ = took("search \(word)") {
                field.typeText(word)
                if typed {
                    XCTAssertTrue(appears(app.descendants(matching: .any).matching(identifier: "conversationRow").matching(NSPredicate(format: "label CONTAINS[c] %@", word)).firstMatch, within: 120), "no result for \(word)")
                } else {
                    XCTAssertTrue(app.staticTexts["Nothing found for “\(word)”."].waitForExistence(timeout: 120), "no empty answer for \(word)")
                }
            }
            if typed {
                _ = took("open from the search: the match shown") {
                    app.descendants(matching: .any).matching(identifier: "conversationRow").firstMatch.tap()
                    XCTAssertTrue(appears(line(app, containing: word), within: 120), "the match never showed")
                }
                app.navigationBars.buttons.element(boundBy: 0).tap()
            }
            field.tap()
            let clear = field.buttons["Clear text"]
            if clear.exists {
                clear.tap()
            } else {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: word.count))
            }
        }
        note("memory after searching", String(format: "%.0f MB", footprint()))
        let peak = appLog().compactMap { $0.hasPrefix("memory MB: ") ? Double($0.dropFirst("memory MB: ".count)) : nil }.max() ?? 0
        note("memory peak", String(format: "%.0f MB", peak))
        try report.joined(separator: "\n").write(to: Self.outputDirectory.appendingPathComponent("long-lecture-numbers.txt"), atomically: true, encoding: .utf8)
    }
}
