import Foundation
import Testing
import UIKit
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

@MainActor
private final class KeptData { var data: Data? }

@MainActor
private final class Route { var outputs: [SpeakingOutput.Kind] = [.earpiece] }

@MainActor
private final class CurrentComputer { var value = CallComputer(address: "wss://home.example", pairingCode: "1234") }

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
        /// Where the farewell to a computer goes, and what is kept of it.
        let oldComputer = CallConnector([])
        let kept = KeptData()
        let computer = CurrentComputer()
        let screen = FakeCallScreen()
        let pushes = FakePushes()
        let engine = FakeEngine()
        let loading = PrepareGate()
        let heard = Heard()
        /// A call in another app was answered and goes on.
        let anotherCall = TestSwitch(false)
        let microphone: AVAudioInputManager
        let history: TranscriptHistoryStore
        let pipeline: CaptionPipeline
        let model: LiveCaptionViewModel
        private let settingsFile: URL

        init(computerIsUp: Bool = true, listsMicrophones: Bool = true, startedByThePush: Bool = false, settingsLocked: Bool = false, takesCalls: Bool = true, callerVoice: CallerVoice = .ear) throws {
            connector = computerIsUp ? CallConnector(socket) : CallConnector([])
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-ring-\(UUID())", isDirectory: true)
            let store = SettingsStore(fileURL: folder.appendingPathComponent("settings.json"))
            var settings = AppSettings.default
            settings.calls.takesCalls = takesCalls
            settings.calls.callerVoice = callerVoice
            try store.save(settings)
            settingsFile = folder.appendingPathComponent("settings.json")
            if settingsLocked { try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: settingsFile.path) }
            history = TranscriptHistoryStore(directoryURL: folder.appendingPathComponent("history", isDirectory: true))
            microphone = AVAudioInputManager(retry: AudioReactivationRetry(delays: [0, 0]), wait: { _ in }, activate: {}, deactivate: { _ in })
            microphone.standIn = .init(run: { _ in }, inputs: listsMicrophones ? [AudioInputDescriptor(uid: "own", portName: "iPhone", portType: .builtInMic)] : [])
            engine.prepareGate = loading
            engine.afterChunk = { [heard] in heard.add($0) }
            let audio = CallAudioSwitch(microphone), engine = engine
            pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder())
            model = LiveCaptionViewModel(
                settingsStore: store, pipeline: pipeline, historyStore: history, audioManager: microphone,
                callAudio: audio, callSleep: { _ in try await Task.sleep(for: .seconds(3_600)) },
                makeCallLine: { [connector, clock, current = computer] computer in
                    HomeCallLine(connector: connector, sleep: { try await clock.sleep($0) }) {
                        _ = await computer()
                        return current.value
                    }
                }
            )
            if !startedByThePush { model.sceneActivityChanged(isActive: false) }
            model.isInBackground = { startedByThePush }
            microphone.isAnotherCallOn = { [anotherCall] in anotherCall.isOn }
            model.ringOnThePhone { [microphone, screen, pushes, clock, computer, oldComputer, kept] line, around in
                var around = around
                around.computer = { computer.value }
                around.isAnotherCallOn = microphone.isAnotherCallOn
                return PhoneRinging(line: line, turn: microphone.callTurn, screen: screen, pushes: pushes, around: around, staysAwake: NoBackgroundWork(),
                    farewell: CallFarewell(connector: oldComputer, load: { kept.data }, save: { kept.data = $0 }, sleep: { try await clock.sleep($0) }),
                    voice: microphone.callVoice,
                    sleep: { try await clock.sleep($0) })
            }
        }

        var line: any CallLine { model.calls.line }

        /// The passcode after a restart.
        func unlock() throws {
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: settingsFile.path)
            DispatchQueue.global().async {
                NotificationCenter.default.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
            }
        }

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
        #expect(app.microphone.callVoice.isAtTheEar, "who hears some of it hears it before the captions are ready")
        app.screen.listener?.systemAudio(isActive: true)
        await app.loading.open()
        await soon("the first words reach the captions") { app.heard.samples.count >= 3_200 }
        #expect(abs((app.heard.samples.first ?? 0) - 0.5) < 0.01, "from the first one")
        app.engine.emit(TranscriptToken(utteranceID: UUID(), text: "Hi, it's Dana", isFinal: true, timestamp: Date().timeIntervalSince1970))
        await soon("the words are on the screen") { app.model.callLines.map(\.text) == ["Hi, it's Dana"] }
        #expect(app.model.calls.ringingCall == nil && app.model.calls.isConnected)

        app.socket.call("a", "ended", #","reason":"caller_left""#)
        await soon("the call screen closes") { app.screen.ends == [.callerLeft] && app.screen.shown.isEmpty }
        #expect(!app.microphone.callVoice.isAtTheEar && !app.model.calls.isAloud)
        app.screen.listener?.systemAudio(isActive: false)
        await soon("everything is as it was") {
            app.pipeline.phase == .idle && app.microphone.callTurn.isOzens && !app.microphone.microphoneIsWanted
        }
        app.model.waitForHistorySaves()
        #expect(app.history.listSummaries().map(\.title) == [CallPresentation.historyTitle(IncomingCall(id: "a", source: .line, from: Self.number))])
    }

    @Test("the caller's voice begins where the settings say", arguments: CallerVoice.allCases)
    func theVoiceBeginsWhereTheSettingsSay(_ setting: CallerVoice) async throws {
        let app = try App(callerVoice: setting)
        let route = Route()
        app.microphone.standIn?.outputs = { [route] in route.outputs }
        app.microphone.standIn?.useLoudspeaker = { [route] in route.outputs = [$0 ? .phoneSpeaker : .earpiece] }
        app.pushes.push("a", from: Self.number)
        _ = app.screen.accept()
        await soon("the computer is asked") { !app.socket.sentTexts.isEmpty }
        app.socket.call("a", "ringing", Self.more)
        app.socket.call("a", "connected", Self.more)
        await soon("connected") { app.model.calls.isConnected }
        #expect(app.model.calls.isAloud == (setting == .aloud) && route.outputs == [setting == .aloud ? .phoneSpeaker : .earpiece])
        #expect(app.microphone.callVoice.isAtTheEar == (setting == .ear))
        app.socket.call("a", "ended", #","reason":"caller_left""#)
        await soon("over") { !app.model.calls.isConnected }
        #expect(route.outputs == [.earpiece] && !app.model.calls.isAloud)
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

    @Test("the screens hear that this iPhone can be woken only once the computer has its address, and a computer that was replaced is told to forget it")
    func wokenByWhom() async throws {
        let app = try App()
        #expect(!app.model.calls.canBeWoken)
        app.pushes.onToken?("00ab", false)
        #expect(!app.model.calls.canBeWoken, "no computer has it")
        app.model.sceneActivityChanged(isActive: true)
        await soon("the computer has the address") { app.model.calls.canBeWoken && app.socket.sentTexts.contains { $0.contains("00ab") } }
        #expect(app.kept.data != nil && app.oldComputer.urls.isEmpty)

        app.computer.value = CallComputer(address: "wss://new.example", pairingCode: "5678")
        app.model.callsChanged()
        await soon("the old one is told, or asked for") { app.oldComputer.urls.first?.hasPrefix("wss://home.example") == true }
        app.model.callSettings.takesCalls = false
        #expect(!app.model.calls.canBeWoken)
    }

    @Test("a late push for a call that is over doesn't cost the real one that rings")
    func latePush() async throws {
        let app = try App()
        app.pushes.push("b", from: Self.number)
        await soon("the line is up") { app.line.state == .ready }
        app.socket.call("b", "ringing", Self.more)
        let pings = app.socket.pings
        app.pushes.push("a", from: "0529999999")
        #expect(app.pushes.handled == 2 && app.screen.shown.values.map(\.number) == [Self.number])
        await soon("the computer is asked whether it is still there") { app.socket.pings > pings }
        #expect(app.line.phase.call?.id == "b" && app.line.phase.isBusy && !app.socket.said.contains("decline b"))
        let answer = app.screen.accept()
        await soon("the real one is answered") { app.socket.said.contains("answer b") }
        app.socket.call("b", "connected", Self.more)
        await soon("and connects") { answer.result == .connected }
        let asked = app.socket.pings
        app.pushes.push("c", from: "0529999999")
        for _ in 0..<100 { await Task.yield() }
        #expect(app.socket.pings == asked && app.line.phase.isConnected, "a slow answer would cost the call")
        app.screen.endCall()
    }

    @Test("a push after a restart, before the first unlock, rings, and the call connects once the phone is unlocked")
    func beforeTheFirstUnlock() async throws {
        let app = try App(settingsLocked: true)
        #expect(!app.model.settings.calls.takesCalls && app.pushes.isRegistered, "nobody can say that calls are off")
        app.pushes.push("a", from: Self.number)
        #expect(app.screen.shown.values.map(\.number) == [Self.number] && app.pushes.handled == 1)
        app.model.callsChanged()
        let answer = app.screen.accept()
        for _ in 0..<100 { await Task.yield() }
        #expect(app.line.phase.isBusy && app.connector.urls.isEmpty && answer.result == .waiting)
        try app.unlock()
        await soon("the saved settings are back") { app.model.settings.calls.takesCalls }
        await soon("the computer is asked") { !app.socket.sentTexts.isEmpty }
        app.socket.call("a", "ringing", Self.more)
        await soon("the answer is sent") { app.socket.said.contains("answer a") }
        app.socket.call("a", "connected", Self.more)
        await soon("the call connects") { answer.result == .connected }
        app.screen.endCall()
    }

    @Test("calls that turn out to be off after the first unlock ask nothing more of Apple")
    func offAfterTheFirstUnlock() async throws {
        let app = try App(settingsLocked: true, takesCalls: false)
        #expect(app.pushes.isRegistered)
        try app.unlock()
        await soon("it is taken back") { !app.pushes.isRegistered }
        #expect(app.line.state == .off && app.connector.urls.isEmpty)
    }

    @Test("Ozen started during a call in another app rings for nobody, and rings again once it is over")
    func startedDuringAnotherCall() async throws {
        let app = try App()
        app.anotherCall.isOn = true
        app.model.sceneActivityChanged(isActive: true)
        await soon("the line is up") { app.line.state == .ready }
        app.socket.call("a", "ringing", Self.more)
        await soon("the caller isn't left waiting") { app.socket.said.contains("decline a") }
        app.socket.call("link", "ringing", #","name":"Dana""#)
        await soon("nor one by link") { app.socket.said.contains("decline link") }
        app.pushes.push("b", from: Self.number)
        #expect(app.screen.shown.isEmpty && app.pushes.handled == 1 && app.model.calls.ringingCall == nil && !app.line.phase.isBusy)
        app.anotherCall.isOn = false
        app.socket.call("c", "ringing", Self.more)
        await soon("it rings") { app.screen.shown.count == 1 }
        app.screen.endCall()
    }

    @Test("Ozen's own mute button and the one on the iPhone's call screen show the same")
    func muteFromOzen() async throws {
        let app = try App()
        app.pushes.push("a", from: Self.number)
        app.screen.accept()
        await soon("the line is up") { app.line.state == .ready }
        app.socket.call("a", "ringing", Self.more)
        await soon("the answer is sent") { app.socket.said.contains("answer a") }
        app.socket.call("a", "connected", Self.more)
        await soon("it connects") { app.line.phase.isConnected }
        app.model.calls.toggleMicrophone()
        #expect(app.line.isMuted && app.screen.asked == [.mute(app.screen.only ?? UUID(), true)])
        app.screen.refusesRequests = true
        app.model.calls.toggleMicrophone()
        #expect(app.line.isMuted, "the iPhone still shows mute")
        app.screen.refusesRequests = false
        app.model.calls.toggleMicrophone()
        #expect(!app.line.isMuted)
        app.screen.endCall()
    }

    @Test("a call answered in another app closes the call screen for Ozen's, and a push during it is shown and ended")
    func anotherApp() async throws {
        let app = try App()
        app.pushes.push("a", from: Self.number)
        await soon("the line is up") { app.line.state == .ready }
        app.socket.call("a", "ringing", Self.more)
        app.anotherCall.isOn = true
        app.microphone.anotherCallWasAnswered()
        await soon("it is gone from the iPhone's call screen") { app.screen.shown.isEmpty }
        await soon("and the caller isn't left waiting") { app.socket.said.contains("decline a") }
        app.pushes.push("b", from: "0529999999")
        #expect(app.pushes.handled == 2, "Apple wants every push shown")
        await soon("shown, and ended") { app.screen.log == ["ring", "end", "ring", "end"] && app.screen.shown.isEmpty }
        #expect(app.screen.ends == [.unanswered, .unanswered], "both can be called back from the missed calls")
        #expect(!app.line.phase.isBusy && !app.model.calls.isConnected)

        app.anotherCall.isOn = false
        app.model.systemInterruptionChanged(began: false)
        app.pushes.push("c", from: Self.number)
        #expect(app.screen.shown.count == 1 && app.line.phase.isBusy, "the next one rings again")
        app.screen.endCall()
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
