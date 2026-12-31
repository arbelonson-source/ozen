import Foundation
import SwiftUI
import Testing
import UIKit
import UserNotifications
@testable import Ozen
@testable import OzenKit

/// The calls wired into the app: settings, captions, History, the reply sheet.
@Suite("Calls inside the app", .timeLimit(.minutes(2)))
@MainActor
struct CallsInAppTests {
    @MainActor
    private struct App {
        let line = FakeCallLine(state: .off)
        let engine = FakeEngine()
        let microphone = FakeAudioCapturer()
        let synthesizer = FakeSynthesizer()
        let phone: PhoneSettings
        let store: SettingsStore
        let history: TranscriptHistoryStore
        let pipeline: CaptionPipeline
        let model: LiveCaptionViewModel

        /// The fake microphone never makes a sound. Unless a test is about
        /// that, the clock that notices it stands still.
        init(calls: CallSettings = CallSettings(takesCalls: true), noticesSilentRoom: Bool = false, access: MicrophoneAccess = .allowed) throws {
            let phone = PhoneSettings(access: access, answer: microphone)
            self.phone = phone
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-calls-\(UUID())", isDirectory: true)
            store = SettingsStore(fileURL: folder.appendingPathComponent("settings.json"))
            var settings = AppSettings.default
            settings.calls = calls
            try store.save(settings)
            history = TranscriptHistoryStore(directoryURL: folder.appendingPathComponent("history", isDirectory: true))
            let audio = CallAudioSwitch(microphone), engine = engine, line = line
            pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
            model = LiveCaptionViewModel(
                settingsStore: store, pipeline: pipeline, historyStore: history, synthesizer: synthesizer,
                callAudio: audio,
                callSleep: { _ in try await Task.sleep(for: noticesSilentRoom ? .milliseconds(5) : .seconds(3_600)) },
                makeCallLine: { _ in line },
                readMicrophoneAccess: { phone.access }
            )
        }

        /// Captions start over for a call: what is said before the new
        /// stream is open would go to the old one.
        func answer() async -> Bool {
            let streams = engine.streamsStarted
            model.calls.answer()
            return await eventually { engine.streamsStarted > streams && model.phase.isListening }
        }

        func say(_ text: String, at time: TimeInterval) async {
            let before = model.segments.count
            engine.emit(TranscriptToken(utteranceID: UUID(), text: text, isFinal: true, timestamp: time))
            _ = await eventually { model.segments.count > before }
        }
    }

    @Test("with calls off the line stays closed through launch, a settings change and leaving and coming back")
    func offMeansOff() async throws {
        let app = try App(calls: CallSettings())
        #expect(app.line.state == .off)
        app.model.display.fontSize = 44
        app.model.sceneActivityChanged(isActive: false)
        app.model.sceneActivityChanged(isActive: true)
        await app.model.start()
        #expect(app.line.state == .off)
        #expect(app.model.calls.ringingCall == nil && app.model.calls.endedCard == nil && !app.model.calls.showsSimpleScreen)
        #expect(app.model.callLines.isEmpty)
    }

    @Test("the switch opens the line and closes it, and both are kept")
    func theSwitch() throws {
        let app = try App(calls: CallSettings())
        app.model.callSettings.takesCalls = true
        #expect(app.line.state == .ready)
        app.model.callSettings.usesSimpleScreen = true
        #expect(app.store.load().calls == CallSettings(takesCalls: true, usesSimpleScreen: true))
        app.model.callSettings.takesCalls = false
        #expect(app.line.state == .off)
        #expect(app.store.load().calls == CallSettings(usesSimpleScreen: true))
    }

    @Test("away and not listening the line is closed, listening it stays open, and coming back opens it")
    func away() async throws {
        let app = try App()
        #expect(app.line.state == .ready)
        app.model.sceneActivityChanged(isActive: false)
        #expect(app.line.state == .off)
        app.model.sceneActivityChanged(isActive: true)
        #expect(app.line.state == .ready)
        await app.model.start()
        app.model.sceneActivityChanged(isActive: false)
        #expect(app.line.state == .ready)
    }

    @Test("answering while captions are paused brings them on, and they are paused again after the call")
    func startsCaptions() async throws {
        let app = try App()
        await app.model.start()
        await app.model.togglePause()
        #expect(app.model.phase == .paused)
        app.line.ring(name: "Dana")
        #expect(app.model.phase == .paused, "ringing alone starts nothing")
        app.model.calls.answer()
        #expect(await eventually { app.model.phase.isListening })
        app.model.calls.hangUp()
        #expect(await eventually { app.model.phase == .paused })
    }

    @Test("captions that ran before a call go on after it")
    func captionsGoOn() async throws {
        let app = try App()
        await app.model.start()
        app.line.ring(name: "Dana")
        app.model.calls.answer()
        app.model.calls.hangUp()
        try await Task.sleep(for: .milliseconds(80))
        #expect(app.model.phase.isListening)
    }

    @Test("asking to repeat goes to a link's caller; in an ordinary call the phone says it aloud and the call goes on")
    func repeating() async throws {
        let app = try App()
        await app.model.start()
        app.line.ring(name: "Dana")
        app.model.calls.answer()
        app.model.askToRepeat()
        #expect(app.line.said == [LiveCaptionViewModel.repeatRequest])
        #expect(app.synthesizer.requests.isEmpty)
        app.model.calls.hangUp()

        app.line.ring(from: "0501234567", source: .line)
        app.model.calls.answer()
        app.model.askToRepeat()
        #expect(app.line.said.count == 1)
        #expect(app.synthesizer.requests == [LiveCaptionViewModel.repeatRequest])
        #expect(app.model.phase.isListening, "a pause would end the call")
        #expect(app.model.calls.isConnected)
    }

    @Test("the simple screen shows this call's words and nothing the room said before it, and History keeps the call as a conversation of its own")
    func wordsOfTheCall() async throws {
        let app = try App(calls: CallSettings(takesCalls: true, usesSimpleScreen: true))
        await app.model.start()
        await app.say("בחדר לפני השיחה", at: 1)
        app.line.ring(from: "+972501234567", source: .line, id: "a")
        try #require(await app.answer())
        #expect(app.model.callLines.isEmpty)
        await app.say("שלום, זאת המרפאה", at: 2)
        #expect(await eventually { app.model.callLines.map(\.text) == ["שלום, זאת המרפאה"] })
        app.line.end(.callerLeft)
        #expect(app.model.callLines.map(\.text) == ["שלום, זאת המרפאה"], "the last words stay until the screen closes")
        app.model.calls.closeEnded()
        #expect(app.model.callLines.isEmpty)
        #expect(await eventually { app.history.listSummaries().count >= 2 })
        let call = try #require(app.history.listSummaries().first { $0.preview == "שלום, זאת המרפאה" })
        #expect(call.title == CallPresentation.historyTitle(IncomingCall(id: "a", source: .line, from: "+972501234567")))
    }

    @Test("a link caller's lines carry the typed name with a note, so it can't be taken for a saved voice of that name")
    func callersLabel() async throws {
        let app = try App()
        await app.model.start()
        app.line.ring(name: "Dana", id: "a")
        try #require(await app.answer())
        await app.say("שלום", at: 1)
        #expect(await eventually {
            app.model.segments.last.map(app.model.displayName) == CallPresentation.speaker(IncomingCall(id: "a", name: "Dana"))
        })
    }

    @Test("an ordinary phone call cutting in ends the call and says that it did")
    func phoneCallCutsIn() async throws {
        let app = try App()
        await app.model.start()
        app.line.ring(name: "Dana", id: "a")
        try #require(await app.answer())
        app.model.systemInterruptionChanged(began: true)
        #expect(await eventually { app.model.calls.endedCard?.ending == .phoneCall })
    }

    @Test("a smoke alarm that is on the screen as the call is answered is still there on the simple screen, and so is hanging up")
    func alarmBeforeTheAnswer() async throws {
        let app = try App(calls: CallSettings(takesCalls: true, usesSimpleScreen: true))
        await app.model.start()
        app.pipeline.hearSoundForScreenshots("smoke_detector")
        let alarm = try #require(app.model.currentScreenSoundAlert)
        app.line.ring(from: "0501234567", source: .line)
        try #require(await app.answer())
        let screen = try DrawnScreen(SimpleCallHost(viewModel: app.model), size: CGSize(width: 402, height: 874))
        defer { screen.close() }
        #expect(await screen.waitFor { $0.part("simpleCallHangUp") != nil }, "\(screen.parts)")
        #expect(await screen.waitFor { $0.parts.contains { $0.label.contains(alarm.event.name) } }, "\(screen.parts)")
    }

    @Test("a reply button keeps to where it said it goes: after the call it was drawn in, nothing is sent and nothing is said aloud")
    func repliesKeepTheirDestination() async throws {
        let app = try App()
        await app.model.start()
        #expect(app.model.replyDestination == .aloud)
        app.line.ring(name: "Dana", id: "a")
        try #require(await app.answer())
        let drawn = app.model.replyDestination
        #expect(drawn == .caller(call: "a"))
        #expect(app.model.reply("on my way", to: drawn))
        app.line.end(.callerLeft)
        #expect(!app.model.reply("on my way", to: drawn))
        app.line.ring(name: "Noa", id: "b")
        try #require(await app.answer())
        #expect(!app.model.reply("on my way", to: drawn), "meant for somebody else")
        #expect(app.line.said == ["on my way"])
        #expect(app.synthesizer.requests.isEmpty)
    }

    @Test("what was typed in a call never goes to the next caller: it stays in the field, the screen says that its call has ended, and only a change makes it words for the new call", arguments: [CallSource.link, .line])
    func typedForSomebodyElse(_ source: CallSource) async throws {
        let app = try App()
        await app.model.start()
        func ring(_ name: String, _ id: String) { app.line.ring(name: source == .link ? name : "", from: source == .line ? "0501234567" : nil, source: source, id: id) }
        ring("Dana", "a")
        try #require(await app.answer())
        let screen = try DrawnScreen(TypeToSpeakView(viewModel: app.model).alertOverlay(for: app.model), size: CGSize(width: 402, height: 874))
        defer { screen.close() }
        #expect(await screen.waitFor { $0.part("sayInCallNote") != nil })
        app.model.typeToSpeakDraft = "the code of the door"
        #expect(!app.model.draftIsForEndedCall)
        app.line.end(.callerLeft)
        #expect(!app.model.draftIsForEndedCall, "no call is on: it can be said in the room, by hand")
        ring("Noa", "b")
        try #require(await app.answer())
        #expect(await screen.waitFor { $0.part("sayEndedCallNote")?.label == CallText.writtenInEndedCall && $0.part("sayInCallNote") == nil }, "\(screen.parts)")
        #expect(app.model.draftIsForEndedCall)
        #expect(await eventually(within: .seconds(4)) { !app.model.calls.repliesWait })
        let send = try #require(screen.parts.first { $0.isButton && $0.label == (source == .link ? CallText.send : tr("השמעה", "Play")) }, "\(screen.parts)")
        _ = screen.press(send.label)
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.line.said.isEmpty && app.synthesizer.requests.isEmpty)
        #expect(app.model.typeToSpeakDraft == "the code of the door")

        app.model.typeToSpeakDraft += "\n"
        #expect(app.model.draftIsForEndedCall, "the keyboard's Send key makes a new line, and that changes no word")
        _ = screen.press(send.label)
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.line.said.isEmpty && app.synthesizer.requests.isEmpty)

        app.model.typeToSpeakDraft = "hello Noa"
        #expect(await screen.waitFor { $0.part("sayEndedCallNote") == nil && $0.part("sayInCallNote") != nil }, "\(screen.parts)")
        #expect(await screen.waitFor { _ in screen.press(send.label) && (source == .link ? app.line.said == ["hello Noa"] : app.synthesizer.requests.count == 1) }, "\(app.line.said) \(screen.parts)")
    }

    @Test("the keyboard's Send key does what the button does: it sends in a call by link, speaks in an ordinary one and without a call, makes no line break, and gives the next caller nothing", arguments: [CallSource.link, .line])
    func sendKey(_ source: CallSource) async throws {
        let app = try App()
        await app.model.start()
        func ring(_ id: String) { app.line.ring(name: source == .link ? "Dana" : "", from: source == .line ? "0501234567" : nil, source: source, id: id) }
        let screen = try DrawnScreen(TypeToSpeakView(viewModel: app.model).alertOverlay(for: app.model), size: CGSize(width: 402, height: 874))
        defer { screen.close() }
        func type(_ text: String) async throws {
            let field = try #require(screen.textViews.first)
            _ = field.becomeFirstResponder()
            field.selectedTextRange = field.textRange(from: field.beginningOfDocument, to: field.endOfDocument)
            field.insertText(text)
            #expect(await eventually { app.model.typeToSpeakDraft == text }, "\(app.model.typeToSpeakDraft)")
        }
        func pressSendKey() async throws {
            let field = try #require(screen.textViews.first)
            #expect(field.returnKeyType == .send)
            _ = field.becomeFirstResponder()
            field.selectedTextRange = field.textRange(from: field.endOfDocument, to: field.endOfDocument)
            field.insertText("\n")
            try await Task.sleep(for: .milliseconds(300))
            #expect(!app.model.typeToSpeakDraft.contains("\n") && !field.text.contains("\n"), "no line break")
        }
        #expect(await screen.waitFor { !$0.textViews.isEmpty })
        try await type("good morning")
        try await pressSendKey()
        #expect(app.synthesizer.requests.count == 1 && app.line.said.isEmpty, "without a call it speaks")

        ring("a")
        try #require(await app.answer())
        #expect(await screen.waitFor { $0.part("sayInCallNote") != nil })
        try await type("the code is 4711")
        try await pressSendKey()
        #expect(app.line.said == (source == .link ? ["the code is 4711"] : []) && app.synthesizer.requests.count == (source == .link ? 1 : 2), "to the caller, once: \(app.line.said)")
        #expect(app.model.typeToSpeakDraft == (source == .link ? "" : "the code is 4711"))

        try await type("and the door is open")
        let before = (said: app.line.said.count, spoken: app.synthesizer.requests.count)
        app.line.end(.callerLeft)
        try await pressSendKey()
        #expect(app.line.said.count == before.said && (source == .line || app.synthesizer.requests.count == before.spoken), "right after a call by link nothing is said in the room")
        let spoken = app.synthesizer.requests.count
        ring("b")
        try #require(await app.answer())
        #expect(await screen.waitFor { $0.part("sayEndedCallNote") != nil }, "\(screen.parts)")
        #expect(await eventually(within: .seconds(4)) { !app.model.calls.repliesWait })
        for _ in 0..<2 {
            try await pressSendKey()
            #expect(app.line.said.count == before.said && app.synthesizer.requests.count == spoken, "nothing for the next caller")
            #expect(app.model.draftIsForEndedCall && app.model.typeToSpeakDraft == "and the door is open", "the key changes no words")
            #expect(screen.part("sayEndedCallNote")?.label == CallText.writtenInEndedCall)
        }
        // iOS corrects the last word in the moment Send is pressed.
        let field = try #require(screen.textViews.first)
        field.selectedTextRange = field.position(from: field.endOfDocument, offset: -4).flatMap { field.textRange(from: $0, to: field.endOfDocument) }
        field.insertText("open!")
        field.insertText("\n")
        try await Task.sleep(for: .milliseconds(300))
        #expect(app.line.said.count == before.said && app.synthesizer.requests.count == spoken, "nor corrected by the phone itself")
        #expect(app.model.draftIsForEndedCall && app.model.typeToSpeakDraft == "and the door is open!")
        try await type("hello, who is this?")
        // As long as anybody needs from the last letter to Send, at least.
        try await Task.sleep(for: .milliseconds(200))
        try await pressSendKey()
        #expect(source == .link ? app.line.said.last == "hello, who is this?" : app.synthesizer.requests.count == spoken + 1)
    }

    @Test("the last answer can be given again with one tap in the same call, and never in the next one", arguments: [CallSource.link, .line])
    func lastAnswerIsForgotten(_ source: CallSource) async throws {
        let app = try App()
        await app.model.start()
        func ring(_ id: String) { app.line.ring(name: source == .link ? "Dana" : "", from: source == .line ? "0501234567" : nil, source: source, id: id) }
        ring("a")
        try #require(await app.answer())
        let screen = try DrawnScreen(TypeToSpeakView(viewModel: app.model).alertOverlay(for: app.model), size: CGSize(width: 402, height: 874))
        defer { screen.close() }
        #expect(await screen.waitFor { $0.part("sayInCallNote") != nil })
        app.model.typeToSpeakDraft = "the code is 4711"
        let send = source == .link ? CallText.send : tr("השמעה", "Play")
        #expect(await screen.waitFor { $0.press(send) }, "\(screen.parts)")
        app.model.typeToSpeakDraft = ""
        func offersIt() -> Bool { screen.parts.contains { ($0.label + $0.value).contains("4711") } }
        #expect(await screen.waitFor { _ in offersIt() }, "\(screen.parts)")
        app.line.end(.callerLeft)
        ring("b")
        try #require(await app.answer())
        #expect(await screen.waitFor { _ in !offersIt() }, "\(screen.parts)")
    }

    @Test("History keeps a call as long as it was, not only from its first line to its last")
    func lengthOfACall() async throws {
        let app = try App()
        await app.model.start()
        app.line.connectsAtOnce = false
        app.line.ring(name: "Dana", id: "a")
        let streams = app.engine.streamsStarted
        app.model.calls.answer()
        app.line.connect(at: Date().timeIntervalSince1970 - 94)
        try #require(await eventually { app.engine.streamsStarted > streams && app.model.phase.isListening })
        await app.say("hello", at: 1)
        app.line.end(.callerLeft)
        #expect(await eventually { app.history.listSummaries().contains { $0.title != nil && $0.endedAt != nil } })
        let call = try #require(app.history.listSummaries().first { $0.title != nil })
        let seconds = try #require(call.endedAt) - call.startedAt
        #expect((93...110).contains(seconds), "\(seconds)")
    }

    @Test("a microphone that gives only silence during a call is said on both screens, and nobody is told that the caller hears them")
    func roomUnheard() async throws {
        let app = try App(noticesSilentRoom: true)
        #expect(!app.model.callRoomIsUnheard)
        await app.model.start()
        app.line.ring(name: "Dana", id: "a")
        try #require(await app.answer())
        #expect(await eventually { app.model.callRoomIsUnheard })
        #expect(!app.model.callHearsMicrophone)
        app.model.display.theme = .dark
        let simple = try DrawnScreen(SimpleCallHost(viewModel: app.model), size: CGSize(width: 375, height: 667), text: .accessibilityExtraExtraExtraLarge)
        #expect(await simple.waitFor { $0.parts.contains { $0.label.contains(CallText.callerUnheard) } }, "\(simple.parts)")
        #expect(!simple.parts.contains { $0.label.contains(CallText.nobodySpeaks) || $0.label.contains(CallText.roomUnheard) }, "one line, the one that matters to the person")
        simple.close()
        let overAnother = try DrawnScreen(TypeToSpeakView(viewModel: app.model).alertOverlay(for: app.model), size: CGSize(width: 402, height: 874))
        #expect(await overAnother.waitFor { $0.parts.contains { $0.label.contains(CallText.callerUnheard) } }, "the small bar too: \(overAnother.parts)")
        overAnother.close()
        let full = try DrawnScreen(LiveCaptionView(viewModel: app.model), size: CGSize(width: 402, height: 874))
        #expect(await full.waitFor { $0.parts.contains { $0.label.contains(CallText.roomUnheardAlerts) && $0.label.contains(CallText.callerUnheard) } }, "both: \(full.parts)")
        full.close()
        app.line.end(.callerLeft)
        #expect(!app.model.callRoomIsUnheard)
    }

    @Test("a microphone that the caller doesn't hear, for whatever reason, is said on the simple screen, and gone when it works again")
    func callerUnheard() async throws {
        let app = try App()
        await app.model.start()
        app.model.callSettings.usesSimpleScreen = true
        app.line.ring(from: "0501234567", source: .line, id: "a")
        try #require(await app.answer())
        await app.say("hello", at: 1)
        let screen = try DrawnScreen(SimpleCallHost(viewModel: app.model), size: CGSize(width: 375, height: 667))
        defer { screen.close() }
        /// The room, as the microphone hears it for some seconds.
        func room(for seconds: Double) async throws {
            for _ in 0..<Int(seconds * 10) {
                app.microphone.push((0..<1_600).map { sin(Float($0) / 8) * 0.2 })
                try await Task.sleep(for: .milliseconds(100))
            }
        }
        try await room(for: 3)
        #expect(!screen.parts.contains { $0.label.contains(CallText.callerUnheard) }, "\(screen.parts)")
        app.line.isMuted = true
        #expect(await eventually(within: .seconds(5)) { screen.parts.contains { $0.label.contains(CallText.callerUnheard) } }, "\(screen.parts)")
        app.line.isMuted = false
        try await room(for: 0.5)
        #expect(await eventually(within: .seconds(2)) { !screen.parts.contains { $0.label.contains(CallText.callerUnheard) } }, "\(screen.parts)")
    }

    @Test("after a refusal both screens only say that the caller can't hear: the way to the phone's settings, which closes Ozen, comes on the full screen after the call")
    func withoutThePermission() async throws {
        let settings = tr("פתיחת הגדרות הטלפון", "Open the phone’s settings")
        for simple in [false, true] {
            let app = try App(noticesSilentRoom: true, access: .refused)
            app.model.callSettings.usesSimpleScreen = simple
            await app.model.start()
            app.line.ring(name: "Dana", id: "a")
            try #require(await app.answer())
            let screen = simple
                ? try DrawnScreen(SimpleCallHost(viewModel: app.model), size: CGSize(width: 375, height: 667))
                : try DrawnScreen(LiveCaptionView(viewModel: app.model), size: CGSize(width: 375, height: 667))
            defer { screen.close() }
            #expect(await eventually(within: .seconds(6)) { screen.parts.contains { $0.label.contains(CallText.callerUnheard) } }, "\(screen.parts)")
            #expect(!screen.parts.contains { $0.label.contains(settings) } && screen.part("callAllowsMicrophone") == nil, "not during the call: \(screen.parts)")
            #expect(screen.parts.contains { $0.label.contains(CallText.microphoneAfterCall) } == !simple, "\(screen.parts)")
            if simple { #expect(screen.parts.filter(\.isButton).map(\.identifier) == ["simpleCallHangUp"], "nothing else to press: \(screen.parts)") }
            await app.say("can you hear me?", at: 1)
            #expect(app.model.callLines.last?.text == "can you hear me?", "captions go on without the microphone")
            app.model.calls.hangUp()
            #expect(await screen.waitFor { $0.part(simple ? "simpleCallLine" : "callEndedText") != nil }, "\(screen.parts)")
            #expect(await screen.waitFor { ($0.part("callEndedOpensSettings")?.label == settings) == !simple }, "\(simple) \(screen.parts)")
            #expect(!simple || !screen.parts.contains { $0.label.contains(settings) }, "\(screen.parts)")
            app.phone.access = .allowed
            app.model.sceneActivityChanged(isActive: false)
            app.model.sceneActivityChanged(isActive: true)
            #expect(await screen.waitFor { $0.part("callEndedOpensSettings") == nil }, "\(screen.parts)")
        }
    }

    @Test("a call that comes before anybody was asked for the microphone asks on the full screen, and a microphone that is allowed and broken offers nothing to press")
    func askedInTheCall() async throws {
        let app = try App(noticesSilentRoom: true, access: .notAsked)
        await app.model.start()
        app.microphone.permissionIsPending = true
        app.line.ring(name: "Dana", id: "a")
        try #require(await app.answer())
        let screen = try DrawnScreen(LiveCaptionView(viewModel: app.model), size: CGSize(width: 375, height: 667))
        defer { screen.close() }
        #expect(await eventually(within: .seconds(6)) { screen.part("callAllowsMicrophone") != nil }, "\(screen.parts)")
        #expect(app.model.callMicrophoneAccess == .notAsked)
        #expect(screen.press("callAllowsMicrophone"))
        app.microphone.permissionIsPending = false
        #expect(await eventually(within: .seconds(6)) { app.model.callMicrophoneAccess == .allowed && app.model.microphoneAccess == .allowed }, "\(screen.parts)")
        // Allowed now, and the fake microphone still gives no sound.
        #expect(await eventually(within: .seconds(6)) { app.model.callerCannotHear && screen.part("callMicrophoneNote") != nil }, "\(screen.parts)")
        #expect(await screen.waitFor { $0.part("callAllowsMicrophone") == nil && $0.part("callMicrophoneNote") != nil }, "\(screen.parts)")
    }

    @Test("Settings hold how the caller's voice plays, and the next call begins that way")
    func callerVoiceIsChosenOnce() async throws {
        let app = try App()
        await app.model.start()
        #expect(app.model.callSettings.callerVoice == .ear)
        let screen = try DrawnScreen(Form { CallsSection(viewModel: app.model) { Text(CallText.section) } }, size: CGSize(width: 402, height: 2_400))
        defer { screen.close() }
        #expect(await screen.waitFor { $0.parts.contains { $0.label.contains(CallText.callerVoice) } }, "\(screen.parts)")
        app.model.callSettings.callerVoice = .off
        #expect(await screen.waitFor { $0.parts.contains { $0.label.contains(CallText.callerVoiceNone) || $0.value.contains(CallText.callerVoiceNone) } }, "\(screen.parts)")
        let large = try DrawnScreen(Form { CallsSection(viewModel: app.model) { Text(CallText.section) } }, size: CGSize(width: 402, height: 2_400), text: .accessibilityExtraExtraExtraLarge)
        defer { large.close() }
        let choices = [CallText.callerVoiceEar, CallText.callerVoiceLoud, CallText.callerVoiceNone]
        #expect(await large.waitFor { large in choices.allSatisfy { choice in large.parts.contains { $0.label == choice } } }, "each choice in full: \(large.parts)")
        app.model.callSettings.takesCalls = false
        #expect(await screen.waitFor { !$0.parts.contains { $0.label.contains(CallText.callerVoice) } }, "no calls, no voice: \(screen.parts)")
    }

    @Test("a minute before a call's limit both screens say so")
    func lastMinute() async throws {
        let app = try App()
        await app.model.start()
        app.model.callSettings.usesSimpleScreen = true
        app.line.ring(name: "Dana", id: "a")
        try #require(await app.answer())
        await app.say("hello", at: 1)
        let simple = try DrawnScreen(SimpleCallHost(viewModel: app.model), size: CGSize(width: 375, height: 667), text: .accessibilityExtraExtraExtraLarge)
        defer { simple.close() }
        #expect(await simple.waitFor { $0.part("simpleCallHangUp") != nil })
        #expect(!simple.parts.contains { $0.label.contains(CallText.endsSoon) })
        app.line.endSoon()
        #expect(await simple.waitFor { $0.parts.contains { $0.label.contains(CallText.endsSoon) } }, "\(simple.parts)")
        let other = try App()
        await other.model.start()
        other.line.ring(name: "Dana", id: "b")
        try #require(await other.answer())
        let full = try DrawnScreen(LiveCaptionView(viewModel: other.model), size: CGSize(width: 402, height: 874))
        defer { full.close() }
        #expect(await full.waitFor { $0.part("callHangUp") != nil })
        #expect(!full.parts.contains { $0.label.contains(CallText.endsSoon) })
        other.line.endSoon()
        #expect(await full.waitFor { $0.parts.contains { $0.label.contains(CallText.endsSoon) } }, "\(full.parts)")
    }

    @Test("the button for giving the last reply again gives it only where it went: pressed during the call, as it ends and after it")
    func replayPressed() async throws {
        let app = try App()
        await app.model.start()
        app.line.ring(name: "Dana", id: "a")
        try #require(await app.answer())
        app.model.typeToSpeakDraft = "on my way"
        let screen = try DrawnScreen(TypeToSpeakView(viewModel: app.model), size: CGSize(width: 402, height: 874))
        defer { screen.close() }
        #expect(await screen.waitFor { $0.parts.contains { $0.label == CallText.send } }, "\(screen.parts)")
        #expect(screen.press(CallText.send))
        #expect(await eventually { app.line.said == ["on my way"] })
        let again = CallText.sendAgain("on my way")
        #expect(await screen.waitFor { $0.parts.contains { $0.label == again } }, "\(screen.parts)")
        #expect(screen.press(again))
        #expect(await eventually { app.line.said == ["on my way", "on my way"] })
        app.line.end(.callerLeft)
        _ = screen.press(again)
        let aloud = tr("השמעה חוזרת: %1", "Play again: %1", args: ["on my way"])
        for _ in 0..<30 {
            _ = screen.press(again)
            _ = screen.press(aloud)
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(app.line.said.count == 2)
        #expect(app.synthesizer.requests.isEmpty, "what was for the caller is never said in the room")
    }

    @Test("a call that ends while an answer is written in big letters says so there, keeps the words, and a tap meant for Send says nothing aloud")
    func endsUnderBigLetters() async throws {
        let app = try App()
        await app.model.start()
        app.line.ring(name: "Dana", id: "a")
        try #require(await app.answer())
        app.model.typeToSpeakDraft = "half a sentence"
        let screen = try DrawnScreen(TypeToSpeakView(viewModel: app.model).alertOverlay(for: app.model), size: CGSize(width: 402, height: 874))
        defer { screen.close() }
        #expect(await screen.waitFor { $0.part("bigTextButton") != nil })
        #expect(screen.press("bigTextButton"))
        try #require(await eventually(within: .seconds(5)) { screen.covered != nil && screen.part("bigTextClear") != nil })
        // The last one is on top. The sheet under it has a button of the same
        // name, which no finger reaches now.
        // Without the keyboard, which only some simulators show, and which
        // lifts the buttons as it comes.
        screen.window.endEditing(true)
        var send = CGRect.null, still = 0
        for _ in 0..<50 where still < 5 {
            try await Task.sleep(for: .milliseconds(200))
            let now = try #require(screen.parts.last { $0.label == CallText.send }).frame
            still = now == send ? still + 1 : 0
            send = now
        }
        #expect(still == 5, "the buttons never stand still: \(send)")
        app.line.end(.callerLeft)
        let aloud = tr("השמעה", "Speak")
        for _ in 0..<12 {
            _ = screen.press(CallText.send)
            _ = screen.press(aloud)
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(app.synthesizer.requests.isEmpty && app.line.said.isEmpty)
        #expect(app.model.typeToSpeakDraft == "half a sentence")
        #expect(await screen.waitFor { $0.part("callEndedText")?.label.contains(CallText.callerLeft) == true }, "\(screen.parts)")
        let same = try #require(screen.parts.last { $0.label == aloud }, "\(screen.parts)").frame
        #expect(same.intersects(send), "nothing else takes its place under the finger: \(send) \(same)")
        #expect(await eventually(within: .seconds(4)) {
            _ = screen.press(aloud)
            return app.synthesizer.requests.count == 1
        }, "later it is a choice again")
    }

    @Test("big letters somebody closed by hand don't come back after a call; those the call closed do")
    func privateLetters() async throws {
        let app = try App()
        await app.model.start()
        let screen = try DrawnScreen(LiveCaptionView(viewModel: app.model), size: CGSize(width: 402, height: 874))
        defer { screen.close() }
        func openPad() async throws -> UITextView {
            app.model.isShowingBigText = true
            try #require(await eventually(within: .seconds(4)) { screen.covered != nil && screen.textViews.first?.isFirstResponder == true })
            return try #require(screen.textViews.first)
        }
        func call(_ id: String) async throws {
            app.line.ring(name: "Dana", id: id)
            try #require(await app.answer())
            try #require(await eventually(within: .seconds(3)) { screen.covered == nil })
            app.line.end(.callerLeft)
            app.model.calls.closeEnded()
            try await Task.sleep(for: .milliseconds(900))
        }
        try await openPad().insertText("private")
        try await Task.sleep(for: .milliseconds(200))
        #expect(screen.press(tr("סגירה", "Close")))
        try #require(await eventually(within: .seconds(3)) { screen.covered == nil })
        try await call("a")
        #expect(try await openPad().text == "", "closed by hand: it isn't for whoever writes next")

        screen.textViews.first?.insertText("half a sen")
        try await Task.sleep(for: .milliseconds(200))
        try await call("b")
        #expect(try await openPad().text == "half a sen", "closed by the call")
    }

    @Test("the hint on Answer doesn't promise that the caller will hear")
    func answerHint() {
        Localization.$override.withValue(.english) { #expect(!CallText.answerHint.contains("hear")) }
        Localization.$override.withValue(.hebrew) { #expect(!CallText.answerHint.contains("ישמעו")) }
    }

    @Test("clearing the captions during a call leaves the call its name in History and its words on the screen")
    func clearedDuringACall() async throws {
        let app = try App()
        await app.model.start()
        app.line.ring(name: "Dana", id: "a")
        try #require(await app.answer())
        await app.say("one", at: 1)
        app.model.clearTranscript()
        await app.say("two", at: 2)
        #expect(await eventually { app.model.callLines.map(\.text) == ["two"] })
    }

    @Test("answering over big letters brings the call to the front, and what was written is there when they open again")
    func comesToTheFront() async throws {
        let app = try App()
        app.model.completeOnboarding()
        _ = app.model.takeFirstAppearance()
        await app.model.start()
        let screen = try DrawnScreen(LiveCaptionView(viewModel: app.model), size: CGSize(width: 402, height: 874))
        defer { screen.close() }
        app.model.isShowingBigText = true
        try #require(await screen.waitFor { $0.covered != nil })
        app.line.ring(name: "Dana", id: "a")
        #expect(await screen.waitFor { $0.part("callAnswer") != nil }, "over it already while it rings")
        app.model.calls.notificationAction(.open, notice: "call-a")
        #expect(await screen.waitFor { $0.covered == nil }, "a tap on the notification clears the way")
        #expect(app.model.calls.ringingCall?.id == "a", "and doesn't answer")
        #expect(app.model.calls.currentCall == nil)

        try await Task.sleep(for: .milliseconds(800))
        app.model.isShowingBigText = true
        try #require(await screen.waitFor { $0.covered != nil })
        try #require(await app.answer())
        #expect(await screen.waitFor { $0.covered == nil })
        #expect(await screen.waitFor { $0.part("callHangUp") != nil && $0.part("callMicrophone") != nil }, "\(screen.parts)")
    }

    @Test("the forwarding steps show only once this phone can be woken and the computer has its line and its push; how to turn it off always does")
    func forwardingSteps() async throws {
        for phone in [true, false] {
            #expect(!OwnNumberView.mayForward(phoneCanBeWoken: phone, computer: nil), "it hasn't said yet")
            for line in [true, false] {
                for push in [true, false] {
                    #expect(OwnNumberView.mayForward(phoneCanBeWoken: phone, computer: CallReach(line: line, push: push)) == (phone && line && push))
                }
            }
        }
        let app = try App()
        func page() throws -> DrawnScreen { try DrawnScreen(OwnNumberView(viewModel: app.model), size: CGSize(width: 402, height: 2_600)) }
        app.model.calls.wakes = { true }
        let before = try page()
        #expect(await before.waitFor { $0.parts.contains { $0.label.contains(CallText.ownNumberNotReady) } }, "\(before.parts)")
        #expect(!before.parts.contains { $0.label.contains(CallText.forwardingTurnOn) })
        #expect(before.parts.contains { $0.label.contains(CallText.forwardingTurnOff) })
        #expect(before.parts.contains { $0.label.contains(CallText.ownNumberNeeds) }, "what makes it ready is there from the start")
        // The page is open while the computer says that all is ready.
        app.line.reach = CallReach(line: true, push: true)
        #expect(await before.waitFor { $0.parts.contains { $0.label.contains(CallText.forwardingTurnOn) } }, "\(before.parts)")
        #expect(!before.parts.contains { $0.label.contains(CallText.ownNumberNotReady) })
        app.line.reach = CallReach(line: true, push: false)
        #expect(await before.waitFor { !$0.parts.contains { $0.label.contains(CallText.forwardingTurnOn) } }, "\(before.parts)")
        before.close()
    }

    @Test("turning calls on says why the microphone is needed and only then has the iPhone ask; a refusal says what it means, and that is gone once it is allowed in the phone's settings", arguments: [AudioPermission.granted, .denied])
    func asksForTheMicrophone(_ answer: AudioPermission) async throws {
        let app = try App(calls: CallSettings(), access: .notAsked)
        app.microphone.permissionAnswer = answer
        let screen = try DrawnScreen(NavigationStack { Form { CallsSection(viewModel: app.model) { Text(CallText.section) } } }, size: CGSize(width: 402, height: 874))
        defer { screen.close() }
        #expect(await screen.waitFor { $0.part("takesCallsToggle") != nil }, "\(screen.parts)")
        #expect(!screen.parts.contains { $0.identifier == "callMicrophoneAccess" }, "with calls off nothing is asked")
        #expect(screen.press("takesCallsToggle"))
        #expect(app.model.callSettings.takesCalls)
        #expect(await screen.waitFor { $0.covered is UIAlertController }, "\(screen.parts)")
        let why = try #require(screen.covered as? UIAlertController)
        #expect(why.message == CallText.microphoneForCalls)
        #expect(!app.microphone.calls.contains("requestPermission"), "the iPhone hasn't asked yet")
        why.dismiss(animated: false)
        await app.model.askForTheMicrophone()
        #expect(app.microphone.calls.contains("requestPermission"))
        let note = await screen.waitFor { $0.part("callMicrophoneAccess")?.label.contains(CallText.microphoneRefused) == true }
        #expect(note == (answer == .denied), "\(screen.parts)")
        guard answer == .denied else {
            #expect(screen.part("callMicrophoneAccess") == nil)
            return
        }
        #expect(screen.part("openMicrophoneSettings") != nil)
        #expect(app.line.state == .ready && !screen.parts.contains { $0.label == CallText.ready }, "that would contradict it: \(screen.parts)")
        app.phone.access = .allowed
        app.model.refreshMicrophoneAccess()
        #expect(await screen.waitFor { $0.part("callMicrophoneAccess") == nil }, "\(screen.parts)")
    }

    @Test("the big letters' button says that it sends while the caller gets the words, and that it speaks otherwise")
    func bigLettersButton() async throws {
        for sends in [true, false] {
            let screen = try DrawnScreen(
                BigTextView(text: .constant("on my way"), display: DisplayPreferences(), canSpeak: true, onSpeak: { _ in }, sendsToCaller: sends),
                size: CGSize(width: 402, height: 874)
            )
            #expect(await screen.waitFor { $0.parts.contains { $0.isButton && $0.label == CallText.send } == sends && !$0.parts.isEmpty }, "\(screen.parts)")
            #expect(screen.parts.contains { $0.isButton && $0.label == tr("השמעה", "Speak") } == !sends, "\(screen.parts)")
            screen.close()
        }
    }

    @Test("twenty quiet minutes in a call don't begin another conversation: the words after them still reach the simple screen")
    func longSilenceInACall() async throws {
        let app = try App(calls: CallSettings(takesCalls: true, usesSimpleScreen: true))
        await app.model.start()
        app.line.ring(from: "0501234567", source: .line, id: "a")
        try #require(await app.answer())
        await app.say("רגע, אני בודקת", at: 1)
        #expect(await eventually { app.model.callLines.count == 1 })
        #expect(!app.model.checkForConversationBreak(now: Date().timeIntervalSince1970 + 1_300))
        await app.say("מצאתי", at: 2)
        #expect(await eventually { app.model.callLines.map(\.text) == ["רגע, אני בודקת", "מצאתי"] })
        app.line.end(.callerLeft)
        app.model.calls.closeEnded()
        #expect(await eventually { app.history.listSummaries().filter { $0.title != nil }.count == 1 })
    }

    @Test("a smoke alarm shows over the simple screen's window, and that window leaves with the call")
    func window() async throws {
        let app = try App(calls: CallSettings(takesCalls: true, usesSimpleScreen: true))
        await app.model.start()
        app.line.ring(name: "Dana")
        app.model.calls.answer()
        SimpleCallWindow.shared.update(for: app.model)
        let window = try #require(SimpleCallWindow.shared.window)
        #expect(window.windowLevel > .alert)
        #expect(!window.isHidden)
        app.model.calls.hangUp()
        #expect(app.model.calls.showsSimpleScreen, "it says that the call ended first")
        app.model.calls.closeEnded()
        SimpleCallWindow.shared.update(for: app.model)
        #expect(SimpleCallWindow.shared.window == nil)
    }
}

private final class CallNotificationService: NotificationRequests, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Set<UNNotificationCategory> = []
    private var taken: CallNotificationResponder?
    var categories: Set<UNNotificationCategory> { lock.withLock { stored } }
    var responder: CallNotificationResponder? { lock.withLock { taken } }

    func add(_ request: UNNotificationRequest, completion: @escaping @Sendable ((any Error)?) -> Void) { completion(nil) }
    func register(_ categories: Set<UNNotificationCategory>) { lock.withLock { stored = categories } }
    func take(_ responder: CallNotificationResponder) { lock.withLock { taken = responder } }
    func removePending(identifiers: [String]) {}
    func removeDelivered(identifiers: [String]) {}
    func deliveredNotifications(_ completion: @escaping @Sendable ([(identifier: String, date: Date)]) -> Void) { completion([]) }
}

/// What the iPhone's own settings say about the microphone.
@MainActor
private final class PhoneSettings {
    var given: MicrophoneAccess
    private let microphone: FakeAudioCapturer
    var access: MicrophoneAccess {
        get { given == .notAsked && !microphone.permissionIsPending && microphone.calls.contains("requestPermission") ? (microphone.permissionAnswer == .granted ? .allowed : .refused) : given }
        set {
            given = newValue
            answer()
        }
    }

    init(access: MicrophoneAccess, answer microphone: FakeAudioCapturer) {
        given = access
        self.microphone = microphone
        answer()
    }

    private func answer() {
        if given == .refused { microphone.permissionAnswer = .denied }
        if given == .allowed { microphone.permissionAnswer = .granted }
    }
}

/// What a test needs to make a response, which only the system can.
private final class EmptyCoder: NSKeyedArchiver {
    override func decodeObject(forKey key: String) -> Any? { nil }
    override func decodeInt64(forKey key: String) -> Int64 { 0 }
    override func decodeBool(forKey key: String) -> Bool { false }
}

private struct Asked: @unchecked Sendable {
    let responder: CallNotificationResponder
    let response: UNNotificationResponse
}

@Suite("The notification of a call", .timeLimit(.minutes(1)))
@MainActor
struct CallNotificationTests {
    @Test("it has Answer, which takes an unlock and opens Ozen, and Decline, which needs neither, next to every other category")
    func actions() async throws {
        let service = CallNotificationService()
        let notifier = AlertNotifier(center: service)
        var heard: [String] = []
        notifier.registerCallActions { heard.append("\($0.rawValue) \($1)") }
        #expect(await eventually { service.categories.contains { $0.identifier == AlertNotificationContent.callCategory } })
        let calls = try #require(service.categories.first { $0.identifier == AlertNotificationContent.callCategory })
        #expect(calls.actions.map(\.title) == [CallText.answer, CallText.decline])
        #expect(calls.actions[0].options == [.foreground, .authenticationRequired])
        #expect(calls.actions[1].options == .destructive)
        #expect(service.categories.count > 1, "sound alerts keep theirs")

        let responder = try #require(service.responder)
        await responder.respond(to: calls.actions[0].identifier, notice: "call-a")
        await responder.respond(to: calls.actions[1].identifier, notice: "call-a")
        await responder.respond(to: UNNotificationDefaultActionIdentifier, notice: "call-a")
        #expect(CallNotificationAction.open.rawValue == UNNotificationDefaultActionIdentifier)
        #expect(heard == ["call.answer call-a", "call.decline call-a", "\(UNNotificationDefaultActionIdentifier) call-a"])

        // As the system does it: through the delegate's own method, on a
        // thread of its own. It has to hear that this is done on the main
        // thread, or it ends the app.
        let response = try #require(UNNotificationResponse(coder: EmptyCoder()))
        let notification = try #require(UNNotification(coder: EmptyCoder()))
        notification.setValue(UNNotificationRequest(identifier: "call-b", content: UNNotificationContent(), trigger: nil), forKey: "request")
        response.setValue(notification, forKey: "notification")
        response.setValue("call.answer", forKey: "actionIdentifier")
        let asked = Asked(responder: responder, response: response)
        let onMain = await withCheckedContinuation { (told: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global().async {
                let delegate: any UNUserNotificationCenterDelegate = asked.responder
                delegate.userNotificationCenter?(.current(), didReceive: asked.response) { told.resume(returning: Thread.isMainThread) }
            }
        }
        #expect(onMain)
        #expect(heard.last == "call.answer call-b")
        #expect(!responder.responds(to: NSSelectorFromString("userNotificationCenter:willPresentNotification:withCompletionHandler:")), "in front, the card is enough, as before")
    }
}
