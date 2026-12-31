import Foundation

/// What `CallSessionTurn` moves: the phone's audio session and the engine
/// that records from it. `AVAudioInputManager` is the real one.
@MainActor
public protocol CallSessionHardware: AnyObject {
    /// Ozen activated the session itself and it is still active.
    var holdsSession: Bool { get }
    /// Captions or sound alerts read the microphone, or have asked for it.
    var microphoneIsWanted: Bool { get }
    /// Another call on this phone has the session: asking for it would fail.
    var sessionIsTaken: Bool { get }
    /// Sets the session up without activating it.
    func configureSession()
    /// Activates the session, trying again for as long as is reasonable.
    func acquireSession() async -> Bool
    /// Deactivates it. `othersMayPlay` lets paused music carry on.
    func releaseSession(othersMayPlay: Bool) async
    /// Keeps the stream its reader has open: only the sound stops.
    func stopEngine()
    /// Gives the open stream sound again. Does nothing when nobody reads.
    func startEngine()
    /// The session works again: whoever was told of an interruption hears
    /// that it is over.
    func interruptionIsOver()
    /// Another call has the microphone; its end brings it back.
    func interruptionWentOn()
    /// The microphone is wanted and can't be had.
    func microphoneIsLost()
}

/// Whose turn it is with the audio session while a call is on the iPhone's
/// own call screen.
///
/// iOS activates the session for such a call by itself, at a higher
/// priority than an app can ask for, once the answer is fulfilled; the app
/// only sets it up, and starts recording when it is told (Apple, WWDC 2016
/// session 230, "Enhancing VoIP Apps with CallKit"). A session the app
/// activated before is in the way of that. Ozen may be recording for
/// captions or sound alerts when a call comes, so it lets go at the answer,
/// waits for the system's session, and takes its own back afterwards, all
/// under the same open stream: captions and alerts never start over.
///
/// The system's reports come in no promised order and some never come, so
/// each of these is safe at any moment.
@MainActor
public final class CallSessionTurn {
    public enum Holder: Sendable, Equatable {
        /// No call: everything is as if calls didn't exist.
        case ozen
        /// The ringtone plays and the call isn't answered. What Ozen
        /// recorded goes on if iOS lets it; nothing new is activated.
        case ringing
        case call
        /// The call is over and the session is on its way back.
        case handingBack
    }

    /// How long the system may take to give a connected call its session,
    /// or to take it back after one, before Ozen helps itself.
    static let systemLimit = Duration.seconds(3)
    /// How long an interruption during a call may last without a word.
    static let interruptionLimit = Duration.seconds(10)

    public private(set) var holder = Holder.ozen
    /// During a call: the session is active, whoever activated it.
    public private(set) var sessionIsLive = false
    /// iOS cut the recording off while the call rang.
    private var wasCut = false
    private var systemHasActivated = false
    private var isLettingGo = false
    /// The call has no microphone and asking for it failed. Ozen goes on
    /// asking.
    private var isWithoutMicrophone = false
    /// iOS may report the end of the interruption its own ringtone caused
    /// after Ozen has already taken the microphone back.
    private var expectsLateEnd = false
    private var followUp: Task<Void, Never>?

    private weak var hardware: (any CallSessionHardware)?
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        _ hardware: any CallSessionHardware,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.hardware = hardware
        self.sleep = sleep
    }

    /// Ozen may activate the session itself.
    public var isOzens: Bool { holder == .ozen }
    /// An engine started now would record. Otherwise the stream is opened
    /// and gets its sound when the session comes.
    public var engineMayRun: Bool { holder == .ozen || sessionIsLive }
    /// No sound from the microphone is expected right now, so its silence
    /// is not a fault. It is one as soon as asking for it has failed: then
    /// the person has to see that neither the caller nor the sound alerts
    /// hear the room.
    public var isSettling: Bool { !engineMayRun && !isWithoutMicrophone }

    // MARK: - The call

    public func callRings() {
        switch holder {
        case .ringing, .call:
            return
        case .ozen:
            sessionIsLive = hardware?.holdsSession ?? false
            wasCut = false
        case .handingBack:
            followUp?.cancel()
            sessionIsLive = false
            wasCut = true
        }
        expectsLateEnd = false
        systemHasActivated = false
        holder = .ringing
    }

    /// The person accepted. The task is done when Ozen has let go of the
    /// session, which has to come before the answer is fulfilled.
    @discardableResult
    public func callAnswered() -> Task<Void, Never> {
        guard holder == .ringing || holder == .call, let hardware else { return Task {} }
        holder = .call
        guard sessionIsLive, !systemHasActivated else {
            hardware.configureSession()
            return Task {}
        }
        hardware.stopEngine()
        sessionIsLive = false
        isLettingGo = true
        return Task { await self.letGo() }
    }

    private func letGo() async {
        await hardware?.releaseSession(othersMayPlay: false)
        isLettingGo = false
        guard holder == .call else { return }
        hardware?.configureSession()
        // Given while Ozen was still letting go, which may have switched it
        // off again.
        if systemHasActivated, await !activateForTheCall() { helpIfTheSystemDoesNot() }
    }

    /// The caller is on the line, and the answer was fulfilled.
    public func callConnected() {
        guard holder == .call, !sessionIsLive else { return }
        helpIfTheSystemDoesNot()
    }

    public func callOver() {
        switch holder {
        case .ozen, .handingBack:
            return
        case .ringing:
            // As it was, unless iOS cut the recording off, or captions were
            // started or paused meanwhile, which had to wait.
            let isAsItWas = !wasCut && sessionIsLive == (hardware?.microphoneIsWanted == true)
            if isAsItWas { holder = .ozen } else { handBack(waitingForTheSystem: false) }
        case .call:
            isWithoutMicrophone = false
            hardware?.stopEngine()
            handBack(waitingForTheSystem: systemHasActivated)
        }
    }

    /// An activation of Ozen's own that was under way when a call came has
    /// finished. That session has to be let go of like one from before.
    public func activatedLate() async {
        guard let hardware else { return }
        switch holder {
        case .ozen, .handingBack:
            break
        case .ringing:
            sessionIsLive = true
            hardware.startEngine()
        case .call:
            guard !sessionIsLive, !systemHasActivated, !isLettingGo else { return }
            isLettingGo = true
            await letGo()
        }
    }

    // MARK: - The system

    public func systemActivated() {
        systemHasActivated = true
        guard holder == .ringing || holder == .call else { return }
        holder = .call
        if !isLettingGo { goLive() }
    }

    public func systemDeactivated() {
        let hadActivated = systemHasActivated
        systemHasActivated = false
        switch holder {
        case .ringing:
            break
        case .ozen:
            // Later than `systemLimit`: this switched Ozen's own session off.
            if hadActivated { handBack(waitingForTheSystem: false) }
        case .call:
            hardware?.stopEngine()
            sessionIsLive = false
            helpIfTheSystemDoesNot()
        case .handingBack:
            handBack(waitingForTheSystem: false)
        }
    }

    /// True when the interruption is the call's own doing, or happened to
    /// the call, so captions must not hear of it as another call.
    public func interruptionBegan() -> Bool {
        expectsLateEnd = false
        if holder != .ozen, hardware?.sessionIsTaken == true {
            anotherCallTookOver()
            return false
        }
        switch holder {
        case .ozen:
            return false
        case .ringing:
            wasCut = true
            sessionIsLive = false
        case .call:
            sessionIsLive = false
            // iOS doesn't promise to say when it is over.
            helpIfTheSystemDoesNot(after: Self.interruptionLimit)
        case .handingBack:
            followUp?.cancel()
            holder = .ozen
            return false
        }
        return true
    }

    /// Somebody else's call was answered while Ozen's rang or went on. The
    /// microphone is that call's now, and its end brings it back.
    public func anotherCallTookOver() {
        guard holder != .ozen else { return }
        followUp?.cancel()
        sessionIsLive = false
        wasCut = true
        if holder == .handingBack { holder = .ozen }
    }

    public func interruptionEnded() -> Bool {
        switch holder {
        case .ozen:
            defer { expectsLateEnd = false }
            return expectsLateEnd
        case .ringing:
            wasCut = true
        case .call:
            helpIfTheSystemDoesNot(after: .zero)
        case .handingBack:
            break
        }
        return true
    }

    /// Returns once the session is Ozen's to use, or a call has it.
    public func waitWhileHandingBack() async {
        while holder == .handingBack, let followUp {
            await followUp.value
            await Task.yield()
        }
    }

    // MARK: -

    private func goLive() {
        followUp?.cancel()
        sessionIsLive = true
        isWithoutMicrophone = false
        hardware?.interruptionIsOver()
        hardware?.startEngine()
    }

    /// False when the call needs the session and can't have it.
    private func activateForTheCall() async -> Bool {
        guard holder == .call, !sessionIsLive, let hardware else { return true }
        let worked = await hardware.acquireSession()
        guard holder == .call, !sessionIsLive else { return true }
        if worked { goLive() } else { isWithoutMicrophone = true }
        return worked
    }

    /// Without the session the caller hears nothing and a smoke alarm in
    /// the room isn't noticed. The caller's captions still help, so the call
    /// goes on, and so does the asking.
    private func helpIfTheSystemDoesNot(after limit: Duration = systemLimit) {
        followUp?.cancel()
        followUp = Task { [weak self, sleep] in
            guard (try? await sleep(limit)) != nil else { return }
            var pause = 1
            while !Task.isCancelled, await self?.activateForTheCall() == false {
                guard (try? await sleep(.seconds(pause))) != nil else { return }
                pause = min(pause * 2, 10)
            }
        }
    }

    /// Activating while the system still holds the call's session would be
    /// undone the moment the system lets go.
    private func handBack(waitingForTheSystem waits: Bool) {
        followUp?.cancel()
        holder = .handingBack
        sessionIsLive = false
        followUp = Task { [weak self, sleep] in
            if waits { try? await sleep(Self.systemLimit) }
            guard !Task.isCancelled else { return }
            await self?.takeBack()
        }
    }

    private func takeBack() async {
        guard holder == .handingBack, let hardware else { return }
        guard hardware.microphoneIsWanted else {
            await hardware.releaseSession(othersMayPlay: true)
            if holder == .handingBack, !Task.isCancelled { settle() }
            return
        }
        guard !hardware.sessionIsTaken else {
            settle()
            expectsLateEnd = false
            hardware.interruptionWentOn()
            return
        }
        let isBack = await hardware.acquireSession()
        guard holder == .handingBack, !Task.isCancelled else {
            if isBack { await activatedLate() }
            return
        }
        settle()
        if !isBack {
            hardware.microphoneIsLost()
        } else if hardware.microphoneIsWanted {
            hardware.interruptionIsOver()
            hardware.startEngine()
        } else {
            await hardware.releaseSession(othersMayPlay: true)
        }
    }

    private func settle() {
        holder = .ozen
        expectsLateEnd = wasCut
        wasCut = false
    }
}
