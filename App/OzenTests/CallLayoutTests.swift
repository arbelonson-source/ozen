import SwiftUI
import Testing
import UIKit
@testable import Ozen
@testable import OzenKit

/// Where things really are on the call screens: the frames a finger and
/// VoiceOver find, in Hebrew, at the largest text and in the tightest
/// windows.
@Suite("Where things are on the call screens", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct CallLayoutTests {
    struct Room: CustomTestStringConvertible, Sendable {
        let name: String
        let size: CGSize
        let safe: UIEdgeInsets
        var testDescription: String { name }
        var usable: CGRect { CGRect(origin: .zero, size: size).inset(by: safe).insetBy(dx: -1, dy: -1) }
        static let all = [
            Room(name: "iPhone", size: CGSize(width: 402, height: 874), safe: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)),
            Room(name: "small iPhone", size: CGSize(width: 375, height: 667), safe: UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0)),
            Room(name: "sideways", size: CGSize(width: 874, height: 402), safe: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)),
            Room(name: "small sideways", size: CGSize(width: 667, height: 375), safe: .zero),
            Room(name: "narrow iPad split", size: CGSize(width: 320, height: 1_180), safe: UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)),
        ]
    }

    nonisolated static let sizes: [UIContentSizeCategory] = [.large, .accessibilityExtraExtraExtraLarge]

    @MainActor
    private struct App {
        let line = FakeCallLine()
        let engine = FakeEngine()
        let pipeline: CaptionPipeline
        let model: LiveCaptionViewModel

        init(simple: Bool) async throws {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-layout-\(UUID())", isDirectory: true)
            let store = SettingsStore(fileURL: folder.appendingPathComponent("settings.json"))
            var settings = AppSettings.default
            settings.calls = CallSettings(takesCalls: true, usesSimpleScreen: simple)
            try store.save(settings)
            let audio = CallAudioSwitch(FakeAudioCapturer()), engine = engine, line = line
            pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
            model = LiveCaptionViewModel(settingsStore: store, pipeline: pipeline, callAudio: audio, callSleep: { _ in try await Task.sleep(for: .seconds(3_600)) }, makeCallLine: { _ in line })
            model.setAppLanguage(.hebrew)
            model.completeOnboarding()
            _ = model.takeFirstAppearance()
            await model.start()
        }

        func say(_ text: String) {
            engine.emit(TranscriptToken(utteranceID: UUID(), text: text, isFinal: true, timestamp: Double(model.callLines.count)))
        }

        func talk(saying words: [String]) async throws {
            let streams = engine.streamsStarted
            line.ring(name: "דנה", id: "a")
            model.calls.answer()
            try #require(await eventually { engine.streamsStarted > streams && model.phase.isListening })
            for (index, text) in words.enumerated() {
                engine.emit(TranscriptToken(utteranceID: UUID(), text: text, isFinal: true, timestamp: Double(index)))
                try #require(await eventually { model.callLines.count == index + 1 })
            }
        }
    }

    private static let words = ["שלום, זאת רותי מהמרפאה", "התור שלך עבר ליום שלישי בשעה 10:30", "זה מתאים לך?"]

    private func draw(_ view: some View, _ room: Room, _ text: UIContentSizeCategory) throws -> DrawnScreen {
        try DrawnScreen(view, size: room.size, safe: room.safe, text: text)
    }

    private func check(_ button: DrawnScreen.Part?, _ name: String, in room: Room, _ what: Comment) throws -> CGRect {
        let frame = try #require(button, "\(name) is missing. \(what)").frame
        #expect(room.usable.contains(frame), "\(name) at \(frame) leaves \(room.usable). \(what)")
        #expect(frame.width >= 44 && frame.height >= 44, "\(name) is \(frame.size). \(what)")
        return frame
    }

    /// The newest paragraph of the simple screen as it stands there: its
    /// size of letters, found again from its height, and how many of its
    /// lines are really drawn, counted from the newest up.
    private struct Words {
        let size: Double
        let lineHeight: Double
        let drawn: Int
        let frame: CGRect
        var lastLine: CGRect { CGRect(x: frame.minX, y: frame.maxY - lineHeight, width: frame.width, height: lineHeight) }
        var visible: CGRect { CGRect(x: frame.minX, y: frame.maxY - lineHeight * Double(drawn), width: frame.width, height: lineHeight * Double(drawn)) }
    }

    private func newest(on screen: DrawnScreen, _ layout: CallWordsLayout, _ seen: Comment) throws -> Words {
        let part = try #require(screen.part("newestWords"), seen), size = try #require(layout.chosenSize, seen)
        let height = CallWordsLayout.lineHeight(size), count = part.frame.height / height
        #expect(abs(count - count.rounded()) < 0.05, "\(count) lines. \(seen)")
        // Upright, the name stands above the words, and sideways beside them.
        let who = try #require(screen.part("simpleCallWho"), seen).frame
        let top = who.intersects(CGRect(x: part.frame.minX, y: 0, width: part.frame.width, height: 10_000)) ? who.maxY : 0
        let drawn = (0..<Int(count.rounded())).prefix { above in
            let line = CGRect(x: part.frame.minX, y: part.frame.maxY - height * Double(above + 1), width: part.frame.width, height: height)
            return line.minY >= top && screen.ink(in: line.insetBy(dx: 0, dy: height * 0.25)).isThere
        }.count
        return Words(size: size, lineHeight: height, drawn: drawn, frame: part.frame)
    }

    @Test("on the simple screen an alarm, the newest words and hanging up are all there, whole and apart", arguments: Room.all, sizes)
    func simpleScreen(_ room: Room, _ text: UIContentSizeCategory) async throws {
        let app = try await App(simple: true)
        try await app.talk(saying: Self.words)
        for alarm in [false, true] {
            if alarm { app.pipeline.hearSoundForScreenshots("smoke_detector") }
            let layout = CallWordsLayout(), screen = try draw(SimpleCallHost(viewModel: app.model, layout: layout), room, text)
            defer { screen.close() }
            _ = await screen.waitFor { $0.part("simpleCallHangUp") != nil && $0.part("newestWords")?.label.contains("זה מתאים לך") == true }
            try await Task.sleep(for: .milliseconds(450))
            let seen: Comment = "\(room.name) \(text.rawValue) \(screen.parts)"
            let hangUp = try check(screen.part("simpleCallHangUp"), "Hang up", in: room, seen)
            let newest = try newest(on: screen, layout, seen).lastLine
            #expect(!newest.intersects(hangUp), seen)
            #expect(room.usable.contains(newest), seen)
            #expect(hangUp.minY - newest.maxY >= 20 || hangUp.minX - newest.maxX >= 12 || newest.minX - hangUp.maxX >= 12, seen)
            guard alarm else { continue }
            let name = try #require(SoundEventCatalog.event(for: "smoke_detector")).name
            let banner = try #require(screen.parts.first { $0.label.contains(name) }, seen).frame
            #expect(room.usable.contains(banner), seen)
            #expect(!banner.intersects(hangUp), seen)
            #expect(!banner.intersects(newest), seen)
        }
    }

    @Test("somebody who speaks without a pause fills the screen with whole lines, at least nine, seven larger ones for a person who needs them, or five sideways, and with no part of one above them", arguments: Room.all, sizes)
    func wholeLines(_ room: Room, _ text: UIContentSizeCategory) async throws {
        let app = try await App(simple: true)
        if text == .accessibilityExtraExtraExtraLarge { app.model.display.fontSize = 64 }
        app.model.display.theme = .highContrast
        try await app.talk(saying: (0..<12).map { "עדיין קבלו את הצעות הרשויות, צייתו לכל השלטים והקשיבו היטב לאזהרות מספר \($0)" })
        let layout = CallWordsLayout(), screen = try draw(SimpleCallHost(viewModel: app.model, layout: layout), room, text)
        defer { screen.close() }
        _ = await screen.waitFor { $0.part("simpleCallHangUp") != nil && $0.part("newestWords")?.label.contains("11") == true }
        try await Task.sleep(for: .milliseconds(450))
        let seen: Comment = "\(room.name) \(text.rawValue) \(screen.parts)"
        let words = try newest(on: screen, layout, seen), who = try #require(screen.part("simpleCallWho"), seen).frame
        let sideways = room.size.width > room.size.height
        #expect(words.drawn >= (sideways ? 5 : text == .large ? 9 : 7), "\(words) \(seen)")
        #expect(words.size >= 30, "\(words) \(seen)")
        #expect(room.usable.contains(words.visible), "\(words) \(seen)")
        #expect(!words.visible.intersects(who), "\(words) \(seen)")
        #expect(!words.visible.intersects(try #require(screen.part("simpleCallHangUp"), seen).frame), "\(words) \(seen)")
        let top = sideways ? room.safe.top : who.maxY
        let above = CGRect(x: words.frame.minX, y: top + 1, width: words.frame.width, height: max(0, words.visible.minY - top - 1))
        #expect(!screen.ink(in: above).isThere, "something stands above the last whole line: \(above) \(words) \(seen)")
        app.line.goQuiet()
        #expect(await screen.waitFor { $0.part("simpleCallNote")?.label == CallText.nobodySpeaks }, "\(screen.parts)")
        #expect(screen.part("newestWords")?.frame == words.frame, "a silence moves nothing. \(screen.parts)")
        let note = try #require(screen.part("simpleCallNote")).frame
        #expect(!note.intersects(words.visible) && room.usable.contains(note), "\(screen.parts)")
        #expect(screen.parts.filter(\.isButton).map(\.identifier) == ["simpleCallHangUp"], "one button. \(screen.parts)")

        let button = try #require(screen.part("simpleCallHangUp"), seen).frame
        app.line.end(.callerLeft)
        #expect(await screen.waitFor { $0.part("simpleCallLine")?.label.contains(CallText.callerLeft) == true }, "\(screen.parts)")
        try await Task.sleep(for: .milliseconds(500))
        let end = try newest(on: screen, layout, "the end. \(screen.parts)")
        #expect(end.frame == words.frame && end.size == words.size && end.drawn == words.drawn, "the end moves nothing: \(words) \(end)")
        let said = try #require(screen.part("simpleCallLine")).frame
        #expect(room.usable.contains(said) && !said.intersects(words.visible) && said.intersects(button), "in the button's place: \(said) \(button) \(screen.parts)")
    }

    @Test("while words come in and are corrected they keep one size and one color, and only grow by whole lines")
    func calm() async throws {
        let app = try await App(simple: true)
        app.model.display.theme = .highContrast
        try await app.talk(saying: ["שלום"])
        let room = try #require(Room.all.first { $0.name == "small iPhone" })
        let layout = CallWordsLayout(), screen = try draw(SimpleCallHost(viewModel: app.model, layout: layout), room, .large)
        defer { screen.close() }
        var sizes: Set<Double> = [], colors: [Int] = [], bottoms: Set<CGFloat> = [], before: CGFloat = 0
        for row in 0..<4 {
            let id = UUID(), words = "הפירמידה הגדולה של גיזה היא היחידה מבין שבעת הפלאים שעדיין קיימת".split(separator: " ")
            for count in 1...words.count {
                let last = count == words.count
                let text = words.prefix(count).joined(separator: " ") + (last ? "." : "…")
                app.engine.emit(TranscriptToken(utteranceID: id, text: text, isFinal: last, timestamp: Double(row) * 4.2 + Double(count) * 0.4))
                #expect(await screen.waitFor { $0.part("newestWords")?.label.hasSuffix(text) == true }, "\(text) \(screen.parts)")
                guard count % 3 == 0 || last else { continue }
                try await Task.sleep(for: .milliseconds(400))
                let now = try newest(on: screen, layout, "\(screen.parts)")
                sizes.insert(now.size)
                bottoms.insert(now.frame.maxY)
                colors.append(screen.ink(in: now.lastLine).strongest)
                #expect(now.frame.height >= before, "never down again")
                before = now.frame.height
            }
        }
        #expect(sizes.count == 1, "\(sizes)")
        #expect(bottoms.count == 1, "\(bottoms)")
        #expect((colors.max() ?? 0) - (colors.min() ?? 0) <= 12 && (colors.min() ?? 0) > 240, "\(colors)")
        #expect(screen.part("earlierWords") == nil, "the engine's rows are no paragraphs: \(screen.parts)")
    }

    @Test("after a pause a new paragraph begins, and turning the phone keeps the newest words where they belong")
    func pausesAndTurning() async throws {
        let app = try await App(simple: true)
        try await app.talk(saying: ["שלום, זאת רותי מהמרפאה"])
        app.engine.emit(TranscriptToken(utteranceID: UUID(), text: "שומעים אותי?", isFinal: true, timestamp: 9))
        try #require(await eventually { app.model.callLines.count == 2 })
        let tall = try #require(Room.all.first { $0.name == "iPhone" }), low = try #require(Room.all.first { $0.name == "sideways" })
        let layout = CallWordsLayout(), screen = try draw(SimpleCallHost(viewModel: app.model, layout: layout), tall, .large)
        defer { screen.close() }
        #expect(await screen.waitFor { $0.part("newestWords")?.label == "שומעים אותי?" && $0.part("earlierWords") != nil }, "\(screen.parts)")
        var sizes: [Double] = []
        for room in [tall, low, tall] {
            screen.turn(to: room.size, safe: room.safe)
            try await Task.sleep(for: .milliseconds(600))
            let words = try newest(on: screen, layout, "\(room.name) \(screen.parts)"), hangUp = try #require(screen.part("simpleCallHangUp")).frame
            #expect(words.drawn == 1 && room.usable.contains(words.frame), "\(room.name) \(words) \(screen.parts)")
            #expect(!words.frame.intersects(hangUp), "\(room.name) \(screen.parts)")
            sizes.append(words.size)
        }
        #expect(sizes[0] == sizes[2] && (56...62).contains(CallWordsLayout.lineHeight(sizes[0])) && sizes[1] >= 45, "\(sizes)")
    }

    @Test("a line that was cut to fit is never squeezed or shortened", arguments: [30.0, 41, 57, 96])
    func linesFit(_ size: Double) {
        let sentences = [
            "שלום זאת רותי מהמרפאה ורציתי להגיד שהתור שלך עבר ליום שלישי בשעה 10:30 לקומה 3, חדר 214, אצל ד״ר כהן.",
            "Hello, this is Ruth from the clinic, and your appointment moved to Tuesday at 10:30, 3rd floor, room 214.",
            "ההודעה מ־WhatsApp Business הגיעה ב־12.3 בשעה 8:15", "今天下午三点来接您回家，请在门口等。",
        ]
        for text in sentences {
            for width in [288.0, 343, 370, 1_000] {
                let row = TranscriptSegment(id: UUID(), text: text, isCommitted: true, speakerClusterID: nil, startTimestamp: 0, lastUpdateTimestamp: 1, confidence: nil)
                let lines = CallWordsLayout().paragraphs(of: [row], size: size, width: width, languageCode: "he", isHeld: false).flatMap { $0.lines.map(\.text) }
                for line in lines {
                    let drawn = UIHostingController(rootView: Text(verbatim: line).font(.system(size: size, weight: .bold)).fixedSize()).sizeThatFits(in: CGSize(width: 10_000, height: 10_000))
                    #expect(drawn.width <= width, "\(size) \(width) \(line)")
                    #expect(drawn.height <= CallWordsLayout.lineHeight(size) + 0.5, "\(size) \(line)")
                }
                func letters(_ text: String) -> String { String(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && $0.properties.generalCategory != .format }) }
                #expect(letters(lines.joined()) == letters(CaptionLayout.flowingText(text, languageCode: "he")), "no letter is lost")
            }
        }
    }

    @Test("sentences run on in one paragraph, however long it gets, and a word that comes in moves no other word sideways")
    func runsOn() async throws {
        let app = try await App(simple: true)
        app.model.display.theme = .highContrast
        let sentences = "זה הטיעון. נשים מומלץ לכל אחד. מומלץ בחום לקרוא שוב. מטייל נחפתי לצאת מהבית. היום יורד גשם. מחר יהיה יפה."
        try await app.talk(saying: [sentences + " " + sentences])
        let room = try #require(Room.all.first { $0.name == "iPhone" })
        let layout = CallWordsLayout(), screen = try draw(SimpleCallHost(viewModel: app.model, layout: layout), room, .large)
        defer { screen.close() }
        #expect(await screen.waitFor { $0.part("newestWords") != nil })
        try await Task.sleep(for: .milliseconds(400))
        let words = try newest(on: screen, layout, "\(screen.parts)"), size = words.size
        let all = layout.newestFirst(layout.paragraphs(of: app.model.callLines, size: size, width: words.frame.width, languageCode: "he", isHeld: false)).flatMap(\.lines).reversed().map(\.text)
        for (line, next) in zip(all, all.dropFirst()) {
            let first = try #require(next.split(separator: " ").first)
            #expect(CallWordsLayout.width(of: "\(line) \(first)", size: size) > words.frame.width * 0.97, "\(first) would have had room after \(line)")
        }

        // The last line and a new one get words in the same moment. From
        // then on every line stands where it will stay, sideways: only its
        // height changes, and only up.
        let id = UUID()
        app.engine.emit(TranscriptToken(utteranceID: id, text: "אחר", isFinal: false, timestamp: 1.2))
        #expect(await screen.waitFor { $0.part("newestWords")?.label.hasSuffix("אחר") == true })
        try await Task.sleep(for: .milliseconds(400))
        app.engine.emit(TranscriptToken(utteranceID: id, text: "אחר כך נוסעים כולם ביחד לירושלים", isFinal: false, timestamp: 1.4))
        #expect(await screen.waitFor { $0.part("newestWords")?.label.hasSuffix("לירושלים") == true })
        func right() -> CGFloat? {
            (0..<40).map { CGFloat($0) * 2 }.first { inset in
                screen.ink(in: CGRect(x: words.frame.maxX - inset - 2, y: words.visible.minY, width: 2, height: words.visible.height)).isThere
            }
        }
        var edges: Set<CGFloat> = []
        for _ in 0..<8 {
            edges.insert(try #require(right()))
            try await Task.sleep(for: .milliseconds(40))
        }
        try await Task.sleep(for: .milliseconds(400))
        edges.insert(try #require(right()))
        #expect(edges.count == 1, "the first letters stood at \(edges)")
    }

    @Test("while the lines rise, the new one waits: nothing is drawn under the last one that was there before, until all of them have arrived")
    func newLineWaits() {
        #expect(Rising.waiting(by: 60, of: 60) == 0, "nothing has moved yet, and the last line stands at the bottom")
        #expect(Rising.waiting(by: 20, of: 60) == 40, "it is 40 points up")
        #expect(Rising.waiting(by: 1, of: 90) == 89)
        #expect(Rising.waiting(by: 0, of: 60) == 0, "there it is")
        #expect(Rising.waiting(by: 0, of: 0) == 0)
    }

    @Test("in every language no word of the simple screen is broken, on the button and beside the words too, down to the smallest iPhone", arguments: UILanguage.allCases)
    func wholeWordsInEveryLanguage(_ language: UILanguage) {
        func widest(_ text: String, _ size: Double, _ weight: UIFont.Weight) -> Double {
            text.split(separator: " ").map { CallWordsLayout.width(of: String($0), size: size, weight: weight) }.max() ?? 0
        }
        Localization.$override.withValue(language) {
            let titles = [CallText.connecting, CallText.wordsOnTheirWay, CallText.wordsWillAppear, CallText.noWords, CallText.ended]
            let details = CallEnding.allCases.compactMap(\.detail) + [
                CallText.connectionLost, CallText.callerUnheard, CallText.endsSoon, CallText.nobodySpeaks,
                CallText.noWordsMicrophone, CallText.noWordsInternet, CallText.noWordsComputer, CallText.noWordsOther,
            ]
            for (width, sideways) in [(320.0, false), (375, false), (402, false), (568, true), (667, true), (874, true)] {
                let room = sideways ? SimpleCallScreen.columnWidth(width) : width - 32
                for large in [false, true] {
                    let button = sideways ? room : room - 64
                    let label = SimpleHangUpButton.label(CallText.hangUp, size: large ? 38 : 28, width: button)
                    let inside = button - 32 - (label.isStacked ? 0 : label.size * 1.4 + 12)
                    #expect(label.size >= 20, "\(width) \(CallText.hangUp) \(label)")
                    #expect(language == .chineseSimplified || widest(CallText.hangUp, label.size, .bold) <= inside, "\(width) \(CallText.hangUp) \(label)")
                    let size = (large ? 64.0 : 50) * (sideways ? 0.75 : 1)
                    for (texts, part, weight) in [(titles, 0.72, UIFont.Weight.semibold), (details, 0.55, .medium)] {
                        for text in texts {
                            let fitted = WholeWords.size(size * part, weight, of: text, in: room)
                            #expect(fitted >= 18, "\(width) \(fitted) \(text)")
                            #expect(language == .chineseSimplified || widest(text, fitted, weight) <= room, "\(width) \(fitted) \(text)")
                        }
                    }
                }
            }
        }
    }

    @Test("on the smallest iPhone at the largest text, in every language: both buttons of a ringing call are on the screen, captions have room during it, and how it ended is not under the buttons", arguments: AppLanguage.allCases.filter { $0 != .system })
    func smallestIPhone(_ language: AppLanguage) async throws {
        let room = Room(name: "enlarged", size: CGSize(width: 320, height: 568), safe: UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0))
        let app = try await App(simple: false)
        app.model.setAppLanguage(language)
        defer { app.model.setAppLanguage(.hebrew) }
        app.model.display.theme = .highContrast
        app.line.ring(name: "Dana", id: "a")
        let screen = try draw(LiveCaptionView(viewModel: app.model), room, .accessibilityExtraExtraExtraLarge)
        defer { screen.close() }
        #expect(await screen.waitFor { $0.part("callAnswer") != nil && $0.part("callDecline") != nil }, "\(screen.parts)")
        try await Task.sleep(for: .milliseconds(800))
        let answer = try check(screen.part("callAnswer"), "Answer", in: room, "\(screen.parts)"), decline = try check(screen.part("callDecline"), "Decline", in: room, "\(screen.parts)")
        #expect(!answer.intersects(decline))

        let streams = app.engine.streamsStarted
        app.model.calls.answer()
        try #require(await eventually { app.engine.streamsStarted > streams && app.model.phase.isListening })
        app.engine.emit(TranscriptToken(utteranceID: UUID(), text: "Hello", isFinal: true, timestamp: 1))
        #expect(await screen.waitFor { $0.part("callHangUp") != nil && $0.parts.contains { $0.label.contains("Hello") } }, "\(screen.parts)")
        try await Task.sleep(for: .milliseconds(800))
        var seen: Comment = "\(screen.parts)"
        let hangUp = try check(screen.part("callHangUp"), "Hang up", in: room, seen)
        let controls = try #require(screen.parts.filter { $0.isButton && !$0.identifier.hasPrefix("call") && $0.frame.minY > room.size.height / 2 }.map(\.frame.minY).min(), seen)
        let line = try #require(screen.parts.first { $0.label.contains("Hello") }, seen).frame
        // The row has the caller's name on top, and the words at its end.
        let words = app.model.display.fontSize * 1.25
        #expect(line.maxY - words >= hangUp.maxY && line.maxY <= controls, "the caption is \(line), the buttons begin at \(controls). \(seen)")
        #expect(controls - hangUp.maxY > 100, "room for captions: \(hangUp.maxY) to \(controls). \(seen)")

        app.line.end(.lineLost)
        #expect(await screen.waitFor { $0.part("callEndedText") != nil && $0.part("callHangUp") == nil }, "\(screen.parts)")
        try await Task.sleep(for: .milliseconds(800))
        seen = "\(screen.parts)"
        let ended = try #require(screen.part("callEndedText"), seen).frame
        let below = try #require(screen.parts.filter { $0.isButton && !$0.identifier.hasPrefix("call") && $0.frame.minY > room.size.height / 3 }.map(\.frame.minY).min(), seen)
        #expect(room.usable.contains(ended) && ended.maxY <= below, "the end is \(ended), the buttons begin at \(below). \(seen)")
    }

    @Test("under a finger the words stay as they are, and a guess that gets shorter leaves its lines free")
    func layoutKeepsStill() {
        let layout = CallWordsLayout(), id = UUID()
        func rows(_ text: String) -> [TranscriptSegment] {
            [TranscriptSegment(id: id, text: text, isCommitted: false, speakerClusterID: nil, startTimestamp: 0, lastUpdateTimestamp: 1, confidence: nil)]
        }
        func lines(_ text: String, held: Bool = false) -> [String] {
            layout.paragraphs(of: rows(text), size: 57, width: 343, languageCode: "he", isHeld: held).flatMap { $0.lines.map(\.text) }
        }
        let long = lines("עדיין קבלו את הצעות הרשויות")
        #expect(long.count == 3 || long.count == 2)
        #expect(lines("עדיין קבלו את הצעות הרשויות וגם את כל השאר", held: true) == long)
        let shorter = lines("עדיין")
        #expect(shorter.count == long.count && shorter.dropFirst().allSatisfy(\.isEmpty))
        #expect(lines("עדיין קבלו את הצעות הרשויות").count == long.count)
    }

    @Test("over any other screen the call takes a place of its own: no button of that screen lies under it, during the call and as it ends", arguments: Room.all, sizes)
    func besideAnotherScreen(_ room: Room, _ text: UIContentSizeCategory) async throws {
        for typing in [true, false] {
            let app = try await App(simple: false)
            try await app.talk(saying: Self.words)
            let screen = typing
                ? try draw(TypeToSpeakView(viewModel: app.model).alertOverlay(for: app.model), room, text)
                : try draw(SettingsView(viewModel: app.model).alertOverlay(for: app.model), room, text)
            defer { screen.close() }
            func others(_ screen: DrawnScreen) -> [DrawnScreen.Part] {
                screen.parts.filter { $0.isButton && !$0.identifier.hasPrefix("call") && $0.frame.minY < room.size.height / 2 }
            }
            // The system leaves out what is beyond the simulator's own
            // screen, and in a wide window that is Close.
            let hasClose = room.size.width <= UIScreen.main.bounds.width
            func isThere(_ screen: DrawnScreen) -> Bool {
                hasClose ? others(screen).contains { $0.label == tr("סגירה", "Close") } : !others(screen).isEmpty
            }
            for over in [false, true] {
                if over { app.line.end(.callerLeft) }
                let name = over ? "callEndedText" : "callHangUp"
                #expect(await screen.waitFor { $0.part(name) != nil && isThere($0) }, "\(typing) \(over) \(screen.parts)")
                try await Task.sleep(for: .milliseconds(500))
                let seen: Comment = "\(typing) \(over) \(room.name) \(text.rawValue) \(screen.parts)"
                let call = screen.parts.filter { $0.identifier.hasPrefix("call") }
                #expect(call.allSatisfy { room.usable.contains($0.frame) }, seen)
                #expect(isThere(screen), seen)
                for button in others(screen) {
                    #expect(button.frame.minY >= room.usable.minY, "\(button) \(seen)")
                    #expect(!call.contains { $0.frame.insetBy(dx: 1, dy: 1).intersects(button.frame) }, "\(button) lies under the call. \(seen)")
                }
            }
        }
    }

    @Test("a word from the list that is heard while an answer is typed in a call hides neither the call nor where the words go")
    func alertBesideTheCall() async throws {
        let app = try await App(simple: false)
        try await app.talk(saying: Self.words)
        let room = try #require(Room.all.first { $0.name == "iPhone" })
        let screen = try draw(TypeToSpeakView(viewModel: app.model).alertOverlay(for: app.model), room, .large)
        defer { screen.close() }
        #expect(await screen.waitFor { $0.part("sayInCallNote") != nil })
        app.model.addKeywordAlert(phrase: "תרופה")
        app.say("קחי את התרופה עכשיו")
        #expect(await eventually(within: .seconds(5)) { app.model.claimAttentionForNewKeywordHits() != nil })
        #expect(await screen.waitFor { $0.part("keywordHitPill") != nil }, "\(screen.parts)")
        try await Task.sleep(for: .milliseconds(500))
        let pill = try #require(screen.part("keywordHitPill"), "\(screen.parts)").frame
        for name in ["sayInCallNote", "callHangUp", "callMicrophone"] {
            #expect(!pill.intersects(try #require(screen.part(name), "\(screen.parts)").frame), "\(name) \(screen.parts)")
        }
    }

    /// Measured in pictures of an iPhone 18 Pro, with the row of suggestions.
    private static let keyboardUpright: CGFloat = 327
    private static let keyboardSideways: CGFloat = 180

    /// Somebody types: the field has the keyboard, and here it is.
    private func bring(_ keyboard: CGFloat, on screen: DrawnScreen) async throws {
        try #require(await screen.waitFor { $0.textViews.contains { $0.isFirstResponder } }, "nobody types: \(screen.parts)")
        screen.keyboard(keyboard)
    }

    @Test("upright with the keyboard up, the words being typed, sending, muting and hanging up are above it", arguments: sizes)
    func aboveTheKeyboard(_ text: UIContentSizeCategory) async throws {
        let app = try await App(simple: false)
        try await app.talk(saying: Self.words)
        let room = try #require(Room.all.first { $0.name == "iPhone" })
        let free = CGRect(x: 0, y: 0, width: room.size.width, height: room.size.height - Self.keyboardUpright)
        let screen = try draw(TypeToSpeakView(viewModel: app.model).alertOverlay(for: app.model), room, text)
        defer { screen.close() }
        try await bring(Self.keyboardUpright, on: screen)
        #expect(await screen.waitFor { $0.part("hideReplyKeyboard") != nil && $0.part("callHangUp") != nil }, "\(screen.parts)")
        let field = try #require(screen.textViews.first { $0.isFirstResponder })
        field.insertText("כן, אני מגיעה בעוד רבע שעה")
        try await Task.sleep(for: .milliseconds(700))
        let seen: Comment = "\(text.rawValue) \(screen.parts)"
        let hangUp = try check(screen.part("callHangUp"), "Hang up", in: room, seen), mute = try check(screen.part("callMicrophone"), "Mute", in: room, seen)
        let caret = field.convert(field.caretRect(for: field.endOfDocument), to: nil)
        #expect(free.contains(caret) && caret.minY >= hangUp.maxY, "the end of what is typed is \(caret). \(seen)")
        // In the system's own top row, which sees to its size.
        let hide = try #require(screen.part("hideReplyKeyboard"), seen).frame
        #expect(hide.minY >= hangUp.maxY - 1, seen)
        let send = try check(screen.parts.first { $0.isButton && $0.label == CallText.send && $0.identifier != "tightSend" }, "Send", in: room, seen)
        for button in [hangUp, mute, hide, send] { #expect(free.contains(button), "\(button) is behind the keyboard. \(seen)") }
        #expect(!send.intersects(caret) && !send.intersects(hide), seen)
    }

    @Test("sideways with the keyboard up, what is typed in a call and the button that sends it stay above the keyboard, and everything is back when it goes", arguments: ["sideways", "small sideways"], sizes)
    func typingSideways(_ name: String, _ text: UIContentSizeCategory) async throws {
        let room = try #require(Room.all.first { $0.name == name })
        let free = CGRect(x: 0, y: 0, width: room.size.width, height: room.size.height - Self.keyboardSideways)
        let app = try await App(simple: false)
        try await app.talk(saying: Self.words)
        let screen = try draw(TypeToSpeakView(viewModel: app.model).alertOverlay(for: app.model), room, text)
        defer { screen.close() }
        try await bring(Self.keyboardSideways, on: screen)
        #expect(await screen.waitFor { $0.part("tightSend") != nil && $0.part("callHangUp") != nil }, "\(screen.parts)")
        app.model.typeToSpeakDraft = "כן, אני מגיעה בעוד רבע שעה ואביא איתי את כל מה שביקשת, גם את הלחם"
        app.model.addKeywordAlert(phrase: "תרופה")
        app.say("קחי את התרופה עכשיו")
        #expect(await eventually(within: .seconds(5)) { app.model.claimAttentionForNewKeywordHits() != nil })
        try await Task.sleep(for: .milliseconds(700))
        func isSlim(_ screen: DrawnScreen) -> Bool { (screen.part("callHangUp")?.frame.height ?? 100) < 50 }
        func check(_ over: Bool) async throws {
            let field = try #require(screen.textViews.first { $0.isFirstResponder }, "\(screen.parts)")
            field.selectedTextRange = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
            field.insertText("!")
            try await Task.sleep(for: .milliseconds(500))
            let seen: Comment = "over \(over) \(name) \(text.rawValue) \(screen.parts)"
            let words = field.convert(field.bounds, to: nil), line = field.caretRect(for: field.endOfDocument).height
            #expect(words.intersection(free).height >= line - 1 && line > 15, "the field is \(words), a line \(line). \(seen)")
            let caret = field.convert(field.caretRect(for: field.endOfDocument), to: nil)
            #expect(free.contains(caret), "the end of what is typed is \(caret). \(seen)")
            let send = try self.check(screen.part("tightSend"), "Send", in: room, seen), hide = try self.check(screen.part("hideReplyKeyboard"), "Hide keyboard", in: room, seen)
            let call = try self.check(screen.part(over ? "callEndedClose" : "callHangUp"), "The call's button", in: room, seen)
            for button in [send, hide, call] { #expect(free.contains(button) && !button.intersects(words), "\(button) \(seen)") }
            #expect(!call.intersects(send) && !call.intersects(hide) && !send.intersects(hide) && words.minY >= call.maxY - 1, seen)
            let who = try #require(screen.part(over ? "callEndedText" : "callBarStatus"), seen)
            #expect(room.usable.contains(who.frame) && who.label.contains(over ? CallText.callerLeft : "דנה"), seen)
            #expect(over || isSlim(screen), seen)
            for gone in ["sayInCallNote", "keywordHitPill"] { #expect(screen.part(gone) == nil, "\(gone) \(seen)") }
        }
        try await check(false)

        #expect(screen.press("hideReplyKeyboard"))
        #expect(await screen.waitFor { !$0.textViews.contains { $0.isFirstResponder } }, "the field gives the keyboard back")
        screen.keyboard(nil)
        #expect(await screen.waitFor { $0.part("sayInCallNote") != nil && $0.part("tightSend") == nil && !isSlim($0) }, "\(screen.parts)")
        #expect(app.model.typeToSpeakDraft.hasPrefix("כן, אני מגיעה"), "nothing typed is lost")
        #expect(screen.textViews.first?.becomeFirstResponder() == true)
        try await bring(Self.keyboardSideways, on: screen)
        #expect(await screen.waitFor { $0.part("tightSend") != nil }, "\(screen.parts)")

        app.line.end(.callerLeft)
        #expect(await screen.waitFor { $0.part("callEndedText") != nil && $0.part("tightSend") != nil }, "\(screen.parts)")
        try await Task.sleep(for: .milliseconds(700))
        try await check(true)
    }

    @Test("sideways with the keyboard up, big letters keep a whole line and the button that sends them, under the call", arguments: ["sideways", "small sideways"], sizes)
    func bigLettersSideways(_ name: String, _ text: UIContentSizeCategory) async throws {
        let turned = try #require(Room.all.first { $0.name == name })
        // The keyboard's place is taken away from below, as the phone does it.
        let room = Room(name: name, size: turned.size, safe: UIEdgeInsets(top: 0, left: turned.safe.left, bottom: Self.keyboardSideways, right: turned.safe.right))
        let app = try await App(simple: false)
        try await app.talk(saying: Self.words)
        if text != .large { app.model.display.fontSize = 64 }
        let view = BigTextView(text: .constant("כן, אני מגיעה בעוד רבע שעה"), display: app.model.display, canSpeak: true, onSpeak: { _ in }, sendsToCaller: true)
        let screen = try draw(view.alertOverlay(for: app.model), room, text)
        defer { screen.close() }
        try await bring(Self.keyboardSideways, on: screen)
        #expect(await screen.waitFor { $0.part("callHangUp") != nil && ($0.part("callHangUp")?.frame.height ?? 100) < 50 }, "\(screen.parts)")
        try await Task.sleep(for: .milliseconds(500))
        let seen: Comment = "\(name) \(text.rawValue) \(screen.parts)"
        let field = try #require(screen.textViews.first, seen), words = field.convert(field.bounds, to: nil)
        let hangUp = try check(screen.part("callHangUp"), "Hang up", in: room, seen)
        let send = try #require(screen.parts.first { $0.isButton && $0.label == CallText.send }, seen).frame
        for place in [field.beginningOfDocument, field.endOfDocument] {
            field.selectedTextRange = field.textRange(from: place, to: place)
            field.scrollRangeToVisible(field.selectedRange)
            try await Task.sleep(for: .milliseconds(700))
            // The caret stands out a little above and below its line.
            let line = field.convert(field.caretRect(for: place), to: nil).insetBy(dx: 0, dy: 3)
            #expect(line.height > 30 && line.minY >= hangUp.maxY && line.maxY <= send.minY, "the line at \(line) is cut: between \(hangUp.maxY) and \(send.minY). \(seen)")
        }
        #expect(room.usable.contains(send) && !hangUp.intersects(send) && words.height > 30, seen)
    }

    @Test("sideways with the keyboard up and no call, the text field is above the keyboard as well", arguments: ["sideways", "small sideways"], sizes)
    func typingSidewaysWithoutACall(_ name: String, _ text: UIContentSizeCategory) async throws {
        let room = try #require(Room.all.first { $0.name == name })
        let app = try await App(simple: false)
        let screen = try draw(TypeToSpeakView(viewModel: app.model).alertOverlay(for: app.model), room, text)
        defer { screen.close() }
        try await bring(Self.keyboardSideways, on: screen)
        #expect(await screen.waitFor { $0.part("hideReplyKeyboard") != nil }, "\(screen.parts)")
        try await Task.sleep(for: .milliseconds(500))
        let field = try #require(screen.textViews.first { $0.isFirstResponder })
        let caret = field.convert(field.caretRect(for: field.endOfDocument), to: nil)
        #expect(caret.maxY <= room.size.height - Self.keyboardSideways, "\(caret) \(name) \(text.rawValue) \(screen.parts)")
        #expect(screen.part("tightSend") == nil)
    }

    @Test("a call by link has the loudspeaker in reach on the full screen and apart from hanging up; the simple screen and an ordinary call have none", arguments: Room.all, sizes)
    func loudspeaker(_ room: Room, _ text: UIContentSizeCategory) async throws {
        let app = try await App(simple: false)
        let voice = CallVoice(), phone = EarOrLoud()
        voice.hardware = phone
        app.model.calls.voice = voice
        #expect(app.model.calls.loudspeaker == nil, "no call")
        try await app.talk(saying: Self.words)
        voice.begin(CallSound())
        let screen = try draw(LiveCaptionView(viewModel: app.model), room, text)
        defer { screen.close() }
        _ = await screen.waitFor { $0.part("callHangUp") != nil && $0.part("callLoudspeaker") != nil && $0.parts.contains { $0.label.contains("זה מתאים לך") } }
        try await Task.sleep(for: .milliseconds(700))
        let seen: Comment = "\(room.name) \(text.rawValue) \(screen.parts)"
        let speaker = try check(screen.part("callLoudspeaker"), "Loudspeaker", in: room, seen)
        let hangUp = try check(screen.part("callHangUp"), "Hang up", in: room, seen)
        #expect(!speaker.intersects(hangUp), seen)
        let newest = try #require(screen.parts.first { $0.label.contains("זה מתאים לך") }, seen).frame
        #expect(!newest.intersects(speaker) && !newest.intersects(hangUp) && room.usable.contains(newest), seen)
        #expect(!speaker.intersects(try #require(screen.part("callMicrophone"), seen).frame), seen)
        for isOn in [true, false, true] {
            #expect(screen.press("callLoudspeaker"), seen)
            #expect(await screen.waitFor { _ in app.model.calls.loudspeaker?.isOn == isOn && phone.voiceOutputs == [isOn ? .phoneSpeaker : .earpiece] }, seen)
        }

        app.line.end(.callerLeft)
        voice.end()
        #expect(!app.model.calls.isAloud, "off again for the next call")
        app.model.calls.closeEnded()
        app.line.ring(from: "0501234567", source: .line, id: "b")
        app.model.calls.answer()
        #expect(app.model.calls.isConnected && app.model.calls.loudspeaker == nil)
    }

    @Test("Answer and Decline are on the screen, whole and apart, while a call rings", arguments: Room.all, sizes)
    func ringing(_ room: Room, _ text: UIContentSizeCategory) async throws {
        let app = try await App(simple: false)
        app.line.ring(name: "דנה מהמרפאה של ד״ר כהן", id: "a")
        let screen = try draw(LiveCaptionView(viewModel: app.model), room, text)
        defer { screen.close() }
        _ = await screen.waitFor { $0.part("callAnswer") != nil }
        try await Task.sleep(for: .milliseconds(700))
        let seen: Comment = "\(room.name) \(text.rawValue) \(screen.parts)"
        let answer = try check(screen.part("callAnswer"), "Answer", in: room, seen)
        let decline = try check(screen.part("callDecline"), "Decline", in: room, seen)
        #expect(!answer.intersects(decline), seen)
        let who = try #require(screen.parts.first { $0.label.contains(CallText.ringing) }, seen).frame
        #expect(!who.intersects(answer) && !who.intersects(decline), seen)
        #expect(room.usable.contains(who), seen)
    }

    @Test("during a call mute and hang up are whole and apart above the newest words", arguments: Room.all, sizes)
    func bar(_ room: Room, _ text: UIContentSizeCategory) async throws {
        let app = try await App(simple: false)
        try await app.talk(saying: Self.words)
        let screen = try draw(LiveCaptionView(viewModel: app.model), room, text)
        defer { screen.close() }
        _ = await screen.waitFor { $0.part("callHangUp") != nil && $0.parts.contains { $0.label.contains("זה מתאים לך") } }
        try await Task.sleep(for: .milliseconds(700))
        let seen: Comment = "\(room.name) \(text.rawValue) \(screen.parts)"
        let hangUp = try check(screen.part("callHangUp"), "Hang up", in: room, seen)
        let mute = try check(screen.part("callMicrophone"), "Mute", in: room, seen)
        #expect(!hangUp.intersects(mute), seen)
        let newest = try #require(screen.parts.first { $0.label.contains("זה מתאים לך") }, seen).frame
        #expect(newest.minY >= max(hangUp.maxY, mute.maxY), seen)
        #expect(room.usable.contains(newest), seen)
    }

    @Test("over a screen that is open during a call, mute and hang up stay in reach", arguments: Room.all, sizes)
    func overAnotherScreen(_ room: Room, _ text: UIContentSizeCategory) async throws {
        let app = try await App(simple: false)
        try await app.talk(saying: [])
        let screen = try draw(TypeToSpeakView(viewModel: app.model).alertOverlay(for: app.model), room, text)
        defer { screen.close() }
        _ = await screen.waitFor { $0.part("callHangUp") != nil }
        try await Task.sleep(for: .milliseconds(450))
        let seen: Comment = "\(room.name) \(text.rawValue) \(screen.parts)"
        let hangUp = try check(screen.part("callHangUp"), "Hang up", in: room, seen)
        let mute = try check(screen.part("callMicrophone"), "Mute", in: room, seen)
        #expect(!hangUp.intersects(mute), seen)
        #expect(hangUp.maxY < room.size.height * 0.4, "the bar leaves room for typing. \(seen)")
    }
}
