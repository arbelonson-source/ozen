import UIKit
import XCTest

/// A real call from start to finish: the app as a person uses it, the real
/// home computer program with real speech recognition, and a scripted
/// relative who calls and talks Hebrew. Nothing here is canned, so it needs
/// `scripts/real-call/run.sh`, which starts the rest and names it in
/// `OZEN_REAL_CALL`; without that every test here is skipped.
///
/// Some things are stood in for. The person's microphone is a stream from
/// home.py (`StreamedMicrophone`), because a Mac may have none: the app's own
/// `AVAudioInputManager`, with its audio session, interruptions and
/// microphone changes, is not tested here. Where the phone has to speak, its
/// voice is silent (`SilentVoice`). The relative is a script that behaves
/// like server/call-page.html, not a browser. The iPhone's own call
/// screen needs a real iPhone: a simulator turns it away, and the call rings
/// on Ozen's card.
///
/// The tests are one story and run in the order of their names: the first
/// one sets up a new phone and the others go on with it. Each writes what it
/// did and saw, with the time, to the same list as the computer and the
/// caller; `report.py` makes the measurements from that. They fail only on
/// what a person would call broken, never on how long it took.
@MainActor
final class RealCallUITests: XCTestCase {
    private var home: Home!
    private var app: XCUIApplication!
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var shownWords: [String] = []
    private static var hasLaunched = false
    /// Puts the phone back as it was, whatever happened: XCTest can stop a
    /// test in the middle, and a `defer` isn't reached then.
    private var afterwards: [() -> Void] = []

    override func setUp() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["OZEN_REAL_CALL"], let url = URL(string: address) else {
            throw XCTSkip("needs scripts/real-call/run.sh")
        }
        continueAfterFailure = true
        home = Home(url: url, pictures: environment["OZEN_REAL_CALL_PICTURES"].map { URL(fileURLWithPath: $0, isDirectory: true) })
        app = XCUIApplication()
        home.mark("begins", ["test": name])
    }

    override func tearDown() async throws {
        while let undo = afterwards.popLast() { undo() }
        home?.mark("is done", ["test": name])
    }

    // MARK: - The story

    func test01_ANewPhoneIsPairedAndTakesCalls() throws {
        launch()
        XCTAssertTrue(wait(20) { $0.has("onboardingNextButton") }, "the first-run pages never came")
        shot("setup-1-welcome")

        // The square on the computer's screen, read with the Camera.
        let link = try XCTUnwrap(home.ask("pairing")["link"] as? String)
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: link)))
        answerSystemQuestions(for: 6)
        let connect = app.buttons["להתחבר"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 15), "the pairing link asked nothing")
        shot("setup-2-pair")
        connect.tap()
        let notNow = app.buttons["לא עכשיו"].firstMatch
        if notNow.waitForExistence(timeout: 8) { shot("setup-3-backup-question"); notNow.tap() }

        for page in 1...12 {
            let finish = app.buttons["onboardingFinishButton"].firstMatch
            if finish.exists, finish.isHittable { shot("setup-ready"); finish.tap(); break }
            let next = app.buttons["onboardingNextButton"].firstMatch
            guard next.waitForExistence(timeout: 5) else { break }
            next.tap()
            answerSystemQuestions(for: 3)
            home.mark("turned a page", ["page": page])
        }
        XCTAssertTrue(wait(20) { $0.has("controlBar") || $0.has("showControlsButton") }, "the caption screen never came")
        answerSystemQuestions(for: 4)
        shot("setup-4-captions")

        openSettings()
        let takesCalls = find("takesCallsToggle")
        shot("setup-5-calls-off")
        turn(takesCalls, on: true)
        answerSystemQuestions(for: 4)
        home.mark("turns calls on")
        let ready = wait(20) { $0.label("callLineStatus") == "הכול מוכן לשיחות." }
        home.mark("sees the line's state", ["text": screen().label("callLineStatus") ?? "", "ready": ready])
        shot("setup-6-calls-on")
        XCTAssertTrue(ready, "the line never got ready: \(screen().label("callLineStatus") ?? "nothing shown")")
        let link2 = app.descendants(matching: .any)["callLinkRow"].firstMatch
        if link2.exists, link2.isHittable { link2.tap(); Thread.sleep(forTimeInterval: 1); shot("setup-7-call-link") }
    }

    func test02_SomeoneCallsAndTheirWordsAppear() throws {
        launch(); waitUntilListening()
        call("dana", name: "דנה", clips: ["02", "03"], gap: 4)
        try answer("first-call")
        watchWords("dana", picture: "first-call-3-first-words", atMost: 120)
        shot("first-call-4-words")

        // An answer in writing.
        tapControl("typeToSpeakButton")
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "no field to type in")
        field.tap()
        field.typeText("שלום דנה, אני קוראת אותך מצוין")
        shot("first-call-5-typing")
        app.buttons["שליחה"].firstMatch.tap()
        home.mark("sends a typed answer")
        let arrived = until(10) { (self.home.ask("ask", ["who": "dana"])["says"] as? [String])?.isEmpty == false }
        XCTAssertEqual(home.ask("ask", ["who": "dana"])["says"] as? [String], ["שלום דנה, אני קוראת אותך מצוין"], "arrived: \(arrived)")
        shot("first-call-6-sent")
        // A long one, which the page takes a while to read aloud.
        field.tap()
        field.typeText("אני בבית עד שמונה בערב, ואחר כך אני הולכת לשכנה. אפשר לבוא גם מחר בבוקר, ולהביא לחם וחלב מהמכולת שליד התחנה, אם זה לא קשה.")
        app.buttons["שליחה"].firstMatch.tap()
        home.mark("sends a long typed answer")
        app.navigationBars.buttons["סגירה"].firstMatch.tap()
        watch("the page reads a long answer aloud", for: 13, picture: "first-call-6-long-answer")

        // The person's own voice, muted, and on again.
        home.ask("room", ["clips": ["00"]])
        waitForTheRoom()
        tap("callMicrophone", "mutes")
        XCTAssertTrue(wait(5) { $0.label("callBarStatus")?.contains("המיקרופון כבוי") == true }, "the bar doesn't say the microphone is off")
        shot("first-call-7-muted")
        let before = home.ask("ask", ["who": "dana"])["seconds_heard"] as? Double ?? 0
        home.mark("was heard by the caller", ["seconds": before])
        XCTAssertGreaterThan(before, 5, "the caller hears nothing of the person")
        home.ask("room", ["clips": ["01"]])
        waitForTheRoom()
        let after = home.ask("ask", ["who": "dana"])["seconds_heard"] as? Double ?? 0
        home.mark("was muted", ["seconds that still went out": after - before])
        XCTAssertLessThan(after - before, 0.5, "the caller went on hearing a muted phone")
        tap("callMicrophone", "unmutes")
        home.ask("room", ["clips": ["04"]])
        waitForTheRoom()

        tap("callHangUp", "hangs up")
        XCTAssertTrue(wait(5) { $0.has("callEndedText") }, "nothing says that the call is over")
        home.mark("sees the call is over")
        shot("first-call-8-over")
        XCTAssertEqual(until(5) { self.state(of: "dana") == "ended" }, true, "the caller wasn't told: \(state(of: "dana"))")
        XCTAssertTrue(wait(20) { !$0.has("callEndedText") }, "the note about a call the person ended stays")
        waitUntilListening()

        openHistory()
        let rows = screen().labels("conversationRow")
        home.mark("reads History", ["rows": rows])
        shot("first-call-9-history")
        XCTAssertTrue(rows.contains { $0.contains("שיחה עם דנה") }, "History has no “Call with”: \(rows)")
    }

    func test03_TheCallerHangsUpOrGivesUp() throws {
        launch(); waitUntilListening()
        call("yossi", name: "יוסי", clips: ["04"])
        try answer("caller-hangs-up")
        watchWords("yossi", atMost: 60)
        home.ask("hang_up", ["who": "yossi"])
        XCTAssertTrue(wait(5) { $0.has("callEndedText") }, "the caller hung up and nothing says so")
        home.mark("sees the call is over")
        shot("caller-hangs-up-over")
        app.buttons["callEndedClose"].firstMatch.tap()

        call("rina", name: "רינה", clips: [])
        XCTAssertTrue(wait(15) { $0.has("callRingingCard") }, "it never rang")
        home.mark("sees it ring")
        home.ask("hang_up", ["who": "rina"])
        XCTAssertTrue(wait(5) { !$0.has("callRingingCard") }, "it goes on ringing for nobody")
        home.mark("sees the ringing stop")
        _ = wait(3) { $0.has("callEndedText") }
        shot("caller-gives-up")
        home.mark("reads", ["text": screen().label("callEndedText") ?? "nothing"])
        waitUntilListening()
    }

    func test04_TheSimpleScreen() throws {
        setSimpleScreen(on: true, picture: "simple-1-setting")
        afterwards.append { self.setSimpleScreen(on: false) }
        for size in ["", "UICTContentSizeCategoryAccessibilityXXXL"] {
            let shots = size.isEmpty ? "simple" : "simple-large-text"
            launch(size.isEmpty ? [] : ["-UIPreferredContentSizeCategoryName", size]); waitUntilListening()
            call("dana", name: "דנה", clips: ["02", "03"], gap: 6)
            XCTAssertTrue(wait(15) { $0.has("callRingingCard") }, "it never rang")
            home.mark("sees it ring")
            settle()
            shot("\(shots)-2-rings")
            tap("callAnswer", "answers")
            XCTAssertTrue(wait(10) { $0.has("simpleCallScreen") }, "the simple screen never came")
            home.mark("sees the simple screen", ["text": screen().label("simpleCallLine") ?? ""])
            settle()
            shot("\(shots)-3-answered")
            watchWords("dana", picture: "\(shots)-4-first-words", atMost: 120)
            shot("\(shots)-5-words")
            Thread.sleep(forTimeInterval: 7)
            home.mark("reads", ["text": screen().label("simpleCallLine") ?? "nothing"])
            shot("\(shots)-6-nobody-speaks")
            if size.isEmpty { tap("simpleCallHangUp", "hangs up") } else { home.ask("hang_up", ["who": "dana"]) }
            _ = wait(4) { $0.label("simpleCallLine")?.contains("הסתיימה") == true }
            home.mark("sees the call is over", ["text": screen().label("simpleCallLine") ?? "nothing"])
            settle()
            shot("\(shots)-7-over")
            XCTAssertTrue(wait(12) { !$0.has("simpleCallScreen") }, "the simple screen doesn't leave by itself")
            home.mark("is back to captions")
            shot("\(shots)-8-back")
        }
    }

    /// The same words through the microphone and through a call.
    func test05_TheSameWordsByMicrophoneAndByCall() throws {
        let clips = home.ask("clips")["clips"] as? [String: Any] ?? [:]
        let all = clips.keys.sorted()
        launch(); waitUntilListening()
        home.mark("compares", ["path": "microphone"])
        home.ask("room", ["clips": all, "gap": 4])
        watchWords(nil, atMost: 90 + Double(all.count) * 25)
        home.mark("compared", ["path": "microphone", "lines": screen().labels("captionRow")])
        shot("compare-microphone")

        call("dana", name: "דנה", clips: all, gap: 4)
        home.mark("compares", ["path": "call"])
        try answer(nil)
        watchWords("dana", atMost: 90 + Double(all.count) * 25)
        home.mark("compared", ["path": "call", "lines": screen().labels("captionRow")])
        shot("compare-call")
        home.ask("hang_up", ["who": "dana"])
        _ = wait(5) { $0.has("callEndedText") }
    }

    func test06_CaptionsWerePausedBeforeTheCall() throws {
        launch(); waitUntilListening()
        tapPause()
        XCTAssertTrue(wait(10) { $0.contains(.button, "המשך כתוביות") }, "captions didn't pause")
        shot("paused-1-before")
        call("dana", name: "דנה", clips: ["02"])
        try answer("paused")
        watchWords("dana", atMost: 60)
        shot("paused-3-words")
        home.ask("hang_up", ["who": "dana"])
        _ = wait(5) { $0.has("callEndedText") }
        app.buttons["callEndedClose"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 3)
        shot("paused-4-after")
        let after = screen().labels(.button)
        home.mark("is back", ["buttons": after])
        XCTAssertTrue(after.contains { $0.contains("המשך כתוביות") }, "captions were paused before the call and aren't after it: \(after)")
        tapPause()
        waitUntilListening()
    }

    func test07_OzenIsInTheBackground() throws {
        launch(); waitUntilListening()
        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 5)
        home.mark("is in another app")
        call("dana", name: "דנה", clips: ["02"])
        let began = Date()
        let came = until(15) { self.springboard.descendants(matching: .any).matching(self.callNotice).firstMatch.exists }
        home.mark("sees the notification", ["came": came, "after": Date().timeIntervalSince(began)])
        shot("background-1-rings")
        XCTAssertTrue(came, "a call in the background shows nothing; the caller hears: \(state(of: "dana"))")
        app.activate()
        home.mark("opens Ozen by its icon")
        XCTAssertTrue(wait(10) { $0.has("callRingingCard") }, "opened during the ringing, nothing rings; the caller hears: \(state(of: "dana"))")
        try answer("background")
        watchWords("dana", atMost: 60)

        // Away again in the middle of the call, and back.
        XCUIDevice.shared.press(.home)
        home.ask("talk", ["who": "dana", "clips": ["03"]])
        Thread.sleep(forTimeInterval: 15)
        shot("background-3-away-in-a-call")
        home.mark("comes back", ["the caller is": state(of: "dana")])
        app.activate()
        watchWords("dana", atMost: 60)
        shot("background-4-back")
        XCTAssertEqual(state(of: "dana"), "connected", "the call didn't live through another app")
        home.ask("hang_up", ["who": "dana"])
        _ = wait(5) { $0.has("callEndedText") }
    }

    func test08_ASecondCallerDuringACall() throws {
        launch(); waitUntilListening()
        call("dana", name: "דנה", clips: ["02"])
        try answer(nil)
        call("yossi", name: "יוסי", clips: ["00"])
        XCTAssertTrue(until(5) { self.state(of: "yossi") == "busy" }, "the second caller hears: \(state(of: "yossi"))")
        shot("second-caller")
        watchWords("dana", atMost: 60)
        XCTAssertEqual(state(of: "dana"), "connected")
        home.ask("hang_up", ["who": "dana"])
        _ = wait(5) { $0.has("callEndedText") }
        app.buttons["callEndedClose"].firstMatch.tap()
        call("yossi", name: "יוסי", clips: [])
        XCTAssertTrue(wait(10) { $0.has("callRingingCard") }, "after the call, the next one doesn't ring")
        app.buttons["callDecline"].firstMatch.tap()
        XCTAssertTrue(until(5) { self.state(of: "yossi") == "ended" })
        _ = wait(3) { $0.has("callEndedText") }
        shot("declined")
    }

    func test09_TheNetworkDrops() throws {
        for seconds in [10.0, 60.0] {
            launch(); waitUntilListening()
            call("dana", name: "דנה", clips: ["02"])
            try answer(nil)
            watchWords("dana", atMost: 60)
            home.ask("network", ["up": false])
            home.ask("talk", ["who": "dana", "clips": ["03"], "gap": 1])
            watch("the network is down", for: seconds, picture: "network-\(Int(seconds))s-1-down")
            home.ask("network", ["up": true])
            watch("the network is back", for: 20, picture: "network-\(Int(seconds))s-2-back")
            home.mark("after the network was away", ["seconds": seconds, "the caller is": state(of: "dana"), "in a call": screen().has("callBar")])
            if state(of: "dana") == "connected", screen().has("callBar") {
                home.ask("talk", ["who": "dana", "clips": ["04"]])
                watchWords("dana", atMost: 60)
                shot("network-\(Int(seconds))s-3-goes-on")
            }
            home.ask("hang_up", ["who": "dana"])
            Thread.sleep(forTimeInterval: 2)
            // Whatever became of that one, the next call has to work.
            call("rina", name: "רינה", clips: ["02"])
            let rings = wait(30) { $0.has("callRingingCard") }
            home.mark("the next call", ["rings": rings, "the caller hears": state(of: "rina")])
            shot("network-\(Int(seconds))s-4-next-call")
            XCTAssertTrue(rings, "after \(seconds) s without a network the next call doesn't ring: \(state(of: "rina"))")
            home.ask("hang_up", ["who": "rina"])
        }
    }

    func test10_TheComputerStopsDuringACall() throws {
        launch(); waitUntilListening()
        call("dana", name: "דנה", clips: ["02"])
        try answer(nil)
        watchWords("dana", atMost: 60)
        home.ask("stop_computer", ["gently": false])
        watch("the computer is off", for: 15, picture: "computer-1-off")
        home.ask("start_computer")
        let ready = until(180) { self.home.ask("asks_ready")["ready"] as? Bool == true }
        XCTAssertTrue(ready, "the computer didn't start again")
        watch("the computer is on again", for: 30, picture: "computer-2-on")
        call("rina", name: "רינה", clips: ["03"])
        let rings = wait(70) { $0.has("callRingingCard") }
        home.mark("the next call", ["rings": rings, "the caller hears": state(of: "rina")])
        XCTAssertTrue(rings, "after the computer started again no call rings: \(state(of: "rina"))")
        guard rings else { return }
        try answer("computer-3")
        watchWords("rina", atMost: 60)
        shot("computer-4-words")
        home.ask("hang_up", ["who": "rina"])
        _ = wait(5) { $0.has("callEndedText") }
    }

    func test11_CallsTurnedOffChangeNothing() throws {
        launch()
        openSettings()
        turn(find("takesCallsToggle"), on: false)
        afterwards.append { self.launch(); self.openSettings(); self.turn(self.find("takesCallsToggle"), on: true) }
        Thread.sleep(forTimeInterval: 3)
        shot("off-1-settings")
        home.mark("turns calls off")
        call("dana", name: "דנה", clips: ["02"])
        XCTAssertTrue(until(10) { self.state(of: "dana") == "unavailable" }, "the caller hears: \(state(of: "dana"))")
        launch(); waitUntilListening()
        call("dana", name: "דנה", clips: ["02"])
        Thread.sleep(forTimeInterval: 5)
        XCTAssertFalse(screen().has("callRingingCard"))
        home.mark("with calls off the caller hears", ["state": state(of: "dana")])
        home.ask("room", ["clips": ["02"]])
        watchWords(nil, atMost: 60)
        shot("off-2-captions")
    }

    func test12_AFifteenMinuteCall() throws {
        let minutes = Double(ProcessInfo.processInfo.environment["OZEN_REAL_CALL_MINUTES"] ?? "") ?? 15
        launch(); waitUntilListening()
        let all = (home.ask("clips")["clips"] as? [String: Any] ?? [:]).keys.sorted()
        let rounds = Int(minutes * 60 / Double(all.count * 8)) + 1
        call("dana", name: "דנה", clips: Array(repeating: all, count: rounds).flatMap { $0 }, gap: 4)
        try answer(nil)
        let end = Date().addingTimeInterval(minutes * 60)
        var round = 0
        while Date() < end, state(of: "dana") == "connected" {
            Thread.sleep(forTimeInterval: 20)
            let now = screen()
            home.mark("in a long call", ["bar": now.label("callBarStatus") ?? "gone", "lines": now.labels("captionRow").count])
            if round % 9 == 0 { shot("long-call-\(round / 3)-min") }
            round += 1
        }
        shot("long-call-end")
        XCTAssertEqual(state(of: "dana"), "connected")
        XCTAssertTrue(screen().has("callBar"))
        home.mark("after a long call", ["lines": screen().labels("captionRow")])
        tap("callHangUp", "hangs up")
        XCTAssertTrue(wait(10) { $0.has("callEndedText") })
        shot("long-call-over")
    }

    /// While it rings and in the middle of a call, from the captions and
    /// with Settings left open.
    func test14_ANotificationOfACallIsTapped() throws {
        launch(); openSettings()
        find("keywordAlertsRow").tap()
        XCTAssertTrue(wait(10) { $0.has("keywordAlertsScreen") })
        if !screen().everything.contains(where: { $0.contains("הפירמידה") }) {
            let field = app.textFields.firstMatch
            field.tap()
            field.typeText("הפירמידה\n")
        }
        settle()
        shot("notification-0-word")
        for left in ["captions", "settings"] {
            launch(); waitUntilListening()
            if left == "settings" { openSettings() }
            XCUIDevice.shared.press(.home)
            Thread.sleep(forTimeInterval: 5)
            call("dana", name: "דנה", clips: [])
            tapNotification("שיחה נכנסת", "\(left)-1-rings")
            XCTAssertTrue(wait(10) { $0.has("callRingingCard") }, "from \(left): opened from the notification, nothing rings; the caller hears: \(state(of: "dana"))")
            settle()
            shot("notification-\(left)-2-opened")
            guard screen().has("callRingingCard") else { continue }
            tap("callAnswer", "answers")
            let connected = wait(12) { $0.label("callBarStatus")?.contains(":") == true }
            home.mark("sees it is connected", ["connected": connected])
            settle()
            shot("notification-\(left)-3-answered")
            XCTAssertTrue(connected, "from \(left): answered, and no call on the screen")

            XCUIDevice.shared.press(.home)
            Thread.sleep(forTimeInterval: 4)
            home.ask("talk", ["who": "dana", "clips": ["02"]])
            tapNotification("הפירמידה", "\(left)-4-in-the-call")
            let back = wait(10) { $0.label("callBarStatus")?.contains(":") == true }
            settle()
            shot("notification-\(left)-5-back")
            home.mark("is back in the call", ["back": back, "the caller is": state(of: "dana")])
            XCTAssertTrue(back, "from \(left): opened from a notification in the call, the call isn't on the screen")
            XCTAssertEqual(state(of: "dana"), "connected", "from \(left): a tap on a notification ended the call")
            watchWords("dana", atMost: 30)
            home.ask("hang_up", ["who": "dana"])
            _ = wait(5) { $0.has("callEndedText") }
        }
    }

    private func tapNotification(_ words: String, _ picture: String) {
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
        let came = until(20) { banner.exists }
        home.mark("sees a notification", ["came": came, "with": words])
        XCTAssertTrue(came, "no notification with “\(words)”")
        settle()
        shot("notification-\(picture)")
        guard came else { return app.activate() }
        banner.tap()
        home.mark("taps the notification")
    }

    /// The caller's words as somebody reads them: without a pause for half a
    /// minute, with one, while the phone is turned, and at the end.
    func test16_ReadingOnTheSimpleScreen() throws {
        setSimpleScreen(on: true)
        afterwards.append { self.setSimpleScreen(on: false) }
        // Said in one breath. With the longer list of clips it comes to
        // about 155 words a minute, with the repo's five to 120.
        let long = (home.ask("clips")["clips"] as? [String: Any])?["he-02"] != nil ? "03+02+he-02+he-10+he-05+he-30" : "03+02+04+00+01"
        // One of the four alone: "usual-upright".
        let only = ProcessInfo.processInfo.environment["OZEN_REAL_CALL_FILM"]
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        for (size, category) in [("usual", []), ("largest", largest)] {
            for (way, held) in [("upright", UIDeviceOrientation.portrait), ("sideways", .landscapeLeft)] where only.map({ $0 == "\(size)-\(way)" }) ?? true {
                launch(category); waitUntilListening()
                XCUIDevice.shared.orientation = held
                settle()
                call("dana", name: "דנה", clips: [])
                XCTAssertTrue(wait(15) { $0.has("callRingingCard") }, "it never rang")
                settle()
                shot("film-0-\(size)-\(way)-rings")
                tap("callAnswer", "answers")
                XCTAssertTrue(wait(10) { $0.has("simpleCallScreen") }, "the simple screen never came")
                film("1-\(size)-\(way)", [long])
                film("2-\(size)-\(way)", ["03", "02"], gap: 2.4)
                if held == .portrait { film("3-\(size)", [long], turns: [(8, .landscapeLeft), (18, .portrait)]) }
                home.ask("hang_up", ["who": "dana"])
                film("4-\(size)-\(way)", [])
                XCTAssertTrue(wait(12) { !$0.has("simpleCallScreen") }, "the simple screen doesn't leave by itself")
                XCUIDevice.shared.orientation = .portrait
            }
        }
    }

    /// Pictures as fast as they can be taken, each with its time, until the
    /// words have stood still for a while.
    private func film(_ name: String, _ clips: [String], gap: Double = 1.5, turns: [(TimeInterval, UIDeviceOrientation)] = []) {
        home.mark("films", ["case": name, "clips": clips])
        if !clips.isEmpty { home.ask("talk", ["who": "dana", "clips": clips, "gap": gap]) }
        let start = Date()
        var turns = turns, last: [String] = [], lastChange = Date(), count = 0
        while Date().timeIntervalSince(start) < 75, Date().timeIntervalSince(lastChange) < (clips.isEmpty ? 4 : 7) {
            if let (after, to) = turns.first, Date().timeIntervalSince(start) > after {
                XCUIDevice.shared.orientation = to
                turns.removeFirst()
                home.mark("turns the phone", ["case": name, "sideways": to == .landscapeLeft])
            }
            shot(String(format: "film-\(name)-%05d", Int(Date().timeIntervalSince(start) * 1000)))
            count += 1
            guard count % 3 == 0 else { continue }
            let shown = screen()
            let words = shown.labels("earlierWords") + ["now:"] + shown.labels("newestWords")
            if words != last {
                (last, lastChange) = (words, Date())
                home.mark("reads", ["case": name, "words": words, "note": shown.label("simpleCallNote") ?? ""])
            }
        }
        home.mark("has filmed", ["case": name, "pictures": count])
    }

    /// Everything on a sheet stays in reach during a call, and somebody who
    /// is writing an answer is told when the caller has gone.
    func test17_WritingAnAnswer() throws {
        let said = home.pictures?.deletingLastPathComponent().appendingPathComponent("announcements.txt")
        app.launchEnvironment["OZEN_ANNOUNCEMENT_LOG"] = said?.path
        afterwards.append { self.app.launchEnvironment["OZEN_ANNOUNCEMENT_LOG"] = nil; XCUIDevice.shared.orientation = .portrait }
        let announced = { (said.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "").split(separator: "\n").map(String.init) }
        launch(); waitUntilListening()
        tapControl("typeToSpeakButton")
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
        app.textFields.firstMatch.tap()
        settle()
        shot("writing-1-no-call")
        app.navigationBars.buttons["סגירה"].firstMatch.tap()
        _ = wait(5) { !$0.has("typeToSpeakScreen") }

        call("dana", name: "דנה", clips: ["02"])
        try answer(nil)
        tapControl("typeToSpeakButton")
        checkTheTopRow("writing-2-in-a-call")
        for (step, place) in [(3, "the sheet"), (5, "big letters")] {
            if place == "big letters" {
                call("dana", name: "דנה", clips: ["02"])
                XCTAssertTrue(wait(10) { $0.has("callRingingCard") }, "nothing rings over the sheet")
                settle()
                shot("writing-4-rings")
                // The caption screen behind the sheet has a card as well.
                let buttons = app.buttons.matching(identifier: "callAnswer").allElementsBoundByIndex
                home.mark("sees buttons to answer", ["places": buttons.map { [$0.frame.minX, $0.frame.minY, $0.frame.maxX, $0.frame.maxY] }, "in reach": buttons.map(\.isHittable)])
                let front = try XCTUnwrap(buttons.first(where: \.isHittable), "no button to answer in reach")
                front.tap()
                let connected = until(5) { self.state(of: "dana") == "connected" }
                home.mark("answers over the sheet", ["connected": connected])
                XCTAssertTrue(connected, "over the sheet: the tap on Answer doesn't answer")
                settle()
                shot("writing-4-answered")
                home.mark("reads", ["screen": screen().everything])
                if !screen().has("typeToSpeakScreen") { tapControl("typeToSpeakButton"); settle() }
                // During a call it lies under the keyboard.
                let hide = app.navigationBars.buttons["הסתרת המקלדת"].firstMatch
                if hide.exists { hide.tap(); settle() }
                app.buttons["bigTextButton"].firstMatch.tap()
                XCTAssertTrue(wait(5) { $0.has("bigTextClear") }, "big letters don't open")
                settle()
            }
            let saidBefore = announced().count
            home.ask("hang_up", ["who": "dana"])
            let told = wait(5) { $0.everything.contains { $0.contains("הסתיימה") } }
            home.mark("is told that the call is over", ["told": told, "in": place])
            shot("writing-\(step)-over")
            XCTAssertTrue(told, "writing in \(place): the caller hangs up and nothing says so")
            Thread.sleep(forTimeInterval: 3)
            let new = announced().dropFirst(saidBefore), ends = new.filter { $0.contains("הסתיימה") }
            home.mark("VoiceOver is given to say", ["in": place, "all": Array(new)])
            XCTAssertEqual(ends.count, 1, "writing in \(place): VoiceOver is told \(ends.count) times that the call ended: \(ends)")
        }
        XCUIDevice.shared.orientation = .portrait
        for (size, category) in [("usual", []), ("largest", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])] {
            for inACall in [false, true] {
                launch(category); waitUntilListening()
                if inACall {
                    call("dana", name: "דנה", clips: ["02"])
                    try answer(nil)
                }
                tapControl("typeToSpeakButton")
                XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
                let name = "\(size)\(inACall ? "" : "-no-call")", send = inACall ? "שליחה" : "השמעה"
                // Without a call "Play" may be behind the keyboard.
                let onTheSheet = (inACall ? [send] : []) + ["הסתרת המקלדת"]
                if !app.keyboards.firstMatch.exists { app.textFields.firstMatch.tap() }
                app.textFields.firstMatch.typeText("אני כאן")
                look(at: app.textFields.firstMatch, with: onTheSheet, "writing-6-\(name)-upright")
                XCUIDevice.shared.orientation = .landscapeLeft
                Thread.sleep(forTimeInterval: 2)
                if !app.keyboards.firstMatch.exists { app.textFields.firstMatch.tap() }
                look(at: app.textFields.firstMatch, with: onTheSheet, "writing-7-\(name)")
                app.buttons["הסתרת המקלדת"].firstMatch.tap()
                Thread.sleep(forTimeInterval: 1.5)
                shot("writing-7-\(name)-keyboard-away")
                app.textFields.firstMatch.tap()
                look(at: app.textFields.firstMatch, with: onTheSheet, "writing-7-\(name)-again")
                app.buttons["הסתרת המקלדת"].firstMatch.tap()
                Thread.sleep(forTimeInterval: 1)
                app.buttons["bigTextButton"].firstMatch.tap()
                XCTAssertTrue(wait(5) { $0.has("bigTextClear") }, "\(name): big letters don't open")
                if !app.keyboards.firstMatch.exists { app.textViews.firstMatch.tap() }
                look(at: app.textViews.firstMatch, with: [send, "סגירה"], "writing-7-\(name)-big-letters")
                app.textViews.firstMatch.typeText("\nוזאת השורה השנייה\nוזאת כבר השלישית")
                look(at: app.textViews.firstMatch, with: [send, "סגירה"], "writing-7-\(name)-big-letters-three-lines")
                app.textViews.firstMatch.swipeDown(velocity: .slow)
                look(at: app.textViews.firstMatch, with: [send, "סגירה"], "writing-7-\(name)-big-letters-scrolled-up")
                if !inACall { XCUIDevice.shared.orientation = .portrait }
            }
            home.ask("hang_up", ["who": "dana"])
            _ = wait(5) { $0.everything.contains { $0.contains("הסתיימה") } }
            shot("writing-8-sideways-\(size)-over")
            XCUIDevice.shared.orientation = .portrait
        }
        launch(); waitUntilListening()
        call("dana", name: "דנה", clips: ["02"])
        try answer(nil)
        openSettings()
        checkTheTopRow("writing-6-settings-in-a-call")
        home.ask("hang_up", ["who": "dana"])
    }

    /// Little is left above the keyboard, sideways or with the largest text:
    /// enough of the field to read what is being typed, and its buttons.
    private func look(at field: XCUIElement, with buttons: [String], _ picture: String) {
        let keyboard = app.keyboards.firstMatch, row = app.navigationBars.firstMatch
        // The bar's own frame reaches further down than what is drawn of it.
        let bar = app.buttons["callHangUp"].firstMatch
        // On a busy Mac things are still moving long after the keyboard is asked for.
        var before = [CGRect]()
        _ = keyboard.waitForExistence(timeout: 5)
        for _ in 0..<12 {
            let now = [field, keyboard, bar].map { $0.exists ? $0.frame : .zero }
            if now == before { break }
            before = now
            Thread.sleep(forTimeInterval: 0.5)
        }
        shot(picture)
        // Big letters lie over the sheet, whose top row is still there below them.
        let isRowOnTop = row.exists && row.buttons.allElementsBoundByIndex.contains { $0.isHittable }
        let floor = keyboard.exists ? keyboard.frame.minY : app.frame.maxY
        let ceiling = max(bar.exists ? bar.frame.maxY : 0, isRowOnTop ? row.frame.maxY : 0)
        let seen = field.exists ? max(0, min(field.frame.maxY, floor) - max(field.frame.minY, ceiling)) : 0
        let reached = buttons.map { name in app.buttons.matching(identifier: name).allElementsBoundByIndex.contains { $0.frame.height > 0 && $0.frame.maxY <= floor + 1 && $0.isHittable } }
        home.mark("looks at what is typed", [
            "in": picture, "keyboard from": floor, "call": bar.exists ? [bar.frame.minY, bar.frame.maxY] : [], "top row": isRowOnTop ? [row.frame.minY, row.frame.maxY] : [],
            "field": field.exists ? [field.frame.minY, field.frame.maxY] : [], "of it in sight": seen, "in reach": Dictionary(uniqueKeysWithValues: zip(buttons, reached)),
        ])
        XCTAssertGreaterThanOrEqual(seen, 24, "\(picture): the words being typed can't be seen")
        for (button, isReached) in zip(buttons, reached) where !isReached { XCTFail("\(picture): “\(button)” isn't in reach above the keyboard") }
    }

    private func checkTheTopRow(_ picture: String) {
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5), "\(picture): the sheet doesn't open")
        settle()
        shot(picture)
        let bar = app.descendants(matching: .any)["callBar"].firstMatch.frame
        for button in app.navigationBars.buttons.allElementsBoundByIndex where button.frame.intersects(bar) {
            home.mark("lies under the call's bar", ["button": button.label, "in": picture])
            XCTFail("\(picture): the call's bar covers “\(button.label)”")
        }
    }

    /// Some microphones don't say when they recorded. The caller hears the
    /// person all the same, and still nothing of what is said while muted:
    /// also when each sound comes late, so that the last muted words arrive
    /// after the unmute. `report.py` checks that to the tenth of a second.
    func test18_AMicrophoneThatDoesntSayWhenItRecorded() throws {
        for late in [0, 0.6] {
            launch(["-uiTestMicrophoneWithoutTimes", "-uiTestMicrophoneDelay", "\(late)"]); waitUntilListening()
            call("dana", name: "דנה", clips: [])
            try answer(nil)
            home.ask("room", ["clips": ["00"]])
            waitForTheRoom()
            let heard = secondsHeard(by: "dana")
            tap("callMicrophone", "mutes")
            XCTAssertTrue(wait(5) { $0.label("callBarStatus")?.contains("המיקרופון כבוי") == true })
            let before = secondsHeard(by: "dana")
            home.ask("room", ["clips": ["01"]])
            waitForTheRoom()
            let whileMuted = secondsHeard(by: "dana") - before
            XCTAssertEqual(screen().label("callBarStatus")?.contains("המיקרופון כבוי"), true, "no longer muted, or no call any more, and the test tapped nothing: did somebody touch the simulator?")
            tap("callMicrophone", "unmutes")
            let open = secondsHeard(by: "dana")
            home.ask("room", ["clips": ["04"]])
            waitForTheRoom()
            let again = secondsHeard(by: "dana") - open
            home.mark("was heard by the caller", ["sound comes late by": late, "seconds": heard, "while muted": whileMuted, "after": again])
            XCTAssertGreaterThan(heard, 5, "the caller hears nothing of the person")
            XCTAssertLessThan(whileMuted, 0.5, "the caller went on hearing a muted phone")
            XCTAssertGreaterThan(again, 3.5, "unmuted, and the caller still hears nothing")
            // Somebody in the room goes on talking while it is muted and unmuted.
            let start = secondsHeard(by: "dana")
            home.ask("room", ["clips": ["00+04+01"]])
            Thread.sleep(forTimeInterval: 5)
            tap("callMicrophone", "mutes in the middle")
            let muted = Date()
            Thread.sleep(forTimeInterval: 6)
            home.mark("is about to unmute", ["muted for": Date().timeIntervalSince(muted), "call": screen().label("callBarStatus") ?? ""])
            tap("callMicrophone", "unmutes in the middle")
            waitForTheRoom()
            let ofIt = secondsHeard(by: "dana") - start
            home.mark("was heard by the caller", ["of the long stretch": ofIt])
            XCTAssertGreaterThan(ofIt, 8, "the caller misses more than what was muted")
            XCTAssertLessThan(ofIt, 17, "the caller heard some of what was muted")
            home.ask("hang_up", ["who": "dana"])
            _ = wait(5) { $0.has("callEndedText") }
        }
    }

    private func secondsHeard(by who: String) -> Double { home.ask("ask", ["who": who])["seconds_heard"] as? Double ?? 0 }

    /// Someone who said no to the microphone still reads who calls.
    func test19_TheMicrophoneIsntAllowed() throws {
        app.terminate()
        app.resetAuthorizationStatus(for: .microphone)
        afterwards.append { self.allowTheMicrophoneAgain() }
        launch()
        saysNoToTheMicrophone()
        Thread.sleep(forTimeInterval: 4)
        home.mark("reads", ["screen": screen().everything])
        shot("not-allowed-2-before")
        call("dana", name: "דנה", clips: ["02", "03"], gap: 4)
        try answer("not-allowed-3")
        watchWords("dana", atMost: 40)
        home.mark("reads", ["screen": screen().everything])
        shot("not-allowed-4-words")
        XCTAssertFalse(screen().labels("captionRow").isEmpty, "the caller talks and no word appears")
        let bar = screen().label("callBarStatus") ?? "", note = screen().label("callMicrophoneNote") ?? ""
        home.mark("is told about the microphone", ["bar": bar, "note": note, "seconds the caller heard": secondsHeard(by: "dana")])
        XCTAssertFalse(bar.contains("המיקרופון פועל"), "the call says the microphone is on, and nobody allowed it")
        XCTAssertFalse(note.isEmpty, "nothing says that the caller can't hear the person")
        home.ask("hang_up", ["who": "dana"])
        _ = wait(5) { $0.has("callEndedText") }
    }

    private func saysNoToTheMicrophone() {
        let question = springboard.alerts.firstMatch
        guard question.waitForExistence(timeout: 12) else { return home.mark("wasn't asked for the microphone") }
        settle()
        shot("not-allowed-1-question")
        home.mark("says no to", ["question": question.label, "answers": question.buttons.allElementsBoundByIndex.map(\.label)])
        question.buttons.element(boundBy: 0).tap()
    }

    /// iOS closes an app whose microphone permission changes, and the call
    /// with it. So the way to the phone's settings is offered after the call,
    /// and whoever goes it is heard in the next one.
    func test22_TheMicrophoneIsAllowedAfterTheCall() throws {
        app.terminate()
        app.resetAuthorizationStatus(for: .microphone)
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        afterwards.append { settings.terminate(); self.allowTheMicrophoneAgain() }
        launch()
        saysNoToTheMicrophone()
        Thread.sleep(forTimeInterval: 4)
        call("dana", name: "דנה", clips: ["02"])
        try answer("allow-later-1")
        Thread.sleep(forTimeInterval: 5)
        let note = screen().label("callMicrophoneNote") ?? ""
        home.mark("reads about the microphone", ["note": note, "screen": screen().everything])
        shot("allow-later-2-in-the-call")
        XCTAssertFalse(app.buttons["callOpensSettings"].exists || app.buttons["callEndedOpensSettings"].exists, "a way to the settings, which ends the call")
        XCTAssertTrue(screen().everything.contains { $0.contains("אחרי השיחה") }, "nothing says that it can be allowed after the call")
        home.ask("hang_up", ["who": "dana"])
        let way = app.buttons["callEndedOpensSettings"].firstMatch
        XCTAssertTrue(way.waitForExistence(timeout: 8), "no way to the phone's settings after the call")
        Thread.sleep(forTimeInterval: 25)
        shot("allow-later-3-after-the-call")
        XCTAssertTrue(way.exists, "the card with the way to the settings left by itself")
        way.tap()
        home.mark("goes to the phone's settings", ["opened": settings.wait(for: .runningForeground, timeout: 10)])
        let microphone = settings.switches.matching(NSPredicate(format: "label CONTAINS[c] 'microphone' OR label CONTAINS 'מיקרופון'")).firstMatch
        // In a simulator the settings may begin at their first page.
        if !microphone.waitForExistence(timeout: 6) {
            for name in ["Apps", "Ozen"] {
                let row = settings.staticTexts[name].firstMatch
                for _ in 0..<8 where !(row.exists && row.isHittable) { settings.swipeUp() }
                row.tap()
            }
        }
        guard microphone.waitForExistence(timeout: 6) else { return XCTFail("no switch for the microphone in the phone's settings") }
        microphone.switches.firstMatch.exists ? microphone.switches.firstMatch.tap() : microphone.tap()
        Thread.sleep(forTimeInterval: 2)
        home.mark("allows the microphone", ["switch": microphone.value as? String ?? "", "Ozen still runs": app.state != .notRunning])
        launch(); waitUntilListening()
        call("yossi", name: "יוסי", clips: [])
        try answer(nil)
        home.ask("room", ["clips": ["04"]])
        waitForTheRoom()
        home.mark("was heard by the next caller", ["seconds": secondsHeard(by: "yossi")])
        XCTAssertGreaterThan(secondsHeard(by: "yossi"), 3, "allowed, and the next caller hears nothing")
        home.ask("hang_up", ["who": "yossi"])
        _ = wait(5) { $0.has("callEndedText") }
    }

    /// The last words of a call are still being written when the next caller
    /// is already there: they belong to the first one, on the caller's page
    /// and in History.
    func test20_CutOffInTheMiddleOfAWord() throws {
        launch(); waitUntilListening()
        // 4.3 seconds in, "לאזהרות" is half said.
        home.ask("call", ["who": "dana", "name": "דנה", "clips": ["03"], "leaves_after": 4.3])
        try answer(nil)
        XCTAssertTrue(until(15) { self.state(of: "dana") == "ended" })
        try nextCaller("yossi", name: "יוסי", after: "half a word", says: "02", own: "הפלאים", others: ["קבלו", "הרשויות", "צייתו", "השלטים", "והקשיבו", "היטב"])
        shot("cut-off-1-captions")
        home.ask("hang_up", ["who": "yossi"])
        _ = wait(5) { $0.has("callEndedText") }
        waitUntilListening()
        for (who, theirs, notTheirs) in [("דנה", ["הרשויות", "השלטים"], ["הפלאים"]), ("יוסי", ["הפלאים"], ["הרשויות", "השלטים"])] {
            launch(); openHistory()
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'conversationRow' AND label CONTAINS %@", "שיחה עם \(who)")).firstMatch
            guard row.waitForExistence(timeout: 5) else { XCTFail("History has no call with \(who)"); continue }
            row.tap()
            Thread.sleep(forTimeInterval: 2)
            let text = screen().everything.joined(separator: " | ")
            home.mark("reads the call in History", ["with": who, "text": text])
            shot("cut-off-2-history-\(who == "דנה" ? "dana" : "yossi")")
            for word in theirs where !text.contains(word) { XCTFail("History: “\(word)” is missing from the call with \(who)") }
            for word in notTheirs where text.contains(word) { XCTFail("History: “\(word)” stands in the call with \(who)") }
            XCTAssertTrue(text.contains("\(who) (בשיחה)"), "History doesn't say that \(who) said it")
        }
    }

    /// People hang up right after the last word, and the last words are often
    /// the time or the place. They come to the screen all the same.
    func test21_TheLastWordsBeforeTheCallerHangsUp() throws {
        // Each leaves a fifth of a second after the sentence's end.
        for followed in [false, true] {
            for (clip, leaves, last) in [("03", 5.24, "הבטיחות"), ("02", 4.9, "קיימת"), ("04", 6.32, "על הגבולות")] {
                launch(); waitUntilListening()
                home.ask("call", ["who": "dana", "name": "דנה", "clips": [clip], "leaves_after": leaves])
                try answer(nil)
                XCTAssertTrue(until(20) { self.state(of: "dana") == "ended" })
                let left = Date()
                if followed {
                    call("yossi", name: "יוסי", clips: [])
                    XCTAssertTrue(wait(10) { $0.has("callRingingCard") }, "the next call doesn't ring")
                    tap("callAnswer", "answers")
                }
                // A sentence may stand in two rows, and the next caller says nothing here.
                let line = { let rows = self.screen().labels("captionRow"); return rows.isEmpty ? "nothing" : rows.joined(separator: " | ") }
                let came = until(12) { line().contains(last) }
                home.mark("the last words, after the hang-up", ["came": came, "after": Date().timeIntervalSince(left), "clip": clip, "a next call": followed, "text": line()])
                Thread.sleep(forTimeInterval: 6)
                home.mark("the last words, later", ["clip": clip, "a next call": followed, "text": line()])
                shot("last-words-\(clip)\(followed ? "-next-call" : "")")
                XCTAssertTrue(came, "the call's last words are lost\(followed ? " when the next call comes at once" : ""): \(line())")
                if followed { home.ask("hang_up", ["who": "yossi"]) }
            }
        }
    }

    /// The caller hangs up, and before the computer has written the last
    /// sentence to its end, the connection to it breaks for a few seconds.
    func test23_TheConnectionBreaksRightAfterTheCallerHungUp() throws {
        // Away for long, Ozen gives up on the last words and keeps what it had.
        for (after, away, comes) in [(0.1, 3.0, true), (0.6, 3.0, true), (0.3, 20.0, false)] {
            launch(); waitUntilListening()
            home.ask("call", ["who": "dana", "name": "דנה", "clips": ["03"], "leaves_after": 5.24, "breaks_after": after])
            try answer(nil)
            XCTAssertTrue(until(20) { self.state(of: "dana") == "ended" })
            Thread.sleep(forTimeInterval: away)
            let line = { let rows = self.screen().labels("captionRow"); return rows.isEmpty ? "nothing" : rows.joined(separator: " | ") }
            home.mark("the last words, without the computer", ["broke after": after, "away": away, "text": line()])
            home.ask("network", ["up": true])
            let back = Date(), came = until(25) { line().contains("הבטיחות") }
            home.mark("the last words, with the computer back", ["came": came, "after": Date().timeIntervalSince(back), "broke after": after, "away": away, "text": line()])
            shot("break-\(after)-\(Int(away))s")
            XCTAssertTrue(comes ? came : line() != "nothing", "the connection broke \(after) s after the hang-up, for \(away) s, and the last words are lost: \(line())")
        }
    }

    /// The phone is still saying a long reply aloud when a call comes. The
    /// caller says something and has hung up before the phone is done.
    func test24_TheCallerIsGoneBeforeTheReplyIsSaidToItsEnd() throws {
        launch(["-uiTestSilentVoice", "45"]); waitUntilListening()
        tapControl("typeToSpeakButton")
        XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
        app.textFields.firstMatch.typeText("רגע, כבר מגיעים")
        let stop = app.buttons["stopSpeakingButton"].firstMatch
        let isThere = pressSendKey()
        Thread.sleep(forTimeInterval: 1)
        home.mark("presses the keyboard's blue key", ["there": isThere, "the phone speaks": stop.isEnabled, "field": app.textFields.firstMatch.value as? String ?? ""])
        XCTAssertTrue(stop.isEnabled, "the keyboard's Send key doesn't say the words")
        XCTAssertEqual(app.textFields.firstMatch.value as? String, "רגע, כבר מגיעים", "the keyboard's Send key changed the words")
        if stop.isEnabled { stop.tap() }
        app.buttons["הסתרת המקלדת"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1)
        app.buttons["השמעה"].firstMatch.tap()
        let began = Date()
        Thread.sleep(forTimeInterval: 2)
        shot("long-reply-1-speaks")
        home.ask("call", ["who": "dana", "name": "דנה", "clips": ["03"], "leaves_after": 5.24])
        XCTAssertTrue(wait(10) { $0.has("callRingingCard") }, "it doesn't ring while the phone speaks")
        let answer = try XCTUnwrap(app.buttons.matching(identifier: "callAnswer").allElementsBoundByIndex.last { $0.isHittable })
        answer.tap()
        // The button that opens the sheet stops the voice while there is one.
        let speaks = { self.app.buttons["typeToSpeakButton"].firstMatch.label }
        XCTAssertTrue(until(5) { speaks() == "עצירת הדיבור" }, "the phone isn't speaking, so this tests nothing: \(speaks())")
        XCTAssertTrue(until(20) { self.state(of: "dana") == "ended" })
        let line = { let rows = self.screen().labels("captionRow"); return rows.isEmpty ? "nothing" : rows.joined(separator: " | ") }
        home.mark("the last words, while the phone still speaks", ["speaks for": Date().timeIntervalSince(began), "button": speaks(), "text": line()])
        shot("long-reply-2-caller-gone")
        var came: Double?
        while Date().timeIntervalSince(began) < 70, came == nil {
            if line().contains("הבטיחות") { came = Date().timeIntervalSince(began) }
        }
        home.mark("the last words, after a long reply", ["came": came ?? 0, "button": speaks(), "text": line()])
        shot("long-reply-3-after")
        XCTAssertNotNil(came, "what the caller said while the phone was speaking is lost: \(line())")
    }

    /// Words belong to the call they were typed in.
    func test25_WordsTypedInOneCallDontGoToTheNextCaller() throws {
        for inBigLetters in [false, true] {
            let place = inBigLetters ? "big letters" : "the sheet"
            launch(); waitUntilListening()
            call("dana", name: "דנה", clips: [])
            try answer(nil)
            tapControl("typeToSpeakButton")
            XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
            app.textFields.firstMatch.typeText("אני בבית עד שמונה")
            home.ask("hang_up", ["who": "dana"])
            XCTAssertTrue(until(10) { self.state(of: "dana") == "ended" })
            Thread.sleep(forTimeInterval: 3)
            call("yossi", name: "יוסי", clips: [])
            XCTAssertTrue(wait(10) { $0.has("callRingingCard") }, "the next call doesn't ring")
            try XCTUnwrap(app.buttons.matching(identifier: "callAnswer").allElementsBoundByIndex.last { $0.isHittable }).tap()
            XCTAssertTrue(until(10) { self.state(of: "yossi") == "connected" })
            Thread.sleep(forTimeInterval: 1)
            tapControl("typeToSpeakButton")
            XCTAssertTrue(app.textFields.firstMatch.waitForExistence(timeout: 5))
            if inBigLetters {
                app.buttons["הסתרת המקלדת"].firstMatch.tap()
                app.buttons["bigTextButton"].firstMatch.tap()
                XCTAssertTrue(wait(5) { $0.has("bigTextClear") }, "big letters don't open")
            }
            let field = inBigLetters ? app.textViews.firstMatch : app.textFields.firstMatch
            let send = {
                // `test17` says when the keyboard covers it. Here it is put away.
                // In big letters there is no button for words that can't be sent.
                let button = { self.app.buttons.matching(identifier: "שליחה").allElementsBoundByIndex.last { $0.isHittable } }
                let away = self.app.buttons["הסתרת המקלדת"].firstMatch
                if button() == nil, away.exists { away.tap(); Thread.sleep(forTimeInterval: 1) }
                button()?.tap()
            }
            send()
            Thread.sleep(forTimeInterval: 2)
            let note = screen().label(inBigLetters ? "bigTextNotSent" : "sayEndedCallNote") ?? ""
            home.mark("sends the first caller's words in the next call", ["in": place, "field": field.value as? String ?? "", "note": note, "the next caller got": says("yossi")])
            shot("other-call-\(inBigLetters ? "big-letters" : "sheet")-1-not-sent")
            XCTAssertEqual(says("yossi"), [], "\(place): the next caller got words typed for the one before")
            XCTAssertFalse(note.isEmpty, "\(place): nothing says why it wasn't sent")
            field.tap()
            if !inBigLetters {
                // A press of the keyboard's own Send key changes nothing about whose words they are.
                pressSendKey()
                Thread.sleep(forTimeInterval: 1)
                send()
                Thread.sleep(forTimeInterval: 2)
                home.mark("presses the blue key, then Send", ["the next caller got": says("yossi"), "field": field.value as? String ?? ""])
                XCTAssertEqual(says("yossi"), [], "after the keyboard's Send key the next caller got words typed for the one before")
                field.tap()
            }
            field.typeText(" בערב")
            // On the sheet with the keyboard's own Send key: in a call it does what the button does.
            if inBigLetters { send() } else { pressSendKey() }
            XCTAssertTrue(until(8) { !self.says("yossi").isEmpty }, "\(place): changed for the new caller, and still not sent")
            home.mark("sends them changed", ["in": place, "the next caller got": says("yossi"), "the first caller got": says("dana")])
            shot("other-call-\(inBigLetters ? "big-letters" : "sheet")-2-sent")
            XCTAssertEqual(says("yossi"), ["אני בבית עד שמונה בערב"])
            XCTAssertEqual(says("dana"), [])
            home.ask("hang_up", ["who": "yossi"])
            _ = wait(5) { $0.has("callEndedText") }
        }
    }

    /// The phone's own correction of the last word comes with the Send key.
    /// It is said once, without a line break, and it doesn't turn words
    /// typed for one caller into words for the next.
    func test26_ThePhoneCorrectsTheLastWord() throws {
        let said = try XCTUnwrap(home.pictures?.deletingLastPathComponent().appendingPathComponent("said.txt"))
        app.launchEnvironment["OZEN_SAID_LOG"] = said.path
        afterwards.append { self.app.launchEnvironment["OZEN_SAID_LOG"] = nil }
        launch(["-uiTestSilentVoice", "3"]); waitUntilListening()
        tapControl("typeToSpeakButton")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let words = { (field.value as? String ?? "").trimmingCharacters(in: .whitespaces) }
        let clear = { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40)) }
        // Not every keyboard corrects, so first a slip that this one does.
        var tried: [String: String] = [:]
        let slip = ["תודב", "שלןם", "אנחני", "teh", "recieve", "adn"].first { slip in
            field.typeText(slip + " ")
            tried[slip] = words()
            clear()
            return tried[slip] != slip
        }
        home.mark("looks for a slip the phone corrects", ["found": slip ?? "none", "became": tried])
        guard let slip else { throw XCTSkip("this simulator's keyboard corrects nothing: \(tried)") }
        field.typeText(slip)
        pressSendKey()
        Thread.sleep(forTimeInterval: 4)
        let spoken = ((try? String(contentsOf: said, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
        home.mark("presses the blue key after a slip", ["said": spoken, "field": field.value as? String ?? ""])
        shot("slip-1-said")
        XCTAssertEqual(spoken.count, 1, "said \(spoken.count) times: \(spoken)")
        XCTAssertFalse((spoken + [field.value as? String ?? ""]).contains { $0.contains("⏎") || $0.contains("\n") }, "a line break: \(spoken), \(field.value ?? "")")

        // The slip is the last thing typed when the next call is answered.
        launch(); waitUntilListening()
        call("dana", name: "דנה", clips: [])
        try answer(nil)
        tapControl("typeToSpeakButton")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(slip)
        home.ask("hang_up", ["who": "dana"])
        XCTAssertTrue(until(10) { self.state(of: "dana") == "ended" })
        Thread.sleep(forTimeInterval: 3)
        call("yossi", name: "יוסי", clips: [])
        XCTAssertTrue(wait(10) { $0.has("callRingingCard") }, "the next call doesn't ring")
        try XCTUnwrap(app.buttons.matching(identifier: "callAnswer").allElementsBoundByIndex.last { $0.isHittable }).tap()
        XCTAssertTrue(until(10) { self.state(of: "yossi") == "connected" })
        Thread.sleep(forTimeInterval: 1)
        tapControl("typeToSpeakButton")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        pressSendKey()
        Thread.sleep(forTimeInterval: 2)
        home.mark("presses the blue key on a slip from the call before", ["the next caller got": says("yossi"), "field": field.value as? String ?? "", "note": screen().label("sayEndedCallNote") ?? ""])
        shot("slip-2-next-call")
        XCTAssertEqual(says("yossi"), [], "the phone's correction gave the next caller words typed for the one before")
        home.ask("hang_up", ["who": "yossi"])
        _ = wait(5) { $0.has("callEndedText") }
    }

    /// The blue key with an arrow, where Return is otherwise.
    @discardableResult
    private func pressSendKey() -> Bool {
        settle()
        let key = app.keyboards.buttons.matching(NSPredicate(format: "identifier ==[c] 'send' OR label ==[c] 'send' OR label IN {'שליחה', 'שלח', 'שלחו'}")).firstMatch
        if key.exists { key.tap() }
        return key.exists
    }

    private func says(_ who: String) -> [String] { home.ask("ask", ["who": who])["says"] as? [String] ?? [] }


    /// The page shows a caller what the phone understood of their own words.
    /// Whoever calls next must see nothing of it, also when the last words of
    /// the call before are still being written.
    func test15_TheNextCallerSeesNothingOfTheCallBefore() throws {
        launch(); waitUntilListening()
        for leaves in ["after a sentence", "in the middle of one"] {
            call("dana", name: "דנה", clips: ["03"], gap: 0.1)
            try answer(nil)
            if leaves == "after a sentence" { waitUntilSaid("dana") } else { Thread.sleep(forTimeInterval: 3) }
            home.ask("hang_up", ["who": "dana"])
            try nextCaller("yossi", name: "יוסי", after: leaves, says: "02", own: "הפלאים", others: ["קבלו", "הרשויות", "השלטים", "לאזהרות"])
            home.ask("hang_up", ["who": "yossi"])
            _ = wait(5) { $0.has("callEndedText") }
            app.buttons["callEndedClose"].firstMatch.tap()
        }
        // What was said in the room is nobody else's business either.
        launch(); waitUntilListening()
        home.ask("room", ["clips": ["00"]])
        waitForTheRoom()
        XCTAssertTrue(wait(20) { !$0.labels("captionRow").isEmpty }, "the room's words don't come to the screen")
        try nextCaller("dana", name: "דנה", after: "words in the room", says: "02", own: "הפלאים", others: ["השביע", "אתמול", "ועדת", "חברים"])
        home.ask("hang_up", ["who": "dana"])
        // Three in a row, each leaving with the last word.
        launch(); waitUntilListening()
        for (who, name, clip) in [("dana", "דנה", "03"), ("yossi", "יוסי", "02")] {
            call(who, name: name, clips: [clip], gap: 0.1)
            try answer(nil)
            waitUntilSaid(who)
            home.ask("hang_up", ["who": who])
        }
        try nextCaller("rina", name: "רינה", after: "two calls", says: "04", own: "ההדלפה", others: ["קבלו", "הרשויות", "השלטים", "לאזהרות", "הפירמידה", "הפלאים", "קיימת"])
        home.ask("hang_up", ["who": "rina"])
    }

    private func waitUntilSaid(_ who: String) {
        _ = until(20) { self.home.ask("ask", ["who": who])["talking"] as? Bool == false }
    }

    /// Answered at once, silent at first, then with a sentence of their own.
    private func nextCaller(_ who: String, name: String, after before: String, says clip: String, own: String, others: [String]) throws {
        call(who, name: name, clips: [])
        XCTAssertTrue(wait(10) { $0.has("callRingingCard") }, "the next call doesn't ring")
        tap("callAnswer", "answers")
        _ = wait(10) { $0.label("callBarStatus")?.contains(name) == true }
        Thread.sleep(forTimeInterval: 12)
        let silent = home.ask("ask", ["who": who])["ever_heard"] as? String ?? "?"
        home.mark("the next caller, who said nothing, was shown", ["text": silent, "after": before])
        shot("next-caller-\(before.replacingOccurrences(of: " ", with: "-"))")
        XCTAssertEqual(silent, "", "after \(before): someone who hasn't said a word is shown the words of a caller before")
        home.ask("talk", ["who": who, "clips": [clip]])
        watchWords(who, atMost: 40)
        let heard = home.ask("ask", ["who": who])["ever_heard"] as? String ?? "?"
        home.mark("the next caller, after a sentence, was shown", ["text": heard, "after": before])
        XCTAssertTrue(heard.contains(own), "after \(before): the caller isn't shown their own words: \(heard)")
        for word in others where heard.contains(word) {
            XCTFail("after \(before): the caller is shown “\(word)”, which a caller before said")
        }
    }

    private let callNotice = NSPredicate(format: "label CONTAINS %@", "שיחה נכנסת")

    /// The app's own microphone code, on a Mac that has no microphone: as a
    /// phone whose microphone another app holds. The caller's words don't
    /// need it.
    func test13_ThePhonesOwnMicrophoneDoesntWork() throws {
        launch(ownMicrophone: true)
        Thread.sleep(forTimeInterval: 8)
        home.mark("reads", ["screen": screen().everything])
        shot("no-microphone-1-before")
        call("dana", name: "דנה", clips: ["02", "03"], gap: 4)
        try answer("no-microphone")
        watchWords("dana", atMost: 60)
        home.mark("reads", ["screen": screen().everything])
        shot("no-microphone-3-words")
        XCTAssertFalse(screen().labels("captionRow").isEmpty, "the caller talks and no word appears")
        home.ask("hang_up", ["who": "dana"])
        _ = wait(5) { $0.has("callEndedText") }
    }

    // MARK: - What a person does

    private func launch(_ more: [String] = [], ownMicrophone: Bool = false) {
        app.terminate()
        app.launchArguments = (ownMicrophone ? [] : ["-uiTestMicrophone", home.url.appendingPathComponent("microphone").absoluteString]) + more
        if !Self.hasLaunched {
            // iOS starts an app it has just replaced by itself, and a first
            // launch then only shows that one, without the options above.
            Self.hasLaunched = true
            app.launch()
            app.terminate()
        }
        app.launch()
        home.mark("opens Ozen", ["with": more])
        shownWords = []
    }

    private func waitUntilListening() {
        let isListening = { (screen: Screen) in screen.contains(.button, "השהיית כתוביות") || screen.has("showControlsButton") }
        // A run that was stopped halfway may have left them off, and Ozen remembers that.
        _ = wait(40) { isListening($0) || $0.contains(.button, "התחלת כתוביות") || $0.contains(.button, "המשך כתוביות") }
        for name in ["התחלת כתוביות", "המשך כתוביות"] where app.buttons[name].firstMatch.exists { app.buttons[name].firstMatch.tap() }
        let listening = wait(40) { isListening($0) }
        home.mark("is listening", ["listening": listening])
        if !listening { home.mark("reads", ["screen": screen().everything]) }
    }

    private func call(_ who: String, name: String, clips: [String], gap: Double = 1.5) {
        home.ask("call", ["who": who, "name": name, "clips": clips, "gap": gap])
    }

    private func state(of who: String) -> String { home.ask("ask", ["who": who])["state"] as? String ?? "?" }

    private func answer(_ pictures: String?) throws {
        let rings = wait(15) { $0.has("callRingingCard") }
        home.mark("sees it ring", ["rings": rings])
        if let pictures { settle(); shot("\(pictures)-1-rings") }
        guard rings else {
            XCTFail("it never rang")
            throw XCTSkip("no call to answer")
        }
        tap("callAnswer", "answers")
        let connected = wait(12) { $0.label("callBarStatus")?.contains(":") == true || $0.has("simpleCallScreen") }
        home.mark("sees it is connected", ["connected": connected])
        if let pictures { settle(); shot("\(pictures)-2-connected") }
        XCTAssertTrue(connected, "answered, and never connected: \(screen().everything)")
    }

    private func tap(_ identifier: String, _ what: String) {
        let button = app.buttons[identifier].firstMatch
        guard button.exists else { return XCTFail("no \(identifier) to tap") }
        home.mark("is about to: \(what)")
        button.tap()
        home.mark(what)
    }

    private func tapControl(_ identifier: String) {
        let button = app.buttons[identifier].firstMatch
        showControls()
        guard button.waitForExistence(timeout: 5) else { return XCTFail("\(identifier) isn't there") }
        touch(button)
    }

    /// The buttons under the captions hide while someone reads.
    private func showControls() {
        let reveal = app.descendants(matching: .any)["showControlsButton"].firstMatch
        guard reveal.exists else { return }
        touch(reveal)
        Thread.sleep(forTimeInterval: 0.7)
    }

    /// At its place on the screen: XCTest takes the glass buttons for
    /// covered, a finger doesn't.
    private func touch(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func tapPause() {
        let words = ["השהיית כתוביות", "המשך כתוביות"]
        let predicate = NSPredicate(format: words.map { _ in "label CONTAINS %@" }.joined(separator: " OR "), argumentArray: words)
        let button = app.buttons.matching(predicate).firstMatch
        showControls()
        guard button.waitForExistence(timeout: 5) else { return XCTFail("no pause button") }
        touch(button)
    }

    private func openSettings() {
        for _ in 0..<4 where !screen().has("settingsScreen") {
            tapControl("settingsButton")
            _ = wait(5) { $0.has("settingsScreen") }
        }
        XCTAssertTrue(screen().has("settingsScreen"), "Settings never opened")
    }

    private func openHistory() {
        openSettings()
        find("historyRow").tap()
        XCTAssertTrue(wait(10) { $0.has("historyScreen") }, "History never opened")
        Thread.sleep(forTimeInterval: 2)
    }

    /// Scrolls Settings down to a row.
    private func find(_ identifier: String) -> XCUIElement {
        let row = app.descendants(matching: .any)[identifier].firstMatch
        for _ in 0..<25 where !(row.exists && row.isHittable) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.8)).press(forDuration: 0, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.35)), withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        XCTAssertTrue(row.exists && row.isHittable, "\(identifier) isn't in Settings")
        return row
    }

    private func setSimpleScreen(on: Bool, picture: String? = nil) {
        XCUIDevice.shared.orientation = .portrait
        launch()
        openSettings()
        find("ownNumberRow").tap()
        let simple = app.switches["simpleCallScreenToggle"].firstMatch
        XCTAssertTrue(simple.waitForExistence(timeout: 10))
        if let picture { shot(picture) }
        turn(simple, on: on)
    }

    private func allowTheMicrophoneAgain() {
        app.terminate()
        app.resetAuthorizationStatus(for: .microphone)
        launch()
        answerSystemQuestions(for: 6)
    }

    /// The switch itself, which in a list isn't in the middle of its row.
    private func turn(_ row: XCUIElement, on: Bool) {
        let wanted = on ? "1" : "0"
        // On a busy Mac a tap on a page that has just slid in can get lost.
        for _ in 0..<3 where row.value as? String != wanted {
            let own = row.switches.firstMatch
            if own.exists { own.tap() } else { row.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.5)).tap() }
            _ = until(5) { row.value as? String == wanted }
        }
        XCTAssertEqual(row.value as? String, wanted, "the switch didn't move")
    }

    /// iOS's own questions: the microphone, notifications, the local
    /// network, opening a link in Ozen. A person says yes to them.
    private func answerSystemQuestions(for seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            let question = springboard.alerts.firstMatch
            if question.exists {
                home.mark("is asked by iOS", ["question": question.label])
                shot("ios-asks")
                let yes = ["Allow", "Open", "OK", "אישור", "פתיחה", "פתח"].map { question.buttons[$0] }.first { $0.exists }
                (yes ?? question.buttons.element(boundBy: question.buttons.count - 1)).tap()
            }
            Thread.sleep(forTimeInterval: 0.4)
        }
    }

    private func waitForTheRoom() { _ = until(60) { self.home.ask("room_now")["talking"] as? Bool == false } }

    // MARK: - What a person sees

    private struct Shown {
        let kind: XCUIElement.ElementType
        let identifier, label: String
    }

    private struct Screen {
        var shown: [Shown] = []
        func has(_ identifier: String) -> Bool { shown.contains { $0.identifier == identifier } }
        func label(_ identifier: String) -> String? { shown.first { $0.identifier == identifier }?.label }
        func labels(_ identifier: String) -> [String] { shown.filter { $0.identifier == identifier }.map(\.label) }
        func labels(_ kind: XCUIElement.ElementType) -> [String] { shown.filter { $0.kind == kind }.map(\.label) }
        func contains(_ kind: XCUIElement.ElementType, _ text: String) -> Bool { shown.contains { $0.kind == kind && $0.label.contains(text) } }
        var everything: [String] { shown.filter { !$0.label.isEmpty }.map { $0.identifier.isEmpty ? $0.label : "\($0.identifier): \($0.label)" } }
    }

    /// Everything on the screen at one moment, in one go: asking for each
    /// element by itself would take longer than what is being timed.
    private func screen() -> Screen {
        var found = Screen()
        func add(_ node: any XCUIElementSnapshot) {
            found.shown.append(Shown(kind: node.elementType, identifier: node.identifier, label: node.label))
            node.children.forEach(add)
        }
        if let root = try? app.snapshot() { add(root) }
        return found
    }

    private func until(_ seconds: TimeInterval, _ isSo: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if isSo() { return true }
            Thread.sleep(forTimeInterval: 0.05)
        } while Date() < end
        return false
    }

    private func wait(_ seconds: TimeInterval, for isSo: (Screen) -> Bool) -> Bool { until(seconds) { isSo(screen()) } }

    /// Notes every change of the words on the screen until the speaker is
    /// done and nothing has changed for a while. nil is the room.
    private func watchWords(_ who: String?, picture: String? = nil, atMost seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        var lastChange = Date()
        var pictured = picture == nil
        while Date() < end {
            let words = screen().labels("captionRow")
            if words != shownWords {
                shownWords = words
                lastChange = Date()
                home.mark("sees words", ["lines": words])
                if !pictured, !words.isEmpty { pictured = true; shot(picture!) }
            }
            let talking = (who.map { home.ask("ask", ["who": $0]) } ?? home.ask("room_now"))["talking"] as? Bool ?? false
            if talking { lastChange = Date() }
            if Date().timeIntervalSince(lastChange) > 20 { break }
            Thread.sleep(forTimeInterval: 0.1)
        }
        home.mark("stops watching", ["lines": shownWords])
    }

    /// What the screen says about the call and the captions, each time it
    /// changes.
    private func watch(_ why: String, for seconds: TimeInterval, picture: String) {
        let end = Date().addingTimeInterval(seconds)
        var last: [String] = []
        while Date() < end {
            let now = screen()
            let told = ["callBarStatus", "callEndedText", "callRingingCard", "simpleCallLine"].compactMap { id in now.has(id) ? "\(id): \(now.label(id) ?? "")" : nil }
                .map { $0.replacingOccurrences(of: #"\d+:\d\d"#, with: "#", options: .regularExpression) }
            if told != last { last = told; home.mark("sees, while \(why)", ["call": told]) }
            Thread.sleep(forTimeInterval: 0.3)
        }
        home.mark("sees at the end, while \(why)", ["screen": screen().everything])
        shot(picture)
    }

    /// Until things have faded in, for the pictures.
    private func settle() { Thread.sleep(forTimeInterval: 1) }

    private func shot(_ name: String) {
        guard let folder = home.pictures else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("\(name).png"))
    }
}

/// `scripts/real-call/home.py`, on the same Mac.
private struct Home {
    let url: URL
    let pictures: URL?

    @discardableResult
    func ask(_ what: String, _ more: [String: Any] = [:]) -> [String: Any] {
        var request = URLRequest(url: url.appendingPathComponent("do"), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.httpBody = try? JSONSerialization.data(withJSONObject: more.merging(["do": what]) { $1 })
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var answer: [String: Any] = [:]
        URLSession.shared.dataTask(with: request) { data, _, _ in
            if let data, let told = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { answer = told }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 35)
        return answer
    }

    func mark(_ what: String, _ more: [String: Any] = [:]) { ask("mark", more.merging(["what": what]) { $1 }) }
}
