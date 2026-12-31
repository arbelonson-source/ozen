import Foundation
import Testing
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
        let synthesizer = FakeSynthesizer()
        let store: SettingsStore
        let history: TranscriptHistoryStore
        let pipeline: CaptionPipeline
        let model: LiveCaptionViewModel

        init(calls: CallSettings = CallSettings(takesCalls: true)) throws {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-calls-\(UUID())", isDirectory: true)
            store = SettingsStore(fileURL: folder.appendingPathComponent("settings.json"))
            var settings = AppSettings.default
            settings.calls = calls
            try store.save(settings)
            history = TranscriptHistoryStore(directoryURL: folder.appendingPathComponent("history", isDirectory: true))
            let audio = CallAudioSwitch(FakeAudioCapturer()), engine = engine, line = line
            pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
            model = LiveCaptionViewModel(
                settingsStore: store, pipeline: pipeline, historyStore: history, synthesizer: synthesizer,
                callAudio: audio, makeCallLine: { _ in line }
            )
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
        #expect(heard == ["call.answer call-a", "call.decline call-a"])
    }
}
