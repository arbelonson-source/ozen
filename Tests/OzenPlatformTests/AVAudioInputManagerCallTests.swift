#if os(iOS)
import AVFoundation
import Foundation
import Testing
@testable import OzenKit
@testable import OzenPlatform

private final class SessionLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    var all: [String] { lock.withLock { entries } }
    func add(_ entry: String) { lock.withLock { entries.append(entry) } }
}

/// The microphone's side of a call on the iPhone's own call screen. The
/// order of events is `CallSessionTurnTests`' business; here it is that the
/// manager does what it is told, and nothing else, with one stream open
/// from before the call to after it.
@Suite("AVAudioInputManager during a call of Ozen's own", .serialized)
@MainActor
struct AVAudioInputManagerCallTests {
    private let log = SessionLog()
    private let manager: AVAudioInputManager
    private let heard = Heard()
    private let microphoneWorks = Works()

    private final class Works: @unchecked Sendable {
        private let lock = NSLock()
        private var works = true
        var value: Bool {
            get { lock.withLock { works } }
            set { lock.withLock { works = newValue } }
        }
    }

    private final class Heard {
        var interruptions: [Bool] = []
        var lost = 0
    }

    init() {
        manager = AVAudioInputManager(
            retry: AudioReactivationRetry(delays: [0, 0]),
            wait: { _ in },
            activate: { [log, microphoneWorks] in
                log.add("activate")
                if !microphoneWorks.value { throw CocoaError(.featureUnsupported) }
            },
            deactivate: { [log] in log.add($0 ? "release, others may play" : "release") }
        )
        manager.standIn = .init { [log] in log.add($0 ? "engine on" : "engine off") }
        manager.onInterruption = { [heard] in heard.interruptions.append($0) }
        manager.onCaptureLost = { [heard] in heard.lost += 1 }
    }

    private func interrupt(_ type: AVAudioSession.InterruptionType) async {
        NotificationCenter.default.post(
            name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
            userInfo: [
                AVAudioSessionInterruptionTypeKey: type.rawValue,
                AVAudioSessionInterruptionOptionKey: AVAudioSession.InterruptionOptions.shouldResume.rawValue,
            ]
        )
        for _ in 0..<20 { await Task.yield() }
    }

    @Test("captions that ran before a call run again after it, on the stream they had", .timeLimit(.minutes(1)))
    func runningCaptions() async throws {
        try await manager.prepareSession(preferredInputUID: nil)
        try manager.openCaptureWithoutEngine()
        #expect(manager.holdsSession)
        manager.callTurn.callRings()
        #expect(log.all == ["activate"])
        await manager.callTurn.callAnswered().value
        #expect(log.all == ["activate", "engine off", "release"])
        #expect(manager.isRecoveringSession, "the pipeline must not take the silence for a dead microphone")
        manager.callTurn.systemActivated()
        #expect(log.all.last == "engine on" && !manager.isRecoveringSession)
        manager.callTurn.callOver()
        manager.callTurn.systemDeactivated()
        await manager.callTurn.waitWhileHandingBack()
        #expect(log.all.suffix(2) == ["activate", "engine on"] && manager.callTurn.isOzens)
        #expect(heard.interruptions.isEmpty && heard.lost == 0)
        manager.stopCapture()
    }

    /// The core restarts the recording and tells the screen, this side asks
    /// iOS for the session: each its own part, once.
    @Test("a call whose microphone never comes says so while it goes on asking", .timeLimit(.minutes(1)))
    func microphoneThatNeverComes() async throws {
        let waits = CallWaits()
        manager.callTurn = CallSessionTurn(manager, sleep: waits.sleep)
        let audio = CallAudioSwitch(manager)
        try await audio.prepareSession(preferredInputUID: nil)
        manager.callTurn.callRings()
        await manager.callTurn.callAnswered().value
        audio.enter(CallSound())
        let room = try audio.startCapture()
        manager.callTurn.callConnected()
        for _ in 0..<5 { audio.secondPassed() }
        #expect(manager.isRecoveringSession && !audio.roomIsSilent, "iOS may still bring it")

        microphoneWorks.value = false
        let before = log.all.filter { $0 == "activate" }.count
        await waits.pass(CallSessionTurn.systemLimit)
        #expect(await eventually { waits.asked == [.seconds(1)] })
        for _ in 0..<5 { audio.secondPassed() }
        #expect(audio.roomIsSilent && !manager.isRecoveringSession && audio.isInCall)
        for _ in 0..<50 { await Task.yield() }
        #expect(waits.asked == [.seconds(1)] && manager.callTurn.holder == .call)
        #expect(heard.lost == 0 && heard.interruptions.isEmpty, "the caller's captions go on")

        microphoneWorks.value = true
        await waits.pass(.seconds(1))
        #expect(await eventually { log.all.last == "engine on" && waits.asked.isEmpty })
        let asked = log.all.filter { $0 == "activate" }.count - before
        #expect(asked == 4, "three tries that fail and one that works, all by one side: \(asked)")
        withExtendedLifetime(room) {}
        audio.leave()
        manager.callTurn.callOver()
        manager.stopCapture()
    }

    @Test("during a call the sound belongs in the ear, and afterwards on the loudspeaker as before", .timeLimit(.minutes(1)), arguments: [true, false])
    func earAndLoudspeaker(onTheCallScreen: Bool) async throws {
        try await manager.prepareSession(preferredInputUID: nil)
        try manager.openCaptureWithoutEngine()
        #expect(AVAudioInputManager.categoryOptions.contains(.defaultToSpeaker))
        if onTheCallScreen {
            manager.callTurn.callRings()
            await manager.callTurn.callAnswered().value
            #expect(!AVAudioInputManager.categoryOptions.contains(.defaultToSpeaker), "before iOS starts the call's sound")
            manager.callTurn.systemActivated()
        }
        let sound = CallSound()
        manager.callVoice.begin(sound)
        #expect(!AVAudioInputManager.categoryOptions.contains(.defaultToSpeaker) && manager.callVoice.isAtTheEar)
        #expect(AVAudioInputManager.categoryOptions.contains([.bluetoothHandsFree, .allowBluetoothA2DP]))
        SpeakingOutputRoute.onSpeaking?(true)
        #expect(!manager.callVoice.isAtTheEar, "a typed reply is said aloud")
        SpeakingOutputRoute.onSpeaking?(false)
        #expect(manager.callVoice.isAtTheEar)
        if onTheCallScreen {
            manager.callTurn.callOver()
            manager.callTurn.systemDeactivated()
        }
        manager.callVoice.end()
        await manager.callTurn.waitWhileHandingBack()
        #expect(AVAudioInputManager.categoryOptions.contains(.defaultToSpeaker) && SpeakingOutputRoute.onSpeaking == nil)
        #expect(sound.voice == nil && heard.lost == 0)
        manager.stopCapture()
    }

    /// Turning the loudspeaker off means nothing to a session whose category
    /// has its place there.
    @Test("in a call the ear is asked for with a category that has one")
    func theEarNeedsItsCategory() throws {
        let session = AVAudioSession.sharedInstance()
        manager.callVoice.begin(CallSound())
        for leftBehind in [AVAudioSession.CategoryOptions?.none, .some([.defaultToSpeaker, .allowBluetoothA2DP])] {
            if let leftBehind { try session.setCategory(.playAndRecord, mode: .default, options: leftBehind) } else { try session.setCategory(.playback) }
            manager.defaultToTheEar()
            #expect(session.category == .playAndRecord && !session.categoryOptions.contains(.defaultToSpeaker))
            #expect(session.categoryOptions.contains(.allowBluetoothA2DP), "hearing aids stay")
        }
        manager.callVoice.end()
    }

    @Test("captions that start during a call activate nothing and wait for the call's session", .timeLimit(.minutes(1)))
    func startedDuringTheCall() async throws {
        manager.callTurn.callRings()
        await manager.callTurn.callAnswered().value
        try await manager.prepareSession(preferredInputUID: nil)
        #expect(!manager.availableInputs.isEmpty, "captions give up when the phone lists no microphone, and iOS may list none yet")
        let stream = try manager.startCapture()
        #expect(!log.all.contains("activate") && !log.all.contains("engine on"))
        manager.callTurn.systemActivated()
        #expect(log.all == ["engine on"])
        manager.stopCapture()
        for await _ in stream {}
        manager.endSession()
        #expect(log.all == ["engine on"], "the session is the call's until the call is over")
        manager.callTurn.callOver()
        manager.callTurn.systemDeactivated()
        await manager.callTurn.waitWhileHandingBack()
        #expect(log.all == ["engine on", "release, others may play"])
    }

    @Test("the caller's first words are heard before iOS hands the microphone over", .timeLimit(.minutes(1)))
    func firstWords() async throws {
        let audio = CallAudioSwitch(manager)
        let sound = CallSound()
        sound.hear([0.25, 0.5])
        manager.callTurn.callRings()
        await manager.callTurn.callAnswered().value
        audio.enter(sound)
        try await audio.prepareSession(preferredInputUID: nil)
        var words = try audio.startCapture().makeAsyncIterator()
        #expect(await words.next() == [0.25, 0.5])
        sound.hear([0.75])
        #expect(await words.next() == [0.75])
        #expect(!log.all.contains("engine on"), "and the microphone still isn't there")
        audio.stopCapture()
        audio.endSession()
    }

    @Test("captions asked for as the call ends get their own session, after the call's is gone", .timeLimit(.minutes(1)))
    func askedForWhileHandingBack() async throws {
        manager.callTurn.callRings()
        await manager.callTurn.callAnswered().value
        manager.callTurn.systemActivated()
        manager.callTurn.callOver()
        let preparing = Task { try await manager.prepareSession(preferredInputUID: nil) }
        for _ in 0..<20 { await Task.yield() }
        #expect(!log.all.contains("activate"))
        manager.callTurn.systemDeactivated()
        try await preparing.value
        #expect(log.all.last == "activate" && manager.callTurn.isOzens)
        manager.endSession()
    }

    @Test("the ringtone's own interruption isn't reported as a phone call", .timeLimit(.minutes(1)))
    func ringtone() async throws {
        try await manager.prepareSession(preferredInputUID: nil)
        try manager.openCaptureWithoutEngine()
        manager.callTurn.callRings()
        await interrupt(.began)
        #expect(heard.interruptions.isEmpty && manager.isRecoveringSession)
        #expect(await manager.reclaimSessionAfterInterruption() == false)
        manager.callTurn.callOver()
        await manager.callTurn.waitWhileHandingBack()
        await interrupt(.ended)
        #expect(heard.interruptions.isEmpty && log.all == ["activate", "activate", "engine on"])
        manager.stopCapture()
    }

    @Test("without a call an interruption is reported as before", .timeLimit(.minutes(1)))
    func ordinaryInterruption() async throws {
        try await manager.prepareSession(preferredInputUID: nil)
        await interrupt(.began)
        #expect(heard.interruptions == [true] && !manager.holdsSession)
        await interrupt(.ended)
        #expect(await waitFor { heard.interruptions == [true, false] })
        manager.endSession()
    }

    @Test("a session taken back after another call is let go of for Ozen's next one", .timeLimit(.minutes(1)))
    func reclaimed() async throws {
        try await manager.prepareSession(preferredInputUID: nil)
        await interrupt(.began)
        #expect(!manager.holdsSession)
        manager.callTurn.callRings()
        await manager.callTurn.callAnswered().value
        #expect(await manager.reclaimSessionAfterInterruption(), "the call that was ended for this one is over")
        manager.callTurn.systemActivated()
        #expect(heard.interruptions == [true], "whoever asked has the answer and isn't told twice")
        manager.callTurn.callOver()
        manager.callTurn.systemDeactivated()
        await manager.callTurn.waitWhileHandingBack()
        #expect(manager.holdsSession)
        manager.endSession()
    }

    @Test("ending another call to accept Ozen's tells captions that one is over", .timeLimit(.minutes(1)))
    func endAndAccept() async throws {
        try await manager.prepareSession(preferredInputUID: nil)
        try manager.openCaptureWithoutEngine()
        await interrupt(.began)
        manager.callTurn.callRings()
        await manager.callTurn.callAnswered().value
        #expect(heard.interruptions == [true])
        manager.callTurn.systemActivated()
        #expect(heard.interruptions == [true, false], "still interrupted, captions wouldn't start for this call")
        manager.stopCapture()
        manager.callTurn.callOver()
        manager.callTurn.systemDeactivated()
        await manager.callTurn.waitWhileHandingBack()
    }

    @Test("a call that gives way to another one leaves captions waiting for its end", .timeLimit(.minutes(1)))
    func anotherCallTakesOver() async throws {
        try await manager.prepareSession(preferredInputUID: nil)
        try manager.openCaptureWithoutEngine()
        manager.isAnotherCallOn = { true }
        manager.callTurn.callRings()
        await manager.callTurn.callAnswered().value
        manager.callTurn.systemActivated()
        manager.callTurn.callOver()
        manager.callTurn.systemDeactivated()
        await manager.callTurn.waitWhileHandingBack()
        #expect(heard.interruptions == [true] && heard.lost == 0)
        #expect(log.all.filter { $0 == "activate" }.count == 1)
        manager.stopCapture()
    }

    @Test("a call answered in another app is reported, whichever way it is heard of", .timeLimit(.minutes(1)), arguments: [true, false])
    func answeredElsewhere(byTheSystem: Bool) async throws {
        try await manager.prepareSession(preferredInputUID: nil)
        try manager.openCaptureWithoutEngine()
        manager.callTurn.callRings()
        manager.isAnotherCallOn = { true }
        if byTheSystem { await interrupt(.began) } else { manager.anotherCallWasAnswered() }
        #expect(heard.interruptions == [true])
        manager.anotherCallWasAnswered()
        manager.callTurn.callOver()
        await manager.callTurn.waitWhileHandingBack()
        #expect(heard.interruptions == [true] && heard.lost == 0 && manager.callTurn.isOzens)
        manager.isAnotherCallOn = { false }
        #expect(await manager.reclaimSessionAfterInterruption(), "and its end brings the microphone back")
        manager.stopCapture()
    }

    @Test("Ozen's own call is not somebody else's")
    func ownCalls() {
        let (own, other) = (UUID(), UUID())
        #expect(!PhoneCallMonitor.isSomebodyElseCalling([(own, false)], own: [own]))
        #expect(PhoneCallMonitor.isSomebodyElseCalling([(own, false), (other, false)], own: [own]))
        #expect(!PhoneCallMonitor.isSomebodyElseCalling([(own, false), (other, true)], own: [own]))
        #expect(PhoneCallMonitor.isSomebodyElseCalling([(other, false)], own: []))
        #expect(PhoneCallMonitor.isSomebodyElseTalking([(own, false, true), (other, false, true)], own: [own]))
        #expect(!PhoneCallMonitor.isSomebodyElseTalking([(own, false, true), (other, false, false)], own: [own]), "it only rings, and may be declined")
        #expect(!PhoneCallMonitor.isSomebodyElseTalking([(other, true, true)], own: []))
    }
}

@MainActor
private func waitFor(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<500 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return condition()
}
#endif
