import Foundation
import Testing
@testable import Ozen
@testable import OzenKit
@testable import OzenPlatform

private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Float] = []
    var samples: [Float] { lock.withLock { stored } }
    func add(_ chunk: [Float]) { lock.withLock { stored += chunk } }
}

@MainActor
private final class NoBackgroundWork: BackgroundWorkHolding {
    func begin(onExpire: @escaping @MainActor () -> Void) {}
    func end() {}
}

/// The whole path with everything real but Apple's part and the network: the
/// app away, a push, the phone's call screen, the home computer's line, the
/// microphone's session, captions, History, and back.
@Suite("An ordinary call inside the app", .timeLimit(.minutes(2)))
@MainActor
struct PhoneCallInAppTests {
    private static let number = "0501234567"

    @MainActor
    private final class App {
        let socket = CallSocket()
        let connector: CallConnector
        let clock = StepClock()
        let screen = FakeCallScreen()
        let pushes = FakePushes()
        let engine = FakeEngine()
        let loading = PrepareGate()
        let heard = Heard()
        let microphone: AVAudioInputManager
        let history: TranscriptHistoryStore
        let pipeline: CaptionPipeline
        let model: LiveCaptionViewModel

        init(computerIsUp: Bool = true, listsMicrophones: Bool = true, startedByThePush: Bool = false) throws {
            connector = computerIsUp ? CallConnector(socket) : CallConnector([])
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-ring-\(UUID())", isDirectory: true)
            let store = SettingsStore(fileURL: folder.appendingPathComponent("settings.json"))
            var settings = AppSettings.default
            settings.calls.takesCalls = true
            try store.save(settings)
            history = TranscriptHistoryStore(directoryURL: folder.appendingPathComponent("history", isDirectory: true))
            microphone = AVAudioInputManager(retry: AudioReactivationRetry(delays: [0, 0]), wait: { _ in }, activate: {}, deactivate: { _ in })
            microphone.standIn = .init(run: { _ in }, inputs: listsMicrophones ? [AudioInputDescriptor(uid: "own", portName: "iPhone", portType: .builtInMic)] : [])
            engine.prepareGate = loading
            engine.afterChunk = { [heard] in heard.add($0) }
            let audio = CallAudioSwitch(microphone), engine = engine
            pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
            model = LiveCaptionViewModel(
                settingsStore: store, pipeline: pipeline, historyStore: history,
                callAudio: audio,
                makeCallLine: { [connector, clock] _ in
                    HomeCallLine(connector: connector, sleep: { try await clock.sleep($0) }) {
                        CallComputer(address: "wss://home.example", pairingCode: "1234")
                    }
                }
            )
            if !startedByThePush { model.sceneActivityChanged(isActive: false) }
            model.isInBackground = { startedByThePush }
            model.ringOnThePhone { [microphone, screen, pushes] in
                PhoneRinging(line: $0, turn: microphone.callTurn, screen: screen, pushes: pushes, around: $1, staysAwake: NoBackgroundWork())
            }
        }

        var line: any CallLine { model.calls.line }

        func openFirstScreen() async {
            model.sceneActivityChanged(isActive: true)
            await model.handle(pending: [], isFirstAppearance: model.takeFirstAppearance())
        }

        func sound(_ value: Float) { socket.deliver(.data(HomeServer.pcm16([Float](repeating: value, count: 1_600)))) }
    }

    private static let more = #","source":"line","from":"\#(number)""#

    @Test("a push with Ozen away ends in the caller's first words, and the phone is as quiet afterwards as before")
    func fromPushToCaptions() async throws {
        let app = try App(listsMicrophones: false)
        #expect(app.line.state == .off && app.connector.urls.isEmpty)
        app.screen.onRing = { [app] in #expect(app.line.state == .off, "the call screen comes before the connection") }
        app.pushes.push("a", from: Self.number)
        #expect(app.screen.shown.values.map(\.number) == [Self.number] && app.pushes.handled == 1)

        let answer = app.screen.accept()
        await soon("the computer is asked") { !app.socket.sentTexts.isEmpty }
        app.socket.call("a", "ringing", Self.more)
        await soon("the answer kept for the line is sent") { app.socket.said.contains("answer a") }
        #expect(answer.result == .waiting)
        await app.openFirstScreen()
        #expect(app.pipeline.phase == .idle, "iOS opened Ozen for the call, not to listen to the room")

        app.socket.call("a", "connected", Self.more)
        app.sound(0.5)
        app.sound(0.25)
        await soon("the call screen counts the time") { answer.result == .connected }
        #expect(app.heard.samples.isEmpty, "the speech model is still loading")
        app.screen.listener?.systemAudio(isActive: true)
        await app.loading.open()
        await soon("the first words reach the captions") { app.heard.samples.count >= 3_200 }
        #expect(abs((app.heard.samples.first ?? 0) - 0.5) < 0.01, "from the first one")
        app.engine.emit(TranscriptToken(utteranceID: UUID(), text: "Hi, it's Dana", isFinal: true, timestamp: Date().timeIntervalSince1970))
        await soon("the words are on the screen") { app.model.callLines.map(\.text) == ["Hi, it's Dana"] }
        #expect(app.model.calls.ringingCall == nil && app.model.calls.isConnected)

        app.socket.call("a", "ended", #","reason":"caller_left""#)
        await soon("the call screen closes") { app.screen.ends == [.callerLeft] && app.screen.shown.isEmpty }
        app.screen.listener?.systemAudio(isActive: false)
        await soon("everything is as it was") {
            app.pipeline.phase == .idle && app.microphone.callTurn.isOzens && !app.microphone.microphoneIsWanted
        }
        app.model.waitForHistorySaves()
        #expect(app.history.listSummaries().map(\.title) == [CallPresentation.historyTitle(IncomingCall(id: "a", source: .line, from: Self.number))])
    }

    @Test("started by a push with no screen, Ozen knows it isn't on one", arguments: [true, false])
    func startedByThePush(inBackground: Bool) async throws {
        let app = try App(startedByThePush: true)
        app.model.isInBackground = { inBackground }
        #expect(app.model.isAppActive, "until something says otherwise")
        app.pushes.push("a", from: Self.number)
        #expect(app.model.isAppActive != inBackground && app.line.phase.isBusy)
        if inBackground { await app.model.handle(pending: [], isFirstAppearance: app.model.takeFirstAppearance()) }
        #expect(app.pipeline.phase == .idle, "a ring alone doesn't open the microphone")
        app.screen.endCall()
        await soon("nothing is left") { app.screen.shown.isEmpty && app.microphone.callTurn.isOzens }
    }

    @Test("Accept with the computer gone says the call failed, after ten seconds and not never")
    func noComputer() async throws {
        let app = try App(computerIsUp: false)
        app.pushes.push("a", from: Self.number)
        let answer = app.screen.accept()
        var passed = 0
        while app.line.phase.isBusy, passed < 60 {
            await soon("the line waits") { !app.clock.waits.isEmpty }
            app.clock.pass(1)
            passed += 1
            for _ in 0..<20 { await Task.yield() }
        }
        #expect((9...12).contains(passed), "\(passed)")
        #expect(app.screen.ends == [.failed] && answer.result == .failed && app.screen.shown.isEmpty)
        #expect(app.microphone.callTurn.isOzens && app.pipeline.phase == .idle)
    }

    @Test("a push for a caller who has given up stops ringing once the computer doesn't know the call")
    func tooLate() async throws {
        let app = try App()
        app.pushes.push("a", from: Self.number)
        await soon("the line is up") { app.line.state == .ready }
        for _ in 0..<6 where app.line.phase.isBusy {
            await soon("the line waits") { !app.clock.waits.isEmpty }
            app.clock.pass(1)
            for _ in 0..<20 { await Task.yield() }
        }
        await soon("the ring ends") { app.screen.ends == [.callerLeft] && app.screen.shown.isEmpty }
        #expect(app.pipeline.phase == .idle && app.model.calls.endedCard == nil, "the iPhone lists it as missed")
    }

    @Test("captions that listened to the room go on listening to it after the call")
    func captionsGoOn() async throws {
        let app = try App()
        await app.loading.open()
        app.model.sceneActivityChanged(isActive: true)
        await app.model.start()
        try #require(app.pipeline.phase.isListening)
        await soon("the line is up") { app.line.state == .ready }
        app.socket.call("a", "ringing", Self.more)
        await soon("the line rings on the phone's screen too") { app.screen.shown.count == 1 }
        #expect(app.model.calls.ringingCall == nil, "and not twice")
        app.pushes.push("a", from: Self.number, mustReport: false)
        let answer = app.screen.accept()
        app.socket.call("a", "connected", Self.more)
        await soon("connected") { answer.result == .connected }
        app.screen.listener?.systemAudio(isActive: true)
        app.sound(0.5)
        await soon("the caller is heard") { app.heard.samples.contains { abs($0 - 0.5) < 0.01 } }
        app.screen.endCall()
        await soon("the caller hears of it") { app.socket.said.contains("hang_up a") }
        app.screen.listener?.systemAudio(isActive: false)
        await soon("captions are the room's again") { app.pipeline.phase.isListening && app.microphone.callTurn.isOzens && !app.model.calls.isConnected }
        #expect(app.screen.ends.isEmpty)
    }

    @Test("a call the iPhone can't show rings on Ozen's own card")
    func unshown() async throws {
        let app = try App()
        app.model.sceneActivityChanged(isActive: true)
        app.screen.refusal = .unavailable
        await soon("the line is up") { app.line.state == .ready }
        app.socket.call("a", "ringing", Self.more)
        await soon("the card") { app.model.calls.ringingCall?.id == "a" && app.model.calls.ringCue != nil }
        app.model.calls.answer()
        await soon("answered here") { app.socket.said.contains("answer a") }
    }

    @Test("turning calls off has the computer forget this phone before the line closes")
    func turnedOff() async throws {
        let app = try App()
        app.model.sceneActivityChanged(isActive: true)
        await soon("the line is up") { app.line.state == .ready }
        app.pushes.onToken?("00ab", false)
        await soon("the address is given") { app.socket.sentTexts.contains { $0.contains("00ab") } }
        app.model.callSettings.takesCalls = false
        #expect(!app.pushes.isRegistered && app.line.state == .off)
        await soon("and taken back") { app.socket.sentTexts.last?.contains(#""push":null"#) == true }
    }
}
