import Foundation
import AVFoundation
import Observation
import OzenKit

/// Owns the real `AVAudioSession`/`AVAudioEngine` plumbing: permission,
/// enumerating inputs, reacting to route changes and interruptions, and
/// producing the rolling 16 kHz mono Float chunks both engines and the
/// speaker embedder expect. `AudioRoutePolicy` (OzenKit, unit tested) makes
/// the actual selection decision; `CaptionPipeline` (OzenKit, unit tested
/// against a fake of this protocol) decides when each step happens. This
/// type is the thin, honestly-hard-to-unit-test layer that talks to real
/// hardware.
@MainActor
@Observable
public final class AVAudioInputManager: AudioCapturing {
    public private(set) var availableInputs: [AudioInputDescriptor] = []
    public private(set) var selectedInputUID: String?
    public private(set) var inputLevel: Float = 0
    public var onInputsChanged: (@MainActor () -> Void)?
    public var onInputRemoved: (@MainActor (String) -> Void)?
    public var onCaptureLost: (@MainActor () -> Void)?
    /// `true` when the system took the session away (an incoming call),
    /// `false` when it came back and capture resumed on its own.
    public var onInterruptionEnd: (@MainActor (Bool) -> Void)?
    public var onActivation: (@MainActor (String) -> Void)?
    public var onInterruption: (@MainActor (Bool) -> Void)?
    /// No while a call holds the microphone. Only recovery asks: when
    /// somebody starts captions, or iOS says the interruption is over, iOS
    /// decides, because a call can be going on without this microphone
    /// (answered on a watch or a computer).
    public var mayRecover: @MainActor () -> Bool = { true }

    public enum CaptureError: Error {
        case activationTimedOut
        case sessionNotPrepared
        case invalidInputFormat
        case converterUnavailable
    }

    /// Fetched each time: after the audio system starts over, objects held
    /// from before it are dead, and the shared instance is the one to ask.
    private var session: AVAudioSession { AVAudioSession.sharedInstance() }
    private var engine = AVAudioEngine()
    private var preferredInputUID: String?
    private let observers = NotificationObserverBag()
    private var sessionPrepared = false
    /// Set when the session is handed back to the system (`endSession`) and
    /// cleared by the next `prepareSession`. While it is set nothing here
    /// takes the session back by itself, and the hand-back's own route
    /// report is not treated as the person changing microphones.
    private var released = false
    /// The deactivation that `endSession` started off the main thread. The
    /// next activation waits for it, so a Resume tapped right after a Pause
    /// is never switched off again by a deactivation that ran late.
    private var deactivation: Task<Void, Never>?
    private var activeTap: TapState?
    /// The wait for the session after an interruption ended, and the
    /// rebuild after the audio system started over. Kept apart: a reset
    /// during the wait must not drop the report that the interruption is
    /// over. A newer one of the same kind replaces the older.
    private var interruptionRecovery: Task<Void, Never>?
    private var resetRecovery: Task<Void, Never>?
    private let activateBeforeRecording: @Sendable () throws -> Void
    private let deactivate: @Sendable () -> Void
    private let retry: AudioReactivationRetry
    private let wait: @Sendable (Double) async -> Void
    /// How many times the engine was built again after the audio system
    /// started over; read by the tests.
    private(set) var rebuildsAfterReset = 0
    private var recoveriesRunning = 0
    public var isRecoveringSession: Bool { recoveriesRunning > 0 }

    public convenience init() {
        self.init(retry: .standard, wait: { _ = try? await Task.sleep(for: .seconds($0)) }, activate: Self.activateForRecording)
    }

    init(
        retry: AudioReactivationRetry,
        wait: @escaping @Sendable (Double) async -> Void,
        activate: @escaping @Sendable () throws -> Void,
        deactivate: @escaping @Sendable () -> Void = {
            _ = try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    ) {
        self.deactivate = deactivate
        self.retry = retry
        self.wait = wait
        self.activateBeforeRecording = activate
    }

    /// The category the whole app records with, then the session itself.
    nonisolated private static func activateForRecording() throws {
        let session = AVAudioSession.sharedInstance()
        // `.playAndRecord` rather than `.record` so the type-to-speak
        // feature can play synthesized speech without tearing the session
        // down; `.measurement` turns off the system's voice processing so
        // Whisper gets the raw signal it was trained on; `.bluetoothHandsFree`
        // is what makes an AirPods *microphone* (HFP) selectable at all.
        try session.setCategory(
            .playAndRecord,
            mode: .measurement,
            options: [.bluetoothHandsFree, .allowBluetoothA2DP, .defaultToSpeaker]
        )
        // iOS silences vibration while an app records, and captions are
        // recording whenever an alert can happen: without this the buzz for
        // a doorbell, her name, or someone starting to talk never comes.
        // Not fatal if refused; the banners and flashes still show.
        try? session.setAllowHapticsAndSystemSoundsDuringRecording(true)
        try session.setActive(true)
    }

    // MARK: - AudioCapturing

    public func requestPermission() async -> AudioPermission {
        await AVAudioApplication.requestRecordPermission() ? .granted : .denied
    }

    public func prepareSession(preferredInputUID: String?) async throws {
        // Listening for route changes first: when this setup fails (the
        // chosen hearing aid still connecting refuses to be picked), the
        // aid arriving later is what tells captions to try again.
        observeNotificationsIfNeeded()
        // A session handed back a moment ago is still being deactivated off
        // the main thread. Activating before that is done would let the late
        // deactivation switch the microphone off again right after this start.
        // An interruption's activation that finishes during the wait hands
        // the session back once more, queueing a newer deactivation: wait
        // until none is left to come.
        while let pending = deactivation {
            try await Self.wait(for: Task { await pending.value }, within: startLimit)
            if deactivation == pending { break }
        }
        released = false
        // Off the main thread: activating the session waits on the audio
        // server, which can take seconds while AirPods reconnect or another
        // app lets go of the microphone, and captions start right at launch,
        // when a blocked main thread gets the app killed by the watchdog.
        let activate = activateBeforeRecording
        try await activateInTime(startLimit, activate)
        guard !released else { throw CaptureError.sessionNotPrepared }
        // Set after the wait, not before: another caller (a voice recording
        // started from Settings) can prepare the session meanwhile, and the
        // input chosen below must be this caller's own.
        SpeakingOutputRoute.restoreIfIdle()
        self.preferredInputUID = preferredInputUID
        sessionPrepared = true
        refreshAvailableInputs()
        try applySelection()
    }

    public func startCapture() throws -> AsyncStream<[Float]> {
        guard sessionPrepared else { throw CaptureError.sessionNotPrepared }
        stopCapture()

        // A fresh engine per capture: after a route change the old
        // engine's input node can report a stale format, and rebuilding is
        // cheaper than reasoning about which of its states survived.
        engine = AVAudioEngine()
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        let tap = try TapState(
            inputFormat: engine.inputNode.outputFormat(forBus: 0),
            continuation: continuation,
            onLevel: { [weak self] level in
                Task { @MainActor [weak self] in self?.inputLevel = level }
            }
        )
        activeTap = tap
        installTap(tap)
        engine.prepare()
        do {
            try engine.start()
        } catch {
            // Nobody will read this stream: don't leave its tap installed
            // on an engine that never ran.
            stopCapture()
            throw error
        }
        return stream
    }

    /// Marks a capture as open without starting the engine, for tests of
    /// the recovery paths: a real engine needs a working microphone, and on
    /// a loaded runner its teardown can block the main thread on the audio
    /// server until the test app is aborted.
    func openCaptureWithoutEngine() throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1) else {
            throw CaptureError.invalidInputFormat
        }
        let (_, continuation) = AsyncStream<[Float]>.makeStream()
        activeTap = try TapState(inputFormat: format, continuation: continuation, onLevel: { _ in })
    }

    public func stopCapture() {
        // A rebuild still waiting for the session would put a new engine
        // over whatever capture starts next.
        resetRecovery?.cancel()
        needsRebuild = false
        if engine.isRunning || activeTap != nil {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        activeTap?.finish()
        activeTap = nil
        inputLevel = 0
    }

    /// Gives the audio session back to the system, so the music, podcast or
    /// video another app was playing before captions started carries on.
    /// Called once capture has stopped. The deactivation runs off the main
    /// thread, as activating does, and is refused while anything still
    /// plays, such as the phone saying a phrase. The next Pause or Stop asks
    /// again, which is why this does not check for a prepared session.
    public func endSession() {
        sessionPrepared = false
        released = true
        forgetLateGrant()
        resetRecovery?.cancel()
        let earlier = deactivation
        let handBack = deactivate
        let latest = Task.detached(priority: .userInitiated) {
            await earlier?.value
            try? await Self.onOwnThread(handBack)
        }
        deactivation = latest
        handingBack = true
        Task { [weak self] in
            await latest.value
            guard let self, deactivation == latest else { return }
            handingBack = false
        }
    }

    /// Selects a specific input by UID (from the mic picker UI), re-running
    /// the same resolution policy so an invalid/stale UID can't leave the
    /// session in a broken state.
    public func selectInput(uid: String) throws {
        preferredInputUID = uid
        try applySelection()
        confirmSelectionSoon()
    }

    /// A request that is accepted but never moves the route causes no
    /// route change, so nothing would take the check mark back off it.
    /// Look again once a Bluetooth microphone has had time to take over.
    private func confirmSelectionSoon() {
        guard sessionPrepared else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            // Not if the session was handed back meanwhile: nothing is
            // recording to look at.
            guard let self, self.sessionPrepared else { return }
            let shown = self.selectedInputUID
            self.showInputInUse()
            if self.selectedInputUID != shown {
                self.onInputsChanged?()
            }
        }
    }

    // MARK: - Session plumbing

    private func installTap(_ tap: TapState) {
        // 2048 frames at 48 kHz is ~43 ms per callback: small enough to
        // feel live, large enough that the converter isn't called
        // hundreds of times a second.
        //
        // Explicitly @Sendable, so the block doesn't belong to the main
        // actor: written inside this main-actor class and handed to an
        // Objective-C API whose block type may not be marked sendable, Swift
        // 6 would add a main-actor check to it (SE-0423), and the audio
        // thread calling it would fail that check.
        engine.inputNode.installTap(onBus: 0, bufferSize: 2_048, format: tap.inputFormat) { @Sendable buffer, _ in
            tap.process(buffer)
        }
    }

    /// After the engine reconfigures itself (a route change swapped the
    /// input's native format), the old tap is bound to the old format.
    /// Rebuild the converter and re-install, keeping the same output
    /// stream so the pipeline above never notices.
    ///
    /// A Bluetooth microphone that is still connecting can report a 0 Hz
    /// format, or refuse to start, for a moment. Try again a few times
    /// before giving up; if it never settles, `onCaptureLost` tells the
    /// pipeline, which restarts capture from scratch (its audio watchdog
    /// would, too, but only after seconds of "Listening" to nothing).
    private func recoverFromConfigurationChange(attempt: Int = 0) {
        guard let current = activeTap else { return }
        engine.inputNode.removeTap(onBus: 0)
        let newFormat = engine.inputNode.outputFormat(forBus: 0)
        if newFormat.sampleRate > 0, newFormat.channelCount > 0,
           let tap = try? TapState(inputFormat: newFormat, continuation: current.continuation, onLevel: current.onLevel) {
            activeTap = tap
            installTap(tap)
            engine.prepare()
            if (try? engine.start()) != nil { return }
        }
        guard attempt < Self.configurationRetryLimit else {
            onCaptureLost?()
            return
        }
        let engineID = ObjectIdentifier(engine)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            // Capture stopped or restarted meanwhile, or another recovery
            // (the end of a call, a second route change) already got the
            // engine running: nothing to repair, and rebuilding the tap
            // now would drop the audio that just came back.
            guard let self, self.activeTap != nil, ObjectIdentifier(self.engine) == engineID, !self.engine.isRunning else { return }
            self.recoverFromConfigurationChange(attempt: attempt + 1)
        }
    }

    private static let configurationRetryLimit = 5

    /// The audio system started over. Sets the category and the chosen
    /// microphone up again, builds a new engine and puts the tap back on the
    /// same output stream, so the pipeline above never notices. The audio
    /// system can still be starting while this runs, so the session is asked
    /// for a few times; if it never comes back, the capture is reported lost
    /// and the pipeline starts it again from scratch (or says it stopped).
    /// The sound classifier reads the stream and holds no audio objects, so
    /// it needs nothing.
    func rebuildAfterMediaServicesReset() {
        guard sessionPrepared, !released else { return }
        forgetLateGrant()
        if !mayRecover() {
            needsRebuild = true
            return
        }
        resetRecovery?.cancel()
        recoveriesRunning += 1
        resetRecovery = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.recoveriesRunning -= 1 }
            let back = await self.retry.run(sleep: self.wait) { [weak self] in
                guard let self else { return true }
                return await self.reactivateAfterReset()
            }
            guard !Task.isCancelled, self.sessionPrepared, !self.released, self.mayRecover() else { return }
            guard back else {
                if self.activeTap != nil { self.onCaptureLost?() }
                return
            }
            self.rebuildsAfterReset += 1
            guard self.activeTap != nil else { return }
            self.engine.stop()
            self.engine = AVAudioEngine()
            self.recoverFromConfigurationChange()
        }
    }

    /// One try at getting the session back after a reset. Unlike
    /// `prepareSession` it leaves `released` and the chosen microphone as
    /// they are: a Pause or Stop, or a microphone picked meanwhile, while
    /// this waits on the audio system must not be undone by it. A session
    /// activated after it was handed back is handed back again. A
    /// microphone the system refuses for now is not a failed activation:
    /// the session is up, and the choice is asked for again soon.
    private func reactivateAfterReset() async -> Bool {
        guard !released, mayRecover() else { return false }
        let activate = activateBeforeRecording
        do {
            if !takeLateGrant() { try await activateInTime(Self.retryLimit, activate) }
        } catch {
            return false
        }
        if released {
            endSession()
            return true
        }
        refreshAvailableInputs()
        if (try? applySelection()) == nil { reapplySelectionSoon() }
        return true
    }

    /// The system said the interruption is over. Taking the session back
    /// can fail for a moment (a call still winding down, a headset
    /// reconnecting): it is asked for a few times first, and until it works
    /// the app is not told the interruption is over. If it never works the
    /// interruption is reported over and the capture lost, which restarts it
    /// from scratch.
    private func interruptionEnded(shouldResume: Bool) {
        onInterruptionEnd?(shouldResume)
        interruptionRecovery?.cancel()
        // A session handed back stays that way: taking it again here would
        // silence the music that just carried on.
        guard sessionPrepared, !released, shouldResume || activeTap != nil else {
            onInterruption?(false)
            return
        }
        recoveriesRunning += 1
        interruptionRecovery = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.recoveriesRunning -= 1 }
            let back = await self.retry.run(sleep: self.wait) { [weak self] in
                guard let self else { return true }
                if self.needsRebuild { return await self.rebuildInterruptedCapture() }
                return (try? await self.activateSession()) != nil
            }
            guard !Task.isCancelled else { return }
            if back, !self.released { self.resumeCaptureAfterInterruption() }
            self.onInterruption?(false)
            if !back, !self.released { self.onCaptureLost?() }
        }
    }

    /// iOS does not promise to announce the end of an interruption: after
    /// a phone call the "ended" notice can simply never come. Called when
    /// the app is back on screen while still marked interrupted. Taking
    /// the session back fails while the call still holds it, so success
    /// means the interruption is over. Returns whether it is.
    public func reclaimSessionAfterInterruption() async -> Bool {
        guard sessionPrepared else { return true }
        guard mayRecover() else { return false }
        if needsRebuild { return await rebuildInterruptedCapture() }
        do {
            try await activateSession()
        } catch {
            return false
        }
        guard !released, mayRecover(), !Task.isCancelled else { return false }
        resumeCaptureAfterInterruption()
        return true
    }

    /// Activates the session off the main thread. A hand-back that came
    /// while the activation was under way ran its deactivation first, and
    /// the late activation would take the session back after the Stop: it
    /// is handed back again.
    private func activateSession() async throws {
        if !takeLateGrant() {
            try await activateInTime(Self.retryLimit) { try AVAudioSession.sharedInstance().setActive(true) }
        }
        if released { endSession() }
    }

    private var needsRebuild = false

    /// A headset that is reconnecting can hold up a start for some seconds.
    /// Taking the microphone back after a call is asked again soon, so each
    /// of those requests gets less.
    var startLimit: Duration = .seconds(8)
    private static let retryLimit: Duration = .milliseconds(1600)

    /// Requests the audio service hasn't answered yet. It need not observe
    /// cancellation, so Ozen stops waiting but lets each one finish. With
    /// three of them open no further one is sent.
    private var unanswered = 0 { didSet { watchForAnswers() } }
    private var handingBack = false { didSet { watchForAnswers() } }
    var stuckAfter: Duration = .seconds(15)
    private var stuckTimer: Task<Void, Never>?
    /// Nothing answers any more: only opening Ozen again helps.
    private(set) var isStuck = false {
        didSet { if isStuck != oldValue { onStuckChanged?(isStuck) } }
    }
    public var onStuckChanged: (@MainActor (Bool) -> Void)?

    private func watchForAnswers() {
        guard unanswered >= 3 || handingBack else {
            stuckTimer?.cancel()
            stuckTimer = nil
            isStuck = false
            return
        }
        guard stuckTimer == nil else { return }
        stuckTimer = Task { [weak self, stuckAfter] in
            do { try await Task.sleep(for: stuckAfter) } catch { return }
            self?.isStuck = true
        }
    }

    /// The session was granted after Ozen had stopped waiting. The next
    /// attempt uses that, unless a new interruption came in between:
    /// otherwise a phone that always takes two seconds would never get
    /// its captions back.
    public private(set) var hasLateGrant = false
    private var grants = 0

    private func forgetLateGrant() {
        grants += 1
        hasLateGrant = false
    }

    private func takeLateGrant() -> Bool {
        defer { hasLateGrant = false }
        return hasLateGrant
    }

    private func activateInTime(_ limit: Duration, _ work: @escaping @Sendable () throws -> Void) async throws {
        guard unanswered < 3 else { throw CaptureError.activationTimedOut }
        unanswered += 1
        let asked = grants
        let worker = Task.detached(priority: .userInitiated) { try await Self.onOwnThread(work) }
        Task { [weak self] in
            let granted = (try? await worker.value) != nil
            guard let self else { return }
            unanswered -= 1
            guard worker.isCancelled, granted else { return }
            if released { endSession() } else if asked == grants { hasLateGrant = true }
        }
        do {
            try await Self.wait(for: worker, within: limit)
            if asked == grants { onActivation?("-") }
        } catch {
            if asked == grants { onActivation?(error is CaptureError ? "timeout" : "activation refused") }
            worker.cancel()
            throw error
        }
    }

    private nonisolated static let audioService = DispatchQueue(label: "ozen.audio-service", qos: .userInitiated, attributes: .concurrent)

    /// The audio service can hold a call for seconds, or for good. Swift runs
    /// everything else on a handful of shared threads, and a few calls that
    /// hang there would stop captions, timers and the very limits above.
    private nonisolated static func onOwnThread(_ work: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (answer: CheckedContinuation<Void, Error>) in
            audioService.async { answer.resume(with: Result { try work() }) }
        }
    }

    private static func wait(for work: Task<Void, Error>, within limit: Duration) async throws {
        let (results, sender) = AsyncStream<Result<Void, Error>>.makeStream()
        Task {
            sender.yield(await work.result)
            sender.finish()
        }
        let deadline = Task {
            try await Task.sleep(for: limit)
            sender.finish()
        }
        defer { deadline.cancel() }
        for await result in results { return try result.get() }
        throw CaptureError.activationTimedOut
    }

    public func rebuildInterruptedCapture() async -> Bool {
        guard sessionPrepared, !released, mayRecover() else { return false }
        let original = engine
        let activate = activateBeforeRecording
        needsRebuild = true
        if activeTap != nil, engine.isRunning { engine.stop() }
        do {
            // Never switched off first: a request that hangs there could end
            // much later, and take the microphone from captions that are back.
            if !takeLateGrant() { try await activateInTime(Self.retryLimit, activate) }
        } catch {
            return false
        }
        guard !released else { endSession(); return false }
        guard !Task.isCancelled, mayRecover(), original === engine else { return false }
        needsRebuild = false
        if activeTap != nil {
            engine = AVAudioEngine()
            resumeCaptureAfterInterruption()
        }
        return true
    }

    /// Starts capture again once an interruption is over. The microphone
    /// may not be the one from before the call: a Bluetooth headset often
    /// reconnects in another mode during a call, or the phone falls back to
    /// its own microphone, and the old tap is bound to the old format.
    /// Starting the engine into that tap gives silence at best, so the tap
    /// is rebuilt for whatever the hardware reports now, with the same
    /// retries a route change gets.
    ///
    /// The call can also leave recording on another microphone than the
    /// one she chose, so the choice is asked for again first.
    private func resumeCaptureAfterInterruption() {
        guard activeTap != nil, !engine.isRunning else { return }
        if (try? applySelection()) == nil {
            reapplySelectionSoon()
        }
        recoverFromConfigurationChange()
    }

    /// The chosen microphone was listed but refused: a hearing aid or
    /// headset still finishing its connection does that for a moment. No
    /// further route change is promised once it is ready, so ask again a
    /// few times rather than record from another microphone for good.
    private func reapplySelectionSoon(attempt: Int = 0) {
        guard sessionPrepared, attempt < Self.selectionRetryLimit, let wanted = preferredInputUID else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, self.sessionPrepared, self.preferredInputUID == wanted, self.inputInUse != wanted,
                  self.availableInputs.contains(where: { $0.uid == wanted })
            else { return }
            let shown = self.selectedInputUID
            if (try? self.applySelection()) == nil {
                self.reapplySelectionSoon(attempt: attempt + 1)
            }
            if self.selectedInputUID != shown {
                self.onInputsChanged?()
            }
        }
    }

    private static let selectionRetryLimit = 3

    public func refreshInputs() {
        if !sessionPrepared {
            // The input list is only meaningful for a recording category.
            // Setting the category without activating the session changes
            // nothing audible and records nothing.
            try? session.setCategory(
                .playAndRecord,
                mode: .measurement,
                options: [.bluetoothHandsFree, .allowBluetoothA2DP, .defaultToSpeaker]
            )
        }
        refreshAvailableInputs()
        if sessionPrepared {
            showInputInUse()
        } else {
            // Nothing is recording to ask, so the policy decides; a chosen
            // microphone unplugged since gives way to one that is here,
            // instead of keeping a check mark nothing in the list carries.
            selectedInputUID = AudioRoutePolicy.resolveSelection(
                available: availableInputs,
                preferredUID: preferredInputUID,
                currentUID: selectedInputUID
            )
        }
    }

    /// Puts the selection on the input the session is really recording
    /// from. Asking for an input and being told yes doesn't mean the route
    /// moved: a Bluetooth headset still setting up its microphone can
    /// accept the request and the phone's own microphone go on recording.
    /// Route changes arrive once the route has actually settled, so after
    /// each one the picker shows the truth; the saved preference is left
    /// alone, and asked for again at the next route change.
    private func showInputInUse() {
        if let inUse = inputInUse {
            selectedInputUID = inUse
        }
    }

    private func refreshAvailableInputs() {
        availableInputs = (session.availableInputs ?? []).map { port in
            AudioInputDescriptor(
                uid: port.uid,
                portName: port.portName,
                portType: Self.portType(for: port)
            )
        }
    }

    /// Asks the system for the input the policy picks. `selectedInputUID`
    /// only becomes that input once the system has accepted it: a Bluetooth
    /// microphone that is listed but not ready yet can be refused, and
    /// recording then carries on from another input. Claiming the refused
    /// one anyway would put its check mark in the picker and its name in
    /// Diagnostics while a different microphone does the listening, and
    /// route changes, which retry this on their own, have no one to tell.
    private func applySelection() throws {
        let resolved = AudioRoutePolicy.resolveSelection(
            available: availableInputs,
            preferredUID: preferredInputUID,
            // What the system records from now, as the policy expects. The
            // last selection here is nothing at launch and the old input
            // after a route change: as current, a USB-C or Roger microphone
            // that iOS had moved to was put back on the phone's own one.
            // As previous it is what a headset nobody picked hands back to.
            currentUID: inputInUse ?? selectedInputUID,
            previousUID: selectedInputUID
        )
        guard let resolved, let port = session.availableInputs?.first(where: { $0.uid == resolved }) else {
            selectedInputUID = resolved
            return
        }
        do {
            try session.setPreferredInput(port)
            selectedInputUID = resolved
        } catch {
            selectedInputUID = inputInUse ?? availableInputs.first(where: { $0.uid == selectedInputUID })?.uid
            throw error
        }
    }

    /// The listed input the session is recording from right now, if any.
    public var inputInUse: String? {
        session.currentRoute.inputs
            .map(\.uid)
            .first { uid in availableInputs.contains { $0.uid == uid } }
    }

    private func observeNotificationsIfNeeded() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        // Observer closures capture `self` weakly, so this bag is only about
        // not leaving dead registrations behind if the manager ever goes
        // away; it lives outside the actor so its own deinit can do the
        // removal without touching isolated state.

        // `queue: .main` guarantees these run on the main thread at
        // runtime, but each closure's own type is still plain, nonisolated
        // `(Notification) -> Void` as far as the compiler is concerned, so
        // calling into this @MainActor type's methods needs an explicit
        // hop rather than an implicit one the type system can't verify.
        observers.add(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: session, queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo
            let reason = info?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let previous = info?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription
            let removed = reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                ? previous?.inputs.map(\.uid) ?? [] : []
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshAvailableInputs()
                // Once the session is handed back, nothing is recording and
                // the route it reports (the deactivation's own report
                // included) says nothing about the microphone the person
                // chose: acting on it could flip a wired, USB or remote
                // microphone to the phone's own and raise the
                // "microphone disconnected" notice.
                if !self.released {
                    // The speaker can temporarily put input on the phone.
                    // Avoid asking the system to keep that microphone.
                    if !SpeakingOutputRoute.isOverridingSpeaker {
                        if (try? self.applySelection()) == nil {
                            self.reapplySelectionSoon()
                        }
                        self.showInputInUse()
                    } else if self.activeTap != nil {
                        self.showInputInUse()
                    }
                }
                self.onInputsChanged?()
                for uid in removed where !self.availableInputs.contains(where: { $0.uid == uid }) {
                    self.onInputRemoved?(uid)
                }
            }
        })

        observers.add(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: .main
        ) { [weak self] notification in
            let info = notification.userInfo ?? [:]
            let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
            let optionsValue = info[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch AVAudioSession.InterruptionType(rawValue: typeValue) {
                case .began:
                    self.interruptionRecovery?.cancel()
                    self.forgetLateGrant()
                    self.onInterruption?(true)
                case .ended:
                    let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)
                    self.interruptionEnded(shouldResume: options.contains(.shouldResume))
                default:
                    break
                }
            }
        })

        // Every audio object is dead after this: the engine, its input node
        // and tap, and the session's category. Nothing else in the app hears
        // of it, and a night of sound alerts went on "listening" to nothing.
        observers.add(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.rebuildAfterMediaServicesReset() }
        })

        observers.add(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
        ) { [weak self] notification in
            // Only the identity of the engine that changed crosses into
            // the main-actor hop: the notification (and the engine it
            // carries) aren't Sendable, an ObjectIdentifier is.
            let changedEngine = (notification.object as AnyObject?).map(ObjectIdentifier.init)
            Task { @MainActor [weak self] in
                guard let self, changedEngine == ObjectIdentifier(self.engine) else { return }
                self.recoverFromConfigurationChange()
            }
        })
    }

    /// Maps a real `AVAudioSession.Port` to Ozen's own category, from its
    /// connection and its name (`AudioPortType.of`, shared with Android).
    /// `AVAudioSession.Port` has no hearing-aid case; MFi hearing aids
    /// surface as `.bluetoothLE`, like other BLE accessories.
    static func portType(for port: AVAudioSessionPortDescription) -> AudioPortType {
        let connection: AudioPortType
        switch port.portType {
        case .builtInMic: connection = .builtInMic
        case .bluetoothHFP, .bluetoothLE, .bluetoothA2DP: connection = .bluetooth
        case .headsetMic, .lineIn: connection = .wired
        case .usbAudio: connection = .usb
        default: connection = .other
        }
        return AudioPortType.of(connection: connection, name: port.portName)
    }
}

/// Holds `NotificationCenter` observer tokens and removes them when it goes
/// away. Deliberately not actor-isolated: a `@MainActor` class's `deinit`
/// can't touch its own isolated storage under Swift 6, but a plain
/// lock-free bag owned by it can clean up in its own `deinit`.
private final class NotificationObserverBag: @unchecked Sendable {
    private var tokens: [NSObjectProtocol] = []

    var isEmpty: Bool { tokens.isEmpty }

    func add(_ token: NSObjectProtocol) {
        tokens.append(token)
    }

    deinit {
        for token in tokens {
            NotificationCenter.default.removeObserver(token)
        }
    }
}

/// Everything the audio-thread tap callback touches, bundled into one
/// reference the callback can capture safely under strict concurrency.
/// The converter is owned here (not by the manager) because it's bound to
/// one specific input format and must be rebuilt when that changes.
private final class TapState: @unchecked Sendable {
    let inputFormat: AVAudioFormat
    let continuation: AsyncStream<[Float]>.Continuation
    let onLevel: @Sendable (Float) -> Void
    private let converter: AVAudioConverter
    private let targetFormat: AVAudioFormat
    private var levelGate = LevelPostGate()
    private let meterDemand: LevelMeterDemand

    init(
        inputFormat: AVAudioFormat,
        continuation: AsyncStream<[Float]>.Continuation,
        onLevel: @escaping @Sendable (Float) -> Void,
        meterDemand: LevelMeterDemand = .shared
    ) throws {
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AVAudioInputManager.CaptureError.invalidInputFormat
        }
        guard let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: inputFormat, to: target)
        else {
            throw AVAudioInputManager.CaptureError.converterUnavailable
        }
        // Left alone, a converter from a stereo input to mono keeps the
        // first channel and drops the rest. Plenty of USB-C and wireless
        // lavalier receivers are stereo, and a two-transmitter one puts the
        // second person's microphone on the right channel only: that person
        // would never be captioned. Mixing keeps everyone, at the cost of a
        // few decibels for a microphone wired to one side, which the voice
        // detector's adaptive threshold takes in its stride.
        converter.downmix = true
        // The default is a middling resampler. Going from the microphone's
        // 48 kHz to Whisper's 16 kHz costs next to nothing at the best one,
        // and keeps the consonants above 4 kHz from folding back as noise.
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        self.inputFormat = inputFormat
        self.continuation = continuation
        self.onLevel = onLevel
        self.meterDemand = meterDemand
        self.converter = converter
        self.targetFormat = target
    }

    func process(_ buffer: AVAudioPCMBuffer) {
        let ratio = targetFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        // The converter may ask for input more than once per call when it
        // resamples. Handing it the same buffer twice would duplicate
        // audio, so it gets the buffer exactly once and "no more for now"
        // after that.
        var supplied = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if supplied {
                inputStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            inputStatus.pointee = .haveData
            return buffer
        }
        guard status != .error, output.frameLength > 0, let channelData = output.floatChannelData else { return }

        let samples = Array(UnsafeBufferPointer(start: channelData[0], count: Int(output.frameLength)))
        continuation.yield(samples)

        // Only the on-screen meters read the level. With none showing (the
        // screen is off all night) skip the RMS and the main-actor hop.
        if levelGate.shouldPost(now: CFAbsoluteTimeGetCurrent(), meterWanted: meterDemand.isWanted) {
            onLevel(EnergyVoiceDetector.meterLevel(forRMS: EnergyVoiceDetector.rms(samples)))
        }
    }

    func finish() {
        continuation.finish()
    }
}
