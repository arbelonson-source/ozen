import Foundation
import Testing
@testable import OzenKit

/// A phone with one audio session, as `CallSessionTurn` sees it.
@MainActor
private final class FakePhone: CallSessionHardware {
    enum Owner { case nobody, ozen, system, anotherCall }

    var session = Owner.nobody
    var isConfigured = false
    var isPrepared = false
    var microphoneIsWanted = false
    var engineRuns = false
    var activationWorks = true
    var activations = 0
    var releases: [Bool] = []
    var told: [String] = []
    /// A test holds the release or the activation here.
    var slowRelease: (@MainActor () async -> Void)?
    var slowActivation: (@MainActor () async -> Void)?

    var holdsSession: Bool { session == .ozen }
    var sessionIsTaken: Bool { session == .anotherCall }

    func configureSession() { isConfigured = true }
    func acquireSession() async -> Bool {
        activations += 1
        await slowActivation?()
        guard activationWorks, session != .anotherCall else { return false }
        if session == .nobody { session = .ozen }
        return true
    }
    func releaseSession(othersMayPlay: Bool) async {
        await slowRelease?()
        releases.append(othersMayPlay)
        if session != .anotherCall { session = .nobody }
        engineRuns = false
    }
    func stopEngine() { engineRuns = false }
    func startEngine() { if microphoneIsWanted { engineRuns = session == .ozen || session == .system } }
    func interruptionIsOver() { told.append("over") }
    func interruptionWentOn() { told.append("went on") }
    func microphoneIsLost() { told.append("lost") }

    func record() {
        session = .ozen
        microphoneIsWanted = true
        engineRuns = true
    }
}

@MainActor
private func settle(_ turns: Int = 40) async { for _ in 0..<turns { await Task.yield() } }

@MainActor
struct CallSessionTurnTests {
    private let phone = FakePhone()
    private let waits = CallWaits()
    private let turn: CallSessionTurn

    init() {
        turn = CallSessionTurn(phone, sleep: waits.sleep)
    }

    @Test func aCallTakesTheMicrophoneFromRunningCaptionsAndGivesItBack() async {
        phone.record()
        turn.callRings()
        #expect(phone.engineRuns, "the room is heard for as long as iOS lets it")
        await turn.callAnswered().value
        #expect(phone.session == .nobody, "Ozen's own session would be in the system's way")
        #expect(phone.releases == [false], "music that was paused for captions must not start in the call")
        #expect(phone.isConfigured && !phone.engineRuns && turn.isSettling)
        turn.callConnected()
        phone.session = .system
        turn.systemActivated()
        #expect(phone.engineRuns && !turn.isSettling)
        turn.callOver()
        #expect(!phone.engineRuns && phone.activations == 0, "the system still holds it")
        phone.session = .nobody
        turn.systemDeactivated()
        await settle()
        #expect(turn.isOzens && phone.session == .ozen && phone.engineRuns)
        #expect(!phone.told.contains("lost"))
    }

    @Test func aCallLeavesASilentPhoneSilent() async {
        turn.callRings()
        await turn.callAnswered().value
        turn.callConnected()
        phone.microphoneIsWanted = true
        phone.session = .system
        turn.systemActivated()
        #expect(phone.engineRuns, "captions asked for the microphone during the call")
        phone.microphoneIsWanted = false
        turn.callOver()
        phone.session = .nobody
        turn.systemDeactivated()
        await settle()
        #expect(turn.isOzens && phone.session == .nobody && !phone.engineRuns)
        #expect(phone.activations == 0)
        #expect(phone.releases == [true], "paused music carries on")
    }

    @Test func aDeclinedCallThatCutNothingChangesNothing() async {
        phone.record()
        turn.callRings()
        turn.callOver()
        await settle()
        #expect(turn.isOzens && phone.engineRuns && phone.activations == 0 && phone.releases.isEmpty)
    }

    @Test func captionsPausedWhileItRingsLetPausedMusicCarryOn() async {
        phone.record()
        turn.callRings()
        (phone.microphoneIsWanted, phone.engineRuns) = (false, false)
        turn.callOver()
        await settle()
        #expect(turn.isOzens && phone.session == .nobody && phone.releases == [true])
    }

    @Test func theMicrophoneComesBackAfterARingtoneCutItOff() async {
        phone.record()
        turn.callRings()
        phone.session = .nobody
        phone.engineRuns = false
        #expect(turn.interruptionBegan(), "not another phone call: that would end this one")
        #expect(turn.isSettling)
        turn.callOver()
        await settle()
        #expect(turn.isOzens && phone.session == .ozen && phone.engineRuns)
        #expect(turn.interruptionEnded(), "iOS says so late, about its own ringtone")
        #expect(!turn.interruptionEnded(), "the next one is somebody else's")
    }

    @Test func aRealInterruptionIsNotTheCalls() {
        #expect(!turn.interruptionBegan())
        #expect(!turn.interruptionEnded())
    }

    @Test func ozenHelpsItselfWhenTheSystemNeverGivesTheSession() async {
        phone.record()
        turn.callRings()
        await turn.callAnswered().value
        turn.callConnected()
        await settle()
        #expect(phone.activations == 0)
        await waits.pass(CallSessionTurn.systemLimit)
        #expect(await eventually { phone.activations == 1 && phone.engineRuns && !turn.isSettling })
        turn.callOver()
        await settle()
        #expect(turn.isOzens && phone.session == .ozen && phone.engineRuns)
    }

    /// The caller's captions still help, so the call goes on.
    @Test func aCallWithoutItsMicrophoneAsksForItAgainAndAgain() async {
        phone.record()
        turn.callRings()
        await turn.callAnswered().value
        phone.activationWorks = false
        turn.callConnected()
        await waits.pass(CallSessionTurn.systemLimit)
        for (tries, pause) in [1, 2, 4, 8, 10, 10, 10].enumerated() {
            #expect(await eventually { phone.activations == tries + 1 && waits.asked == [.seconds(pause)] }, "\(tries)")
            #expect(!turn.isSettling && turn.holder == .call, "its silence is a fault now, and has to be told")
            await waits.pass(.seconds(pause))
        }
        #expect(await eventually { waits.asked == [.seconds(10)] })
        phone.activationWorks = true
        await waits.pass(.seconds(10))
        #expect(await eventually { phone.engineRuns && waits.asked.isEmpty })
        turn.callOver()
        await settle()
        #expect(turn.isOzens && phone.session == .ozen && phone.engineRuns)
    }

    @Test(arguments: [true, false]) func aCallWithoutItsMicrophoneStopsAskingOnceItHasItOrIsOver(systemGivesIt: Bool) async {
        turn.callRings()
        await turn.callAnswered().value
        phone.microphoneIsWanted = true
        phone.activationWorks = false
        turn.callConnected()
        await waits.pass(CallSessionTurn.systemLimit)
        #expect(await eventually { waits.asked == [.seconds(1)] })
        phone.microphoneIsWanted = systemGivesIt
        if systemGivesIt {
            phone.session = .system
            turn.systemActivated()
            #expect(phone.engineRuns)
        } else {
            turn.callOver()
        }
        await settle()
        #expect(waits.asked.isEmpty && phone.activations == 1 && !turn.isSettling)
    }

    @Test func anInterruptionWhoseEndNobodyReportsDoesNotKeepTheMicrophone() async {
        phone.record()
        turn.callRings()
        await turn.callAnswered().value
        phone.session = .system
        turn.systemActivated()
        (phone.session, phone.engineRuns) = (.nobody, false)
        #expect(turn.interruptionBegan())
        await waits.pass(CallSessionTurn.interruptionLimit)
        #expect(await eventually { phone.activations == 1 && phone.engineRuns })
    }

    @Test func ozenTakesTheMicrophoneBackWhenTheSystemNeverSaysItLetGo() async {
        phone.record()
        turn.callRings()
        await turn.callAnswered().value
        phone.session = .system
        turn.systemActivated()
        turn.callOver()
        await settle()
        #expect(phone.activations == 0)
        phone.session = .nobody
        await waits.pass(CallSessionTurn.systemLimit)
        #expect(await eventually { turn.isOzens && phone.session == .ozen && phone.engineRuns })
    }

    @Test func aSessionGivenWhileOzenLetsGoIsNotLost() async {
        phone.record()
        let gate = AsyncStream<Void>.makeStream()
        phone.slowRelease = { for await _ in gate.stream { return } }
        turn.callRings()
        let lettingGo = turn.callAnswered()
        await settle()
        phone.session = .system
        turn.systemActivated()
        #expect(!phone.engineRuns)
        gate.continuation.yield()
        await lettingGo.value
        #expect(phone.session != .nobody && phone.engineRuns, "the late release switched the call's session off")
    }

    @Test func aCallThatEndsWhileAnotherHasTheMicrophoneWaitsForThatOne() async {
        phone.record()
        turn.callRings()
        await turn.callAnswered().value
        phone.session = .system
        turn.systemActivated()
        phone.session = .anotherCall
        turn.callOver()
        turn.systemDeactivated()
        await settle()
        #expect(turn.isOzens && phone.told.last == "went on")
        #expect(!phone.told.contains("lost"))
    }

    @Test(arguments: [true, false]) func aCallAnsweredInAnotherAppWhileOzensRingsIsReportedAsOne(systemSaysFirst: Bool) async {
        phone.record()
        turn.callRings()
        phone.session = .anotherCall
        if systemSaysFirst { #expect(!turn.interruptionBegan(), "captions have to hear of this one") } else { turn.anotherCallTookOver() }
        #expect(turn.isSettling)
        turn.callOver()
        await settle()
        #expect(turn.isOzens && phone.told == ["went on"] && phone.activations == 0)
        #expect(!turn.interruptionEnded(), "its end is the captions' to hear")
    }

    @Test func aMicrophoneThatNeverComesBackIsReportedLost() async {
        phone.record()
        turn.callRings()
        await turn.callAnswered().value
        phone.session = .system
        turn.systemActivated()
        phone.activationWorks = false
        turn.callOver()
        phone.session = .nobody
        turn.systemDeactivated()
        await settle()
        #expect(turn.isOzens && phone.told.last == "lost")
    }

    @Test func aSecondCallRightAfterTheFirstStillGetsTheSystemsSession() async {
        phone.record()
        let gate = AsyncStream<Void>.makeStream()
        turn.callRings()
        await turn.callAnswered().value
        phone.session = .system
        turn.systemActivated()
        phone.slowActivation = { for await _ in gate.stream { return } }
        turn.callOver()
        phone.session = .nobody
        turn.systemDeactivated()
        await settle()
        turn.callRings()
        gate.continuation.yield()
        await settle()
        phone.slowActivation = nil
        #expect(turn.holder == .ringing && phone.engineRuns)
        await turn.callAnswered().value
        #expect(phone.session == .nobody)
        phone.session = .system
        turn.systemActivated()
        #expect(phone.engineRuns)
        turn.callOver()
        phone.session = .nobody
        turn.systemDeactivated()
        await settle()
        #expect(turn.isOzens && phone.session == .ozen && phone.engineRuns)
    }

    @Test(arguments: [true, false]) func anActivationUnderWayWhenTheCallCameIsLetGoOf(answeredFirst: Bool) async {
        turn.callRings()
        phone.microphoneIsWanted = true
        if answeredFirst { await turn.callAnswered().value }
        phone.session = .ozen
        await turn.activatedLate()
        if !answeredFirst { await turn.callAnswered().value }
        #expect(phone.session == .nobody && !phone.engineRuns)
        phone.session = .system
        turn.systemActivated()
        #expect(phone.engineRuns)
    }

    private enum Step: CaseIterable { case answered, connected, given, taken, cut, cutOver, over }

    private static func orders(_ steps: [Step]) -> [[Step]] {
        guard steps.count > 1 else { return [steps] }
        return steps.indices.flatMap { index in
            var rest = steps
            let first = rest.remove(at: index)
            return orders(rest).map { [first] + $0 }
        }
    }

    private static let possibleOrders = orders(Step.allCases).filter { order in
        func place(_ step: Step) -> Int { order.firstIndex(of: step) ?? 0 }
        return place(.answered) < place(.connected) && place(.cut) < place(.cutOver)
    }

    /// Everything that can happen to a ringing call, in every order it can
    /// happen in, with captions running before it and without: 2,520 calls.
    /// Whatever the order, the phone ends up as it was.
    @Test(arguments: [true, false]) func everyOrderOfEventsEndsAsItBegan(wasRecording: Bool) async {
        for order in Self.possibleOrders {
            let phone = FakePhone()
            let waits = CallWaits()
            let turn = CallSessionTurn(phone, sleep: waits.sleep)
            if wasRecording { phone.record() }
            turn.callRings()
            var isOver = false
            for step in order {
                switch step {
                case .answered: turn.callAnswered()
                case .connected:
                    if !isOver { phone.microphoneIsWanted = true }
                    turn.callConnected()
                case .given:
                    phone.session = .system
                    turn.systemActivated()
                case .taken:
                    if phone.session == .system { (phone.session, phone.engineRuns) = (.nobody, false) }
                    turn.systemDeactivated()
                case .cut where !isOver:
                    (phone.session, phone.engineRuns) = (.nobody, false)
                    _ = turn.interruptionBegan()
                case .cut: break
                case .cutOver: _ = turn.interruptionEnded()
                case .over:
                    isOver = true
                    phone.microphoneIsWanted = wasRecording
                    turn.callOver()
                }
                await settle(12)
                if phone.engineRuns { #expect(phone.session != .nobody, "\(order)") }
            }
            waits.end()
            await settle(12)
            if phone.session == .system { (phone.session, phone.engineRuns) = (.nobody, false) }
            turn.systemDeactivated()
            let session = wasRecording ? FakePhone.Owner.ozen : .nobody
            #expect(await eventually { turn.isOzens && phone.engineRuns == wasRecording && phone.session == session }, "\(order)")
            #expect(!phone.told.contains("lost"), "\(order)")
            guard phone.engineRuns == wasRecording, turn.isOzens else { return }
        }
    }
}
