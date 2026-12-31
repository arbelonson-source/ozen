import Foundation
import Observation

/// Makes a call ring the way every call does, on the iPhone's own screen,
/// and keeps that screen and `CallLine` saying the same thing until both
/// are done.
///
/// A push wakes Ozen, perhaps from closed. The system hears of the call
/// first, before anything that could take time or fail, because iOS ends an
/// app whose push brings no call and after a few stops sending it any.
/// Only then does the line open. Nothing here waits for a screen, captions
/// or the network.
///
/// Built after `CallCaptions`, whose place as the line's listener it
/// shares. It hears of each change first: the microphone has to be on its
/// way to the call before the captions ask for it.
@MainActor
@Observable
public final class CallRinger: SystemCallListener {
    /// The home computer lets a call ring for 45 seconds. Longer than that,
    /// nobody is there any more and the computer can't say so.
    static let ringLimit = Duration.seconds(50)
    /// How long letting go of the microphone may hold up an answered call.
    static let lettingGoLimit = Duration.seconds(2)
    private static let rememberedCalls = 20

    private struct Ringing {
        let call: String
        let screen: UUID
        var caller: SystemCaller
        var isAnswered = false
        var isConnected = false
        /// Told to the system once the call connects.
        var answer: (any SystemCallAnswer)?
        var lettingGo: Task<Void, Never>?
        var isMuted = false
        /// The person or the system ended it there: nothing to tell it.
        var endedThere = false
        var rangOut = false
    }

    /// A call is on the iPhone's own call screen, so Ozen shows no card of
    /// its own for it and doesn't buzz or notify.
    public private(set) var ringsOnThePhone = false
    /// A call the phone couldn't show, for as long as it rings: Ozen has to
    /// say it in its own way, or nobody would. Nil in a Focus, where no call
    /// rings.
    public private(set) var unshownCall: IncomingCall?
    /// `unshownCall` was just set.
    @ObservationIgnored public var onUnshown: (@MainActor () -> Void)?
    /// Every call Ozen put on the phone's screen. `PhoneCallMonitor` must
    /// not take one of them for somebody else's call.
    @ObservationIgnored public private(set) var screenCalls: Set<UUID> = []

    @ObservationIgnored private let line: any CallLine
    @ObservationIgnored private let screen: any SystemCallScreen
    @ObservationIgnored private let pushes: any CallPushes
    @ObservationIgnored private let turn: CallSessionTurn
    @ObservationIgnored private let takesCalls: @MainActor () -> Bool
    @ObservationIgnored private let caller: @MainActor (IncomingCall) -> SystemCaller
    @ObservationIgnored private let isAnotherCallOn: @MainActor () -> Bool
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var current: Ringing? {
        didSet { if ringsOnThePhone != (current != nil) { ringsOnThePhone = current != nil } }
    }
    @ObservationIgnored private var over: [String] = []
    /// The system turned this one away. It rings on for the caller.
    @ObservationIgnored private var refusedCall: String?
    public private(set) var isRegistered = false
    private var pushToken: String?
    @ObservationIgnored private var ringTimer: Task<Void, Never>?
    @ObservationIgnored private var isAskingToMute = false

    /// `caller` says how a call reads on the phone's screen. A name typed by
    /// a link's caller must say that it was typed.
    public init(
        line: any CallLine,
        screen: any SystemCallScreen,
        pushes: any CallPushes,
        turn: CallSessionTurn,
        takesCalls: @escaping @MainActor () -> Bool,
        caller: @escaping @MainActor (IncomingCall) -> SystemCaller,
        isAnotherCallOn: @escaping @MainActor () -> Bool = { false },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.line = line
        self.screen = screen
        self.pushes = pushes
        self.turn = turn
        self.takesCalls = takesCalls
        self.caller = caller
        self.isAnotherCallOn = isAnotherCallOn
        self.sleep = sleep
        screen.listener = self
        pushes.onToken = { [weak self] token, sandbox in self?.tokenChanged(token, sandbox: sandbox) }
        pushes.onPush = { [weak self] push, mustReport, handled in
            guard let self else { return handled() }
            self.pushArrived(push, mustReport: mustReport, handled: handled)
        }
        // Asked at every ring, not remembered: a call that was on before
        // Ozen started, or that took no microphone from it, was never
        // reported as an interruption.
        let mayRing = line.mayRing
        line.mayRing = { !isAnotherCallOn() && mayRing($0) }
        let next = line.onPhaseChange
        line.onPhaseChange = { [weak self] phase in
            self?.changed(to: phase)
            next?(phase)
        }
        watchMute()
    }

    /// Call at launch, before anything else can wait, and before
    /// `CallCaptions.settingsChanged()` at every change: the line has to
    /// tell the computer to forget this phone before it closes.
    public func settingsChanged() {
        guard takesCalls() != isRegistered else { return }
        isRegistered.toggle()
        if isRegistered {
            pushes.start()
        } else {
            pushes.stop()
            pushToken = nil
            line.registerDevice(pushToken: nil, sandbox: false)
        }
    }

    private func tokenChanged(_ token: String?, sandbox: Bool) {
        guard isRegistered else { return }
        pushToken = token
        line.registerDevice(pushToken: token, sandbox: sandbox)
    }

    /// A call rings on this iPhone even with Ozen closed: calls are on,
    /// Apple gave the phone an address, and the home computer has it, which
    /// it gets right after it is ready. False while any of it isn't known.
    public var canBeWoken: Bool { isRegistered && pushToken != nil && line.state == .ready }

    /// The iPhone's own screen has this call, or had its chance to: a Focus
    /// silences Ozen too. A call by link rings there only when a push
    /// brought it.
    public func phoneRings(for call: IncomingCall) -> Bool {
        guard unshownCall?.id != call.id else { return false }
        return call.source == .line || (ringsOnThePhone && current?.call == call.id) || refusedCall == call.id
    }

    // MARK: - Ringing

    private func pushArrived(_ push: CallPush, mustReport: Bool, handled: @escaping @MainActor () -> Void) {
        let isAnother = takesCalls() && push.call.map { $0 != line.phase.call?.id && isStillToAnswer($0) } == true
        // The computer has one call at a time, and only it knows which. This
        // push may be late, for a caller who gave up long ago, so it never
        // turns away the call there is. If that one is the one that is gone,
        // the connection that would have said so is dead: asked now, the
        // line notices, connects again and hears what rings. Not during a
        // call: a slow answer would cost it.
        if isAnother, case .ringing = line.phase { line.open() }
        if let current {
            // The same push again, or one that crossed with the line's own
            // ring, or another call's. Reported under the id of the call on
            // the screen it disturbs nobody: the system refuses it, or that
            // call ended this instant and the new one is ended too (Apple
            // Developer Forums, thread 764376).
            guard mustReport else { return handled() }
            screen.ring(current.screen, from: current.caller) { [screen] refusal in
                if refusal == nil { screen.end(current.screen, because: .callerLeft) }
                handled()
            }
            return
        }
        guard takesCalls(), let id = push.call, isStillToAnswer(id), !(isAnother && line.phase.isBusy) else {
            // Over already, answered in Ozen, turned off, not understood, or
            // the line has another call, one that doesn't ring here. iOS
            // still wants to see a call, so there is one, for no longer than
            // it takes.
            guard mustReport else { return handled() }
            let screenCall = newScreenCall()
            screen.ring(screenCall, from: SystemCaller(number: CallerNumber.forContacts(push.from))) { [screen] refusal in
                if refusal == nil { screen.end(screenCall, because: .callerLeft) }
                handled()
            }
            return
        }
        // A call by link that rings on Ozen's own card, in front of the person.
        if !mustReport, line.phase.call?.id == id { return handled() }
        let call = IncomingCall(id: id, source: .line, from: push.from.flatMap { $0.isEmpty ? nil : $0 })
        ring(call, handled: handled)
        line.open(for: call)
        // Blocked: the computer has to hear that nobody will answer.
        if over.contains(id) { line.decline() }
    }

    private func isStillToAnswer(_ id: String) -> Bool {
        guard !over.contains(id) else { return false }
        guard line.phase.call?.id == id else { return true }
        if case .ringing = line.phase { return true } else { return false }
    }

    private func ring(_ call: IncomingCall, handled: @escaping @MainActor () -> Void = {}) {
        let screenCall = newScreenCall()
        (refusedCall, unshownCall) = (nil, nil)
        let caller = caller(call)
        current = Ringing(call: call.id, screen: screenCall, caller: caller)
        screen.ring(screenCall, from: caller) { [weak self] refusal in
            if let refusal { self?.refused(screenCall, call, refusal) }
            handled()
        }
        // Also for a call the system turned away, which rings on for the
        // caller: without an end it would keep every later one out.
        ringTimer?.cancel()
        ringTimer = Task { [weak self, sleep] in
            guard (try? await sleep(Self.ringLimit)) != nil, !Task.isCancelled else { return }
            self?.rangTooLong(call.id)
        }
        if current?.screen == screenCall { turn.callRings() }
    }

    private func newScreenCall() -> UUID {
        let id = UUID()
        screenCalls.insert(id)
        return id
    }

    private func refused(_ screenCall: UUID, _ call: IncomingCall, _ refusal: SystemCallRefusal) {
        guard current?.screen == screenCall, refusal != .alreadyThere else { return }
        refusedCall = call.id
        if refusal == .unavailable { unshownCall = call }
        defer { if refusal == .unavailable { onUnshown?() } }
        // The caller hears it ring on, as with any phone in a Focus. A
        // blocked caller doesn't get to try.
        letGoOfScreen()
        guard refusal == .blocked else { return }
        remember(call.id)
        line.decline()
    }

    private func rangTooLong(_ call: String) {
        if let current, current.call != call || current.isAnswered { return }
        current?.rangOut = true
        remember(call)
        if case .ringing(let ringing) = line.phase, ringing.id == call { line.decline() }
        if current != nil { leave(because: .unanswered) }
    }

    // MARK: - The line

    private func changed(to phase: CallPhase) {
        if let unshownCall, phase.call?.id != unshownCall.id || !phase.isBusy || phase.isConnected { self.unshownCall = nil }
        switch phase {
        case .idle:
            if current != nil { leave(because: .callerLeft) }
        case .ringing(let call):
            if let known = current, known.call == call.id {
                let caller = caller(call)
                guard caller != known.caller else { return }
                current?.caller = caller
                screen.update(known.screen, from: caller)
            } else if over.contains(call.id) {
                line.decline()
            } else if call.source == .line, call.id != refusedCall {
                if current != nil { leave(because: .callerLeft) }
                ring(call)
            }
        case .connecting(let call):
            ringTimer?.cancel()
            guard let ringing = current, ringing.call == call.id, !ringing.isAnswered else { return }
            answeredInOzen(ringing.screen)
        case .connected(let call, _):
            guard current?.call == call.id else { return }
            if current?.isAnswered == false { answeredInOzen(current?.screen) }
            current?.isConnected = true
            fulfillWhenReady()
        case .ended(let call, let reason):
            // A connection that broke before the call connected says nothing
            // about the caller, who may still be waiting: the computer rings
            // again when it is back.
            if reason != .lineLost || current?.isConnected == true { remember(call.id) }
            guard current?.call == call.id else { return }
            ended(reason)
        }
    }

    private func remember(_ call: String) {
        guard !over.contains(call) else { return }
        over = Array((over + [call]).suffix(Self.rememberedCalls))
    }

    /// The system rings on until it hears of an answer given in Ozen.
    private func answeredInOzen(_ screenCall: UUID?) {
        guard let screenCall else { return }
        current?.isAnswered = true
        current?.lettingGo = turn.callAnswered()
        screen.ask(.answer(screenCall)) { [weak self] worked in
            guard !worked, let self, self.current?.screen == screenCall else { return }
            self.screen.end(screenCall, because: .answeredElsewhere)
            self.letGoOfScreen()
        }
    }

    private func ended(_ reason: CallEndReason) {
        guard let ringing = current else { return }
        if ringing.endedThere { return finish(ringing) }
        switch reason {
        case _ where ringing.rangOut, .noAnswer: leave(because: .unanswered)
        case .callerLeft: leave(because: .callerLeft)
        case .answeredElsewhere: leave(because: .answeredElsewhere)
        case .lineLost: leave(because: .failed)
        // Turned away for a call in another app, not by the person: the
        // iPhone lists it as missed, so it can be called back.
        case .declined where isAnotherCallOn(): leave(because: .unanswered)
        case .hungUp, .declined:
            // Done in Ozen. The system has no reason for that: it is asked
            // to end the call, as if it had been done on its own screen.
            let screenCall = ringing.screen
            screen.ask(.end(screenCall)) { [screen] worked in
                if !worked { screen.end(screenCall, because: .callerLeft) }
            }
            finish(ringing)
        }
    }

    private func leave(because reason: SystemCallEnd) {
        guard let ringing = current else { return }
        screen.end(ringing.screen, because: reason)
        finish(ringing)
    }

    /// The reason goes first: an answer that fails without one looks like
    /// Ozen's fault when the caller simply hung up.
    private func finish(_ ringing: Ringing) {
        ringing.answer?.hasFailed()
        letGoOfScreen()
    }

    private func letGoOfScreen() {
        current = nil
        turn.callOver()
    }

    /// Told by `PhoneCallMonitor`. A real call ends one in Ozen, also when
    /// it took no microphone from it.
    public func anotherCallWasAnswered() {
        line.decline()
        line.hangUp()
    }

    // MARK: - The phone's own screen

    public func systemAnswered(_ id: UUID, _ answer: any SystemCallAnswer) {
        guard let ringing = current, ringing.screen == id else {
            screen.end(id, because: .failed)
            return answer.hasFailed()
        }
        ringTimer?.cancel()
        current?.answer = answer
        if !ringing.isAnswered {
            current?.isAnswered = true
            current?.lettingGo = turn.callAnswered()
            line.answer()
        }
        guard current?.screen == id else { return }
        if current?.isConnected == true {
            fulfillWhenReady()
        } else if case .connecting = line.phase {
            // It connects, or ends within ten seconds; the line sees to it.
        } else {
            leave(because: .failed)
        }
    }

    /// The system activates the call's session the moment it hears this.
    private func fulfillWhenReady() {
        guard let ringing = current, ringing.isConnected, let answer = ringing.answer else { return }
        current?.answer = nil
        Task { [weak self, sleep] in
            if let lettingGo = ringing.lettingGo { await Self.wait(for: lettingGo, atMost: Self.lettingGoLimit, sleep: sleep) }
            guard let self, self.current?.screen == ringing.screen else { return answer.hasFailed() }
            answer.isConnected()
            self.turn.callConnected()
        }
    }

    private static func wait(for work: Task<Void, Never>, atMost limit: Duration, sleep: @escaping @Sendable (Duration) async throws -> Void) async {
        let (first, done) = AsyncStream<Void>.makeStream()
        let tasks = [
            Task { await work.value; done.yield() },
            Task { try? await sleep(limit); done.yield() },
        ]
        for await _ in first { break }
        tasks.forEach { $0.cancel() }
    }

    public func systemEnded(_ id: UUID) {
        guard let call = current?.call, current?.screen == id else { return }
        current?.endedThere = true
        remember(call)
        if case .ringing = line.phase { line.decline() } else { line.hangUp() }
        if let ringing = current, ringing.screen == id { finish(ringing) }
    }

    public func systemStoppedWaiting(_ id: UUID) {
        guard current?.screen == id else { return }
        // Answering it now is not allowed any more.
        current?.answer = nil
        line.hangUp()
        if current?.screen == id { leave(because: .failed) }
    }

    public func systemReset() {
        turn.systemDeactivated()
        if let screenCall = current?.screen { systemEnded(screenCall) }
    }

    public func systemAudio(isActive: Bool) {
        if isActive { turn.systemActivated() } else { turn.systemDeactivated() }
    }

    // MARK: - Mute

    public func systemMuted(_ id: UUID, _ isMuted: Bool) {
        guard current?.screen == id else { return }
        current?.isMuted = isMuted
        if line.isMuted != isMuted { line.isMuted = isMuted }
    }

    /// Ozen's own button, which must never show something else than the one
    /// on the iPhone's call screen. Muting is at once. The microphone opens
    /// only when the iPhone has agreed: whoever sees "muted" there relies on
    /// it. If it refuses, Ozen goes back to what the iPhone shows. False for
    /// a call that isn't on that screen.
    @discardableResult
    public func mute(_ muted: Bool) -> Bool {
        guard let ringing = current else { return false }
        if muted, !line.isMuted { line.isMuted = true }
        isAskingToMute = true
        screen.ask(.mute(ringing.screen, muted)) { [weak self] worked in
            guard let self else { return }
            isAskingToMute = false
            guard !worked, let current, current.screen == ringing.screen, line.isMuted != current.isMuted else { return }
            line.isMuted = current.isMuted
        }
        return true
    }

    /// Nobody but `mute` should change it during such a call. If somebody
    /// does, it is put right.
    private func watchMute() {
        withObservationTracking { _ = line.isMuted } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.muteChanged()
                self?.watchMute()
            }
        }
    }

    private func muteChanged() {
        guard let ringing = current, ringing.isConnected, !isAskingToMute, line.isMuted != ringing.isMuted else { return }
        let wanted = line.isMuted
        if !wanted { line.isMuted = true }
        mute(wanted)
    }
}
