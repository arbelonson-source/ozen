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

    @Test("on the simple screen an alarm, the newest words and hanging up are all there, whole and apart", arguments: Room.all, sizes)
    func simpleScreen(_ room: Room, _ text: UIContentSizeCategory) async throws {
        let app = try await App(simple: true)
        try await app.talk(saying: Self.words)
        for alarm in [false, true] {
            if alarm { app.pipeline.hearSoundForScreenshots("smoke_detector") }
            let screen = try draw(SimpleCallHost(viewModel: app.model), room, text)
            defer { screen.close() }
            _ = await screen.waitFor { $0.part("simpleCallHangUp") != nil && $0.parts.contains { $0.label.contains("זה מתאים לך") } }
            try await Task.sleep(for: .milliseconds(450))
            let seen: Comment = "\(room.name) \(text.rawValue) \(screen.parts)"
            let hangUp = try check(screen.part("simpleCallHangUp"), "Hang up", in: room, seen)
            let newest = try #require(screen.parts.first { $0.label.contains("זה מתאים לך") }, seen).frame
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

    @Test("a long sentence is there from its first word to its last, larger than the smallest size where it can be, and a silence after it moves nothing", arguments: Room.all, sizes)
    func wholeSentence(_ room: Room, _ text: UIContentSizeCategory) async throws {
        let app = try await App(simple: true)
        if text == .accessibilityExtraExtraExtraLarge { app.model.display.fontSize = 64 }
        let sentence = "שלום זאת רותי מהמרפאה ורציתי להגיד שהתור שלך עבר ליום שלישי בשעה עשר וחצי"
        try await app.talk(saying: ["רגע", sentence])
        let screen = try draw(SimpleCallHost(viewModel: app.model), room, text)
        defer { screen.close() }
        _ = await screen.waitFor { $0.part("simpleCallHangUp") != nil && $0.parts.contains { $0.label.contains("עשר וחצי") } }
        try await Task.sleep(for: .milliseconds(450))
        let seen: Comment = "\(room.name) \(text.rawValue) \(screen.parts)"
        let newest = try #require(screen.parts.first { $0.label.contains("עשר וחצי") }, seen)
        let who = try #require(screen.part("simpleCallWho"), seen).frame
        #expect(newest.identifier == "newestSentence 1/1", seen)
        #expect(room.usable.contains(newest.frame), seen)
        #expect(!newest.frame.intersects(who), seen)
        #expect(!newest.frame.intersects(try #require(screen.part("simpleCallHangUp"), seen).frame), seen)
        app.line.goQuiet()
        #expect(await screen.waitFor { $0.part("simpleCallNote")?.label == CallText.nobodySpeaks }, "\(screen.parts)")
        #expect(screen.parts.first { $0.label.contains("עשר וחצי") }?.frame == newest.frame, "\(screen.parts)")
        let note = try #require(screen.part("simpleCallNote")).frame
        #expect(!note.intersects(newest.frame) && room.usable.contains(note), "\(screen.parts)")
    }

    @Test("a sentence too long for the smallest size begins at its beginning and turns by itself to the end")
    func turnsParts() async throws {
        let app = try await App(simple: true)
        let sentence = (1...70).map { "מילה\($0)" }.joined(separator: " ")
        try await app.talk(saying: [sentence])
        let room = try #require(Room.all.first { $0.name == "small sideways" })
        let screen = try draw(SimpleCallHost(viewModel: app.model), room, .large)
        defer { screen.close() }
        #expect(await screen.waitFor { $0.parts.contains { $0.identifier.hasPrefix("newestSentence 1/") && $0.identifier != "newestSentence 1/1" } }, "\(screen.parts)")
        #expect(await eventually(within: .seconds(40)) { screen.parts.contains { $0.identifier.hasPrefix("newestSentence 2/") } }, "\(screen.parts)")
        let part = try #require(screen.parts.first { $0.identifier.hasPrefix("newestSentence") }).frame
        #expect(room.usable.contains(part))
    }

    @Test("the measure of a sentence is never less than the row it stands for", arguments: [30.0, 41, 57, 96])
    func measure(_ size: Double) {
        let sentences = [
            "זה מתאים לך?", "שלום זאת רותי מהמרפאה ורציתי להגיד שהתור שלך עבר ליום שלישי בשעה 10:30",
            "Hello, this is Ruth from the clinic, and your appointment moved to Tuesday at 10:30, 3rd floor, room 214.",
        ]
        for text in sentences {
            for width in [288.0, 343, 370, 1_000] {
                var display = DisplayPreferences()
                display.fontSize = size
                display.boldText = true
                let row = CaptionRow(
                    segment: TranscriptSegment(id: UUID(), text: text, isCommitted: true, speakerClusterID: nil, startTimestamp: 0, lastUpdateTimestamp: 0, confidence: 1),
                    speakerName: nil, showsSpeakerLabel: false, display: display, theme: CaptionTheme(.dark),
                    isKeywordHit: false, isStarred: false, isUncertain: false, languageCode: "he"
                )
                let drawn = UIHostingController(rootView: row).sizeThatFits(in: CGSize(width: width, height: 10_000)).height
                let measured = SentenceSizes.height(of: text, size: size, width: width)
                #expect(measured >= drawn - 1, "\(size) \(width) \(text)")
                #expect(measured <= drawn + size * 1.5, "at most one line more: \(size) \(width) \(text)")
            }
        }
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
