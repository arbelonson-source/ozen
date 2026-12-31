import Foundation
import Testing
@testable import OzenKit

@MainActor
private func settle() async { for _ in 0..<60 { await Task.yield() } }

@MainActor
struct CallRingerTests {
    private let line = FakeCallLine(state: .off)
    private let screen = FakeCallScreen()
    private let pushes = FakePushes()
    private let microphone = FakeCallMicrophone()
    private let clock = CallWaits()
    private let turn: CallSessionTurn
    private let ringer: CallRinger
    private let switches = Switches()

    private final class Switches {
        var takesCalls = true
        var isAnotherCallOn = false
    }

    init() {
        line.connectsAtOnce = false
        turn = CallSessionTurn(microphone, sleep: clock.sleep)
        ringer = CallRinger(
            line: line, screen: screen, pushes: pushes, turn: turn,
            takesCalls: { [switches] in switches.takesCalls },
            caller: { SystemCaller(number: CallerNumber.forContacts($0.from), text: $0.name) },
            isAnotherCallOn: { [switches] in switches.isAnotherCallOn },
            sleep: clock.sleep
        )
        ringer.settingsChanged()
    }

    private var isClean: Bool {
        screen.shown.isEmpty && !ringer.ringsOnThePhone && turn.isOzens
            && !screen.answers.all.contains { $0.result == .waiting }
    }

    // MARK: - From the push to the captions

    @Test func aPushRingsBeforeAnythingElseAndAcceptConnectsTheCall() async {
        screen.onRing = { [line] in #expect(line.state == .off && line.phase == .idle, "iOS has to hear of the call first") }
        pushes.push("a")
        #expect(screen.shown.values.map(\.number) == ["0501234567"], "a number, so iOS shows the contact's name")
        #expect(pushes.handled == 1)
        #expect(line.state == .ready && line.phase == .ringing(IncomingCall(id: "a", source: .line, from: "0501234567")))
        let answer = screen.accept()
        #expect(line.phase.isBusy && !line.phase.isConnected)
        await settle()
        #expect(answer.result == .waiting, "the screen says it is connecting until it is")
        line.connect()
        await settle()
        #expect(answer.result == .connected)
        #expect(turn.holder == .call)
        line.end(.callerLeft)
        await settle()
        #expect(screen.ends == [.callerLeft] && isClean)
    }

    @Test func aTokenGoesToTheLineOnlyWhileCallsAreOn() {
        #expect(pushes.isRegistered)
        pushes.onToken?("abcd", true)
        #expect(line.device?.pushToken == "abcd" && line.device?.sandbox == true)
        pushes.onToken?(nil, true)
        #expect(line.device != nil && line.device?.pushToken == nil)
        pushes.onToken?("abcd", false)
        switches.takesCalls = false
        ringer.settingsChanged()
        #expect(!pushes.isRegistered && line.device != nil && line.device?.pushToken == nil, "the computer forgets this phone")
        pushes.onToken?("late", false)
        #expect(line.device?.pushToken == nil)
    }

    @Test func callsThatWereNeverOnAskNothingOfAnyone() {
        let pushes = FakePushes()
        let line = FakeCallLine(state: .off)
        let ringer = CallRinger(line: line, screen: FakeCallScreen(), pushes: pushes, turn: turn, takesCalls: { false }, caller: { _ in SystemCaller(number: nil) })
        ringer.settingsChanged()
        #expect(!pushes.isRegistered && line.device == nil && line.state == .off)
    }

    @Test func theMicrophoneIsLetGoBeforeTheAnswerIsFulfilled() async {
        microphone.holdsSession = true
        microphone.microphoneIsWanted = true
        pushes.push("a")
        let answer = screen.accept()
        answer.onConnected = { [microphone] in #expect(microphone.log == ["release", "configure"]) }
        line.connect()
        await settle()
        #expect(answer.result == .connected)
    }

    @Test func aMicrophoneSlowToLetGoDoesNotKeepTheCallerWaiting() async {
        microphone.holdsSession = true
        let gate = AsyncStream<Void>.makeStream()
        microphone.slowRelease = { for await _ in gate.stream { return } }
        pushes.push("a")
        let answer = screen.accept()
        line.connect()
        await settle()
        #expect(answer.result == .waiting)
        await clock.pass(CallRinger.lettingGoLimit)
        #expect(await eventually { answer.result == .connected })
        gate.continuation.yield()
        await settle()
    }

    // MARK: - Every push shows a call

    @Test(arguments: [true, false]) func aPushForACallThatIsOverRingsForNoLongerThanItMust(systemSaysLate: Bool) async {
        pushes.push("a")
        line.end(.callerLeft)
        screen.saysAtOnce = !systemSaysLate
        pushes.push("a")
        screen.unsaid.forEach { $0() }
        #expect(screen.log == ["ring", "end", "ring", "end"] && pushes.handled == 2 && isClean)
        #expect(line.phase.isBusy == false)
        pushes.push("a", mustReport: false)
        #expect(screen.log.count == 4 && pushes.handled == 3, "iOS says when it doesn't insist")
    }

    @Test func aPushWhileCallsAreOffOrWithNoCallInItRingsForNoLongerThanItMust() {
        pushes.push(nil)
        switches.takesCalls = false
        ringer.settingsChanged()
        pushes.push("b")
        #expect(screen.log == ["ring", "end", "ring", "end"] && pushes.handled == 2 && isClean)
        #expect(line.phase == .idle && line.state == .off)
    }

    @Test func theSamePushTwiceRingsOnce() async {
        pushes.push("a")
        pushes.push("a")
        #expect(screen.log == ["ring", "ring"] && screen.shown.count == 1 && pushes.handled == 2)
        let answer = screen.accept()
        pushes.push("a")
        line.connect()
        await settle()
        pushes.push("a")
        #expect(answer.result == .connected && screen.shown.count == 1 && screen.ends.isEmpty)
        line.end(.callerLeft)
        await settle()
        #expect(isClean)
    }

    @Test func aSecondCallerDoesNotDisturbACall() async {
        pushes.push("a")
        screen.accept()
        line.connect()
        await settle()
        pushes.push("b", from: "0529999999")
        #expect(screen.shown.count == 1 && screen.shown.values.first?.number == "0501234567")
        #expect(line.phase.call?.id == "a" && line.phase.isConnected && pushes.handled == 2)
        screen.endCall()
        await settle()
        #expect(line.phase == .ended(IncomingCall(id: "a", source: .line, from: "0501234567"), .hungUp) && isClean)
    }

    /// A push can come late, for a caller who has long given up. Only the
    /// computer knows which call is the one that rings now.
    @Test(arguments: [true, false]) func aPushForAnotherCallNeverTurnsAwayTheOneThatRings(broughtByAPush: Bool) async {
        let real = IncomingCall(id: "b", source: .line, from: "0529999999")
        if broughtByAPush { pushes.push("b", from: real.from) } else {
            line.open()
            line.ring(from: real.from, source: .line, id: "b")
        }
        let before = pushes.handled
        pushes.push("a")
        #expect(pushes.handled == before + 1 && screen.log == ["ring", "ring"], "iOS is shown a call for it all the same")
        #expect(screen.shown.values.map(\.number) == [real.from] && screen.ends.isEmpty && line.phase == .ringing(real))
        let answer = screen.accept()
        line.connect()
        await settle()
        #expect(answer.result == .connected && line.phase.call?.id == "b")
        line.end(.callerLeft)
        await settle()
        #expect(isClean)
    }

    @Test func theNextCallerRingsOnceTheComputerSaysThatTheFirstGaveUp() async {
        pushes.push("a")
        pushes.push("b", from: "0529999999")
        #expect(screen.shown.values.map(\.number) == ["0501234567"])
        line.end(.callerLeft)
        line.ring(from: "0529999999", source: .line, id: "b")
        #expect(screen.shown.values.map(\.number) == ["0529999999"] && screen.ends == [.callerLeft])
        let answer = screen.accept()
        line.connect()
        await settle()
        #expect(answer.result == .connected && line.phase.call?.id == "b")
        line.end(.callerLeft)
        await settle()
        #expect(isClean)
    }

    @Test func aPushThatCrossesTheEndOfTheCallLeavesNothingRinging() async {
        pushes.push("a")
        let id = screen.only
        screen.accept()
        line.connect()
        await settle()
        screen.end(id ?? UUID(), because: .callerLeft)
        pushes.push("b")
        #expect(screen.shown.isEmpty, "the system took it for a new call")
        line.end(.callerLeft)
        await settle()
        #expect(isClean)
    }

    @Test func theLineAndThePushRingOnce() {
        line.open()
        line.ring(from: "0501234567", source: .line, id: "a")
        #expect(screen.shown.count == 1)
        pushes.push("a")
        #expect(screen.shown.count == 1 && screen.log == ["ring", "ring"])
        line.end(.callerLeft)
        #expect(isClean)
    }

    @Test func aCallByLinkRingsInOzenUnlessAPushBroughtIt() {
        line.open()
        line.ring(name: "Dana", id: "a")
        #expect(screen.log.isEmpty && !ringer.ringsOnThePhone)
        #expect(line.phase.call.map(ringer.phoneRings) == false)
        pushes.push("a", from: "", mustReport: false)
        #expect(screen.log.isEmpty && pushes.handled == 1)
        pushes.push("a", from: "")
        #expect(screen.shown.count == 1 && ringer.ringsOnThePhone)
        #expect(line.phase.call.map(ringer.phoneRings) == true, "one ring, not two")
        line.end(.callerLeft)
        #expect(isClean)
        line.ring(name: "Dana", id: "b")
        line.answer()
        line.connect()
        pushes.push("b", from: "")
        #expect(screen.shown.isEmpty && line.phase.isConnected && turn.isOzens, "answered on Ozen's card already")
    }

    // MARK: - How it ends

    @Test(arguments: [
        (CallEndReason.callerLeft, SystemCallEnd.callerLeft), (.noAnswer, .unanswered),
        (.lineLost, .failed), (.answeredElsewhere, .answeredElsewhere),
    ]) func whateverEndsTheCallClosesTheScreen(reason: CallEndReason, shown: SystemCallEnd) async {
        for stage in 0..<3 {
            pushes.push("\(stage)")
            let answer = stage > 0 ? screen.accept() : nil
            if stage > 1 { line.connect() }
            await settle()
            line.end(reason)
            await settle()
            #expect(isClean, "stage \(stage)")
            #expect(answer?.result == [nil, .failed, .connected][stage])
        }
        #expect(screen.ends == [shown, shown, shown])
    }

    @Test func declineAndHangUpOnThePhonesScreenReachTheCaller() async {
        pushes.push("a")
        screen.endCall()
        #expect(line.phase.isEnded(.declined) && isClean)
        pushes.push("b")
        screen.accept()
        screen.endCall()
        await settle()
        #expect(line.phase.isEnded(.hungUp) && isClean)
        #expect(screen.ends.isEmpty && screen.asked.isEmpty, "the system knows")
    }

    @Test(arguments: [true, false]) func whatIsDoneInOzenShowsOnThePhonesScreen(systemRefuses: Bool) async {
        pushes.push("a")
        screen.refusesRequests = systemRefuses
        line.answer()
        await settle()
        #expect(screen.shown.isEmpty == systemRefuses, "it must not ring on during the call")
        line.connect()
        await settle()
        #expect(line.phase.isConnected && !screen.answers.all.contains { $0.result != .connected })
        line.hangUp()
        await settle()
        #expect(isClean)
        pushes.push("b")
        line.decline()
        #expect(isClean)
    }

    @Test func aRingNobodyAnswersStopsWithoutTheComputer() async {
        pushes.push("a")
        await clock.pass(CallRinger.ringLimit)
        #expect(await eventually { screen.ends == [.unanswered] && isClean && !line.phase.isBusy })
    }

    @Test func anAnsweredCallIsNotCutByTheRingLimit() async {
        pushes.push("a")
        await settle()
        screen.accept()
        line.connect()
        await settle()
        clock.end()
        await settle()
        #expect(line.phase.isConnected && screen.shown.count == 1)
    }

    @Test func aCallTheComputerStillThinksIsRingingDoesNotRingAgain() {
        pushes.push("a")
        screen.endCall()
        line.clearEnded()
        line.ring(from: "0501234567", source: .line, id: "a")
        #expect(screen.log == ["ring"] && !line.phase.isBusy)
    }

    /// The computer goes on ringing for the caller, and says so again once
    /// the connection is back. A push that comes twice doesn't say that: the
    /// line knows the call as ended until the computer does.
    @Test(arguments: [false, true]) func aCallWhoseConnectionBrokeBeforeItConnectedRingsAgain(accepted: Bool) async {
        pushes.push("a")
        if accepted { screen.accept() }
        line.end(.lineLost)
        await settle()
        #expect(screen.ends == [.failed] && isClean)
        pushes.push("a")
        #expect(isClean && pushes.handled == 2)
        line.ring(from: "0501234567", source: .line, id: "a")
        #expect(screen.shown.count == 1 && line.phase.isBusy, "turned away, the caller would hear that nobody wants the call")
        let answer = screen.accept()
        line.connect()
        await settle()
        #expect(answer.result == .connected)
        line.end(.lineLost)
        await settle()
        line.ring(from: "0501234567", source: .line, id: "a")
        #expect(isClean && !line.phase.isBusy, "that one was over")
    }

    @Test func theSystemGivingUpEndsTheCall() async {
        pushes.push("a")
        let answer = screen.accept()
        ringer.systemStoppedWaiting(screen.only ?? UUID())
        await settle()
        #expect(answer.result == .waiting, "Apple: neither fulfil nor fail an action that timed out")
        #expect(!line.phase.isBusy && screen.shown.isEmpty && turn.isOzens)
    }

    @Test func theSystemDroppingAllCallsEndsTheCall() async {
        pushes.push("a")
        screen.accept()
        line.connect()
        await settle()
        ringer.systemReset()
        await settle()
        #expect(!line.phase.isBusy && turn.isOzens && !ringer.ringsOnThePhone)
    }

    @Test func anAnswerToACallThatIsGoneFails() {
        #expect(screen.accept().result == .failed)
        #expect(line.phase == .idle)
    }

    @Test func aCallTheLineCannotTakeDoesNotRingOn() {
        line.open()
        line.ring(name: "Dana", id: "link")
        line.answer()
        line.connect()
        pushes.push("a")
        #expect(pushes.handled == 1 && screen.log == ["ring", "end"] && isClean && line.phase.call?.id == "link")
        line.end(.callerLeft)
        line.ring(from: "0501234567", source: .line, id: "a")
        #expect(screen.shown.count == 1, "it was the real one, and the computer says so now")
    }

    /// `CallCaptions` turns Ozen's call away then, whether it rang already
    /// or a push brings it. Apple wants the push shown all the same.
    @Test(arguments: [true, false]) func aCallInAnotherAppEndsTheRingAndLeavesItMissed(rangFirst: Bool) async {
        if rangFirst { pushes.push("a") }
        switches.isAnotherCallOn = true
        let next = line.onPhaseChange
        line.onPhaseChange = { [line] phase in
            next?(phase)
            if case .ringing = phase { line.decline() }
        }
        if rangFirst { line.decline() } else { pushes.push("a") }
        await settle()
        #expect(pushes.handled == 1 && screen.log == ["ring", "end"] && screen.ends == [.unanswered])
        #expect(screen.asked.isEmpty && isClean)
        switches.isAnotherCallOn = false
        line.onPhaseChange = next
        pushes.push("b")
        #expect(screen.shown.count == 1, "the next one rings again")
        screen.endCall()
        #expect(isClean)
    }

    /// Ozen was started during that call, or didn't record when it was
    /// answered: then no interruption ever said so.
    @Test func nothingRingsDuringACallInAnotherAppThatNobodyReported() {
        switches.isAnotherCallOn = true
        line.open()
        line.ring(from: "0501234567", source: .line, id: "a")
        line.ring(name: "Dana", id: "link")
        #expect(!line.phase.isBusy && screen.log.isEmpty)
        pushes.push("b")
        #expect(!line.phase.isBusy && screen.log == ["ring", "end"] && screen.ends == [.unanswered] && pushes.handled == 1)
        switches.isAnotherCallOn = false
        line.ring(from: "0501234567", source: .line, id: "c")
        #expect(screen.shown.count == 1)
        screen.endCall()
    }

    @Test(arguments: [true, false]) func aCallAnsweredInAnotherAppEndsOzensWithoutAnInterruption(connected: Bool) async {
        line.open()
        line.ring(name: "Dana", id: "link")
        if connected {
            line.answer()
            line.connect()
        }
        switches.isAnotherCallOn = true
        ringer.anotherCallWasAnswered()
        #expect(!line.phase.isBusy && isClean)
    }

    // MARK: - The system says no

    @Test func aFocusSilencesOzenAsItDoesAnyCall() async {
        screen.refusal = .silenced
        pushes.push("a")
        #expect(pushes.handled == 1 && !ringer.ringsOnThePhone && ringer.unshownCall == nil)
        #expect(line.phase.isBusy, "the caller hears it ring")
        #expect(line.phase.call.map(ringer.phoneRings) == true, "and Ozen doesn't ring instead")
        line.ring(name: "", from: "0501234567", source: .line, id: "a")
        #expect(screen.log == ["ring"])
        line.end(.noAnswer)
        #expect(isClean)
    }

    @Test(arguments: [SystemCallRefusal.silenced, .unavailable], [true, false])
    func aCallThePhoneDoesNotShowEndsTooAndLetsTheNextOneRing(refusal: SystemCallRefusal, systemSaysAtOnce: Bool) async {
        screen.refusal = refusal
        screen.saysAtOnce = systemSaysAtOnce
        pushes.push("a")
        screen.unsaid.forEach { $0() }
        #expect(line.phase.isBusy)
        await clock.pass(CallRinger.ringLimit)
        #expect(await eventually { !line.phase.isBusy }, "nobody else would end it with the computer gone")
        screen.refusal = nil
        screen.saysAtOnce = true
        pushes.push("b")
        #expect(screen.shown.count == 1 && line.phase.call?.id == "b")
        line.end(.callerLeft)
        #expect(isClean)
    }

    /// CallKit answers a moment later, and nothing says it always will.
    @Test(arguments: [true, false]) func aBlockedCallerIsTurnedAway(systemSaysAtOnce: Bool) {
        screen.refusal = .blocked
        screen.saysAtOnce = systemSaysAtOnce
        pushes.push("a")
        screen.unsaid.forEach { $0() }
        #expect(pushes.handled == 1)
        #expect(!line.phase.isBusy && isClean)
    }

    @Test func aCallThePhoneCannotShowIsLeftForOzenToSay() {
        screen.refusal = .unavailable
        var told = 0
        ringer.onUnshown = { told += 1 }
        pushes.push("a")
        #expect(ringer.unshownCall?.id == "a" && line.phase.isBusy && !ringer.ringsOnThePhone)
        #expect(told == 1 && line.phase.call.map(ringer.phoneRings) == false)
        line.end(.callerLeft)
        #expect(ringer.unshownCall == nil && isClean)
    }

    // MARK: - Mute, and who is calling

    @Test func muteIsTheSameInOzenAndOnThePhonesScreen() async {
        pushes.push("a")
        screen.accept()
        line.connect()
        await settle()
        let id = screen.only ?? UUID()
        ringer.systemMuted(id, true)
        await settle()
        #expect(line.isMuted && screen.asked.isEmpty)
        line.isMuted = false
        await settle()
        #expect(screen.asked == [.mute(id, false)])
        line.isMuted = true
        await settle()
        #expect(screen.asked == [.mute(id, false), .mute(id, true)] && line.isMuted)
    }

    /// Whoever sees "muted" on the iPhone's call screen has to be sure of it.
    @Test func theMicrophoneOpensOnlyOnceTheIPhoneAgrees() async {
        pushes.push("a")
        screen.accept()
        line.connect()
        await settle()
        ringer.systemMuted(screen.only ?? UUID(), true)
        screen.holdsRequests = true
        #expect(ringer.mute(false) && line.isMuted, "not before")
        screen.refusesRequests = true
        screen.heldRequests.removeFirst()()
        await settle()
        #expect(line.isMuted, "it still shows mute")
        screen.refusesRequests = false
        #expect(ringer.mute(false) && line.isMuted)
        screen.heldRequests.removeFirst()()
        #expect(!line.isMuted)

        #expect(ringer.mute(true) && line.isMuted, "closing it waits for nobody")
        screen.refusesRequests = true
        screen.heldRequests.removeFirst()()
        #expect(!line.isMuted, "the iPhone shows an open microphone, and so does Ozen")
        await settle()
        #expect(screen.asked.count == 3 && screen.heldRequests.isEmpty)
        line.end(.callerLeft)
        #expect(!ringer.mute(true), "no call there: Ozen does it alone")
    }

    @Test func aMicrophoneSomebodyElseOpensIsClosedUntilTheIPhoneAgrees() async {
        pushes.push("a")
        screen.accept()
        line.connect()
        await settle()
        ringer.systemMuted(screen.only ?? UUID(), true)
        await settle()
        screen.refusesRequests = true
        line.isMuted = false
        await settle()
        #expect(line.isMuted)
    }

    @Test func aMuteBeforeTheCallConnectsStays() async {
        pushes.push("a")
        screen.accept()
        ringer.systemMuted(screen.only ?? UUID(), true)
        line.connect()
        await settle()
        #expect(line.isMuted && line.phase.isConnected && !line.sendsMicrophone && screen.asked.isEmpty)
        screen.endCall()
        await settle()
        pushes.push("b")
        #expect(!line.isMuted, "the next call begins with an open microphone")
    }

    @Test func aCallerTheLineKnowsBetterIsCorrected() {
        pushes.push("a", from: "")
        #expect(screen.shown.values.first == SystemCaller(number: nil))
        line.onPhaseChange?(.ringing(IncomingCall(id: "a", source: .line, from: "0501234567")))
        #expect(screen.shown.values.first == SystemCaller(number: "0501234567") && screen.log == ["ring", "update"])
        line.onPhaseChange?(.ringing(IncomingCall(id: "a", source: .line, from: "0501234567")))
        #expect(screen.log == ["ring", "update"])
    }

    @Test func aPayloadIsReadWithCare() {
        #expect(CallPush(payload: ["call": "a", "from": "050"]) == CallPush(call: "a", from: "050"))
        #expect(CallPush(payload: ["call": "a", "from": 5, "aps": [:]]) == CallPush(call: "a"))
        #expect(CallPush(payload: ["call": String(repeating: "x", count: 101)]).call == nil)
        #expect(CallPush(payload: ["call": ""]).call == nil)
        #expect(CallPush(payload: [:]) == CallPush(call: nil))
    }

    @Test(arguments: [
        ("0501234567", "0501234567"), ("050-123 4567", "0501234567"), ("+972501234567", "+972501234567"),
        ("972501234567", "+972501234567"), ("97231234567", "+97231234567"), ("00972501234567", "+972501234567"),
        ("+1 (212) 555-0100", "+12125550100"), ("100", "100"), ("*2700", "2700"),
        ("", nil), ("anonymous", nil), ("Unavailable", nil), ("000000", nil), ("+", nil), (nil, nil),
        ("+0000000000", nil), ("00000000000000", nil), ("+972000000000", nil), ("0000000000", nil),
    ] as [(String?, String?)]) func aNumberIsWrittenTheWayContactsAre(from: String?, expected: String?) {
        #expect(CallerNumber.forContacts(from) == expected)
    }
}

private extension CallPhase {
    func isEnded(_ reason: CallEndReason) -> Bool {
        if case .ended(_, reason) = self { true } else { false }
    }
}
