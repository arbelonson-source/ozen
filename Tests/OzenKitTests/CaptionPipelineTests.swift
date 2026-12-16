import Testing
@testable import OzenKit
import Foundation
import Observation

// MARK: - Fakes

/// Scripted audio layer: the test decides the permission answer, the input
/// list, and pushes audio chunks by hand. Records every call so tests can
/// assert on ordering (e.g. "inputs were listed before the engine loaded").
@MainActor
final class FakeAudioCapturer: AudioCapturing {
    var availableInputs: [AudioInputDescriptor] = [
        AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic),
    ]
    var selectedInputUID: String?
    var inputInUse: String?
    var inputLevel: Float = 0
    var onInputsChanged: (@MainActor () -> Void)?
    var onCaptureLost: (@MainActor () -> Void)?
    var isRecoveringSession = false

    var permissionAnswer: AudioPermission = .granted
    var prepareError: Error?
    var startError: Error?
    /// Like the real session: capture can't start before one is prepared.
    var requiresPreparedSession = false
    private var isPrepared = false
    var calls: [String] = []
    /// Kept out of `calls` on purpose: tests read `calls.last` to see that
    /// capture was stopped, and handing the session back comes after that.
    private(set) var endSessionCalls = 0
    /// The real system refuses to end a session while capture still runs,
    /// and the session would then stay active: such calls are counted.
    private(set) var endSessionWhileCapturing = 0
    private var continuation: AsyncStream<[Float]>.Continuation?

    func requestPermission() async -> AudioPermission {
        calls.append("requestPermission")
        return permissionAnswer
    }

    /// When set, preparing waits here, like a real session activation
    /// that takes a while, until the test resumes it.
    var holdPrepare = false
    private var heldPrepare: CheckedContinuation<Void, Never>?
    var isHoldingPrepare: Bool { heldPrepare != nil }

    func releasePrepare() {
        heldPrepare?.resume()
        heldPrepare = nil
    }

    /// The input each `prepareSession` asked for, in order.
    var preparedFor: [String?] = []

    func prepareSession(preferredInputUID: String?) async throws {
        calls.append("prepareSession")
        preparedFor.append(preferredInputUID)
        if holdPrepare {
            await withCheckedContinuation { heldPrepare = $0 }
        }
        if let prepareError { throw prepareError }
        isPrepared = true
        selectedInputUID = AudioRoutePolicy.resolveSelection(
            available: availableInputs, preferredUID: preferredInputUID, currentUID: selectedInputUID
        )
    }

    func startCapture() throws -> AsyncStream<[Float]> {
        calls.append("startCapture")
        if let startError { throw startError }
        if requiresPreparedSession && !isPrepared { throw NSError(domain: "FakeAudio", code: 2) }
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        self.continuation = continuation
        return stream
    }

    func stopCapture() {
        calls.append("stopCapture")
        continuation?.finish()
        continuation = nil
    }

    func endSession() {
        endSessionCalls += 1
        if continuation != nil { endSessionWhileCapturing += 1 }
        isPrepared = false
    }

    /// Inputs the system would report if asked again right now.
    var inputsOnRefresh: [AudioInputDescriptor]?

    func refreshInputs() {
        calls.append("refreshInputs")
        if let inputsOnRefresh {
            availableInputs = inputsOnRefresh
        }
    }

    func selectInput(uid: String) throws {
        calls.append("selectInput:\(uid)")
        guard availableInputs.contains(where: { $0.uid == uid }) else {
            throw NSError(domain: "FakeAudio", code: 1)
        }
        selectedInputUID = uid
    }

    /// Chunks handed to the capture stream, to compare with how many the
    /// pipeline has taken.
    private(set) var chunksPushed = 0

    func push(_ samples: [Float]) {
        guard let continuation else { return }
        chunksPushed += 1
        continuation.yield(samples)
    }

    func simulateRouteChange(inputs: [AudioInputDescriptor]) {
        availableInputs = inputs
        onInputsChanged?()
    }
}

/// Holds a `FakeEngine.prepare()` call suspended until a test releases it,
/// so an in-flight preparation can be driven from outside with no guessing
/// about scheduling order.
actor PrepareGate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
}

/// A switch a test turns off on the main actor and a fake's main-actor
/// hook reads: a hook already in flight when the test moves on sees the
/// change, where swapping the hook itself out would not stop it.
@MainActor
final class TestSwitch {
    var isOn: Bool

    init(_ isOn: Bool) {
        self.isOn = isOn
    }
}

/// Scripted engine: the test hands it an availability answer, optional
/// progress updates to emit during `prepare`, and a channel to push tokens
/// through. Also records how many times it was constructed via the factory
/// so engine caching across restarts is observable.
final class FakeEngine: TranscriptionEngine, @unchecked Sendable {
    let kind: TranscriptionEngineKind
    var availability: EngineAvailability {
        get { lock.withLock { storedAvailability } }
        set { lock.withLock { storedAvailability = newValue } }
    }
    private var storedAvailability: EngineAvailability
    let progressUpdates: [EnginePreparationProgress]
    /// Runs on the main actor in the middle of `prepare`, so a test can
    /// inspect pipeline state at that exact moment.
    var duringPrepare: (@MainActor () -> Void)?
    /// Parks `prepare` right after it starts, until the test opens it, so a
    /// test can hold one preparation genuinely in flight while it drives
    /// the pipeline from outside.
    var prepareGate: PrepareGate?
    var afterProgressGate: PrepareGate?
    /// Parks `stream` before it reads any audio, like a model that is
    /// still loading or running behind: chunks pile up unread.
    var streamGate: PrepareGate?
    /// Runs after each chunk `stream` reads, with that chunk; the read loop
    /// waits for it, so a test can park the engine at an exact point.
    var afterChunk: (@Sendable ([Float]) async -> Void)?
    /// Whether this engine says how far its decoding has got, like the
    /// phone's model; see `reportDecoded`.
    var reportsDecoding = false
    var reportsDecodeProgress: Bool { reportsDecoding }
    private var decodeReport: (@Sendable (Int, Int) -> Void)?

    /// Parks `setDecodeProgress` until the test opens it.
    var decodeProgressGate: PrepareGate?
    private(set) var streamsStarted = 0

    func setPhoneModelCheck(_ check: @escaping @Sendable () async -> Bool) async {
        lock.withLock { phoneModelCheck = check }
    }

    func askPhoneModelCheck() async -> Bool? {
        let check = lock.withLock { phoneModelCheck }
        return await check?()
    }

    private var phoneModelCheck: (@Sendable () async -> Bool)?

    func setDecodeProgress(_ report: (@Sendable (_ position: Int, _ tokens: Int) -> Void)?) async {
        lock.withLock { decodeReport = report }
        await decodeProgressGate?.wait()
    }

    /// Says the decoding has got through this many samples of the stream,
    /// with `tokens` yielded so far (as the real engine counts them).
    func reportDecoded(_ position: Int, tokens: Int = 0) {
        lock.withLock { decodeReport }?(position, tokens)
    }
    /// Waits this long between progress reports, as a real download does.
    var progressSpacing: Duration?
    /// Megabytes `prepare` would still download; nil when the model is there.
    var pendingDownload: Int?
    var prepareCount: Int { lock.withLock { prepares } }
    private var prepares = 0
    /// Preparations parked at `prepareGate` right now. A test waiting for
    /// one to be held waits on this, not on `prepareCount`: a preparation
    /// that starts between installing the gate and reading the count is
    /// counted and then held, and the count never moves again.
    var heldPrepares: Int { lock.withLock { held } }
    private var held = 0
    private let lock = NSLock()
    private var tokenContinuation: AsyncThrowingStream<TranscriptToken, Error>.Continuation?
    private(set) var chunksSeen = 0
    private var heardSamples: [Float] = []
    /// Every sample `stream` was handed, in order.
    var samplesSeen: [Float] { lock.withLock { heardSamples } }
    private var vocabularyHistory: [[String]] = []
    /// Every list handed to `setVocabulary`, in order.
    var vocabularySeen: [[String]] { lock.withLock { vocabularyHistory } }

    init(
        kind: TranscriptionEngineKind = .whisperKit,
        availability: EngineAvailability = .available,
        progressUpdates: [EnginePreparationProgress] = []
    ) {
        self.kind = kind
        self.storedAvailability = availability
        self.progressUpdates = progressUpdates
    }

    func prepare(
        languageCode: String,
        progress: @escaping @Sendable (EnginePreparationProgress) -> Void
    ) async -> EngineAvailability {
        lock.withLock { prepares += 1 }
        if let prepareGate {
            lock.withLock { held += 1 }
            await prepareGate.wait()
            lock.withLock { held -= 1 }
        }
        for update in progressUpdates {
            progress(update)
            if let progressSpacing {
                try? await Task.sleep(for: progressSpacing)
            } else {
                await Task.yield()
            }
        }
        await afterProgressGate?.wait()
        if lock.withLock({ () -> Bool in defer { cancelPending = false }; return cancelPending }) {
            return .unavailable(.modelDownloadFailed, "cancelled")
        }
        if let duringPrepare {
            await MainActor.run { duringPrepare() }
        }
        return availability
    }

    private(set) var downloadCancels = 0
    private var cancelPending = false

    func cancelDownload() async {
        lock.withLock {
            downloadCancels += 1
            cancelPending = true
        }
        await afterProgressGate?.open()
    }

    private(set) var pendingDownloadChecks = 0
    /// Free space the download needs at its peak; nil means the download.
    var pendingInstall: Int?

    func pendingInstallMegabytes() async -> Int? {
        lock.withLock { pendingInstall ?? pendingDownload }
    }

    /// Runs on the main actor each time `pendingDownloadMegabytes` is asked.
    var duringPendingDownloadCheck: (@MainActor () -> Void)?

    func pendingDownloadMegabytes() async -> Int? {
        if let duringPendingDownloadCheck {
            await MainActor.run { duringPendingDownloadCheck() }
        }
        return lock.withLock {
            pendingDownloadChecks += 1
            return pendingDownload
        }
    }

    func stream(languageCode: String, audio: AsyncStream<[Float]>) -> AsyncThrowingStream<TranscriptToken, Error> {
        lock.withLock { streamsStarted += 1 }
        return AsyncThrowingStream { continuation in
            lock.withLock { tokenContinuation = continuation }
            Task {
                await self.streamGate?.wait()
                for await chunk in audio {
                    self.lock.withLock {
                        self.chunksSeen += 1
                        self.heardSamples.append(contentsOf: chunk)
                    }
                    await self.afterChunk?(chunk)
                }
            }
        }
    }

    func setVocabulary(_ terms: [String]) async {
        lock.withLock { vocabularyHistory.append(terms) }
    }

    /// Whether this engine says when its stream is connected, like the cloud's.
    var connects: Bool {
        get { lock.withLock { storedConnects } }
        set { lock.withLock { storedConnects = newValue } }
    }
    private var storedConnects = false
    private var connectionReport: (@Sendable () -> Void)?
    var reportsConnection: Bool { connects }

    func setConnectionReport(_ report: (@Sendable () -> Void)?) async {
        lock.withLock { connectionReport = report }
    }

    /// The service says the stream is open.
    func connect() {
        lock.withLock { connectionReport }?()
    }

    private var cellularHistory: [Bool] = []
    /// Every answer handed to `setCellularDownloadAllowed`, in order.
    var cellularAllowedSeen: [Bool] { lock.withLock { cellularHistory } }

    func setCellularDownloadAllowed(_ allowed: Bool) async {
        lock.withLock { cellularHistory.append(allowed) }
    }

    func emit(_ token: TranscriptToken) {
        lock.withLock { tokenContinuation }?.yield(token)
    }

    func endStream(throwing error: Error? = nil) {
        let continuation = lock.withLock { tokenContinuation }
        if let error {
            continuation?.finish(throwing: error)
        } else {
            continuation?.finish()
        }
    }
}

struct FakeEmbedder: SpeakerEmbedding {
    /// A window of positive samples is one "voice", a window of the others
    /// the second; a window with both embeds as the mix of the two, so a
    /// test can put two speakers in one window deterministically.
    func embed(samples: [Float], sampleRate: Double) -> [Float]? {
        guard !samples.isEmpty else { return nil }
        if samples.allSatisfy({ $0 == 0.25 }) { return [0, 0, 1] }
        if samples.allSatisfy({ $0 == 0.3 }) { return [0.3, 0, 0.95] }
        if samples.allSatisfy({ $0 == 0.35 }) { return [0, 0.3, 0.95] }
        let positive = Float(samples.filter { $0 > 0 }.count)
        let total = Float(samples.count)
        return [positive / total, (total - positive) / total, 0]
    }
}

struct TestError: Error {}

/// Holds every embedding until the test lets it go, like the first one of
/// a session while the model loads.
final class GatedEmbedder: SpeakerEmbedding, @unchecked Sendable {
    private let gate = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var entered = 0
    var callsStarted: Int { lock.withLock { entered } }

    func embed(samples: [Float], sampleRate: Double) -> [Float]? {
        lock.withLock { entered += 1 }
        gate.wait()
        return FakeEmbedder().embed(samples: samples, sampleRate: sampleRate)
    }

    func release() { gate.signal() }
}

/// Scripted sound classifier: the test pushes observations by hand.
final class FakeSoundDetector: SoundEventDetecting, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<SoundObservation>.Continuation?
    private(set) var chunksSeen = 0

    func observations(audio: AsyncStream<[Float]>) -> AsyncStream<SoundObservation> {
        AsyncStream { continuation in
            lock.withLock { self.continuation = continuation }
            Task {
                for await _ in audio {
                    self.lock.withLock { self.chunksSeen += 1 }
                }
                continuation.finish()
            }
        }
    }

    func push(_ observation: SoundObservation) {
        lock.withLock { continuation }?.yield(observation)
    }

    /// The classifier giving up on its own, mid-session.
    func finish() {
        lock.withLock { continuation }?.finish()
    }
}

/// A classifier the test can break and mend, run through the same
/// supervisor the real detectors use. Every chunk is a hundred seconds
/// on its clock, so restarts are never held up by their spacing.
final class FlakySoundDetector: SoundEventDetecting, @unchecked Sendable {
    private let lock = NSLock()
    private var broken: Bool
    private(set) var restarts = 0

    init(broken: Bool) { self.broken = broken }

    func setBroken(_ value: Bool) { lock.withLock { broken = value } }

    func observations(audio: AsyncStream<[Float]>) -> AsyncStream<SoundObservation> {
        observations(audio: audio, availability: { _ in })
    }

    func observations(audio: AsyncStream<[Float]>, availability: @escaping @Sendable (Bool) -> Void) -> AsyncStream<SoundObservation> {
        AsyncStream { continuation in
            Task {
                var supervisor = SoundClassifierSupervisor(budget: RestartBudget(limit: 5, windowSeconds: 600, minimumSpacingSeconds: 15))
                var working = !self.lock.withLock { self.broken }
                var clock = 0.0
                for await _ in audio {
                    clock += 100
                    if working, self.lock.withLock({ self.broken }) { working = false }
                    if supervisor.step(hasWorkingClassifier: working, at: clock) == .restart {
                        self.lock.withLock { self.restarts += 1 }
                        working = !self.lock.withLock { self.broken }
                        if !working { supervisor.restartGaveNoClassifier() }
                    }
                    if let change = supervisor.takeChange() { availability(change) }
                }
                continuation.finish()
            }
        }
    }
}

/// A classifier whose availability reports the test sends by hand, one
/// reporter per run the pipeline started.
final class ReportingSoundDetector: SoundEventDetecting, @unchecked Sendable {
    private let lock = NSLock()
    private var reporters: [@Sendable (Bool) -> Void] = []

    var runs: Int { lock.withLock { reporters.count } }

    func report(_ available: Bool, run: Int) {
        let reporter = lock.withLock { reporters[run] }
        reporter(available)
    }

    func observations(audio: AsyncStream<[Float]>) -> AsyncStream<SoundObservation> {
        observations(audio: audio, availability: { _ in })
    }

    func observations(audio: AsyncStream<[Float]>, availability: @escaping @Sendable (Bool) -> Void) -> AsyncStream<SoundObservation> {
        lock.withLock { reporters.append(availability) }
        return AsyncStream { continuation in
            Task {
                for await _ in audio {}
                continuation.finish()
            }
        }
    }
}

// MARK: - Helpers

@MainActor
private func makePipeline(
    audio: FakeAudioCapturer = FakeAudioCapturer(),
    engines: [TranscriptionEngineKind: FakeEngine] = [.whisperKit: FakeEngine()],
    soundDetector: (any SoundEventDetecting)? = nil,
    recovery: AutoRecoveryPolicy = .disabled,
    audioWatchdog: AudioStallWatchdog = .disabled,
    now: @escaping @Sendable () -> TimeInterval = { 1_000 }
) -> (CaptionPipeline, FakeAudioCapturer, FactoryLog) {
    let log = FactoryLog()
    let pipeline = CaptionPipeline(
        audio: audio,
        engineFactory: { settings in
            log.calls += 1
            return engines[settings.engine] ?? FakeEngine(kind: settings.engine)
        },
        embedder: FakeEmbedder(),
        soundDetector: soundDetector,
        recovery: recovery,
        audioWatchdog: audioWatchdog,
        now: now,
        buzzClock: now
    )
    pipeline.slowLoadWait = { try? await Task.sleep(for: .seconds(86_400)) }
    return (pipeline, audio, log)
}

/// Every engine a factory built, held weakly, to see which are still alive.
@MainActor
final class BuiltEngines {
    private var references: [() -> FakeEngine?] = []

    var count: Int { references.count }
    var aliveCount: Int { references.filter { $0() != nil }.count }

    func add(_ engine: FakeEngine) {
        references.append { [weak engine] in engine }
    }
}

@MainActor
final class FactoryLog {
    var calls = 0
}

@MainActor
private func token(_ id: UUID, _ text: String, final: Bool = false, at time: TimeInterval = 1_000) -> TranscriptToken {
    TranscriptToken(utteranceID: id, text: text, isFinal: final, timestamp: time)
}

// MARK: - Tests

@Suite("CaptionPipeline startup sequence")
@MainActor
struct CaptionPipelineStartupTests {
    @Test("happy path lands in .listening and asks for permission, session, then capture, in that order")
    func happyPath() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        #expect(pipeline.phase == .listening)
        #expect(pipeline.activeEngineKind == .whisperKit)
        #expect(audio.calls == ["requestPermission", "prepareSession", "startCapture"])
        #expect(pipeline.stats.sessionStartedAt == 1_000)
    }

    @Test("microphones are listed BEFORE the engine is prepared, not after")
    func inputsListedBeforeEngineLoads() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var inputsSeenDuringPrepare: [AudioInputDescriptor] = []
        var phaseSeenDuringPrepare: PipelinePhase = .idle
        engine.duringPrepare = {
            inputsSeenDuringPrepare = pipeline.availableInputs
            phaseSeenDuringPrepare = pipeline.phase
        }

        await pipeline.start(settings: .default)

        #expect(inputsSeenDuringPrepare.map(\.uid) == ["builtin"])
        #expect(phaseSeenDuringPrepare.preparationProgress != nil)
        #expect(pipeline.selectedInputUID == "builtin")
    }

    @Test("engine progress updates are reflected in the phase while preparing")
    func progressIsSurfaced() async {
        let updates = [
            EnginePreparationProgress(stage: .downloadingModel, fraction: 0.25, detail: "small"),
            EnginePreparationProgress(stage: .loadingModel),
        ]
        let engine = FakeEngine(progressUpdates: updates)
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var seen: [EnginePreparationProgress] = []
        engine.duringPrepare = {
            if let progress = pipeline.phase.preparationProgress { seen.append(progress) }
        }

        await pipeline.start(settings: .default)

        // The last update emitted is the one visible when prepare finishes.
        #expect(seen.last == updates.last)
        #expect(pipeline.phase == .listening)
    }

    @Test("a download's progress replaces what's on screen only at another whole percent")
    func progressShownByWholePercent() async {
        let updates = [0.100, 0.101, 0.104, 0.106, 0.107].map {
            EnginePreparationProgress(stage: .downloadingModel, fraction: $0, detail: "small")
        }
        let engine = FakeEngine(progressUpdates: updates)
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var shown: Double?
        engine.duringPrepare = { shown = pipeline.phase.preparationProgress?.fraction }

        await pipeline.start(settings: .default)

        #expect(shown == 0.106)
    }

    @Test("denied microphone permission fails without ever touching the engine or session")
    func permissionDenied() async {
        let audio = FakeAudioCapturer()
        audio.permissionAnswer = .denied
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: engine])
        defer { pipeline.stop() }

        await pipeline.start(settings: .default)

        #expect(pipeline.phase.failure?.kind == .microphonePermissionDenied)
        #expect(pipeline.phase.failure?.isRetryableInApp == false)
        #expect(pipeline.phase.failure?.needsSystemSettings == true)
        #expect(engine.prepareCount == 0)
        #expect(!audio.calls.contains("prepareSession"))
    }

    @Test("stopped while the audio session is still being set up: nothing starts once it's ready")
    func stoppedDuringSessionSetup() async {
        let audio = FakeAudioCapturer()
        audio.holdPrepare = true
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: engine])
        defer { pipeline.stop() }

        let starting = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { audio.isHoldingPrepare })
        pipeline.stop()
        audio.releasePrepare()
        await starting.value

        #expect(!audio.calls.contains("startCapture"))
        #expect(engine.prepareCount == 0)
        #expect(pipeline.phase.failure == nil)
    }

    @Test("an engine that reports itself unavailable produces a structured failure with a suggestion")
    func engineUnavailable() async {
        let why = EngineUnavailability(kind: .languageNotSupportedOnDevice, detail: "he-IL on-device model missing")
        let engine = FakeEngine(kind: .appleSpeech, availability: .unavailable(why))
        var settings = AppSettings.default
        settings.engine = .appleSpeech
        let (pipeline, audio, _) = makePipeline(engines: [.appleSpeech: engine])
        defer { pipeline.stop() }

        await pipeline.start(settings: settings)

        #expect(pipeline.phase.failure?.kind == .engineUnavailable)
        #expect(pipeline.phase.failure?.engineUnavailability == why)
        #expect(pipeline.phase.failure?.suggestsOtherEngine == true)
        #expect(pipeline.phase.failure?.isRetryableInApp == true)
        #expect(!audio.calls.contains("startCapture"))
        // Inputs stay listed even though the engine failed - the mic
        // picker must keep working so the user can fix things.
        #expect(pipeline.availableInputs.count == 1)
    }

    @Test("a denied speech permission is not retryable in-app")
    func speechPermissionDeniedNotRetryable() async {
        let why = EngineUnavailability(kind: .permissionDenied, detail: "SFSpeechRecognizer denied")
        let engine = FakeEngine(kind: .appleSpeech, availability: .unavailable(why))
        var settings = AppSettings.default
        settings.engine = .appleSpeech
        let (pipeline, _, _) = makePipeline(engines: [.appleSpeech: engine])
        defer { pipeline.stop() }

        await pipeline.start(settings: settings)

        #expect(pipeline.phase.failure?.isRetryableInApp == false)
        #expect(pipeline.phase.failure?.suggestsOtherEngine == false)
    }

    @Test("a broken audio session fails with .audioSessionFailed")
    func audioSessionFails() async {
        let audio = FakeAudioCapturer()
        audio.prepareError = TestError()
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }

        await pipeline.start(settings: .default)

        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
        #expect(pipeline.phase.failure?.isRetryableInApp == true)
    }

    @Test("no inputs at all is its own failure, not a silent empty picker")
    func noInputs() async {
        let audio = FakeAudioCapturer()
        audio.availableInputs = []
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }

        await pipeline.start(settings: .default)

        #expect(pipeline.phase.failure?.kind == .noAudioInputs)
    }

    @Test("start() while already listening is a no-op")
    func startWhileListeningIsNoop() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        await pipeline.start(settings: .default)

        #expect(audio.calls.filter { $0 == "startCapture" }.count == 1)
    }
}

@Suite("CaptionPipeline tokens, segments and speakers")
@MainActor
struct CaptionPipelineTokenTests {
    final class Flag: @unchecked Sendable {
        var raised = false
    }

    @Test("audio coming in doesn't wake what watches for finished lines; a finished line does")
    func committedLineCountIsObservedOnItsOwn() async {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let chunksBefore = pipeline.stats.audioChunksReceived

        #expect(pipeline.listeningStartedAt == pipeline.stats.sessionStartedAt)
        let woken = Flag()
        withObservationTracking {
            _ = pipeline.committedLineCount
            _ = pipeline.listeningStartedAt
        } onChange: { woken.raised = true }
        for _ in 0..<5 {
            audio.push([Float](repeating: 0.01, count: 1_600))
        }
        #expect(await eventually { pipeline.stats.audioChunksReceived >= chunksBefore + 5 })
        #expect(!woken.raised)

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "שלום", isFinal: true, timestamp: 1_000))
        #expect(await eventually { pipeline.committedLineCount == 1 })
        #expect(woken.raised)
    }

    @Test("a finished line can be rewritten by hand, a line still being heard cannot")
    func replaceTextOnlyOnFinishedLines() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        let done = UUID()
        engine.emit(token(done, "I saw aval", final: true))
        engine.emit(token(open, "and aval again", final: false))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.replaceText(ofSegment: done, with: "I saw Avi"))
        #expect(!pipeline.replaceText(ofSegment: open, with: "and Avi again"))
        #expect(pipeline.segments.map(\.text) == ["I saw Avi", "and aval again"])
    }

    @Test("the invisible direction mark the Hebrew model starts some lines with never reaches the saved line")
    func directionMarksAreDropped() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        engine.emit(token(UUID(), "\u{202B}שלום סבתא\u{202C}", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.segments.first?.text == "שלום סבתא")
    }

    @Test("the last sound heard is kept in memory for a marked problem, and forgotten when captions stop")
    func keepsRecentAudio() async {
        let audio = FakeAudioCapturer()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: FakeEngine()])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.phase == .listening })
        audio.push([0.25, -0.5, 0.75])
        #expect(await eventually { pipeline.recentAudioSamples == [0.25, -0.5, 0.75] })
        pipeline.stop()
        #expect(pipeline.recentAudioSamples.isEmpty)
    }

    @Test("sound heard while the voice reader works on a voice is kept at once, for a marked problem and the home computer's replay")
    func recentAudioDoesNotWaitForTheVoiceReader() async {
        let audio = FakeAudioCapturer()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in FakeEngine() }, embedder: embedder, recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.phase == .listening })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { embedder.callsStarted == 1 })
        audio.push([0.25, -0.5, 0.75])
        #expect(await eventually(within: .seconds(2)) { pipeline.recentAudioSamples.count == 24_003 })
        #expect(Array(pipeline.recentAudioSamples.suffix(3)) == [0.25, -0.5, 0.75])
        embedder.release()
        pipeline.stop()
    }

    @Test("only the last 30 seconds of sound are kept, as the troubleshooting guide tells her")
    func keepsOnlyTheLastHalfMinute() async throws {
        let audio = FakeAudioCapturer()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: FakeEngine()])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.phase == .listening })
        for second in 0..<31 {
            audio.push([Float](repeating: Float(second) / 1_000, count: 16_000))
        }
        #expect(await eventually { pipeline.recentAudioSamples.last == Float(30) / 1_000 })
        let kept = pipeline.recentAudioSamples
        #expect(kept.count == 30 * 16_000)
        #expect(kept.first == Float(1) / 1_000)
        pipeline.stop()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let guide = try String(contentsOf: root.appendingPathComponent("docs/troubleshooting.md"), encoding: .utf8)
        #expect(guide.contains("keeps the last \(kept.count / 16_000) seconds of sound"))
    }

    @Test("the report's noise floor and margin are the voice detector's own, in decibels")
    func reportFloorAndMargin() async throws {
        let audio = FakeAudioCapturer()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: FakeEngine()])
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.phase == .listening })
        let chunk = [Float](repeating: 0.003, count: 688)
        var detector = EnergyVoiceDetector()
        _ = detector.isSpeech(chunk)
        audio.push(chunk)
        #expect(await eventually { pipeline.stats.noiseFloorDecibels != nil })
        let floor = try #require(pipeline.stats.noiseFloorDecibels)
        let margin = try #require(pipeline.stats.noiseMarginDecibels)
        #expect(abs(floor - Double(20 * log10(detector.noiseFloor))) < 0.01)
        #expect(abs(margin - Double(20 * log10(detector.currentNoiseFloorRatio))) < 0.01)
        // A new session starts at the cautious margin, about 8 dB.
        #expect(abs(margin - 8) < 0.1)
        pipeline.stop()
    }

    @Test("tokens become segments; the same utterance updates in place; final commits it")
    func tokensBecomeSegments() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let id = UUID()

        engine.emit(token(id, "שלום"))
        #expect(await eventually { pipeline.segments.count == 1 })
        engine.emit(token(id, "שלום סבתא"))
        #expect(await eventually { pipeline.segments.first?.text == "שלום סבתא" })
        #expect(pipeline.segments.first?.isCommitted == false)

        engine.emit(token(id, "שלום סבתא", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.segments.count == 1)
        #expect(pipeline.stats.tokensReceived == 3)
        #expect(pipeline.stats.segmentsCommitted == 1)
        #expect(pipeline.committedLineCount == 1)
    }

    @Test("a segment the engine never finalizes is committed by the stale timer")
    func staleCommit() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine], now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let id = UUID()
        engine.emit(token(id, "מילה", at: 1_000))
        #expect(await eventually { pipeline.segments.count == 1 })

        // Longer than the old 1.2 s threshold and longer than a Whisper
        // final pass takes: the line must still be open.
        pipeline.commitStaleSegments(now: 1_004.5)
        #expect(pipeline.segments.first?.isCommitted == false)
        #expect(pipeline.stats.hasOpenLine)

        pipeline.commitStaleSegments(now: 1_000 + CaptionStabilizer.defaultSilenceCommitThreshold + 0.5)
        #expect(pipeline.segments.first?.isCommitted == true)
        #expect(pipeline.stats.segmentsCommitted == 1)
        #expect(!pipeline.stats.hasOpenLine)
    }

    @Test("while listening, the stale timer commits such a line by itself", .timeLimit(.minutes(1)))
    func staleTimerRunsWhileListening() async {
        let engine = FakeEngine()
        let clock = TestClock()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine], audioWatchdog: .disabled, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        engine.emit(token(UUID(), "מילה", at: clock.now))
        #expect(await eventually { pipeline.segments.count == 1 })
        clock.advance(CaptionStabilizer.defaultSilenceCommitThreshold + 0.5)
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.phase.isListening)
    }

    @Test("a live update, a pause, then the engine's final: the line stays open until the final arrives")
    func finalPassIsNotRaced() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine], now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let id = UUID()
        engine.emit(token(id, "מה שלו", at: 1_000))
        #expect(await eventually { pipeline.segments.count == 1 })

        // A 1 s pause ends the utterance and the careful final pass takes
        // ~1 s more on a phone; the stale timer ticks in between.
        pipeline.commitStaleSegments(now: 1_002.2)
        #expect(pipeline.segments.first?.isCommitted == false)

        engine.emit(token(id, "מה שלומך?", final: true, at: 1_002.3))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.segments.first?.text == "מה שלומך?")
        #expect(pipeline.stats.segmentsCommitted == 1)
    }

    @Test("a slow engine's final after the safety net closed its line wakes VoiceOver again, yet the line is counted once")
    func lateFinalAfterTheSafetyNet() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine], now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let wait = CaptionStabilizer.defaultSilenceCommitThreshold + 0.5

        // The final comes straight after the guess, with a word changed:
        // VoiceOver read the guess, so it has to hear of the correction
        // now, not with whatever line finishes next.
        let corrected = UUID()
        engine.emit(token(corrected, "מה שלו", at: 1_000))
        #expect(await eventually { pipeline.segments.count == 1 })
        pipeline.commitStaleSegments(now: 1_000 + wait)
        #expect(pipeline.committedLineCount == 1)
        engine.emit(token(corrected, "מה שלומך?", final: true, at: 1_008))
        #expect(await eventually { pipeline.segments.first?.isSettled == true })
        #expect(pipeline.committedLineCount == 2)
        #expect(pipeline.stats.segmentsCommitted == 1)

        // Reopened by a live pass, closed by the safety net again, then
        // finished: still one line.
        let reopened = UUID()
        engine.emit(token(reopened, "ביום", at: 1_010))
        #expect(await eventually { pipeline.segments.count == 2 })
        pipeline.commitStaleSegments(now: 1_010 + wait)
        engine.emit(token(reopened, "ביום שלישי", at: 1_018))
        #expect(await eventually { pipeline.segments.last?.text == "ביום שלישי" })
        #expect(pipeline.segments.last?.isCommitted == false)
        pipeline.commitStaleSegments(now: 1_018 + wait)
        #expect(pipeline.committedLineCount == 4)
        engine.emit(token(reopened, "ביום שלישי בבוקר", final: true, at: 1_026))
        #expect(await eventually { pipeline.segments.last?.isSettled == true })
        #expect(pipeline.committedLineCount == 5)
        #expect(pipeline.stats.segmentsCommitted == 2)
    }

    @Test("a slow embedding names the line that was being said, not one that started meanwhile")
    func slowEmbeddingKeepsItsLine() async {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: embedder, recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        let first = UUID()
        engine.emit(token(first, "שלום"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { embedder.callsStarted == 1 })

        let second = UUID()
        engine.emit(token(first, "שלום", final: true))
        engine.emit(token(second, "מה נשמע"))
        #expect(await eventually { pipeline.segments.count == 2 })
        embedder.release()

        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        #expect(pipeline.segments.last?.speakerClusterID == nil)
    }

    @Test("deleting one of two saved prints under a name stops only that print naming anyone")
    func forgetOneProfile() {
        let (pipeline, _, _) = makePipeline()
        let good = SpeakerProfile(name: "Savta", embedding: [1, 0, 0])
        let wrong = SpeakerProfile(name: "Savta", embedding: [0, 1, 0])
        pipeline.enroll(profile: good)
        pipeline.enroll(profile: wrong)
        pipeline.forgetProfile(id: wrong.id)
        #expect(pipeline.speakerClusters.filter { $0.name == "Savta" }.count == 1)
        #expect(pipeline.speakerClusters.first { $0.name == "Savta" }?.centroid == [1, 0, 0])
    }

    @Test("audio windows are embedded and the pending utterance gets a speaker cluster")
    func speakerAssignment() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        let id = UUID()
        engine.emit(token(id, "מי מדבר"))
        #expect(await eventually { pipeline.segments.count == 1 })

        // 1.5 s at 16 kHz is the embedding window; one positive-led window
        // is "speaker A".
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        #expect(pipeline.speakerClusters.count == 1)
        #expect(pipeline.stats.speakerClustersOpened == 1)
        #expect(pipeline.stats.audioSecondsReceived == 1.5)

        // A different voice on the next utterance opens a second cluster.
        let id2 = UUID()
        engine.emit(token(id, "מי מדבר", final: true))
        engine.emit(token(id2, "אני"))
        #expect(await eventually { pipeline.segments.count == 2 })
        audio.push([Float](repeating: -0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.last?.speakerClusterID == 1 })
        #expect(pipeline.speakerClusters.count == 2)
        #expect(pipeline.displayName(for: pipeline.segments[0]) != pipeline.displayName(for: pipeline.segments[1]))
    }

    @Test("clearing the captions starts the voices over: an unnamed voice is new again, named people stay")
    func clearingStartsVoicesOver() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        pipeline.enroll(profile: SpeakerProfile(name: "דנה", embedding: [0, 1, 0]))
        await pipeline.start(settings: .default)
        engine.emit(token(UUID(), "מי מדבר"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 2 })

        pipeline.clearTranscript()
        #expect(pipeline.speakerClusters.map(\.name) == ["דנה"])
    }

    @Test("a speaker found while a line is being written stays on it when the line is closed after a pause")
    func speakerSurvivesStaleCommit() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        engine.emit(token(UUID(), "מי מדבר"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })

        pipeline.commitStaleSegments(now: Date().timeIntervalSince1970 + 3_600)
        #expect(pipeline.segments.first?.isCommitted == true)
        #expect(pipeline.segments.first?.speakerClusterID != nil)
    }

    @Test("a custom embedder's own recommended threshold is used at the untouched app default, not CAM++'s")
    func embedderRecommendedThresholdUsedAtDefault() async {
        struct ThresholdTestEmbedder: SpeakerEmbedding {
            let recommendedSimilarityThreshold: Float = 0.75
            func embed(samples: [Float], sampleRate: Double) -> [Float]? {
                guard let first = samples.first else { return nil }
                // Cosine similarity of exactly 0.6 to each other: below this
                // embedder's own 0.75, but above CAM++'s 0.45 default.
                return first > 0 ? [1, 0] : [0.6, 0.8]
            }
        }
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        // The lines' clock, as in makePipeline: on the real clock a line
        // stamped 1,000 is long stale, and the next tick closed it before
        // the voice windows could name it.
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: ThresholdTestEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        let id = UUID()
        engine.emit(token(id, "מי מדבר"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        #expect(pipeline.speakerClusters.count == 1)

        let id2 = UUID()
        engine.emit(token(id, "מי מדבר", final: true))
        engine.emit(token(id2, "אני"))
        #expect(await eventually { pipeline.segments.count == 2 })
        // Below its own threshold but not by much: two windows of the new
        // voice make a speaker (a single one is held as a doubtful window).
        audio.push([Float](repeating: -0.5, count: 24_000))
        audio.push([Float](repeating: -0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.last?.speakerClusterID == 1 })
        #expect(pipeline.speakerClusters.count == 2)
    }

    @Test("naming a speaker returns the centroid for persistence and renames the cluster")
    func nameSpeaker() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let id = UUID()
        engine.emit(token(id, "היי"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })

        let centroid = pipeline.nameSpeaker(of: pipeline.segments[0], name: "סבתא")
        #expect(centroid == [1, 0, 0])
        #expect(pipeline.displayName(for: pipeline.segments[0]) == "סבתא")
    }

    @Test("an enrolled profile names the matching voice from its first window")
    func enrolledProfileNamesFirstUtterance() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        pipeline.enroll(profile: SpeakerProfile(name: "דנה", embedding: [1, 0, 0]))
        await pipeline.start(settings: .default)
        let id = UUID()
        engine.emit(token(id, "היי"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })

        #expect(pipeline.displayName(for: pipeline.segments[0]) == "דנה")
        #expect(pipeline.stats.speakerClustersOpened == 0)
    }

    @Test("with no voice model to compare against, no saved voice print is called out of date")
    func noVoiceModelKeepsPrints() async {
        struct NoModel: SpeakerEmbedding {
            func embed(samples: [Float], sampleRate: Double) -> [Float]? { nil }
        }
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in FakeEngine() },
            embedder: NoModel(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        #expect(pipeline.canRecognize(SpeakerProfile(name: "דנה", embedding: [1, 0])))
    }

    @Test("a profile saved by a different, since-replaced embedder is not seeded as a phantom speaker")
    func mismatchedProfileLengthIsNotEnrolled() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        // FakeEmbedder always returns length-3 vectors; this profile is
        // from a shorter, older embedder and can never match live speech.
        let old = SpeakerProfile(name: "דנה", embedding: [1, 0])
        #expect(!pipeline.canRecognize(old))
        #expect(pipeline.canRecognize(SpeakerProfile(name: "דנה", embedding: [1, 0, 0])))
        pipeline.enroll(profile: old)
        #expect(pipeline.speakerClusters.isEmpty)

        await pipeline.start(settings: .default)
        let id = UUID()
        engine.emit(token(id, "היי"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })

        #expect(pipeline.displayName(for: pipeline.segments[0]) != "דנה")
        #expect(pipeline.stats.speakerClustersOpened == 1)
    }

    @Test("clearTranscript empties segments but keeps listening")
    func clearTranscript() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        engine.emit(token(UUID(), "x"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()

        #expect(pipeline.segments.isEmpty)
        #expect(pipeline.phase == .listening)
    }

    @Test("a sentence still being said when the screen is cleared keeps the words said after the tap, without the cleared ones")
    func clearMidSentence() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "את המספר של"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא"))
        engine.emit(token(open, "את המספר של הרופא שלך", final: true))
        engine.emit(token(UUID(), "שלום", final: true))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["הרופא שלך", "שלום"])
    }

    @Test("clearing twice in one sentence keeps neither cleared part and still shows what came after")
    func clearTwiceMidSentence() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "את המספר של"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא"))
        #expect(await eventually { pipeline.segments.map(\.text) == ["הרופא"] })
        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא שלך", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.map(\.text) == ["שלך"])
    }

    @Test("a second clear after the engine briefly sent a shorter version still keeps every cleared word away")
    func secondClearAfterShorterResend() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "את המספר של הרופא שלך"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא שלך מחר"))
        #expect(await eventually { pipeline.segments.map(\.text) == ["מחר"] })
        engine.emit(token(open, "את המספר של הרופא"))
        #expect(await eventually { pipeline.stats.tokensReceived == 3 })
        #expect(pipeline.segments.map(\.text) == ["מחר"])
        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא שלך מחר בבוקר", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.map(\.text) == ["בבוקר"])
    }

    @Test("a cleared sentence the engine rewrites heavily comes back whole rather than losing what followed")
    func clearMidSentenceRewritten() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "את המספר של"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "עם מספר שלו הרופא", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.map(\.text) == ["עם מספר שלו הרופא"])
    }

    @Test("a finished line that turns out to be only cleared words still finishes what was shown after the tap, at once")
    func clearedFinalFinishesTheLeftover() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "את המספר של"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא שלך"))
        #expect(await eventually { pipeline.segments.map(\.text) == ["הרופא שלך"] })
        #expect(pipeline.segments.first?.isCommitted == false)
        engine.emit(token(open, "עם המספר של", final: true))
        #expect(await eventually(within: .seconds(2)) { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["הרופא שלך"])
    }

    @Test("clearing again after a rewrite came back whole keeps it away, instead of counting the first cleared words twice")
    func clearAgainAfterWholeRewrite() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "את המספר של"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "עם מספר שלו הרופא"))
        #expect(await eventually { pipeline.segments.map(\.text) == ["עם מספר שלו הרופא"] })
        pipeline.clearTranscript()
        engine.emit(token(open, "עם מספר שלו הרופא שלך", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.map(\.text) == ["שלך"])
    }

    @Test("a cleared sentence finished with a word written differently still keeps the cleared words away, and shows only what came after")
    func clearMidSentenceFinishedDifferently() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "אני צריך לקבוע תור לרופא עיניים"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "אני צריכה לקבוע תור לרופא עיניים ביום שלישי", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.map(\.text) == ["ביום שלישי"])

        let other = UUID()
        engine.emit(token(other, "את המספר של"))
        #expect(await eventually { pipeline.segments.count == 2 })
        pipeline.clearTranscript()
        engine.emit(token(other, "עם המספר של", final: true))
        engine.emit(token(UUID(), "שלום", final: true))
        #expect(await eventually { pipeline.segments.map(\.text) == ["שלום"] })
    }

    @Test("a cleared sentence finished with one cleared word left out still keeps the cleared words away")
    func clearMidSentenceFinishedWithAWordLeftOut() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "קבענו תור מחר"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "קבענו מחר בבוקר מוקדם", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.map(\.text) == ["בבוקר מוקדם"])
    }

    @Test("a cleared sentence the cloud finishes as one line per speaker keeps the cleared words away from the second speaker's line too")
    func clearedSentenceSplitIntoSpeakerTurns() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "שלום מה שלומך אני בסדר"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "שלום מה שלומך", final: true))
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "אני בסדר גמור", isFinal: true, timestamp: 1_000, startsNewSpeakerTurn: true))
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "איפה היית", isFinal: true, timestamp: 1_000, startsNewSpeakerTurn: true))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["גמור", "איפה היית"])
    }

    @Test("words shown after a clear are not shown twice when the cloud finishes the sentence with a second speaker")
    func wordsShownAfterClearNotRepeatedBySpeakerTurn() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "שלום מה שלומך אני"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "שלום מה שלומך אני בסדר גמור"))
        #expect(await eventually { pipeline.segments.map(\.text) == ["בסדר גמור"] })
        engine.emit(token(open, "שלום מה", final: true))
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "שלומך אני בסדר גמור ואתה", isFinal: true, timestamp: 1_000, startsNewSpeakerTurn: true))
        engine.emit(token(UUID(), "איפה היית", final: true))
        #expect(await eventually { pipeline.segments.last?.text == "איפה היית" })
        #expect(pipeline.segments.map(\.text) == ["בסדר גמור", "ואתה", "איפה היית"])
    }
}

@Suite("CaptionPipeline lifecycle: stop, restart, retry, pause")
@MainActor
struct CaptionPipelineLifecycleTests {
    @Test("the engine stream ending on its own while listening is surfaced as a retryable failure")
    func engineStreamEndsUnexpectedly() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        engine.endStream(throwing: TestError())

        #expect(await eventually { pipeline.phase.failure != nil })
        #expect(pipeline.phase.failure?.kind == .transcriptionStopped)
        #expect(pipeline.phase.failure?.isRetryableInApp == true)
        #expect(audio.calls.last == "stopCapture")
    }

    @Test("a sound choice, the speaker sensitivity or the microphone changed while listening stays after an automatic retry")
    func liveChoicesSurviveAutomaticRetry() async {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        audio.availableInputs.append(AudioInputDescriptor(uid: "usb", portName: "USB Microphone", portType: .usb))
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: engine], recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []))
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "builtin"
        await pipeline.start(settings: settings)
        #expect(await eventually { pipeline.phase == .listening })

        var sounds = settings.soundAlerts
        sounds.mutedIdentifiers.insert("door_bell")
        pipeline.setSoundAlertPreferences(sounds)
        pipeline.setSpeakerSimilarityThreshold(0.9)
        #expect(pipeline.selectInput(uid: "usb"))
        let prepared = audio.calls.filter { $0 == "prepareSession" }.count

        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase == .listening && audio.calls.filter { $0 == "prepareSession" }.count > prepared })
        #expect(pipeline.soundPolicy.preferences == sounds)
        #expect(pipeline.speakerSimilarityThreshold == 0.9)
        #expect(audio.selectedInputUID == "usb")
    }

    @Test("after tapping Retry once the automatic attempts ran out, the next glitch is retried by itself again")
    func retryTapGivesFreshAttempts() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine], recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []))
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.phase == .listening })
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase == .listening && engine.prepareCount >= 2 })
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(pipeline.scheduledRetry == nil)

        await pipeline.retryAfterTap(settings: .default)
        #expect(await eventually { pipeline.phase == .listening })
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil })
        #expect(await eventually { pipeline.phase == .listening })
    }

    @Test("stop() returns to idle and stops capture")
    func stop() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.stop()

        #expect(pipeline.phase == .idle)
        #expect(audio.calls.last == "stopCapture")
    }

    @Test("switching engines restarts with the new engine and keeps the transcript")
    func restartSwitchesEngine() async {
        let whisper = FakeEngine(kind: .whisperKit)
        let apple = FakeEngine(kind: .appleSpeech)
        let (pipeline, audio, log) = makePipeline(engines: [.whisperKit: whisper, .appleSpeech: apple])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        whisper.emit(token(UUID(), "לפני"))
        #expect(await eventually { pipeline.segments.count == 1 })

        var settings = AppSettings.default
        settings.engine = .appleSpeech
        await pipeline.restart(settings: settings)

        #expect(pipeline.phase == .listening)
        #expect(pipeline.activeEngineKind == .appleSpeech)
        #expect(pipeline.segments.count == 1)
        #expect(pipeline.stats.engineRestarts == 1)
        #expect(audio.calls.filter { $0 == "stopCapture" }.count == 1)
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 2)
        #expect(log.calls == 2)

        apple.emit(token(UUID(), "אחרי"))
        #expect(await eventually { pipeline.segments.count == 2 })
    }

    @Test("restarting with the same engine settings reuses the prepared engine instead of building a new one")
    func restartReusesCachedEngine() async {
        let whisper = FakeEngine(kind: .whisperKit)
        let (pipeline, _, log) = makePipeline(engines: [.whisperKit: whisper])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        await pipeline.restart(settings: .default)

        #expect(log.calls == 1)
        #expect(whisper.prepareCount == 2)
        #expect(pipeline.phase == .listening)
    }

    @Test("a different Whisper model variant is a different engine")
    func modelVariantChangesEngineKey() async {
        let (pipeline, _, log) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        var settings = AppSettings.default
        settings.whisperModelVariant = "large-v3_turbo"
        await pipeline.restart(settings: settings)

        #expect(log.calls == 2)
    }

    @Test("switching to another model lets go of the one before, so two models are never kept loaded")
    func switchingModelReleasesPrevious() async {
        let built = BuiltEngines()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        var turbo = AppSettings.default
        turbo.whisperModelVariant = "large-v3_turbo"
        await pipeline.restart(settings: turbo)
        #expect(pipeline.phase == .listening)
        #expect(await eventually { built.aliveCount == 1 })

        // Going back builds the first one again rather than having kept it.
        await pipeline.restart(settings: .default)
        #expect(built.count == 3)
        #expect(pipeline.phase == .listening)
    }

    @Test("a new home-computer beam builds a new engine, so the next connection asks for it")
    func homeServerBeamChangeBuildsNewEngine() async {
        let built = BuiltEngines()
        let beams = BeamLog()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                beams.add(settings.homeServerBeam)
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .homeServer
        settings.homeServerBeam = 5
        await pipeline.start(settings: settings)
        settings.homeServerBeam = 2
        await pipeline.restart(settings: settings)
        #expect(beams.values == [5, 2])
        #expect(pipeline.phase == .listening)
    }

    @Test("a memory warning with captions stopped lets go of the loaded engine; starting again builds it anew")
    func memoryWarningWhileStoppedReleasesEngine() async {
        let built = BuiltEngines()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.stop()
        pipeline.handleMemoryWarning(footprintBytes: 812_000_000)
        #expect(await eventually { built.aliveCount == 0 })
        #expect(pipeline.eventLog.events.last?.kind == .memoryWarning(footprintMegabytes: 812))

        await pipeline.start(settings: .default)
        #expect(built.count == 2)
        #expect(pipeline.phase == .listening)
    }

    @Test("the memory warning counts a megabyte as a million bytes, like the report's memory line beside it")
    func memoryWarningMegabytes() {
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { FakeEngine(kind: $0.engine) },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        pipeline.handleMemoryWarning(footprintBytes: 851_443_712)
        #expect(pipeline.eventLog.events.last?.kind == .memoryWarning(footprintMegabytes: 851))
    }

    @Test("a memory warning while captions run keeps the engine, so pausing right after is instant")
    func memoryWarningWhileRunningKeepsEngine() async {
        let built = BuiltEngines()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.handleMemoryWarning()
        #expect(pipeline.phase == .listening)
        #expect(built.count == 1)
        #expect(built.aliveCount == 1)
    }

    @Test("a memory warning while captions run lets go of a spare engine beside the one in use, and the captions carry on")
    func memoryWarningWhileRunningLetsGoOfSpareEngine() async {
        let built = BuiltEngines()
        final class Made { var cloud: FakeEngine? }
        let made = Made()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                if settings.engine == .cloud { made.cloud = engine }
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        var settings = AppSettings.default
        settings.engine = .cloud
        await pipeline.start(settings: settings)
        #expect(await made.cloud?.askPhoneModelCheck() == true)
        #expect(built.count == 2)
        #expect(built.aliveCount == 2)

        pipeline.handleMemoryWarning(footprintBytes: 900_000_000)

        #expect(await eventually { built.aliveCount == 1 })
        #expect(pipeline.phase == .listening)
        #expect(made.cloud?.streamsStarted == 1)
        #expect(pipeline.eventLog.events.contains { $0.kind == .note("memory warning: let go of 1 spare engine, captions carry on") })
        pipeline.stop()
    }

    @Test("a memory warning while captions wait out the phone's own voice lets go of a spare engine but keeps the one they resume with")
    func memoryWarningWhileHeldForSpeechLetsGoOfSpareEngine() async {
        let built = BuiltEngines()
        final class Made { var cloud: FakeEngine? }
        let made = Made()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                if settings.engine == .cloud { made.cloud = engine }
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        var settings = AppSettings.default
        settings.engine = .cloud
        await pipeline.start(settings: settings)
        #expect(await made.cloud?.askPhoneModelCheck() == true)
        #expect(built.aliveCount == 2)
        pipeline.pause()

        pipeline.handleMemoryWarning(pausedForSpeech: true)

        #expect(await eventually { built.aliveCount == 1 })
        await pipeline.resume()
        #expect(pipeline.phase == .listening)
        #expect(built.count == 2)
        pipeline.stop()
    }

    @Test("a memory warning while paused lets go of the engine too; resuming builds it again rather than risk iOS ending the app")
    func memoryWarningWhilePausedReleasesEngine() async {
        let built = BuiltEngines()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.pause()
        pipeline.handleMemoryWarning()
        #expect(await eventually { built.aliveCount == 0 })

        await pipeline.resume()
        #expect(pipeline.phase == .listening)
        #expect(built.count == 2)
        #expect(built.aliveCount == 1)
    }

    @Test("a memory warning while captions wait out the phone's own voice keeps the engine; they come back without loading the model again")
    func memoryWarningWhileHeldForSpeechKeepsEngine() async {
        let built = BuiltEngines()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                let engine = FakeEngine(kind: settings.engine)
                built.add(engine)
                return engine
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.pause()
        pipeline.handleMemoryWarning(pausedForSpeech: true)

        await pipeline.resume()
        #expect(pipeline.phase == .listening)
        #expect(built.count == 1)
        #expect(built.aliveCount == 1)
    }

    @Test("a memory warning after a failure lets the engine go, unless a retry is on its way")
    func memoryWarningAfterFailure() async throws {
        for retryComing in [false, true] {
            let built = BuiltEngines()
            let audio = FakeAudioCapturer()
            audio.startError = TestError()
            let pipeline = CaptionPipeline(
                audio: audio,
                engineFactory: { settings in
                    let engine = FakeEngine(kind: settings.engine)
                    built.add(engine)
                    return engine
                },
                embedder: FakeEmbedder(),
                recovery: retryComing ? AutoRecoveryPolicy(glitchDelays: [600], downloadDelays: [], microphoneTailDelays: []) : .disabled,
                audioWatchdog: .disabled
            )
            defer { pipeline.stop() }
            await pipeline.start(settings: .default)
            #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
            #expect((pipeline.scheduledRetry != nil) == retryComing)
            #expect(await eventually { built.aliveCount == 1 })

            pipeline.handleMemoryWarning()
            if retryComing {
                try await Task.sleep(for: .milliseconds(200))
                #expect(built.aliveCount == 1)
                pipeline.stop()
            } else {
                #expect(await eventually { built.aliveCount == 0 })
            }
        }
    }

    @Test("retry after a failure starts again with the same settings")
    func retryAfterFailure() async {
        let audio = FakeAudioCapturer()
        audio.startError = TestError()
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)

        audio.startError = nil
        var phases: [PipelinePhase] = []
        pipeline.onPhaseChange = { phases.append($0) }
        await pipeline.retry()

        #expect(pipeline.phase == .listening)
        #expect(!phases.contains(.idle))
    }

    @Test("pause stops capture and resume starts again")
    func pauseAndResume() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.pause()
        #expect(pipeline.phase == .paused)
        #expect(audio.calls.last == "stopCapture")

        await pipeline.resume()
        #expect(pipeline.phase == .listening)
    }

    @Test("resume picks up settings changed while paused, not the ones from before the pause")
    func resumeWithFreshSettingsPicksUpAChange() async {
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: FakeEngine(kind: .whisperKit), .appleSpeech: FakeEngine(kind: .appleSpeech)])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.pause()

        var changed = AppSettings.default
        changed.engine = .appleSpeech
        await pipeline.resume(settings: changed)

        #expect(pipeline.phase == .listening)
        #expect(pipeline.activeSettings?.engine == .appleSpeech)
    }

    @Test("retry picks up settings changed while failed, not the ones from before the failure")
    func retryWithFreshSettingsPicksUpAChange() async {
        let audio = FakeAudioCapturer()
        audio.startError = TestError()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: FakeEngine(kind: .whisperKit), .appleSpeech: FakeEngine(kind: .appleSpeech)])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)

        audio.startError = nil
        var changed = AppSettings.default
        changed.engine = .appleSpeech
        await pipeline.retry(settings: changed)

        #expect(pipeline.phase == .listening)
        #expect(pipeline.activeSettings?.engine == .appleSpeech)
    }

    @Test("progress from a superseded run cannot clobber the new run's phase")
    func staleProgressIsIgnored() async {
        let slow = FakeEngine(progressUpdates: [EnginePreparationProgress(stage: .downloadingModel, fraction: 0.1)])
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        let first = Task { await pipeline.start(settings: .default) }
        // Let the first run get as far as requesting permission, then
        // restart underneath it.
        await Task.yield()
        pipeline.stop()
        await pipeline.start(settings: .default)
        await first.value

        #expect(pipeline.phase == .listening)
    }

    @Test("a restart while an abandoned preparation still runs waits for it, then starts: never two models loading at once")
    func abandonedPreparationIsNeverDoubled() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        pipeline.stop()
        let second = Task { await pipeline.start(settings: .default) }
        for _ in 0..<50 { await Task.yield() }
        #expect(slow.prepareCount == 1)

        await gate.open()
        await first.value
        await second.value
        #expect(slow.prepareCount == 2)
        #expect(pipeline.phase == .listening)
    }

    @Test("captions stopped while their model loads: a recording waits that load out, and stops a download rather than wait for it", .timeLimit(.minutes(1)))
    func recordingWaitsOutAbandonedLoad() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        await pipeline.waitOutAbandonedLoad()
        #expect(slow.downloadCancels == 0)

        let captions = Task { await pipeline.start(settings: .default) }
        while slow.heldPrepares == 0 { await Task.yield() }
        pipeline.stop()
        #expect(!pipeline.mayLoadModels)
        pipeline.beginRecordingTranscription()
        let done = TestSwitch(false)
        let waited = Task {
            await pipeline.waitOutAbandonedLoad()
            done.isOn = true
        }
        for _ in 0..<50 { await Task.yield() }
        #expect(slow.downloadCancels == 1)
        #expect(!done.isOn, "the recording went ahead while the captions' model was still loading")

        await gate.open()
        await waited.value
        #expect(done.isOn)
        await captions.value
        #expect(pipeline.phase == .idle)
        pipeline.endRecordingTranscription()
    }

    @Test("a recording stopped while it waits out the captions' load stops waiting at once", .timeLimit(.minutes(1)))
    func waitOutAbandonedLoadStopsWhenCancelled() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        let captions = Task { await pipeline.start(settings: .default) }
        while slow.heldPrepares == 0 { await Task.yield() }
        pipeline.stop()
        let done = TestSwitch(false)
        let waited = Task {
            await pipeline.waitOutAbandonedLoad()
            done.isOn = true
        }
        for _ in 0..<20 { await Task.yield() }
        #expect(!done.isOn)
        waited.cancel()
        for _ in 0..<200 where !done.isOn { await Task.yield() }
        #expect(done.isOn, "a stopped recording kept waiting for the captions' model")
        #expect(slow.heldPrepares == 1)

        await gate.open()
        await captions.value
    }

    @Test("switching to the home computer while the phone's model still loads starts at once, and a later phone start still waits for that load", .timeLimit(.minutes(1)))
    func homeServerDoesNotWaitForAPhoneModel() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let home = FakeEngine(kind: .homeServer)
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow, .homeServer: home])
        defer { pipeline.stop() }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        var homeSettings = AppSettings.default
        homeSettings.engine = .homeServer
        await pipeline.restart(settings: homeSettings)
        #expect(pipeline.phase == .listening)
        #expect(home.prepareCount == 1)

        pipeline.stop()
        let phoneAgain = Task { await pipeline.start(settings: .default) }
        for _ in 0..<50 { await Task.yield() }
        #expect(slow.prepareCount == 1)
        await gate.open()
        await first.value
        await phoneAgain.value
        #expect(slow.prepareCount == 2)
        #expect(pipeline.phase == .listening)
    }

    @Test("two model switches while an abandoned load finishes: the last choice starts, not the one in between", .timeLimit(.minutes(1)))
    func lastModelChoiceWins() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let middle = FakeEngine()
        let last = FakeEngine()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                switch settings.whisperModelVariant {
                case "middle": return middle
                case "last": return last
                default: return slow
                }
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        var middleSettings = AppSettings.default
        middleSettings.whisperModelVariant = "middle"
        var lastSettings = AppSettings.default
        lastSettings.whisperModelVariant = "last"
        let second = Task { await pipeline.restart(settings: middleSettings) }
        #expect(await eventually { pipeline.preparationWaiters.count == 1 })
        let third = Task { await pipeline.restart(settings: lastSettings) }
        #expect(await eventually { pipeline.preparationWaiters.count == 2 })
        await gate.open()
        await first.value
        await second.value
        await third.value
        #expect(last.prepareCount == 1)
        #expect(middle.prepareCount == 0)
        #expect(pipeline.phase == .listening)
    }

    @Test("a start waiting on an abandoned download shows that download's progress, not \"loading\" throughout, and then starts", .timeLimit(.minutes(1)))
    func waitingStartShowsTheDownload() async {
        let download = EnginePreparationProgress(stage: .downloadingModel, fraction: 0.4, detail: "large-v3")
        let slow = FakeEngine(progressUpdates: [download])
        let gate = PrepareGate()
        slow.prepareGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        let slowness = PrepareGate()
        pipeline.slowLoadWait = { await slowness.wait() }
        var seenWhileWaiting: PipelinePhase?
        slow.duringPrepare = { if seenWhileWaiting == nil { seenWhileWaiting = pipeline.phase } }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        pipeline.stop()
        let second = Task { await pipeline.start(settings: .default) }
        for _ in 0..<50 { await Task.yield() }
        #expect(pipeline.phase == .preparingEngine(EnginePreparationProgress(stage: .loadingModel)))

        await gate.open()
        await first.value
        await second.value
        await slowness.open()
        #expect(seenWhileWaiting == .preparingEngine(download))
        #expect(slow.prepareCount == 2)
        #expect(pipeline.phase == .listening)
    }

    @Test("choosing another model while one downloads stops that download instead of waiting it out", .timeLimit(.minutes(1)))
    func modelSwitchStopsAbandonedDownload() async {
        let downloading = EnginePreparationProgress(stage: .downloadingModel, fraction: 0.2, detail: "big")
        let big = FakeEngine(progressUpdates: [downloading])
        let rest = PrepareGate()
        big.afterProgressGate = rest
        let small = FakeEngine()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { $0.whisperModelVariant == "big" ? big : small },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        var bigSettings = AppSettings.default
        bigSettings.whisperModelVariant = "big"
        var smallSettings = AppSettings.default
        smallSettings.whisperModelVariant = "small"

        let first = Task { await pipeline.start(settings: bigSettings) }
        while pipeline.phase != .preparingEngine(downloading) { await Task.yield() }
        await pipeline.restart(settings: smallSettings)
        await first.value
        #expect(big.downloadCancels == 1)
        #expect(small.prepareCount == 1)
        #expect(pipeline.phase == .listening)
    }

    @Test("a restart on the same model while it downloads waits for that download and leaves it going", .timeLimit(.minutes(1)))
    func sameModelRestartKeepsDownload() async {
        let downloading = EnginePreparationProgress(stage: .downloadingModel, fraction: 0.2, detail: "big")
        let big = FakeEngine(progressUpdates: [downloading])
        let rest = PrepareGate()
        big.afterProgressGate = rest
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: big])
        defer { pipeline.stop() }

        let first = Task { await pipeline.start(settings: .default) }
        while pipeline.phase != .preparingEngine(downloading) { await Task.yield() }
        let second = Task { await pipeline.restart(settings: .default) }
        for _ in 0..<50 { await Task.yield() }
        #expect(big.downloadCancels == 0)
        await rest.open()
        await first.value
        await second.value
        #expect(big.downloadCancels == 0)
        #expect(pipeline.phase == .listening)
    }

    @Test("two model switches while an abandoned download shows its progress: the last choice still starts", .timeLimit(.minutes(1)))
    func lastModelChoiceWinsWhileDownloadShows() async {
        let slow = FakeEngine(progressUpdates: [
            EnginePreparationProgress(stage: .downloadingModel, fraction: 0.4, detail: "large-v3"),
            EnginePreparationProgress(stage: .loadingModel, detail: "large-v3", isFirstTime: true),
        ])
        let gate = PrepareGate()
        slow.prepareGate = gate
        let middle = FakeEngine()
        let last = FakeEngine()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                switch settings.whisperModelVariant {
                case "middle": return middle
                case "last": return last
                default: return slow
                }
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        var middleSettings = AppSettings.default
        middleSettings.whisperModelVariant = "middle"
        var lastSettings = AppSettings.default
        lastSettings.whisperModelVariant = "last"
        let second = Task { await pipeline.restart(settings: middleSettings) }
        #expect(await eventually { pipeline.preparationWaiters.count == 1 })
        let third = Task { await pipeline.restart(settings: lastSettings) }
        #expect(await eventually { pipeline.preparationWaiters.count == 2 })
        await gate.open()
        await first.value
        await second.value
        await third.value
        #expect(last.prepareCount == 1)
        #expect(middle.prepareCount == 0)
        #expect(pipeline.phase == .listening)
    }

    @Test("a start waiting on an abandoned load says the model is loading, and a stop meanwhile is kept")
    func waitingStartShowsAndCanBeStopped() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        let slowness = PrepareGate()
        pipeline.slowLoadWait = { await slowness.wait() }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        pipeline.stop()
        let second = Task { await pipeline.start(settings: .default) }
        for _ in 0..<50 { await Task.yield() }
        #expect(pipeline.phase == .preparingEngine(EnginePreparationProgress(stage: .loadingModel)))
        pipeline.stop()
        #expect(pipeline.phase == .idle)

        await gate.open()
        await first.value
        await second.value
        await slowness.open()
        #expect(slow.prepareCount == 1)
        #expect(pipeline.phase == .idle)
    }

    @Test("a start that waits long on an earlier load says it can take minutes too", .timeLimit(.minutes(1)))
    func longWaitOnAnEarlierLoadSaysSo() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        let slowness = PrepareGate()
        pipeline.slowLoadWait = { await slowness.wait() }
        let first = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        pipeline.stop()
        let second = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { pipeline.phase == .preparingEngine(EnginePreparationProgress(stage: .loadingModel)) })
        await slowness.open()
        #expect(await eventually { pipeline.phase == .preparingEngine(EnginePreparationProgress(stage: .loadingModel, isTakingLong: true)) })

        await gate.open()
        await first.value
        await second.value
        #expect(pipeline.phase == .listening)
    }

    @Test("a load that runs long without being a first set-up says it can take minutes, not \"just a moment\"", .timeLimit(.minutes(1)))
    func longLoadSaysSo() async {
        let loading = EnginePreparationProgress(stage: .loadingModel, detail: "large-v3")
        let engine = FakeEngine(progressUpdates: [loading])
        let gate = PrepareGate()
        engine.afterProgressGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        let slowness = PrepareGate()
        pipeline.slowLoadWait = { await slowness.wait() }
        let start = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { pipeline.phase == .preparingEngine(loading) })
        await slowness.open()
        var long = loading
        long.isTakingLong = true
        #expect(await eventually { pipeline.phase == .preparingEngine(long) })
        await gate.open()
        await start.value
        #expect(pipeline.phase == .listening)
    }

    @Test("a quick load, a download or a first set-up keeps its own wording")
    func quickLoadKeepsItsWording() async {
        let firstTime = EnginePreparationProgress(stage: .loadingModel, detail: "large-v3", isFirstTime: true)
        let engine = FakeEngine(progressUpdates: [firstTime])
        let gate = PrepareGate()
        engine.afterProgressGate = gate
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        pipeline.slowLoadWait = { try? await Task.sleep(for: .milliseconds(50)) }
        let start = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { pipeline.phase == .preparingEngine(firstTime) })
        try? await Task.sleep(for: .milliseconds(200))
        #expect(pipeline.phase == .preparingEngine(firstTime))
        await gate.open()
        await start.value

        pipeline.stop()
        let quick = FakeEngine(progressUpdates: [EnginePreparationProgress(stage: .loadingModel, detail: "base")])
        let (fast, _, _) = makePipeline(engines: [.whisperKit: quick])
        defer { fast.stop() }
        fast.slowLoadWait = { try? await Task.sleep(for: .milliseconds(50)) }
        await fast.start(settings: .default)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(fast.phase == .listening)
    }
}

@Suite("CaptionPipeline hands the audio session back")
@MainActor
struct CaptionPipelineAudioSessionTests {
    @Test("stopping captions hands the audio session back, so music and podcasts carry on")
    func stopHandsItBack() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(audio.endSessionCalls == 0)

        pipeline.stop()
        #expect(pipeline.phase == .idle)
        #expect(audio.endSessionCalls == 1)
    }

    @Test("pausing by hand hands the session back, and resuming takes it again")
    func pauseByHandHandsItBack() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        await pipeline.start(settings: .default)
        #expect(pipeline.phase == .listening)
        let prepared = audio.calls.filter { $0 == "prepareSession" }.count

        pipeline.pause(releasingAudio: true)
        #expect(pipeline.phase == .paused)
        #expect(audio.endSessionCalls == 1)

        await pipeline.resume()
        #expect(pipeline.phase == .listening)
        #expect(audio.calls.filter { $0 == "prepareSession" }.count == prepared + 1)
        #expect(audio.endSessionCalls == 1)
    }

    @Test("a plain pause keeps the session, as the phone talking over captions needs")
    func plainPauseKeepsIt() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        await pipeline.start(settings: .default)

        pipeline.pause()
        #expect(pipeline.phase == .paused)
        await pipeline.resume()
        #expect(pipeline.phase == .listening)
        #expect(audio.endSessionCalls == 0)
    }

    @Test("captions waiting to try again keep the session for sound alerts", .timeLimit(.minutes(1)))
    func failureKeepsTheSessionForSounds() async {
        let engine = FakeEngine(availability: .unavailable(.temporarilyUnavailable, "busy"))
        let (pipeline, audio, _) = makePipeline(
            engines: [.whisperKit: engine],
            soundDetector: FakeSoundDetector(),
            recovery: AutoRecoveryPolicy(glitchDelays: [1000], downloadDelays: [], microphoneTailDelays: [])
        )
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        await pipeline.start(settings: .default)

        #expect(await eventually { pipeline.scheduledRetry != nil && pipeline.stats.soundDetectionRunning })
        #expect(audio.endSessionCalls == 0)
    }

    @Test("a microphone that fails to start hands the session back while captions wait to try again")
    func microphoneFailureHandsItBack() async {
        let audio = FakeAudioCapturer()
        audio.startError = TestError()
        let (pipeline, _, _) = makePipeline(
            audio: audio,
            recovery: AutoRecoveryPolicy(glitchDelays: [1000], downloadDelays: [], microphoneTailDelays: [])
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
        #expect(pipeline.scheduledRetry != nil)
        #expect(audio.endSessionCalls == 1)
        #expect(audio.endSessionWhileCapturing == 0)
    }

    @Test("no microphone at all hands the session back while captions wait for one")
    func noMicrophoneHandsItBack() async {
        let audio = FakeAudioCapturer()
        audio.availableInputs = []
        let (pipeline, _, _) = makePipeline(
            audio: audio,
            recovery: AutoRecoveryPolicy(glitchDelays: [1000], downloadDelays: [], microphoneTailDelays: [])
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        #expect(pipeline.phase.failure?.kind == .noAudioInputs)
        #expect(pipeline.scheduledRetry != nil)
        #expect(audio.endSessionCalls == 1)
    }

    @Test("a microphone permission turned off hands back the session captions held")
    func deniedPermissionHandsItBack() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase == .listening)

        audio.permissionAnswer = .denied
        await pipeline.restart(settings: .default)
        #expect(pipeline.phase.failure?.kind == .microphonePermissionDenied)
        #expect(audio.endSessionCalls == 1)
        #expect(audio.endSessionWhileCapturing == 0)
    }

    @Test("captions trying again after a microphone failure take the session back")
    func retryAfterMicrophoneFailureTakesItBack() async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.startError = TestError()
        let (pipeline, _, _) = makePipeline(
            audio: audio,
            recovery: AutoRecoveryPolicy(glitchDelays: [1000], downloadDelays: [], microphoneTailDelays: [])
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)

        audio.startError = nil
        await pipeline.retry()
        #expect(pipeline.phase == .listening)
    }

    @Test("stopping while a voice sample is recording hands the session back once the recording is over", .timeLimit(.minutes(1)))
    func stopDuringVoiceSample() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 0.5) }
        #expect(await eventually { pipeline.isRecordingVoice })

        pipeline.stop()
        #expect(audio.endSessionCalls == 0)
        _ = await recording.value
        #expect(pipeline.phase == .idle)
        #expect(audio.endSessionCalls == 1)
    }

    @Test("captions started again after a stop during a voice sample keep the session", .timeLimit(.minutes(1)))
    func restartAfterStopDuringVoiceSample() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 0.5) }
        #expect(await eventually { pipeline.isRecordingVoice })

        pipeline.stop()
        await pipeline.restart(settings: .default)
        _ = await recording.value
        #expect(pipeline.phase == .listening)
        #expect(audio.endSessionCalls == 0)
    }

    @Test("stopping while the session is still being set up hands it back once the setup is over", .timeLimit(.minutes(1)))
    func stopDuringSetup() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.holdPrepare = true
        let starting = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { audio.isHoldingPrepare })

        pipeline.stop()
        #expect(audio.endSessionCalls == 1)
        audio.releasePrepare()
        await starting.value
        #expect(pipeline.phase == .idle)
        #expect(audio.endSessionCalls == 2)
    }

    @Test("a stopped setup that finishes after captions were started again leaves the new session alone", .timeLimit(.minutes(1)))
    func finishedSetupAfterStartingAgain() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.holdPrepare = true
        let abandoned = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { audio.isHoldingPrepare })

        pipeline.stop()
        audio.holdPrepare = false
        await pipeline.start(settings: .default)
        #expect(pipeline.phase == .listening)
        audio.releasePrepare()
        await abandoned.value
        #expect(pipeline.phase == .listening)
        #expect(audio.endSessionCalls == 1)
    }

    @Test("stopping while the session is still being set up, when the set-up then fails, still hands it back", .timeLimit(.minutes(1)))
    func stopDuringSetupThatFails() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.holdPrepare = true
        audio.prepareError = NSError(domain: "FakeAudio", code: 3)
        let starting = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { audio.isHoldingPrepare })

        pipeline.stop()
        #expect(audio.endSessionCalls == 1)
        audio.releasePrepare()
        await starting.value
        #expect(pipeline.phase == .idle)
        #expect(audio.endSessionCalls == 2)
    }

    @Test("the session is only handed back once capture has stopped, as the system refuses otherwise")
    func handedBackAfterCaptureStopped() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.pause(releasingAudio: true)
        await pipeline.resume()
        pipeline.stop()
        #expect(audio.endSessionCalls == 2)
        #expect(audio.endSessionWhileCapturing == 0)
    }
}

@Suite("CaptionPipeline inputs")
@MainActor
struct CaptionPipelineInputTests {
    @Test("selecting an input updates the selection and counts the change")
    func selectInput() async {
        let audio = FakeAudioCapturer()
        audio.availableInputs.append(AudioInputDescriptor(uid: "airpods", portName: "AirPods", portType: .bluetooth))
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        #expect(pipeline.selectInput(uid: "airpods"))

        #expect(pipeline.selectedInputUID == "airpods")
        #expect(pipeline.stats.inputChanges == 1)
    }

    @Test("a failed selection keeps the previous input and doesn't fail the pipeline")
    func selectUnknownInputIsHarmless() async {
        let (pipeline, _, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        #expect(pipeline.selectInput(uid: "ghost") == false)

        #expect(pipeline.selectedInputUID == "builtin")
        #expect(pipeline.phase == .listening)
    }

    @Test("a lapel microphone dropping mid-conversation says so; its return clears it")
    func externalMicrophoneDropIsShown() async {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let lapel = AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb)
        let audio = FakeAudioCapturer()
        audio.availableInputs = [builtIn, lapel]
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav"
        await pipeline.start(settings: settings)
        #expect(pipeline.selectedInputUID == "usb-lav")
        #expect(pipeline.microphoneDrop.lost == nil)

        audio.selectedInputUID = "builtin"
        audio.simulateRouteChange(inputs: [builtIn])
        #expect(pipeline.microphoneDrop.lost == lapel)
        #expect(pipeline.microphoneDrop.title?.contains("USB Lavalier") == true)

        audio.selectedInputUID = "usb-lav"
        audio.simulateRouteChange(inputs: [builtIn, lapel])
        #expect(pipeline.microphoneDrop.lost == nil)
    }

    @Test("the notice of a dropped microphone goes away when she closes it")
    func closingTheMicrophoneDropNotice() async {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let lapel = AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb)
        let audio = FakeAudioCapturer()
        audio.availableInputs = [builtIn, lapel]
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav"
        await pipeline.start(settings: settings)
        audio.selectedInputUID = "builtin"
        audio.simulateRouteChange(inputs: [builtIn])
        #expect(pipeline.microphoneDrop.lost == lapel)

        pipeline.dismissMicrophoneDrop()
        #expect(pipeline.microphoneDrop.lost == nil)
        #expect(pipeline.phase.isListening)
    }

    @Test("stopping captions takes down the notice of a dropped microphone")
    func stopClearsMicrophoneDrop() async {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let lapel = AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb)
        let audio = FakeAudioCapturer()
        audio.availableInputs = [builtIn, lapel]
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav"
        await pipeline.start(settings: settings)
        audio.selectedInputUID = "builtin"
        audio.simulateRouteChange(inputs: [builtIn])
        #expect(pipeline.microphoneDrop.lost == lapel)

        pipeline.stop()
        #expect(pipeline.microphoneDrop.lost == nil)
    }

    @Test("a lapel microphone unplugged while captions are paused is said when they resume on the phone's own")
    func externalMicrophoneDropWhilePausedIsShown() async {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let lapel = AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb)
        let audio = FakeAudioCapturer()
        audio.availableInputs = [builtIn, lapel]
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav"
        await pipeline.start(settings: settings)
        #expect(pipeline.selectedInputUID == "usb-lav")

        pipeline.pause()
        audio.selectedInputUID = "builtin"
        audio.simulateRouteChange(inputs: [builtIn])
        await pipeline.resume()
        #expect(pipeline.phase == .listening)
        #expect(pipeline.selectedInputUID == "builtin")
        #expect(pipeline.microphoneDrop.lost == lapel)
    }

    @Test("a lapel microphone unplugged after captions were stopped is not a drop")
    func externalMicrophoneUnpluggedAfterStopIsNotShown() async {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let lapel = AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb)
        let audio = FakeAudioCapturer()
        audio.availableInputs = [builtIn, lapel]
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav"
        await pipeline.start(settings: settings)
        #expect(pipeline.selectedInputUID == "usb-lav")

        pipeline.stop()
        audio.selectedInputUID = "builtin"
        audio.simulateRouteChange(inputs: [builtIn])
        #expect(pipeline.microphoneDrop.lost == nil)
    }

    @Test("choosing the phone's own microphone in the picker is not a drop")
    func chosenBuiltInIsNotADrop() async {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let lapel = AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb)
        let audio = FakeAudioCapturer()
        audio.availableInputs = [builtIn, lapel]
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.preferredInputUID = "usb-lav"
        await pipeline.start(settings: settings)
        #expect(pipeline.selectedInputUID == "usb-lav")

        #expect(pipeline.selectInput(uid: "builtin"))
        #expect(pipeline.microphoneDrop.lost == nil)
    }

    @Test("a headset going away, or a change while stopped, is not a drop")
    func headsetDropIsNotShown() {
        let builtIn = AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)
        let airpods = AudioInputDescriptor(uid: "airpods", portName: "AirPods", portType: .bluetooth)
        let roger = AudioInputDescriptor(uid: "roger", portName: "Roger On", portType: .remoteMic)
        var notice = MicrophoneDropNotice()
        notice.inputChanged(from: airpods, to: builtIn, isListening: true)
        #expect(notice.lost == nil)
        notice.inputChanged(from: roger, to: builtIn, isListening: false)
        #expect(notice.lost == nil)
        notice.inputChanged(from: roger, to: builtIn, isListening: true)
        #expect(notice.lost == roger)
        notice.inputChanged(from: builtIn, to: nil, isListening: true)
        #expect(notice.lost == roger)
        notice.dismiss()
        #expect(notice.lost == nil)
    }

    @Test("with captions stopped, the drop notice does not say they carry on through the phone's microphone")
    func dropNoticeWhileStopped() {
        #expect(MicrophoneDropNotice.detail(listening: true).hasPrefix("הכתוביות ממשיכות"))
        #expect(!MicrophoneDropNotice.detail(listening: false).contains("ממשיכות"))
        #expect(MicrophoneDropNotice.detail(listening: false).contains("המיקרופון של הטלפון"))
    }

    @Test("a system route change refreshes the list without restarting")
    func routeChangeRefreshesInputs() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        audio.simulateRouteChange(inputs: [
            AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic),
            AudioInputDescriptor(uid: "usb-lav", portName: "USB Lavalier", portType: .usb),
        ])

        #expect(pipeline.availableInputs.map(\.uid) == ["builtin", "usb-lav"])
        #expect(pipeline.stats.inputChanges == 1)
        #expect(pipeline.phase == .listening)
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 1)
    }
}

@Suite("CaptionPipeline engine per cloud service")
@MainActor
struct CaptionPipelineCloudServiceTests {
    @Test("switching the cloud service makes an engine for it instead of reusing the last service's")
    func newEngineForAnotherService() async {
        final class Made { var settings: [AppSettings] = [] }
        let made = Made()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { settings in
                made.settings.append(settings)
                return FakeEngine()
            },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .cloud
        await pipeline.start(settings: settings)
        settings.cloudProvider = .deepgram
        await pipeline.restart(settings: settings)
        #expect(made.settings.contains { $0.engine == .cloud && $0.cloudProvider == .deepgram })
    }
}

@Suite("CaptionPipeline enrollment capture")
@MainActor
struct CaptionPipelineEnrollmentTests {
    @Test("a voice sample recorded while captions wait to retry gives the microphone back to sound alerts", .timeLimit(.minutes(1)))
    func soundsAfterVoiceSampleWhileRetryWaits() async {
        let engine = FakeEngine(availability: .unavailable(.temporarilyUnavailable, "busy"))
        let (pipeline, audio, _) = makePipeline(
            engines: [.whisperKit: engine],
            soundDetector: FakeSoundDetector(),
            recovery: AutoRecoveryPolicy(glitchDelays: [1000], downloadDelays: [], microphoneTailDelays: [])
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.scheduledRetry != nil && pipeline.stats.soundDetectionRunning })

        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 0.5) }
        #expect(await eventually { pipeline.isRecordingVoice })
        #expect(!pipeline.stats.soundDetectionRunning)
        audio.push([Float](repeating: 0.1, count: 8_000))
        #expect(await recording.value.count == 8_000)
        #expect(pipeline.scheduledRetry != nil)
        #expect(pipeline.stats.soundDetectionRunning)
    }

    @Test("enrollment records through the live capture path, pausing and resuming captions around it")
    func enrollmentPausesAndResumes() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        var progress: [Double] = []
        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 1) { progress.append($0) }
        }
        #expect(await eventually { audio.calls.filter { $0 == "startCapture" }.count == 2 })
        #expect(pipeline.phase == .paused)
        audio.push([Float](repeating: 0.1, count: 8_000))
        audio.push([Float](repeating: 0.1, count: 8_000))
        let samples = await recording.value

        #expect(samples.count == 16_000)
        #expect(progress == [0.5, 1])
        #expect(pipeline.phase == .listening)
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 3)
    }

    @Test("captions that start again after a voice recording keep their microphone once the recording's time is up", .timeLimit(.minutes(1)))
    func recordingLeavesTheResumedCaptionsAlone() async throws {
        let (pipeline, audio, _) = makePipeline(audioWatchdog: .disabled)
        defer { pipeline.stop() }
        pipeline.enrollmentStallSeconds = 0.2
        await pipeline.start(settings: .default)
        let recording = Task { @MainActor in await pipeline.captureEnrollmentSamples(seconds: 0.1) }
        #expect(await eventually { audio.calls.filter { $0 == "startCapture" }.count == 2 })
        audio.push([Float](repeating: 0.1, count: 1_600))
        _ = await recording.value
        #expect(pipeline.phase == .listening)
        let resumed = audio.calls.count

        try await Task.sleep(for: .seconds(1))
        #expect(!audio.calls.dropFirst(resumed).contains("stopCapture"))
        #expect(pipeline.phase == .listening)
    }

    @Test("stopping a voice recording ends it at once, not after its full length", .timeLimit(.minutes(1)))
    func enrollmentCancelledStopsAtOnce() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 30)
        }
        #expect(await eventually { audio.calls.contains("startCapture") })
        audio.push([Float](repeating: 0.1, count: 1_600))
        recording.cancel()
        let started = Date()
        let samples = await recording.value

        #expect(Date().timeIntervalSince(started) < 15)
        #expect(samples.count <= 1_600)
        #expect(audio.calls.last == "stopCapture")
    }

    @Test("a start or resume asked for during a voice recording leaves the recording its microphone", .timeLimit(.minutes(1)))
    func startDuringEnrollmentWaits() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 0.5)
        }
        #expect(await eventually { audio.calls.contains("startCapture") })
        let startsBefore = audio.calls.filter { $0 == "startCapture" }.count

        await pipeline.start(settings: .default)
        await pipeline.resume(settings: .default)

        #expect(audio.calls.filter { $0 == "startCapture" }.count == startsBefore)
        audio.push([Float](repeating: 0.1, count: 8_000))
        #expect(await recording.value.count == 8_000)
        #expect(pipeline.isRecordingVoice == false)
    }

    @Test("a voice recorded while captions are still starting brings them back afterwards instead of leaving them paused", .timeLimit(.minutes(1)))
    func enrollmentDuringStartResumes() async {
        let slow = FakeEngine()
        let gate = PrepareGate()
        slow.prepareGate = gate
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: slow])
        defer { pipeline.stop() }
        let starting = Task { await pipeline.start(settings: .default) }
        while slow.prepareCount == 0 { await Task.yield() }
        #expect(pipeline.phase.isTransitioning)

        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 0.5)
        }
        #expect(await eventually { audio.calls.contains("startCapture") })
        audio.push([Float](repeating: 0.1, count: 8_000))
        await gate.open()
        #expect(await recording.value.count == 8_000)
        await starting.value
        #expect(await eventually { pipeline.phase == .listening })
    }

    @Test("a restart asked for while a voice sample records waits for it, then runs with the new settings", .timeLimit(.minutes(1)))
    func restartDuringEnrollmentWaits() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase == .listening)
        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 0.5)
        }
        #expect(await eventually { pipeline.isRecordingVoice })

        var changed = AppSettings.default
        changed.whisperModelVariant = "changed-while-recording"
        await pipeline.restart(settings: changed)
        audio.push([Float](repeating: 0.1, count: 8_000))

        #expect(await recording.value.count == 8_000)
        #expect(await eventually { pipeline.phase == .listening }, "phase=\(pipeline.phase)")
        #expect(pipeline.activeSettings?.whisperModelVariant == "changed-while-recording")
    }

    @Test("captions stopped by hand while a restart waits for a voice sample stay stopped", .timeLimit(.minutes(1)))
    func stopDropsRestartHeldForEnrollment() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 0.5)
        }
        #expect(await eventually { pipeline.isRecordingVoice })
        await pipeline.restart(settings: .default)
        pipeline.stop()
        audio.push([Float](repeating: 0.1, count: 8_000))
        _ = await recording.value

        #expect(pipeline.phase == .idle)
    }

    @Test("enrollment while idle leaves the pipeline idle afterwards")
    func enrollmentFromIdle() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 0.5)
        }
        #expect(await eventually { audio.calls.contains("startCapture") })
        audio.push([Float](repeating: 0.1, count: 8_000))
        let samples = await recording.value

        #expect(samples.count == 8_000)
        #expect(pipeline.phase == .idle)
    }

    @Test("a glitched buffer during enrollment is recorded as silence, so the voice print can still be made")
    func enrollmentGlitch() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 0.5)
        }
        #expect(await eventually { audio.calls.contains("startCapture") })
        var glitched = [Float](repeating: 0.1, count: 8_000)
        glitched[100] = .nan
        glitched[200] = .infinity
        audio.push(glitched)
        let samples = await recording.value

        #expect(samples.count == 8_000)
        #expect(samples.allSatisfy { $0.isFinite })
        #expect(samples[100] == 0 && samples[101] == 0.1)
    }

    @Test("enrollment before captions ever ran sets up the audio session itself")
    func enrollmentWithoutSession() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 0.5)
        }
        #expect(await eventually { audio.calls.filter { $0 == "startCapture" }.count == 2 })
        audio.push([Float](repeating: 0.1, count: 8_000))
        let samples = await recording.value

        #expect(samples.count == 8_000)
        #expect(audio.calls.prefix(4) == ["startCapture", "requestPermission", "prepareSession", "startCapture"])
    }

    @Test("a microphone that delivers nothing ends the recording instead of hanging it", .timeLimit(.minutes(1)))
    func enrollmentStalls() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        pipeline.enrollmentStallSeconds = 0.1
        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 0.1)
        }
        #expect(await eventually { audio.calls.contains("startCapture") })
        audio.push([Float](repeating: 0.1, count: 400))
        // The stall must stop the microphone within 3 s, checked by a timer
        // set now rather than by timing the whole recording: with every
        // test starting at once, a busy machine held the recording's return
        // past 3 s (3.3 and 3.6 s) after the stall had stopped it. The
        // stall's own 0.2 s timer, set before this one, goes off first.
        let stoppedByThen = Task { @MainActor () -> Bool? in
            guard (try? await Task.sleep(for: .seconds(3))) != nil else { return nil }
            return audio.calls.contains("stopCapture")
        }
        let samples = await recording.value
        stoppedByThen.cancel()

        #expect(samples.count == 400)
        #expect(await stoppedByThen.value != false, "the microphone was still recording 3 s after its last sound")
        #expect(pipeline.phase == .idle)
    }

    @Test("stopping an enrollment midway ends the recording at once and brings captions back", .timeLimit(.minutes(1)))
    func enrollmentCancelled() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        pipeline.enrollmentStallSeconds = 3_600
        await pipeline.start(settings: .default)
        var heard = 0.0
        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 30) { heard = $0 }
        }
        #expect(await eventually { audio.calls.filter { $0 == "startCapture" }.count == 2 })
        audio.push([Float](repeating: 0.1, count: 8_000))
        #expect(await eventually { heard > 0 })

        let stopsBefore = audio.calls.filter { $0 == "stopCapture" }.count
        recording.cancel()
        let samples = await recording.value

        #expect(audio.calls.filter { $0 == "stopCapture" }.count == stopsBefore + 1)
        #expect(samples.count == 8_000)
        #expect(pipeline.phase == .listening)
    }

    @Test("a voice sample that begins while the phone's model is about to cover for the cloud brings the cover once it ends", .timeLimit(.minutes(1)))
    func coverWaitsForTheRecording() async {
        let cloud = FakeEngine(kind: .cloud, availability: .unavailable(.noInternet, "offline"))
        let phone = FakeEngine(kind: .whisperKit)
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .cloud ? cloud : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        var recording: Task<[Float], Never>?
        phone.duringPendingDownloadCheck = {
            guard recording == nil else { return }
            recording = Task { await pipeline.captureEnrollmentSamples(seconds: 1) }
        }
        var onCloud = AppSettings.default
        onCloud.engine = .cloud
        await pipeline.start(settings: onCloud)
        #expect(await eventually { pipeline.isRecordingVoice })
        audio.push([Float](repeating: 0.1, count: 16_000))
        _ = await recording?.value

        #expect(await eventually { pipeline.phase == .listening })
        #expect(pipeline.isCoveringForCloud)
    }

    @Test("without microphone permission enrollment records nothing and sets nothing up")
    func enrollmentWithoutPermission() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        audio.permissionAnswer = .denied
        let samples = await pipeline.captureEnrollmentSamples(seconds: 0.5)

        #expect(samples.isEmpty)
        #expect(!audio.calls.contains("prepareSession"))
    }

    @Test("an empty token for an unknown utterance creates no row")
    func emptyNewTokenIgnored() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        engine.emit(token(UUID(), ""))
        engine.emit(token(UUID(), "ממשי"))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.first?.text == "ממשי")
        #expect(pipeline.stats.tokensReceived == 2)
    }
}

@Suite("CaptionPipeline alerts")
@MainActor
struct CaptionPipelineAlertTests {
    @Test("a keyword in a caption fires once per utterance and marks the segment")
    func keywordFiresOncePerUtterance() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא")]
        await pipeline.start(settings: settings)
        let id = UUID()

        engine.emit(token(id, "היום"))
        engine.emit(token(id, "היום לסבתא"))
        engine.emit(token(id, "היום לסבתא יש"))
        engine.emit(token(id, "היום לסבתא יש אורחים", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })

        #expect(pipeline.keywordHits.count == 1)
        #expect(pipeline.keywordHits.first?.match.matchedText == "לסבתא")
        #expect(pipeline.keywordHits.first?.segmentID == id)
        #expect(pipeline.keywordHitSegmentIDs == [id])

        let id2 = UUID()
        engine.emit(token(id2, "סבתא שוב"))
        #expect(await eventually { pipeline.keywordHits.count == 2 })
    }

    @Test("an evening of name alerts keeps the newest 50, in order")
    func keywordHitsAreCapped() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא")]
        await pipeline.start(settings: settings)

        let ids = (0...50).map { _ in UUID() }
        for (number, id) in ids.enumerated() {
            engine.emit(token(id, "סבתא \(number)", final: true))
        }
        #expect(await eventually { pipeline.keywordHits.last?.segmentID == ids.last })
        #expect(pipeline.keywordHits.map(\.segmentID) == Array(ids.dropFirst()))
    }

    @Test("a word the finished text takes back no longer marks the line")
    func keywordTakenBack() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא")]
        await pipeline.start(settings: settings)
        let id = UUID()

        engine.emit(token(id, "היום סבתא"))
        #expect(await eventually { pipeline.keywordHitSegmentIDs == [id] })
        engine.emit(token(id, "היום שבת אורחים", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })

        #expect(pipeline.keywordHitSegmentIDs.isEmpty)
    }

    @Test("a live guess cut off half way through a word sets off no alert; the finished line decides")
    func cutOffLiveWordNoAlert() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "טל")]
        await pipeline.start(settings: settings)
        let phone = UUID()

        engine.emit(token(phone, "כדי שכשנלחץ על הטל..."))
        #expect(await eventually { pipeline.segments.first?.text == "כדי שכשנלחץ על הטל..." })
        #expect(pipeline.keywordHits.isEmpty)
        #expect(pipeline.keywordHitSegmentIDs.isEmpty)
        engine.emit(token(phone, "כדי שכשנלחץ על הטלפון, אז הוא זז.", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.keywordHits.isEmpty)

        // Her name as the last word of a line still calls her once it's finished.
        let call = UUID()
        engine.emit(token(call, "בוא הנה טל..."))
        #expect(await eventually { pipeline.segments.last?.text == "בוא הנה טל..." })
        #expect(pipeline.keywordHits.isEmpty)
        engine.emit(token(call, "בוא הנה טל...", final: true))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        #expect(pipeline.keywordHits.first?.segmentID == call)
    }

    @Test("a word a live guess dropped and the finished text brought back marks the line again, without a second alert")
    func keywordBackInFinalText() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא")]
        await pipeline.start(settings: settings)
        let id = UUID()

        engine.emit(token(id, "שלום סבתא"))
        #expect(await eventually { pipeline.keywordHitSegmentIDs == [id] })
        engine.emit(token(id, "שלום סבתה"))
        #expect(await eventually { pipeline.keywordHitSegmentIDs.isEmpty })
        engine.emit(token(id, "שלום סבתא", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })

        #expect(pipeline.keywordHitSegmentIDs == [id])
        #expect(pipeline.keywordHits.count == 1)
    }

    @Test("a name cut off with an ellipsis and then completed buzzes once, on the completing update")
    func nameCutOffThenCompletedBuzzesOnce() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        await pipeline.start(settings: settings)
        let id = UUID()

        engine.emit(token(id, "Dan…"))
        #expect(await eventually { pipeline.segments.first?.text == "Dan…" })
        #expect(pipeline.keywordHits.isEmpty)
        engine.emit(token(id, "Dana"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        engine.emit(token(id, "Dana is here", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.keywordHits.count == 1)
    }

    @Test("a name that grows from Da to Dana buzzes once")
    func nameGrowingFromShortStubBuzzesOnce() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        await pipeline.start(settings: settings)
        let id = UUID()

        engine.emit(token(id, "Da"))
        #expect(await eventually { pipeline.segments.first?.text == "Da" })
        #expect(pipeline.keywordHits.isEmpty)
        engine.emit(token(id, "Dana"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        engine.emit(token(id, "Dana come", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.keywordHits.count == 1)
    }

    @Test("a name heard live and then the same finished line buzzes once in all")
    func liveNameThenFinishedLineBuzzesOnce() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        await pipeline.start(settings: settings)
        let id = UUID()

        engine.emit(token(id, "Dana"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        engine.emit(token(id, "Dana", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.keywordHits.count == 1)
    }

    @Test("a French line with the name after an elided article buzzes, so the caption language reaches the matcher")
    func elidedNameInFrenchBuzzes() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.languageCode = "fr"
        settings.keywordAlerts = [KeywordAlert(phrase: "Olga")]
        await pipeline.start(settings: settings)

        engine.emit(token(UUID(), "c'est le sac d'Olga"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
    }

    @Test("changing the keyword list takes effect without a restart, and clearing the transcript clears hits")
    func keywordListChanges() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        engine.emit(token(UUID(), "דנה הגיעה"))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.keywordHits.isEmpty)

        pipeline.setKeywordAlerts([KeywordAlert(phrase: "דנה")])
        engine.emit(token(UUID(), "ודנה יצאה"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 1)

        pipeline.clearTranscript()
        #expect(pipeline.keywordHits.isEmpty)
        #expect(pipeline.keywordHitSegmentIDs.isEmpty)
    }

    @Test("an alert whose word is changed while a sentence is still coming fires on the new word in that sentence")
    func editedAlertFiresOnPendingSentence() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let alert = KeywordAlert(phrase: "דנה")
        pipeline.setKeywordAlerts([alert])
        let sentence = UUID()
        engine.emit(token(sentence, "דנה הגיעה"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })

        var edited = alert
        edited.phrase = "רותי"
        pipeline.setKeywordAlerts([edited])
        engine.emit(token(sentence, "דנה הגיעה עם רותי"))
        #expect(await eventually { pipeline.keywordHits.count == 2 })
    }

    @Test("after the screen is cleared mid-sentence, the word said again in that sentence alerts again")
    func clearedSentenceAlertsAgain() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.setKeywordAlerts([KeywordAlert(phrase: "דנה")])
        let sentence = UUID()
        engine.emit(token(sentence, "דנה הגיעה"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(sentence, "דנה הגיעה ודנה יצאה"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
    }

    @Test("a keyword added while listening still alerts after captions start again on their own")
    func keywordAddedMidSessionSurvivesRestart() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.setKeywordAlerts([KeywordAlert(phrase: "דנה")])

        pipeline.pause()
        await pipeline.resume()
        #expect(await eventually { pipeline.phase.isListening })
        engine.emit(token(UUID(), "דנה הגיעה"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
    }

    @Test("a classifier that keeps failing is reported by the pipeline, which stops saying sound detection runs")
    func soundClassifierKeepsFailing() async {
        let detector = FlakySoundDetector(broken: false)
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.stats.soundDetectionRunning)
        #expect(!pipeline.soundAlertsNotWorking)

        detector.setBroken(true)
        for _ in 0..<8 { audio.push([Float](repeating: 0.1, count: 1_024)) }
        #expect(await eventually { pipeline.soundAlertsNotWorking })
        #expect(!pipeline.stats.soundDetectionRunning)
        #expect(pipeline.phase.isListening)
    }

    @Test("sound alerts are reported working again once the classifier works")
    func soundClassifierComesBack() async {
        let detector = FlakySoundDetector(broken: true)
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        for _ in 0..<8 { audio.push([Float](repeating: 0.1, count: 1_024)) }
        #expect(await eventually { pipeline.soundAlertsNotWorking })

        detector.setBroken(false)
        for _ in 0..<10 { audio.push([Float](repeating: 0.1, count: 1_024)) }
        #expect(await eventually { !pipeline.soundAlertsNotWorking })
        #expect(pipeline.stats.soundDetectionRunning)
    }

    @Test("turning sound alerts off takes the not-working report away, and a healthy classifier never raises it")
    func soundAlertsOffClearsTheReport() async {
        let healthy = FlakySoundDetector(broken: false)
        let (steady, steadyAudio, _) = makePipeline(soundDetector: healthy)
        defer { steady.stop() }
        await steady.start(settings: .default)
        for _ in 0..<8 { steadyAudio.push([Float](repeating: 0.1, count: 1_024)) }
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!steady.soundAlertsNotWorking)
        #expect(steady.stats.soundDetectionRunning)

        let detector = FlakySoundDetector(broken: true)
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { pipeline.soundAlertsNotWorking })
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        #expect(!pipeline.soundAlertsNotWorking)
    }

    @Test("sounds-only listening that ended with the classifier failing does not carry that into what comes next")
    func soundsOnlyEndingClearsTheNotWorkingReport() async {
        let detector = ReportingSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.isListeningForSoundsOnly)
        detector.report(false, run: detector.runs - 1)
        #expect(await eventually { pipeline.soundAlertsNotWorking })
        #expect(!pipeline.stats.soundDetectionRunning)

        pipeline.systemInterruptionChanged(active: true)
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(!pipeline.soundAlertsNotWorking)

        pipeline.systemInterruptionChanged(active: false)
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
        #expect(!pipeline.soundAlertsNotWorking)
        #expect(pipeline.stats.soundDetectionRunning)
    }

    @Test("a report from the classifier of an earlier run is ignored, and the current run's is not")
    func reportFromAnOldRunIsIgnored() async {
        let detector = ReportingSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let old = detector.runs - 1
        pipeline.stop()
        await pipeline.start(settings: .default)
        #expect(detector.runs - 1 > old)

        detector.report(false, run: old)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!pipeline.soundAlertsNotWorking)
        #expect(pipeline.stats.soundDetectionRunning)

        detector.report(false, run: detector.runs - 1)
        #expect(await eventually { pipeline.soundAlertsNotWorking })
    }

    @Test("sound observations become alerts through the policy, and audio reaches the detector")
    func soundAlerts() async {
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 100))
        #expect(await eventually { pipeline.soundAlerts.count == 1 })
        #expect(pipeline.soundAlerts.first?.event.name == "צלצול בדלת")

        // Same sound inside the cooldown: no second banner.
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.95, timestamp: 105))
        detector.push(SoundObservation(identifier: "speech", confidence: 0.99, timestamp: 106))
        detector.push(SoundObservation(identifier: "cough", confidence: 0.2, timestamp: 107))
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.8, timestamp: 108))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(pipeline.soundAlerts.last?.event.identifier == "smoke_detector")

        pipeline.dismissSoundAlert(id: pipeline.soundAlerts[0].id)
        #expect(pipeline.soundAlerts.count == 1)
        pipeline.clearSoundAlerts()
        #expect(pipeline.soundAlerts.isEmpty)
    }

    @Test("the screen's alert is the strongest of one reading, and a dismissed banner doesn't bring back the one before")
    func screenSoundAlert() async {
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 100))
        detector.push(SoundObservation(identifier: "knock", confidence: 0.9, timestamp: 150))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        let knock = pipeline.soundAlerts[1]
        pipeline.dismissSoundAlert(id: knock.id)
        #expect(pipeline.screenSoundAlert?.id == knock.id)

        // One reading of a smoke alarm that also scores as an alarm clock.
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 200))
        detector.push(SoundObservation(identifier: "alarm_clock", confidence: 0.7, timestamp: 200))
        #expect(await eventually { pipeline.soundAlerts.count == 3 })
        #expect(pipeline.screenSoundAlert?.event.identifier == "smoke_detector")

        // A weaker sound heard later is news again.
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 230))
        #expect(await eventually { pipeline.soundAlerts.count == 4 })
        #expect(pipeline.screenSoundAlert?.event.identifier == "door_bell")
    }

    @Test("two equally urgent sounds in one reading: the surer one stays on screen and only it is announced")
    func sameReadingEqualImportance() async {
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var announced: [String] = []
        pipeline.onSoundAlert = { announced.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        // An air raid siren the classifier also scores, less surely, as a
        // police siren: the banner must not end up naming the police.
        detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: 300))
        detector.push(SoundObservation(identifier: "police_siren", confidence: 0.88, timestamp: 300))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(pipeline.screenSoundAlert?.event.identifier == "civil_defense_siren")
        #expect(announced == ["civil_defense_siren"])
    }

    @Test("a banner shown again after a covering screen closes gets only the rest of its time")
    func bannerTimeLeft() async throws {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: clock.now))
        #expect(await eventually { pipeline.screenSoundAlert != nil })
        let siren = try #require(pipeline.screenSoundAlert)
        clock.advance(3)
        #expect(abs(pipeline.bannerSecondsLeft(for: siren) - (siren.bannerSeconds - 3)) < 0.01)
        clock.advance(60)
        #expect(pipeline.bannerSecondsLeft(for: siren) == 0)
    }

    @Test("a line keeps the scale of the model that wrote it: switching to the noise-trained model doesn't re-judge the lines before")
    func lineKeepsItsScorer() async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        let a3 = "ozen-turbo-hebrew-a3-8bit"
        let line = "נפגשים מחר בבוקר אצל הרופא"
        var ivrit = AppSettings.default
        ivrit.whisperModelVariant = "ivrit-large-v3-turbo-8bit"
        var noiseTrained = ivrit
        noiseTrained.whisperModelVariant = a3

        await pipeline.start(settings: ivrit)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: line, isFinal: true, timestamp: 100, confidence: 0.82))
        #expect(await eventually { pipeline.segments.count == 1 })
        await pipeline.restart(settings: noiseTrained)
        #expect(await eventually { pipeline.phase.isListening })
        engine.emit(TranscriptToken(utteranceID: UUID(), text: line, isFinal: true, timestamp: 110, confidence: 0.82))
        #expect(await eventually { pipeline.segments.count == 2 })

        #expect(CaptionConfidence.isUncertain(pipeline.segments[0], engine: .whisperKit, model: a3) == false)
        #expect(CaptionConfidence.isUncertain(pipeline.segments[1], engine: .whisperKit, model: a3))
        #expect(pipeline.segments.map(\.scoredBy) == [
            CaptionConfidence.Scorer(engine: .whisperKit, model: "ivrit-large-v3-turbo-8bit"),
            CaptionConfidence.Scorer(engine: .whisperKit, model: a3),
        ])
    }

    @Test("each saved line carries the language it was heard in when the spoken language changes mid-way")
    func lineKeepsItsLanguage() async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var hebrew = AppSettings.default
        hebrew.languageCode = "he"
        var english = hebrew
        english.languageCode = "en"

        await pipeline.start(settings: hebrew)
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "בוקר טוב", isFinal: true, timestamp: 100))
        #expect(await eventually { pipeline.segments.count == 1 })
        await pipeline.restart(settings: english)
        #expect(await eventually { pipeline.phase.isListening })
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "Good morning", isFinal: true, timestamp: 110))
        #expect(await eventually { pipeline.segments.count == 2 })

        let record = TranscriptSessionRecord.make(
            from: pipeline.segments, speakerName: { _ in nil }, id: UUID(), startedAt: 100, endedAt: nil,
            engine: .whisperKit, modelVariant: nil, inputName: nil, languageCode: "he"
        )
        let object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
        let lines = try #require(object["segments"] as? [[String: Any]])
        #expect(lines.map { $0["languageCode"] as? String } == ["he", "en"])
    }

    @Test("a lesser sound heard during a siren's banner still buzzes and is read out, but the siren keeps the banner and the rest of its time")
    func lesserSoundLeavesTheBanner() async throws {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        var announced: [String] = []
        pipeline.onSoundAlert = { announced.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: clock.now))
        #expect(await eventually { pipeline.screenSoundAlert != nil })
        let siren = try #require(pipeline.screenSoundAlert)
        clock.advance(5)
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.95, timestamp: clock.now))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })

        #expect(announced == ["civil_defense_siren", "door_bell"])
        #expect(pipeline.screenSoundAlert?.event.identifier == "door_bell")
        #expect(abs(pipeline.bannerSecondsLeft(for: siren) - (siren.bannerSeconds - 5)) < 0.01)
        #expect(pipeline.currentBannerSoundAlert?.id == siren.id)
        clock.advance(siren.bannerSeconds)
        #expect(pipeline.currentBannerSoundAlert == nil)
    }

    @Test("a siren banner tapped away leaves the banner to the next sound, heard before or after the tap")
    func dismissedSirenLeavesTheBanner() async throws {
        for doorbellFirst in [false, true] {
            let clock = TestClock()
            let detector = FakeSoundDetector()
            let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
            defer { pipeline.stop() }
            await pipeline.start(settings: .default)
            audio.push([Float](repeating: 0.1, count: 1_024))
            #expect(await eventually { detector.chunksSeen == 1 })

            detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: clock.now))
            #expect(await eventually { pipeline.screenSoundAlert != nil })
            let siren = try #require(pipeline.screenSoundAlert)
            if !doorbellFirst { pipeline.dismissSoundAlert(id: siren.id) }
            clock.advance(2)
            detector.push(SoundObservation(identifier: "door_bell", confidence: 0.95, timestamp: clock.now))
            #expect(await eventually { pipeline.screenSoundAlert?.event.identifier == "door_bell" })
            let doorbell = try #require(pipeline.screenSoundAlert)
            if doorbellFirst { pipeline.dismissSoundAlert(id: siren.id) }
            clock.advance(1)

            #expect(pipeline.currentBannerSoundAlert?.id == doorbell.id, "doorbell first: \(doorbellFirst)")
            #expect(abs(pipeline.bannerSecondsLeft(for: doorbell) - (doorbell.bannerSeconds - 1)) < 0.01)
        }
    }

    @Test("an alert past its banner time, like one heard while the app was away, is no longer the current one to buzz, flash or read out")
    func staleAlertIsNotCurrent() async throws {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: clock.now))
        #expect(await eventually { pipeline.screenSoundAlert != nil })
        let bell = try #require(pipeline.screenSoundAlert)
        #expect(pipeline.currentScreenSoundAlert?.id == bell.id)
        clock.advance(bell.bannerSeconds - 1)
        #expect(pipeline.currentScreenSoundAlert?.id == bell.id)
        clock.advance(2)
        #expect(pipeline.screenSoundAlert?.id == bell.id)
        #expect(pipeline.currentScreenSoundAlert == nil)
    }

    @Test("a clock set back after an alert never makes its banner last longer than its own time")
    func bannerTimeLeftAfterClockSetBack() async throws {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: clock.now))
        #expect(await eventually { pipeline.screenSoundAlert != nil })
        let siren = try #require(pipeline.screenSoundAlert)
        clock.advance(-600)
        #expect(pipeline.bannerSecondsLeft(for: siren) <= siren.bannerSeconds)
    }

    @Test("while the phone vibrates for an alert, what the microphone hears of the buzz is not an alert")
    func ownVibrationIsNotAnAlert() async {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        let vibration = AlertVibration.pattern(for: .critical)
        pipeline.ignoreSounds(whileVibrating: vibration)
        detector.push(SoundObservation(identifier: "telephone_bell_ringing", confidence: 0.9, timestamp: clock.now))
        clock.advance(vibration.totalSeconds + 1)
        detector.push(SoundObservation(identifier: "alarm_clock", confidence: 0.9, timestamp: clock.now))
        // A real smoke alarm in the same moment is never taken for the buzz.
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: clock.now))
        #expect(await eventually { !pipeline.soundAlerts.isEmpty })
        #expect(pipeline.soundAlerts.map(\.event.identifier) == ["smoke_detector"])

        // The ignored ring started no cooldown: a real one right after counts.
        clock.advance(1)
        detector.push(SoundObservation(identifier: "telephone_bell_ringing", confidence: 0.9, timestamp: clock.now))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
    }

    @Test("a clock set back right after the phone vibrated doesn't keep ringing phones and knocks ignored until it catches up")
    func ownVibrationWindowSurvivesClockSetBack() async {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        pipeline.ignoreSounds(whileVibrating: AlertVibration.pattern(for: .critical))
        clock.advance(-3_600)
        detector.push(SoundObservation(identifier: "telephone_bell_ringing", confidence: 0.9, timestamp: clock.now))
        #expect(await eventually { pipeline.soundAlerts.map(\.event.identifier) == ["telephone_bell_ringing"] })
    }

    @Test("a second buzz while the first is still going ignores the late reports of both, not only the second")
    func overlappingVibrationsExtendTheWindow() async {
        let clock = TestClock()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        let vibration = AlertVibration.pattern(for: .critical)
        let firstBuzz = clock.now
        pipeline.ignoreSounds(whileVibrating: vibration)
        clock.advance(vibration.totalSeconds / 2)
        pipeline.ignoreSounds(whileVibrating: vibration)
        // The classifier reports a little late: a reading of the first buzz
        // arrives after the second began, and one of the second after the
        // first one's own window would have closed.
        detector.push(SoundObservation(identifier: "telephone_bell_ringing", confidence: 0.9, timestamp: firstBuzz + 0.1))
        clock.advance(vibration.totalSeconds + 1)
        detector.push(SoundObservation(identifier: "knock", confidence: 0.9, timestamp: clock.now))
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: clock.now))
        #expect(await eventually { !pipeline.soundAlerts.isEmpty })
        #expect(pipeline.soundAlerts.map(\.event.identifier) == ["smoke_detector"])
    }

    @Test("an evening of sound alerts keeps the newest 30, in order")
    func soundAlertsAreCapped() async {
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        let times = (0...30).map { 100 + Double($0) * (SoundEventPolicy.defaultCooldownSeconds + 5) }
        for time in times {
            detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: time))
        }
        #expect(await eventually { pipeline.soundAlerts.last?.timestamp == times.last })
        #expect(pipeline.soundAlerts.map(\.timestamp) == Array(times.dropFirst()))
        #expect(pipeline.screenSoundAlert?.timestamp == times.last)
    }

    @Test("sound preferences from settings are applied at start")
    func soundPreferencesApplied() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.soundAlerts = SoundAlertPreferences(isEnabled: false)
        await pipeline.start(settings: settings)

        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 100))
        try? await Task.sleep(for: .milliseconds(50))
        #expect(pipeline.soundAlerts.isEmpty)

        pipeline.soundPolicy.preferences.isEnabled = true
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 101))
        #expect(await eventually { pipeline.soundAlerts.count == 1 })
    }

    @Test("with sound alerts off the detector is given no sound, and turning them on gives it the sound again")
    func soundAlertsOffGiveTheDetectorNoSound() async {
        let engine = FakeEngine()
        let detector = FakeSoundDetector()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine], soundDetector: detector)
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.soundAlerts = SoundAlertPreferences(isEnabled: false)
        await pipeline.start(settings: settings)

        audio.push([Float](repeating: 0.1, count: 1_024))
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { engine.chunksSeen == 2 })
        try? await Task.sleep(for: .milliseconds(200))
        #expect(detector.chunksSeen == 0)

        // A chunk still queued as the switch comes on goes through too.
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen >= 1 })
    }

    @Test("without a detector the pipeline still runs with two audio consumers")
    func noDetector() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { engine.chunksSeen == 1 })
        #expect(pipeline.phase == .listening)
        #expect(pipeline.soundAlerts.isEmpty)
    }
}

@Suite("CaptionPipeline vocabulary hints")
@MainActor
struct CaptionPipelineVocabularyTests {
    @Test("the engine receives the cleaned vocabulary before streaming starts")
    func vocabularyPassedOnStart() async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.vocabulary = [" אבי ", "רותי", "אבי", ""]
        await pipeline.start(settings: settings)
        #expect(pipeline.phase.isListening)
        #expect(engine.vocabularySeen == [["אבי", "רותי"]])
    }

    @Test("editing the vocabulary while listening reaches the engine without a restart")
    func vocabularyUpdatedLive() async throws {
        let engine = FakeEngine()
        let (pipeline, _, log) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let callsAfterStart = log.calls
        await pipeline.setVocabulary(["סבתא", "דני"])
        #expect(engine.vocabularySeen == [[], ["סבתא", "דני"]])
        #expect(pipeline.phase.isListening)
        #expect(log.calls == callsAfterStart)
        #expect(pipeline.activeSettings?.vocabulary == ["סבתא", "דני"])
    }

    @Test("a vocabulary edit while stopped is remembered for the next start, not sent to a dead engine")
    func vocabularyWhileStopped() async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.setVocabulary(["דני"])
        #expect(engine.vocabularySeen.isEmpty)
        await pipeline.start(settings: .default)
        #expect(engine.vocabularySeen == [[]])
    }

    @Test("enabled keyword alerts are primed into the engine's vocabulary at start")
    func keywordAlertsPrimeVocabularyOnStart() async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.vocabulary = ["רותי"]
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא"), KeywordAlert(phrase: "אמבולנס", isEnabled: false)]
        await pipeline.start(settings: settings)
        #expect(engine.vocabularySeen == [["רותי", "סבתא"]])
    }

    @Test("a keyword alert phrase already in the vocabulary is not primed twice")
    func keywordAlertAlreadyInVocabularyIsNotDuplicated() async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.vocabulary = ["סבתא"]
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא")]
        await pipeline.start(settings: settings)
        #expect(engine.vocabularySeen == [["סבתא"]])
    }

    @Test("changing the keyword alert list while listening re-primes the engine without a restart")
    func settingKeywordAlertsRepriomesVocabularyLive() async throws {
        let engine = FakeEngine()
        let (pipeline, _, log) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.vocabulary = ["רותי"]
        await pipeline.start(settings: settings)
        let callsAfterStart = log.calls
        pipeline.setKeywordAlerts([KeywordAlert(phrase: "סבתא")])
        #expect(await eventually { engine.vocabularySeen.count == 2 })
        #expect(engine.vocabularySeen == [["רותי"], ["רותי", "סבתא"]])
        #expect(pipeline.phase.isListening)
        #expect(log.calls == callsAfterStart)
    }
}

@Suite("CaptionPipeline permission pre-check")
@MainActor
struct CaptionPipelinePermissionTests {
    @Test("asking for the microphone up front does not start anything")
    func permissionOnly() async {
        let audio = FakeAudioCapturer()
        audio.permissionAnswer = .denied
        let (pipeline, _, log) = makePipeline(audio: audio)
        let answer = await pipeline.requestMicrophonePermission()
        #expect(answer == .denied)
        #expect(pipeline.phase == .idle)
        #expect(log.calls == 0)
        #expect(audio.calls == ["requestPermission"])
    }
}

@Suite("CaptionPipeline speaker names")
@MainActor
struct CaptionPipelineSpeakerNameTests {
    @Test("renaming and forgetting a saved speaker updates the lines already on screen")
    func renameAndForget() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        pipeline.enroll(profile: SpeakerProfile(name: "אבי", embedding: [1, 0, 0]))
        await pipeline.start(settings: .default)

        // The line must exist before its audio window is embedded, and a
        // positive-led window is FakeEmbedder's [1, 0, 0] voice.
        let id = UUID()
        engine.emit(token(id, "שלום", at: 1_000))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        let segment = pipeline.segments[0]
        #expect(pipeline.displayName(for: segment) == "אבי")

        pipeline.renameSpeakers(named: "אבי", to: "אביגדור")
        #expect(pipeline.displayName(for: segment) == "אביגדור")

        pipeline.forgetSpeakerName("אביגדור")
        #expect(pipeline.displayName(for: segment).hasPrefix("דובר "))
    }
}

@Suite("CaptionPipeline naming a line")
@MainActor
struct CaptionPipelineNamingLineTests {
    private func listening() async -> (CaptionPipeline, FakeEngine, FakeAudioCapturer) {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        pipeline.enroll(profile: SpeakerProfile(name: "Dana", embedding: [1, 0, 0]))
        pipeline.enroll(profile: SpeakerProfile(name: "Yossi", embedding: [0, 1, 0]))
        await pipeline.start(settings: .default)
        return (pipeline, engine, audio)
    }

    private func line(_ text: String, engine: FakeEngine, audio: FakeAudioCapturer, pipeline: CaptionPipeline, count: Int) async {
        engine.emit(token(UUID(), text))
        #expect(await eventually { pipeline.segments.count == count })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.segments[count - 1].speakerClusterID != nil })
    }

    @Test("correcting one line to a name another cluster already has moves only that line")
    func correctionToExistingNameMovesOnlyTheLine() async {
        let (pipeline, engine, audio) = await listening()
        defer { pipeline.stop() }
        await line("שלום", engine: engine, audio: audio, pipeline: pipeline, count: 1)
        let danaID = pipeline.segments[0].speakerClusterID
        let yossiBefore = pipeline.speakerClusters.first { $0.name == "Yossi" }

        pipeline.nameSpeaker(of: pipeline.segments[0], name: "Yossi")
        await line("מה נשמע", engine: engine, audio: audio, pipeline: pipeline, count: 2)

        #expect(pipeline.displayName(for: pipeline.segments[0]) == "Yossi")
        #expect(pipeline.displayName(for: pipeline.segments[1]) == "Dana")
        #expect(pipeline.segments[1].speakerClusterID == danaID)
        #expect(pipeline.speakerClusters.first { $0.name == "Yossi" } == yossiBefore)
        #expect(pipeline.speakerClusters.filter { $0.name == "Dana" }.count == 1)
    }

    @Test("a new name typed on a named voice's line opens a cluster from that line's own voice")
    func newNameOpensItsOwnCluster() async {
        let (pipeline, engine, audio) = await listening()
        defer { pipeline.stop() }
        await line("שלום", engine: engine, audio: audio, pipeline: pipeline, count: 1)

        let print = pipeline.nameSpeaker(of: pipeline.segments[0], name: "Moshe")
        await line("מה נשמע", engine: engine, audio: audio, pipeline: pipeline, count: 2)

        #expect(print == [1, 0, 0])
        #expect(pipeline.displayName(for: pipeline.segments[0]) == "Moshe")
        #expect(pipeline.displayName(for: pipeline.segments[1]) == "Dana")
        #expect(pipeline.speakerClusters.filter { $0.name == "Dana" }.count == 1)
    }

    @Test("a new name on a line whose own voice is no longer kept does not copy the old speaker's voice")
    func newNameWithoutTheLinesVoiceSavesNoPrint() async {
        let (pipeline, engine, audio) = await listening()
        defer { pipeline.stop() }
        await line("שלום", engine: engine, audio: audio, pipeline: pipeline, count: 1)
        let earlier = pipeline.segments[0]
        pipeline.startNewConversation()

        let print = pipeline.nameSpeaker(of: earlier, name: "Moshe")

        #expect(print == nil)
        #expect(!pipeline.speakerClusters.contains { $0.name == "Moshe" })
        #expect(pipeline.displayName(for: earlier) == "Dana")
    }

    @Test("a new name on a line that opened after its voice was heard still gets that voice")
    func newNameOnLineHeardBeforeItOpenedKeepsTheVoice() async {
        let (pipeline, engine, audio) = await listening()
        defer { pipeline.stop() }
        let heardBefore = pipeline.speakerClusters.first { $0.name == "Dana" }?.sampleCount ?? 0
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { (pipeline.speakerClusters.first { $0.name == "Dana" }?.sampleCount ?? 0) > heardBefore })
        engine.emit(token(UUID(), "שלום", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(await eventually { pipeline.segments[0].speakerClusterID != nil })

        let print = pipeline.nameSpeaker(of: pipeline.segments[0], name: "Moshe")

        #expect(print == [1, 0, 0])
        #expect(pipeline.speakerClusters.contains { $0.name == "Moshe" })
    }

    @Test("a short line that opened and finished while its voice was still being read gets that voice and can be named", .timeLimit(.minutes(1)))
    func lineOpenedWhileTheVoiceWasBeingReadGetsTheVoice() async {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: embedder, recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { embedder.callsStarted == 1 })
        engine.emit(token(UUID(), "שלום", final: true))
        #expect(await eventually { pipeline.segments.count == 1 && pipeline.segments[0].isCommitted })
        #expect(pipeline.segments[0].speakerClusterID == nil)

        embedder.release()
        #expect(await eventually { pipeline.segments[0].speakerClusterID != nil })
        let print = pipeline.nameSpeaker(of: pipeline.segments[0], name: "Moshe")

        #expect(print == [1, 0, 0])
        #expect(pipeline.displayName(for: pipeline.segments[0]) == "Moshe")
    }

    @Test("a short interjection that never opened a line does not name the next speaker's line", .timeLimit(.minutes(1)))
    func interjectionVoiceIsNotGivenToTheNextSpeakersLine() async {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: embedder, recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { embedder.callsStarted == 1 })
        engine.emit(token(UUID(), "שלום מה נשמע"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: -0.5, count: 24_000))
        embedder.release()
        #expect(await eventually { embedder.callsStarted == 2 })
        embedder.release()
        #expect(await eventually { pipeline.speakerClusters.count == 2 })
        audio.push([Float](repeating: -0.5, count: 24_000))
        #expect(await eventually { embedder.callsStarted == 3 })
        embedder.release()
        #expect(await eventually { embedder.callsStarted == 3 && pipeline.segments[0].speakerClusterID != nil })

        let print = pipeline.nameSpeaker(of: pipeline.segments[0], name: "Dana")

        #expect(print == [0, 1, 0])
    }

    @Test("a voice an open line claimed is not passed on to the next line")
    func openLineKeepsItsOwnVoice() async {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: embedder, recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        engine.emit(token(UUID(), "שלום"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: -0.5, count: 24_000))
        #expect(await eventually { embedder.callsStarted == 1 })
        embedder.release()
        #expect(await eventually { pipeline.segments[0].speakerClusterID != nil })
        let first = pipeline.segments[0].speakerClusterID

        engine.emit(token(UUID(), "מה נשמע"))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(first != nil)
        #expect(pipeline.segments[1].speakerClusterID == nil)
    }

    @Test("a voice given to a line that opened while it was being read is not also kept for the next line", .timeLimit(.minutes(1)))
    func claimedVoiceIsNotPassedOnStale() async {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: embedder, recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { embedder.callsStarted == 1 })
        embedder.release()
        #expect(await eventually { pipeline.speakerClusters.count == 1 })

        audio.push([Float](repeating: -0.5, count: 24_000))
        #expect(await eventually { embedder.callsStarted == 2 })
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "שלום", isFinal: true, timestamp: 1_000, startsNewSpeakerTurn: true))
        #expect(await eventually { pipeline.segments.count == 1 && pipeline.segments[0].isCommitted })
        embedder.release()
        #expect(await eventually { pipeline.segments[0].speakerClusterID != nil })
        #expect(pipeline.speakerClusters.count == 2)

        engine.emit(token(UUID(), "מה נשמע"))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments[1].speakerClusterID == nil)
    }

    @Test("a line from before a quiet break can still be named")
    func lineFromAnEarlierConversationCanBeNamed() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        await line("שלום", engine: engine, audio: audio, pipeline: pipeline, count: 1)
        let earlier = pipeline.segments[0]
        pipeline.startNewConversation()

        let print = pipeline.nameSpeaker(of: earlier, name: "Cohen")

        #expect(print == [1, 0, 0])
        #expect(pipeline.displayName(for: earlier) == "Cohen")
    }

    @Test("fixing a spelling on a named voice's line still renames that voice everywhere")
    func spellingFixRenamesTheVoice() async {
        let (pipeline, engine, audio) = await listening()
        defer { pipeline.stop() }
        await line("שלום", engine: engine, audio: audio, pipeline: pipeline, count: 1)

        pipeline.nameSpeaker(of: pipeline.segments[0], name: "Dane")
        await line("מה נשמע", engine: engine, audio: audio, pipeline: pipeline, count: 2)

        #expect(pipeline.displayName(for: pipeline.segments[0]) == "Dane")
        #expect(pipeline.displayName(for: pipeline.segments[1]) == "Dane")
        #expect(!pipeline.speakerClusters.contains { $0.name == "Dana" })
    }

    @Test("a name one letter away, given to this line only, moves the line and leaves the voice its name")
    func nearNameForThisLineOnlyMovesTheLine() async {
        let (pipeline, engine, audio) = await listening()
        defer { pipeline.stop() }
        await line("שלום", engine: engine, audio: audio, pipeline: pipeline, count: 1)
        #expect(pipeline.isRespelling("Dane", ofLine: pipeline.segments[0]))

        let print = pipeline.nameSpeaker(of: pipeline.segments[0], name: "Dane", onlyThisLine: true)
        await line("מה נשמע", engine: engine, audio: audio, pipeline: pipeline, count: 2)

        #expect(print == [1, 0, 0])
        #expect(pipeline.displayName(for: pipeline.segments[0]) == "Dane")
        #expect(pipeline.displayName(for: pipeline.segments[1]) == "Dana")
        #expect(pipeline.speakerClusters.filter { $0.name == "Dana" }.count == 1)
    }
}

@Suite("CaptionPipeline alert hooks")
@MainActor
struct CaptionPipelineAlertHookTests {
    @Test("a keyword heard in a line calls the hook once with the line")
    func keywordHook() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "סבתא")]
        var calls: [(Int, String)] = []
        pipeline.onKeywordHits = { hits, segment in calls.append((hits.count, segment.text)) }
        await pipeline.start(settings: settings)

        let id = UUID()
        engine.emit(token(id, "סבתא בואי"))
        engine.emit(token(id, "סבתא בואי לאכול", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(calls.count == 1)
        #expect(calls.first?.0 == 1)
        #expect(calls.first?.1 == "סבתא בואי")
    }

    @Test("a sound alert calls the hook")
    func soundHook() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var raised: [String] = []
        pipeline.onSoundAlert = { raised.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.95, timestamp: 1_000))
        #expect(await eventually { raised == ["door_bell"] })
    }

    @Test("a smoke alarm also scored as an alarm clock is one notification, not a second one naming the clock")
    func weakerLabelOfOneReadingNotForwarded() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var raised: [String] = []
        pipeline.onSoundAlert = { raised.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "alarm_clock", confidence: 0.7, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(raised == ["smoke_detector"])

        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.9, timestamp: 1_030))
        #expect(await eventually { raised == ["smoke_detector", "door_bell"] })
    }

    @Test("a different sound heard in the same reading is announced too, and its next window adds nothing")
    func differentSoundSameReadingAnnounced() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var raised: [String] = []
        pipeline.onSoundAlert = { raised.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(raised == ["smoke_detector", "door_bell"])
        #expect(pipeline.bannerSoundAlert?.event.identifier == "smoke_detector")

        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_001))
        detector.push(SoundObservation(identifier: "baby_crying", confidence: 0.9, timestamp: 1_040))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_040))
        #expect(await eventually { pipeline.soundAlerts.count == 4 })
        #expect(raised == ["smoke_detector", "door_bell", "baby_crying", "door_bell"])
    }

    @Test("a less important sound of one reading is announced but never takes the screen from the stronger one")
    func lesserSoundKeepsScreen() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var raised: [String] = []
        pipeline.onSoundAlert = { raised.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_000))
        #expect(await eventually { raised.count == 2 })
        #expect(pipeline.screenSoundAlert?.event.identifier == "smoke_detector")
        #expect(pipeline.bannerSoundAlert?.event.identifier == "smoke_detector")
    }

    @Test("a lookalike of any sound already taken from the reading is held back")
    func lookalikeOfAnyTakenHeldBack() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var raised: [String] = []
        pipeline.onSoundAlert = { raised.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "alarm_clock", confidence: 0.7, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 3 })
        #expect(raised == ["smoke_detector", "door_bell"])
    }

    @Test("a sound heard with a more important one gets its own cue; the one on screen does not")
    func secondSoundOfAReadingHasOwnCue() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 1 })
        #expect(pipeline.takeOwnCueSoundAlerts().isEmpty)
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(pipeline.screenSoundAlert?.event.identifier == "smoke_detector")
        #expect(pipeline.takeOwnCueSoundAlerts().map(\.event.identifier) == ["door_bell"])
        #expect(pipeline.takeOwnCueSoundAlerts().isEmpty)
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_001))
        #expect(pipeline.takeOwnCueSoundAlerts().isEmpty)
    }

    @Test("a queued own cue older than a few seconds is dropped, a fresh one is cued once")
    func staleOwnCueDropped() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(pipeline.takeOwnCueSoundAlerts(at: 1_060).isEmpty)
        detector.push(SoundObservation(identifier: "baby_crying", confidence: 0.9, timestamp: 1_040))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_040))
        #expect(await eventually { pipeline.soundAlerts.count == 4 })
        #expect(pipeline.takeOwnCueSoundAlerts(at: 1_002).map(\.event.identifier) == ["door_bell"])
        #expect(pipeline.takeOwnCueSoundAlerts(at: 1_002).isEmpty)
    }

    @Test("own cues buzz once for the most important, and not while a pattern plays")
    func ownCueBuzzPick() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "baby_crying", confidence: 0.9, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 3 })
        let own = pipeline.takeOwnCueSoundAlerts()
        let top = own.map(\.event.importance).max()
        #expect(OwnCueBuzz.pick(from: own, mayBuzz: pipeline.mayBuzz)?.event.importance == top)
        #expect(OwnCueBuzz.pick(from: [], mayBuzz: pipeline.mayBuzz) == nil)
        #expect(!pipeline.isBuzzing)
        pipeline.ignoreSounds(whileVibrating: .pattern(for: .critical), importance: .critical)
        #expect(pipeline.isBuzzing)
        #expect(OwnCueBuzz.pick(from: own, mayBuzz: pipeline.mayBuzz) == nil)
    }

    @Test("a keyword, a speech-resumed hum or a sample buzz does not start while a critical pattern plays; a higher rank still does")
    func startBuzzSkipsWhileHigherRankPlays() {
        let clock = TestClock()
        let (pipeline, _, _) = makePipeline(now: { clock.now })
        let critical = AlertVibration.pattern(for: .critical)
        #expect(pipeline.startBuzz(critical, importance: .critical))
        clock.advance(1)
        #expect(!pipeline.startBuzz(.keyword))
        #expect(!pipeline.startBuzz(.speechResumed))
        #expect(!pipeline.startBuzz(.pattern(for: .high), importance: .high))
        #expect(!pipeline.startBuzz(critical, importance: .critical))
        clock.advance(critical.totalSeconds)
        #expect(pipeline.startBuzz(.keyword))
    }

    @Test("a wall clock set back during a critical pattern does not let a lower alert cut it")
    func startBuzzSurvivesWallClockSetBack() {
        let wall = TestClock()
        let uptime = TestClock()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in FakeEngine() },
            embedder: FakeEmbedder(),
            audioWatchdog: .disabled,
            now: { wall.now },
            buzzClock: { uptime.now }
        )
        let critical = AlertVibration.pattern(for: .critical)
        #expect(pipeline.startBuzz(critical, importance: .critical))
        uptime.advance(1)
        wall.advance(-3_600)
        #expect(!pipeline.startBuzz(.keyword))
        uptime.advance(critical.totalSeconds)
        #expect(pipeline.startBuzz(.keyword))
    }

    @Test("a critical alert replaces a running keyword buzz")
    func startBuzzCriticalReplacesKeyword() {
        let clock = TestClock()
        let (pipeline, _, _) = makePipeline(now: { clock.now })
        #expect(pipeline.startBuzz(.keyword))
        clock.advance(0.1)
        #expect(pipeline.startBuzz(.pattern(for: .critical), importance: .critical))
        clock.advance(0.1)
        #expect(!pipeline.startBuzz(.keyword))
    }

    @Test("a second sound just after a buzz ended is buzzed for; one queued in the future is not cued")
    func ownCueBuzzTailAndClockStep() async {
        let detector = FakeSoundDetector()
        let clock = TestClock()
        let (pipeline, _, _) = makePipeline(soundDetector: detector, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let pattern = AlertVibration.pattern(for: .critical)
        pipeline.ignoreSounds(whileVibrating: pattern, importance: .critical)
        clock.advance(pattern.totalSeconds - 0.1)
        #expect(pipeline.isBuzzing)
        clock.advance(1.1)
        #expect(!pipeline.isBuzzing)
        detector.push(SoundObservation(identifier: "smoke_detector", confidence: 0.95, timestamp: 1_100))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_100))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        let own = pipeline.takeOwnCueSoundAlerts(at: clock.now)
        #expect(OwnCueBuzz.pick(from: own, mayBuzz: pipeline.mayBuzz)?.event.identifier == "door_bell")

        detector.push(SoundObservation(identifier: "baby_crying", confidence: 0.9, timestamp: 1_200))
        detector.push(SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 1_200))
        #expect(await eventually { pipeline.soundAlerts.count == 4 })
        #expect(pipeline.takeOwnCueSoundAlerts(at: clock.now - 3_600).isEmpty)
    }

    @Test("an air raid siren also scored as a police siren is one notification")
    func sirenLabelsOfOneReadingOneNotification() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        var raised: [String] = []
        pipeline.onSoundAlert = { raised.append($0.event.identifier) }
        await pipeline.start(settings: .default)
        detector.push(SoundObservation(identifier: "civil_defense_siren", confidence: 0.95, timestamp: 1_000))
        detector.push(SoundObservation(identifier: "police_siren", confidence: 0.9, timestamp: 1_000))
        #expect(await eventually { pipeline.soundAlerts.count == 2 })
        #expect(raised == ["civil_defense_siren"])
    }
}

@Suite("CaptionPipeline speaker detection ignores silence")
@MainActor
struct CaptionPipelineSilenceSpeakerTests {
    @Test("silence and faint noise never open a speaker or label a line")
    func silenceOpensNothing() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let id = UUID()
        engine.emit(token(id, "..."))
        #expect(await eventually { pipeline.segments.count == 1 })

        audio.push([Float](repeating: 0, count: 24_000))
        // About -70 dBFS: a quiet room, below the -60 dBFS speech threshold.
        audio.push([Float](repeating: 0.0003, count: 24_000))
        #expect(await eventually { pipeline.stats.audioSecondsReceived == 3 })
        #expect(pipeline.speakerClusters.isEmpty)
        #expect(pipeline.segments.first?.speakerClusterID == nil)
    }

    @Test("a short reply spoken before its line appears still gets that voice")
    func shortReplyGetsRecentSpeaker() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        let voice = pipeline.speakerClusters[0].id

        let id = UUID()
        engine.emit(token(id, "כן", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.first?.speakerClusterID == voice)
    }

    @Test("a short reply after someone else's line does not take that person's voice")
    func shortReplyAfterAnotherLineStaysUnnamed() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let question = UUID()
        engine.emit(token(question, "תה?"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        engine.emit(token(question, "תה?", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })

        engine.emit(token(UUID(), "כן", final: true))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.last?.speakerClusterID == nil)
    }

    @Test("a second speaker split out of the same audio doesn't take the voice heard just before")
    func splitTurnKeepsNoVoice() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        let voice = pipeline.speakerClusters[0].id

        engine.emit(token(UUID(), "מה שלומך?", final: true))
        var reply = token(UUID(), "טוב, תודה", final: true)
        reply.startsNewSpeakerTurn = true
        engine.emit(reply)
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.first?.speakerClusterID == voice)
        #expect(pipeline.segments.last?.speakerClusterID == nil)
    }

    @Test("an old voice is not pinned on a line that starts much later")
    func staleVoiceNotUsed() async {
        let clock = TestClock()
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine], now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        clock.advance(10)

        engine.emit(token(UUID(), "שלום", at: clock.now))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.first?.speakerClusterID == nil)
    }
}

@Suite("CaptionPipeline sound detection status")
@MainActor
struct CaptionPipelineSoundStatusTests {
    @Test("the stats say when sound detection is running, and when the classifier stops on its own")
    func soundStatus() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, _) = makePipeline(soundDetector: detector)
        defer { pipeline.stop() }
        #expect(pipeline.stats.soundDetectionRunning == false)
        await pipeline.start(settings: .default)
        #expect(pipeline.stats.soundDetectionRunning)

        detector.finish()
        #expect(await eventually { pipeline.stats.soundDetectionRunning == false })
        #expect(pipeline.phase.isListening)
    }

    @Test("stopping captions marks sound detection as not running")
    func stopClears() async {
        let (pipeline, _, _) = makePipeline(soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.stop()
        #expect(pipeline.stats.soundDetectionRunning == false)
    }
}

@Suite("CaptionPipeline mic picker refresh")
@MainActor
struct CaptionPipelineRefreshTests {
    @Test("refresh asks the system again even when captions never started, without recording")
    func refreshWhileIdle() {
        let audio = FakeAudioCapturer()
        audio.availableInputs = []
        let builtIn = AudioInputDescriptor(uid: "built-in", portName: "iPhone Microphone", portType: .builtInMic)
        audio.inputsOnRefresh = [builtIn]
        let (pipeline, _, _) = makePipeline(audio: audio)
        #expect(pipeline.availableInputs.isEmpty)

        pipeline.refreshInputs()
        #expect(pipeline.availableInputs == [builtIn])
        #expect(audio.calls == ["refreshInputs"])
        #expect(pipeline.phase == .idle)
    }
}

@Suite("CaptionPipeline dead microphone")
@MainActor
struct CaptionPipelineAudioStallTests {
    private let quickWatchdog = AudioStallWatchdog(stallSeconds: 0.5)

    @Test("a slow speaker-voice step is not mistaken for a dead microphone", .timeLimit(.minutes(1)))
    func slowEmbeddingIsNotAStall() async {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: embedder,
            recovery: .disabled, audioWatchdog: quickWatchdog, now: { 1_000 }
        )
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { embedder.callsStarted == 1 })
        for sent in 2...13 {
            audio.push([Float](repeating: 0.5, count: 1_600))
            #expect(await eventually { pipeline.chunksArrived == sent })
            #expect(await ticks.tick() == 1)
            #expect(await eventually { ticks.sleepers == 1 })
        }
        embedder.release()
        #expect(pipeline.phase.isListening)
        #expect(pipeline.stats.audioStalls == 0)
    }

    @Test("with the slow voice step and no audio arriving, the stall is still caught", .timeLimit(.minutes(1)))
    func slowEmbeddingAndSilenceStillStalls() async {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: embedder,
            recovery: .disabled, audioWatchdog: quickWatchdog, now: { 1_000 }
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { embedder.callsStarted == 1 })
        #expect(await eventually { pipeline.phase.failure?.kind == .audioSessionFailed })
        embedder.release()
        #expect(pipeline.stats.audioStalls == 1)
    }

    @Test("a microphone that stops delivering audio becomes a visible audio failure")
    func deadMicrophoneFails() async {
        let (pipeline, audio, _) = makePipeline(audioWatchdog: quickWatchdog)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0, count: 1_600))

        #expect(await eventually { pipeline.phase.failure?.kind == .audioSessionFailed })
        #expect(pipeline.stats.audioStalls == 1)
        #expect(audio.calls.last == "stopCapture")
    }

    @Test("captions started again after a stop mid-stall get the watchdog's whole wait, not what was left of it", .timeLimit(.minutes(1)))
    func restartGetsTheWholeWait() async throws {
        let (pipeline, audio, _) = makePipeline(audioWatchdog: AudioStallWatchdog(stallSeconds: 4))
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0, count: 1_600))
        try await Task.sleep(for: .seconds(3))
        try #require(pipeline.phase.isListening)
        pipeline.stop()
        // A Bluetooth microphone can take a second or two to deliver its
        // first audio after a start.
        await pipeline.start(settings: .default)
        try await Task.sleep(for: .seconds(2.5))
        #expect(pipeline.phase.isListening)
    }

    @Test("a microphone the phone gave up setting up again fails at once, not after the watchdog's wait")
    func captureLostFailsAtOnce() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0, count: 1_600))
        #expect(pipeline.phase.isListening)

        audio.onCaptureLost?()
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
        #expect(pipeline.stats.audioStalls == 1)
        #expect(audio.calls.last == "stopCapture")
    }

    @Test("a microphone given up during a phone call is left to the call's end, like a stall")
    func captureLostDuringCallIsNotAFailure() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.systemInterruptionChanged(active: true)
        audio.onCaptureLost?()
        #expect(pipeline.phase.isListening)
        #expect(pipeline.stats.audioStalls == 0)
    }

    @Test("captions stopped for a microphone problem with no retry left try again when the microphones change", .timeLimit(.minutes(1)))
    func microphoneChangeRetriesAfterRetriesRanOut() async {
        let clock = TestClock()
        let (pipeline, audio, _) = makePipeline(now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.onCaptureLost?()
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
        #expect(pipeline.scheduledRetry == nil)

        audio.onInputsChanged?()
        #expect(await eventually { pipeline.phase.isListening })
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 2)

        audio.onCaptureLost?()
        clock.advance(10)
        audio.onInputsChanged?()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)

        clock.advance(30)
        audio.onInputsChanged?()
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("captions brought back by a change of microphones get a fresh set of automatic retries")
    func microphoneChangeGivesFreshAttempts() async {
        let clock = TestClock()
        let (pipeline, audio, _) = makePipeline(
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []), now: { clock.now }
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.onCaptureLost?()
        #expect(await eventually { pipeline.phase.isListening && pipeline.scheduledRetry == nil })
        audio.onCaptureLost?()
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
        #expect(pipeline.scheduledRetry == nil)

        audio.onInputsChanged?()
        #expect(await eventually { pipeline.phase.isListening })
        audio.onCaptureLost?()
        #expect(pipeline.scheduledRetry != nil)
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("a microphone change during a phone call does not restart captions stopped for a microphone problem")
    func microphoneChangeDuringCallWaits() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.onCaptureLost?()
        pipeline.systemInterruptionChanged(active: true)
        audio.onInputsChanged?()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 1)
    }

    @Test("captions that never got the microphone since launch still try again when a microphone arrives")
    func microphoneArrivingAfterAFailedFirstStart() async {
        let audio = FakeAudioCapturer()
        audio.prepareError = NSError(domain: "AVAudioSession", code: 561_017_449)
        let (pipeline, _, _) = makePipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)

        audio.prepareError = nil
        audio.simulateRouteChange(inputs: [AudioInputDescriptor(uid: "aid", portName: "Hearing Aid", portType: .bluetooth)])
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("captions asked to resume during a voice recording come back once the recording ends", .timeLimit(.minutes(1)))
    func resumeDuringVoiceRecordingWaits() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.pause()
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 1) }
        #expect(await eventually { pipeline.isRecordingVoice })
        await pipeline.resume()
        #expect(pipeline.phase == .paused)
        audio.push([Float](repeating: 0.1, count: 16_000))
        _ = await recording.value
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("captions asked to start during a voice recording start once the recording ends", .timeLimit(.minutes(1)))
    func startDuringVoiceRecordingWaits() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.stop()
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 1) }
        #expect(await eventually { pipeline.isRecordingVoice })
        await pipeline.start(settings: .default)
        #expect(pipeline.phase == .idle)
        audio.push([Float](repeating: 0.1, count: 16_000))
        _ = await recording.value
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("a resume held during one voice recording does not resume captions paused before a later recording", .timeLimit(.minutes(1)))
    func heldResumeIsNotLeftBehind() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let first = Task { await pipeline.captureEnrollmentSamples(seconds: 1) }
        #expect(await eventually { pipeline.isRecordingVoice })
        await pipeline.resume()
        audio.push([Float](repeating: 0.1, count: 16_000))
        _ = await first.value
        #expect(await eventually { pipeline.phase.isListening })
        pipeline.pause()
        let second = Task { await pipeline.captureEnrollmentSamples(seconds: 1) }
        #expect(await eventually { pipeline.isRecordingVoice })
        audio.push([Float](repeating: 0.1, count: 16_000))
        _ = await second.value
        try? await Task.sleep(for: .milliseconds(200))
        #expect(pipeline.phase == .paused)
    }

    @Test("a stop during a voice recording cancels the held resume", .timeLimit(.minutes(1)))
    func stopCancelsHeldResume() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.pause()
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 1) }
        #expect(await eventually { pipeline.isRecordingVoice })
        await pipeline.resume()
        pipeline.stop()
        audio.push([Float](repeating: 0.1, count: 16_000))
        _ = await recording.value
        try? await Task.sleep(for: .milliseconds(200))
        #expect(!pipeline.phase.isListening)
    }

    @Test("a microphone that comes back during a voice recording brings captions back once the recording ends")
    func microphoneChangeDuringVoiceRecordingWaits() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.onCaptureLost?()
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)

        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 1) }
        #expect(await eventually { pipeline.isRecordingVoice })
        audio.simulateRouteChange(inputs: [AudioInputDescriptor(uid: "builtin", portName: "iPhone Microphone", portType: .builtInMic)])
        try? await Task.sleep(for: .milliseconds(100))
        #expect(pipeline.isRecordingVoice)
        audio.push([Float](repeating: 0.1, count: 16_000))
        let sample = await recording.value
        #expect(sample.count == 16_000)
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("a quiet room still delivers audio, so captions keep listening")
    func silenceIsNotAStall() async throws {
        // A wider window than the other tests, so a busy CI machine that
        // delays one 50 ms sleep past a tick doesn't fail it, while the
        // audio still runs twice as long as the window.
        let (pipeline, audio, _) = makePipeline(audioWatchdog: AudioStallWatchdog(stallSeconds: 1))
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        await pipeline.start(settings: .default)
        for sent in 1...40 {
            audio.push([Float](repeating: 0, count: 800))
            #expect(await eventually { pipeline.stats.audioChunksReceived == sent })
            #expect(await ticks.tick() == 1)
            #expect(await eventually { ticks.sleepers == 1 })
        }
        #expect(pipeline.phase.isListening)
        #expect(pipeline.stats.audioStalls == 0)
    }

    @Test("no failure while a phone call holds the microphone, and the watch resumes after it")
    func phoneCallIsNotAStall() async throws {
        let (pipeline, _, _) = makePipeline(audioWatchdog: quickWatchdog)
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        await pipeline.start(settings: .default)
        pipeline.systemInterruptionChanged(active: true)
        #expect(await ticks.tick(12) == 12)
        #expect(pipeline.phase.isListening)

        pipeline.systemInterruptionChanged(active: false)
        #expect(await eventually { ticks.sleepers == 1 })
        ticks.releaseOldest()
        #expect(await eventually { pipeline.phase.failure?.kind == .audioSessionFailed })
    }

    @Test("automatic recovery starts capture again after a stall")
    func stallRecovers() async {
        let (pipeline, audio, _) = makePipeline(
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: quickWatchdog
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        #expect(await eventually { audio.calls.filter { $0 == "startCapture" }.count == 2 })
        #expect(await eventually { pipeline.phase.isListening })
        #expect(pipeline.stats.audioStalls == 1)

        // The report tells the story in order.
        let story = pipeline.eventLog.events.prefix(5).map { event -> String in
            switch event.kind {
            case .listening: return "listening"
            case .microphoneStalled: return "stalled"
            case .failed(let failure): return "failed \(failure.kind.rawValue)"
            case .retryScheduled(let attempt, _): return "retry \(attempt)"
            case .phoneCall: return "call"
            case .memoryWarning: return "memory"
            case .step, .input, .note: return "journal only"
            }
        }
        #expect(Array(story) == ["listening", "stalled", "failed audioSessionFailed", "retry 1", "listening"])
    }

    @Test("the journal is told each step of getting ready and how long the one before took, the microphone, and every logged event")
    func journalLines() async {
        let (pipeline, _, _) = makePipeline(audioWatchdog: .disabled)
        defer { pipeline.stop() }
        var lines: [String] = []
        pipeline.onEvent = { lines.append($0.description) }
        await pipeline.start(settings: .default)

        #expect(lines.contains { $0.hasPrefix("engine: checkingSupport") })
        #expect(lines.contains { $0.hasPrefix("starting audio (previous step took ") })
        #expect(lines.contains { $0.hasPrefix("microphone: ") })
        #expect(lines.last == "listening")
        #expect(pipeline.eventLog.events.map(\.description) == ["listening"])
    }

    @Test("a phone call is logged when it starts and ends, once each")
    func phoneCallLogged() async {
        let (pipeline, _, _) = makePipeline(audioWatchdog: .disabled)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.systemInterruptionChanged(active: true)
        pipeline.systemInterruptionChanged(active: true)
        pipeline.systemInterruptionChanged(active: false)
        let calls = pipeline.eventLog.events.compactMap { event -> Bool? in
            if case .phoneCall(let began) = event.kind { return began }
            return nil
        }
        #expect(calls == [true, false])
    }
}

/// Holds each embedding until the test lets it go (or twenty seconds pass).
final class BlockingEmbedder: SpeakerEmbedding, @unchecked Sendable {
    private let lock = NSLock()
    private let release = DispatchSemaphore(value: 0)
    private var started = false
    private var finished = false

    var state: (started: Bool, finished: Bool) { lock.withLock { (started, finished) } }

    func letGo() { release.signal() }

    func embed(samples: [Float], sampleRate: Double) -> [Float]? {
        lock.withLock { started = true }
        // Long enough for a main actor shared with other tests on a busy
        // CI machine to look in: given a second, it sometimes looked only
        // after the wait was over, and the test failed with the analysis
        // off the main actor. Run on the main actor, the analysis still
        // keeps it from looking until the wait ends, and the test fails.
        // Once let go, each embedding hands the release on to the next.
        if release.wait(timeout: .now() + .seconds(20)) == .success { release.signal() }
        lock.withLock { finished = true }
        return [1, 0, 0]
    }
}

@Suite("CaptionPipeline voice analysis thread")
@MainActor
struct CaptionPipelineEmbeddingThreadTests {
    @Test("the main actor stays free while a voice is being analysed, and the speaker is still assigned")
    func embeddingOffMain() async throws {
        let embedder = BlockingEmbedder()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { _ in FakeEngine() },
            embedder: embedder,
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.5, count: 24_000))

        // This loop runs on the main actor. If the analysis ran there too,
        // the loop could only look again after it finished.
        await eventually { embedder.state.started }
        let seenMidAnalysis = embedder.state.started && !embedder.state.finished
        embedder.letGo()

        #expect(seenMidAnalysis)
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
    }
}

@MainActor
final class FakeNetworkMonitor: NetworkMonitoring {
    var current: NetworkConditions?
    var onChange: (@MainActor (NetworkConditions) -> Void)?

    init(_ current: NetworkConditions?) {
        self.current = current
    }

    func change(to conditions: NetworkConditions) {
        current = conditions
        onChange?(conditions)
    }
}

@Suite("CaptionPipeline model download and the network")
@MainActor
struct CaptionPipelineDownloadNetworkTests {
    private func makePipeline(
        network: FakeNetworkMonitor?,
        pendingDownload: Int? = 626,
        recovery: AutoRecoveryPolicy = .disabled,
        soundDetector: FakeSoundDetector? = nil
    ) -> (CaptionPipeline, FakeEngine) {
        let engine = FakeEngine()
        engine.pendingDownload = pendingDownload
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            soundDetector: soundDetector,
            recovery: recovery,
            audioWatchdog: .disabled,
            network: network
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        return (pipeline, engine)
    }

    private func settings(allowCellular: Bool = false) -> AppSettings {
        var settings = AppSettings.default
        settings.allowCellularModelDownload = allowCellular
        return settings
    }

    @Test("captions failed with a retry lined up still count as holding the speech model; stopped, they do not", .timeLimit(.minutes(1)))
    func retryLinedUpMayLoad() async {
        let engine = FakeEngine(availability: .unavailable(.temporarilyUnavailable, "busy"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [1000], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        #expect(!pipeline.mayLoadModels)
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.scheduledRetry != nil })
        #expect(pipeline.mayLoadModels)
        pipeline.stop()
        #expect(!pipeline.mayLoadModels)
    }

    @Test("Wi-Fi that comes back while a recording is transcribed loads the waiting model only once the recording is done", .timeLimit(.minutes(1)))
    func wifiDuringRecordingWaits() async {
        let network = FakeNetworkMonitor(.cellular)
        let (pipeline, engine) = makePipeline(network: network)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
        #expect(!pipeline.mayLoadModels)

        pipeline.beginRecordingTranscription()
        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.prepareCount == 0, "a second speech model loaded beside the recording's")

        pipeline.endRecordingTranscription()
        #expect(await eventually { pipeline.phase == .listening })
        #expect(engine.prepareCount == 1)
    }

    @Test("two recordings overlapping: the first one ending does not let captions load a model", .timeLimit(.minutes(1)))
    func overlappingTranscriptionsStayHeld() async {
        let network = FakeNetworkMonitor(.cellular)
        let (pipeline, engine) = makePipeline(network: network)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        pipeline.beginRecordingTranscription()
        pipeline.beginRecordingTranscription()
        network.change(to: .wifi)
        pipeline.endRecordingTranscription()
        #expect(pipeline.isTranscribingRecording, "one recording is still being transcribed")
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.prepareCount == 0, "a model loaded beside the second recording's")

        pipeline.endRecordingTranscription()
        #expect(!pipeline.isTranscribingRecording)
        #expect(await eventually { pipeline.phase == .listening })
        pipeline.endRecordingTranscription()
        #expect(!pipeline.isTranscribingRecording)
    }

    @Test("captions stopped by hand while a recording is transcribed stay stopped when it is done", .timeLimit(.minutes(1)))
    func stoppedDuringRecordingStaysStopped() async {
        let network = FakeNetworkMonitor(.cellular)
        let (pipeline, engine) = makePipeline(network: network)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        pipeline.beginRecordingTranscription()
        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(100))

        pipeline.stop()
        pipeline.endRecordingTranscription()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.prepareCount == 0)
        #expect(pipeline.phase == .idle)
    }

    @Test("a start that arrives while a recording is transcribed waits and runs once, when it is done", .timeLimit(.minutes(1)))
    func startDuringRecordingWaits() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.wifi), pendingDownload: nil)
        defer { pipeline.stop() }
        pipeline.beginRecordingTranscription()
        await pipeline.start(settings: settings())
        try? await Task.sleep(for: .milliseconds(100))
        #expect(pipeline.phase == .idle)
        #expect(engine.prepareCount == 0, "a second speech model loaded beside the recording's")

        pipeline.endRecordingTranscription()
        #expect(await eventually { pipeline.phase == .listening })
        #expect(engine.prepareCount == 1)
    }

    @Test("a start held for a recording is dropped when captions are stopped meanwhile", .timeLimit(.minutes(1)))
    func stoppedStartDuringRecordingIsDropped() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.wifi), pendingDownload: nil)
        defer { pipeline.stop() }
        pipeline.beginRecordingTranscription()
        await pipeline.start(settings: settings())
        pipeline.stop()
        pipeline.endRecordingTranscription()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(pipeline.phase == .idle)
        #expect(engine.prepareCount == 0)
    }

    @Test("a stop right after the recording ends cancels the start that was about to run", .timeLimit(.minutes(1)))
    func stopRightAfterRecordingEndsCancelsHeldStart() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.wifi), pendingDownload: nil)
        defer { pipeline.stop() }
        pipeline.beginRecordingTranscription()
        await pipeline.start(settings: settings())
        pipeline.endRecordingTranscription()
        pipeline.stop()
        try? await Task.sleep(for: .milliseconds(200))
        #expect(pipeline.phase == .idle)
        #expect(engine.prepareCount == 0)
    }

    @Test("on cellular, a model that still has to download waits for Wi-Fi and says how big it is")
    func cellularWaits() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.cellular), recovery: AutoRecoveryPolicy())
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())

        let why = pipeline.phase.failure?.engineUnavailability
        #expect(why?.kind == .waitingForWiFi)
        #expect(why?.downloadMegabytes == 626)
        #expect(engine.prepareCount == 0)
        // No timer keeps asking the same cellular connection.
        #expect(pipeline.scheduledRetry == nil)
        #expect(pipeline.phase.failure?.isRetryableInApp == true)
        #expect(pipeline.phase.failure?.suggestsOtherEngine == false)
    }

    @Test("a network the system reports only after captions start is still respected: cellular waits")
    func lateFirstReportOnCellularWaits() async {
        let monitor = FakeNetworkMonitor(nil)
        let (pipeline, engine) = makePipeline(network: monitor)
        defer { pipeline.stop() }
        // The wait ends as soon as the report comes; a short one lost the
        // race on a busy machine running every suite at once.
        pipeline.networkFirstReportWaitSeconds = 5
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(100))
            monitor.current = .cellular
        }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
        #expect(engine.prepareCount == 0)
    }

    @Test("Low Data Mode waits the same way")
    func lowDataModeWaits() async {
        let (pipeline, _) = makePipeline(network: FakeNetworkMonitor(NetworkConditions(isConnected: true, isConstrained: true)))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
    }

    @Test("on Wi-Fi, with nothing to download, or before the system has reported, it goes ahead")
    func proceeds() async {
        for (network, pending) in [(FakeNetworkMonitor(.wifi), 626), (FakeNetworkMonitor(.cellular), nil), (FakeNetworkMonitor(nil), 626)] as [(FakeNetworkMonitor, Int?)] {
            let (pipeline, engine) = makePipeline(network: network, pendingDownload: pending)
            defer { pipeline.stop() }
            await pipeline.start(settings: settings())
            #expect(pipeline.phase.isListening)
            #expect(engine.prepareCount == 1)
        }
        let (unmonitored, _) = makePipeline(network: nil)
        defer { unmonitored.stop() }
        await unmonitored.start(settings: settings())
        #expect(unmonitored.phase.isListening)
    }

    @Test("with no connection at all it fails as a download problem without trying")
    func offline() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.offline))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed)
        #expect(engine.prepareCount == 0)
    }

    @Test("the setting to allow cellular downloads lets it go ahead")
    func settingAllows() async {
        let (pipeline, _) = makePipeline(network: FakeNetworkMonitor(.cellular))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings(allowCellular: true))
        #expect(pipeline.phase.isListening)
    }

    @Test("download now anyway starts the download over cellular")
    func approveOnce() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.cellular))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)

        await pipeline.approveCellularDownload()
        #expect(pipeline.phase.isListening)
        #expect(engine.prepareCount == 1)
    }

    @Test("turning on the setting while waiting starts the download")
    func settingTurnedOnWhileWaiting() async {
        let (pipeline, _) = makePipeline(network: FakeNetworkMonitor(.cellular))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        await pipeline.setAllowCellularModelDownload(true)
        #expect(pipeline.phase.isListening)
    }

    @Test("the engine hears whether its download may use cellular: not on Wi-Fi alone, yes once she says download now")
    func engineToldAboutCellular() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.wifi))
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(engine.cellularAllowedSeen == [false])

        let (onCellular, waiting) = makePipeline(network: FakeNetworkMonitor(.cellular))
        defer { onCellular.stop() }
        await onCellular.start(settings: settings())
        await onCellular.approveCellularDownload()
        #expect(waiting.cellularAllowedSeen == [true])

        let (allowed, allowedEngine) = makePipeline(network: FakeNetworkMonitor(.wifi))
        defer { allowed.stop() }
        await allowed.start(settings: settings(allowCellular: true))
        #expect(allowedEngine.cellularAllowedSeen == [true])
    }

    @Test("a download cut off when Wi-Fi dropped waits for Wi-Fi, not on the phone plan, and goes on when Wi-Fi is back")
    func wifiDropsMidDownload() async {
        let network = FakeNetworkMonitor(.wifi)
        let (pipeline, engine) = makePipeline(network: network)
        defer { pipeline.stop() }
        engine.availability = .unavailable(.modelDownloadFailed, "The Internet connection appears to be offline.")
        engine.duringPrepare = { network.change(to: .cellular) }
        await pipeline.start(settings: settings())

        let why = pipeline.phase.failure?.engineUnavailability
        #expect(why?.kind == .waitingForWiFi)
        #expect(why?.downloadMegabytes == 626)
        #expect(pipeline.scheduledRetry == nil)

        engine.duringPrepare = nil
        engine.availability = .available
        network.change(to: .wifi)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(engine.prepareCount == 2)
    }

    @Test("a failed load with nothing left to download is retried on its timer even on cellular, not shown as waiting for Wi-Fi")
    func failureWithNothingToDownloadOnCellular() async {
        let (pipeline, engine) = makePipeline(network: FakeNetworkMonitor(.cellular), pendingDownload: nil, recovery: AutoRecoveryPolicy())
        defer { pipeline.stop() }
        engine.availability = .unavailable(.modelDownloadFailed, "tokenizer fetch failed")
        await pipeline.start(settings: settings())

        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed)
        #expect(pipeline.scheduledRetry != nil)
    }

    @Test("Wi-Fi back by the time a refused download is reported is not a wait for Wi-Fi")
    func wifiBackBeforeTheRefusalIsReported() async {
        let network = FakeNetworkMonitor(.wifi)
        let (pipeline, engine) = makePipeline(network: network, recovery: AutoRecoveryPolicy())
        defer { pipeline.stop() }
        engine.availability = .unavailable(.modelDownloadFailed, "The Internet connection appears to be offline.")
        engine.duringPrepare = {
            network.change(to: .cellular)
            engine.duringPendingDownloadCheck = { network.change(to: .wifi) }
        }
        await pipeline.start(settings: settings())

        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed)
        #expect(pipeline.scheduledRetry != nil)
    }

    @Test("cellular downloads switched on while the model downloads means a later Wi-Fi drop does not stop for Wi-Fi")
    func cellularAllowedMidDownload() async {
        let network = FakeNetworkMonitor(.wifi)
        let (pipeline, engine) = makePipeline(network: network, recovery: AutoRecoveryPolicy())
        defer { pipeline.stop() }
        let gate = PrepareGate()
        engine.prepareGate = gate
        engine.availability = .unavailable(.modelDownloadFailed, "The Internet connection appears to be offline.")
        engine.duringPrepare = { network.change(to: .cellular) }
        let starting = Task { await pipeline.start(settings: settings()) }
        #expect(await eventually { engine.prepareCount == 1 })
        await pipeline.setAllowCellularModelDownload(true)
        await gate.open()
        await starting.value

        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed)
        #expect(pipeline.scheduledRetry != nil)
    }

    @Test("while a download waits for Wi-Fi the microphone stays on for sound alerts, until Wi-Fi brings captions back")
    func soundsWhileWaitingForWiFi() async {
        let network = FakeNetworkMonitor(.cellular)
        let (pipeline, _) = makePipeline(network: network, soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)
        #expect(pipeline.isListeningForSoundsOnly)

        network.change(to: .wifi)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(!pipeline.isListeningForSoundsOnly)
    }

    @Test("reaching Wi-Fi starts a waiting download by itself")
    func wifiArrives() async {
        let network = FakeNetworkMonitor(.cellular)
        let (pipeline, engine) = makePipeline(network: network)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())

        network.change(to: .cellular)
        #expect(engine.prepareCount == 0)

        network.change(to: .wifi)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(engine.prepareCount == 1)
    }

    @Test("a download that failed offline starts again when the connection comes back")
    func connectionReturns() async {
        let network = FakeNetworkMonitor(.offline)
        let (pipeline, _) = makePipeline(network: network)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure != nil)

        network.change(to: .wifi)
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("with the phone plan allowed, a download that failed offline starts again when mobile data comes back")
    func mobileDataReturnsWhenAllowed() async {
        let network = FakeNetworkMonitor(.offline)
        let (pipeline, _) = makePipeline(network: network)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings(allowCellular: true))
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed)

        network.change(to: .cellular)
        #expect(await eventually { pipeline.phase.isListening })
    }

    private final class ReturnClock: @unchecked Sendable {
        var seconds: TimeInterval = 1_000
    }

    private func flappingPipeline(
        _ clock: ReturnClock, retries: ManualTicks? = nil
    ) async -> (CaptionPipeline, FakeEngine, FakeNetworkMonitor) {
        let network = FakeNetworkMonitor(.wifi)
        let engine = FakeEngine(availability: .unavailable(.modelDownloadFailed, "The Internet connection appears to be offline."))
        engine.pendingDownload = 626
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(),
            audioWatchdog: .disabled,
            network: network,
            returnClock: { clock.seconds }
        )
        pipeline.networkFirstReportWaitSeconds = 0.3
        if let retries { pipeline.retrySleep = { await retries.sleep($0) } }
        await pipeline.start(settings: settings())
        return (pipeline, engine, network)
    }

    @Test("network flaps during a failing download do not start it again each time", .timeLimit(.minutes(1)))
    func flapsDoNotRestartTheDownload() async {
        let clock = ReturnClock()
        let (pipeline, engine, network) = await flappingPipeline(clock)
        defer { pipeline.stop() }
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed)

        network.change(to: .offline)
        network.change(to: .wifi)
        #expect(await eventually { engine.prepareCount >= 2 })
        let afterFirstReturn = engine.prepareCount

        for _ in 0..<5 {
            clock.seconds += 20
            network.change(to: .offline)
            network.change(to: .wifi)
            await Task.yield()
        }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(engine.prepareCount == afterFirstReturn)
    }

    @Test("a real change of network after the long wait still retries the download at once", .timeLimit(.minutes(1)))
    func returnAfterTheWaitRetries() async {
        let clock = ReturnClock()
        let (pipeline, engine, network) = await flappingPipeline(clock)
        defer { pipeline.stop() }
        defer { withExtendedLifetime(pipeline) {} }
        network.change(to: .offline)
        network.change(to: .wifi)
        #expect(await eventually { engine.prepareCount >= 2 })
        let afterFirstReturn = engine.prepareCount

        clock.seconds += 601
        network.change(to: .offline)
        network.change(to: .wifi)
        #expect(await eventually { engine.prepareCount > afterFirstReturn })
    }

    @Test("a return held back by the wait still starts the download once the wait is over", .timeLimit(.minutes(1)))
    func heldBackReturnStartsLater() async {
        let clock = ReturnClock()
        let retries = ManualTicks()
        let returns = ManualTicks()
        let (pipeline, engine, network) = await flappingPipeline(clock, retries: retries)
        defer { pipeline.stop() }
        pipeline.networkReturnReset = NetworkReturnReset(minimumGapSeconds: 0.05)
        pipeline.networkReturnSleep = { await returns.sleep($0) }
        network.change(to: .offline)
        network.change(to: .wifi)
        #expect(await eventually {
            engine.prepareCount >= 2 && pipeline.networkRetryTask == nil
                && pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed
        })
        let afterFirstReturn = engine.prepareCount

        network.change(to: .offline)
        network.change(to: .wifi)
        #expect(await eventually { returns.sleepers == 1 })
        #expect(returns.asked == [0.05])
        #expect(engine.prepareCount == afterFirstReturn)
        clock.seconds += 1
        returns.releaseOldest()
        #expect(await eventually { engine.prepareCount > afterFirstReturn })
    }

    @Test("a held-back return whose timer ends before the uptime clock has caught up is armed again and still starts the download", .timeLimit(.minutes(1)))
    func heldBackReturnWaitsForTheClock() async {
        let clock = ReturnClock()
        let (pipeline, engine, network) = await flappingPipeline(clock)
        defer { pipeline.stop() }
        pipeline.networkReturnReset = NetworkReturnReset(minimumGapSeconds: 0.05)
        network.change(to: .offline)
        network.change(to: .wifi)
        #expect(await eventually { engine.prepareCount >= 2 })
        let afterFirstReturn = engine.prepareCount
        #expect(await eventually { pipeline.phase.failure?.engineUnavailability?.kind == .modelDownloadFailed })

        network.change(to: .offline)
        network.change(to: .wifi)
        clock.seconds += 0.01
        try? await Task.sleep(for: .milliseconds(300))
        #expect(engine.prepareCount == afterFirstReturn)
        clock.seconds += 1
        #expect(await eventually(within: .seconds(5)) { engine.prepareCount > afterFirstReturn })
    }

    @Test("a download that failed on Wi-Fi isn't retried early just because Wi-Fi reported again")
    func sameWiFiAgain() async {
        let network = FakeNetworkMonitor(.wifi)
        let engine = FakeEngine(availability: .unavailable(.modelDownloadFailed, "server said no"))
        engine.pendingDownload = 626
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(engine.prepareCount == 1)

        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(engine.prepareCount == 1)
    }

    @Test("captions that stopped for want of the internet come back when it does, over cellular too", arguments: [EngineUnavailability.Kind.noInternet, .homeServerUnreachable])
    func streamingReturnsWithConnection(kind: EngineUnavailability.Kind) async {
        let network = FakeNetworkMonitor(.offline)
        let engine = FakeEngine(availability: .unavailable(kind, "offline"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == kind)
        #expect(engine.prepareCount == 1)

        network.change(to: .offline)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(engine.prepareCount == 1)

        engine.availability = .available
        network.change(to: .cellular)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(engine.prepareCount == 2)
    }

    @Test("captions that stopped while connected come back when the phone moves to another network", arguments: [EngineUnavailability.Kind.noInternet, .homeServerUnreachable])
    func streamingReturnsOnANetworkSwitch(kind: EngineUnavailability.Kind) async {
        let network = FakeNetworkMonitor(.wifi)
        let engine = FakeEngine(availability: .unavailable(kind, "cut"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(engine.prepareCount == 1)

        engine.availability = .available
        network.change(to: .wifi)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(engine.prepareCount == 2)
    }

    @Test("captions that stopped while connected come back when the phone moves to a network that costs differently", arguments: [EngineUnavailability.Kind.noInternet, .homeServerUnreachable])
    func streamingReturnsOnACostlierSwitch(kind: EngineUnavailability.Kind) async {
        let network = FakeNetworkMonitor(.wifi)
        let engine = FakeEngine(availability: .unavailable(kind, "cut"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(engine.prepareCount == 1)

        engine.availability = .available
        network.change(to: .cellular)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(engine.prepareCount == 2)
    }

    @Test("captions that stopped for want of the internet wait out a phone call before the connection brings them back", arguments: [EngineUnavailability.Kind.noInternet, .homeServerUnreachable])
    func connectionReturnsDuringCall(kind: EngineUnavailability.Kind) async {
        let network = FakeNetworkMonitor(.offline)
        let engine = FakeEngine(availability: .unavailable(kind, "offline"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        pipeline.systemInterruptionChanged(active: true)
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == kind)

        engine.availability = .available
        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.prepareCount == 1, "the connection coming back took the microphone during the call")

        pipeline.systemInterruptionChanged(active: false)
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("captions whose quick retries ran out get a fresh set when the connection comes back, so a first try that fails isn't the last", .timeLimit(.minutes(1)))
    func connectionReturnGivesFreshAttempts() async {
        let network = FakeNetworkMonitor(.offline)
        let engine = FakeEngine(availability: .unavailable(.noInternet, "offline"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: AutoRecoveryPolicy(glitchDelays: [0.3], downloadDelays: [], microphoneTailDelays: []),
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(await eventually { engine.prepareCount == 2 && pipeline.phase.failure != nil && pipeline.scheduledRetry == nil })

        // Back on Wi-Fi, but the first try still fails: the router is
        // still coming up.
        network.change(to: .wifi)
        #expect(await eventually { engine.prepareCount == 3 && pipeline.phase.failure != nil })
        engine.availability = .available
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("Wi-Fi that came back during a phone call starts the waiting download when the call ends; still on cellular, it keeps waiting")
    func wifiReturnsDuringCall() async {
        let network = FakeNetworkMonitor(.cellular)
        let (pipeline, engine) = makePipeline(network: network, recovery: AutoRecoveryPolicy())
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)

        pipeline.systemInterruptionChanged(active: true)
        pipeline.systemInterruptionChanged(active: false)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.prepareCount == 0)
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .waitingForWiFi)

        pipeline.systemInterruptionChanged(active: true)
        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(engine.prepareCount == 0, "the download took the microphone during the call")

        pipeline.systemInterruptionChanged(active: false)
        #expect(await eventually { pipeline.phase.isListening })
        #expect(engine.prepareCount == 1)
    }

    @Test("a connection change doesn't touch captions that are running or failed for other reasons")
    func unrelatedFailuresIgnored() async {
        let network = FakeNetworkMonitor(.offline)
        let (pipeline, engine) = makePipeline(network: network, pendingDownload: nil)
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.isListening)

        engine.endStream(throwing: TestError())
        await eventually { pipeline.phase.failure != nil }
        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(pipeline.phase.failure?.kind == .transcriptionStopped)
        #expect(engine.prepareCount == 1)
    }

    @Test("a stop only a person can fix isn't tried again because the internet came back", arguments: [EngineUnavailability.Kind.homeServerRejected, .cloudKeyNeeded, .cloudOutOfCredit, .modelLoadFailed])
    func personNeededIgnoresConnection(kind: EngineUnavailability.Kind) async {
        let network = FakeNetworkMonitor(.offline)
        let engine = FakeEngine(availability: .unavailable(kind, "needs a person"))
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            network: network
        )
        defer { pipeline.stop() }
        await pipeline.start(settings: settings())
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == kind)
        #expect(engine.prepareCount == 1)

        engine.availability = .available
        network.change(to: .wifi)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(engine.prepareCount == 1)
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == kind)
    }
}

struct NaNEmbedder: SpeakerEmbedding {
    func embed(samples: [Float], sampleRate: Double) -> [Float]? {
        [.nan, 0, 0]
    }
}

@Suite("CaptionPipeline thanks on a quiet room")
@MainActor
struct CaptionPipelineSilencePhraseTests {
    @Test("thanks invented again and again while nobody talks shows once, and real speech after it shows")
    func thanksLoop() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        for _ in 0..<4 {
            engine.emit(TranscriptToken(utteranceID: UUID(), text: "תודה.", isFinal: true, timestamp: 1))
        }
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "תודה. תודה. תודה.", isFinal: true, timestamp: 2))
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "מה שלומך היום?", isFinal: true, timestamp: 3))
        #expect(await eventually { pipeline.segments.map(\.text) == ["תודה.", "מה שלומך היום?"] })
    }

    @Test("a final suppressed as a repeated thanks still commits the words already shown, without waiting on the stale-commit safety net")
    func suppressedFinalStillCommits() async {
        let engine = FakeEngine()
        // The clock agrees with the tokens' times: against today's date every
        // line looked decades quiet, so on a slow CI machine the stale-commit
        // safety net finished it before the final and counted it twice.
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { 1 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let id = UUID()
        engine.emit(TranscriptToken(utteranceID: id, text: "תודה", isFinal: false, timestamp: 0))
        #expect(await eventually { pipeline.segments.count == 1 })
        engine.emit(TranscriptToken(utteranceID: id, text: "תודה. תודה.", isFinal: true, timestamp: 1))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.segments.first?.text == "תודה")
        // Counted as finished, so VoiceOver reads it now, not when the
        // next line ends.
        #expect(pipeline.committedLineCount == 1)
        #expect(pipeline.stats.segmentsCommitted == 1)
    }
}

@Suite("CaptionPipeline broken voice prints")
@MainActor
struct CaptionPipelineNaNEmbeddingTests {
    @Test("a voice print full of NaNs is skipped instead of opening a phantom speaker")
    func nanSkipped() async {
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in FakeEngine() }, embedder: NaNEmbedder(), recovery: .disabled, audioWatchdog: .disabled)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.5, count: 48_000))
        #expect(await eventually { pipeline.stats.audioChunksReceived == 1 && !pipeline.isReadingVoice })
        #expect(pipeline.speakerClusters.isEmpty)
    }

    @Test("damaged audio from the microphone is counted for the diagnostics report")
    func glitchedAudioCounted() async {
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in FakeEngine() }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        var glitched = [Float](repeating: 0.1, count: 1_600)
        glitched[7] = .nan
        audio.push(glitched)
        audio.push([Float](repeating: 0.1, count: 1_600))
        audio.push(glitched)
        #expect(await eventually { pipeline.stats.audioChunksReceived == 3 })
        #expect(await eventually { pipeline.stats.glitchedAudioChunks == 2 })
    }
}

/// Free space the test can change while the pipeline holds on to it.
final class FakeStorage: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: Int64?

    init(megabytes: Int64?) {
        bytes = megabytes.map { $0 * 1_000_000 }
    }

    func set(megabytes: Int64?) {
        lock.lock()
        defer { lock.unlock() }
        bytes = megabytes.map { $0 * 1_000_000 }
    }

    func available() -> Int64? {
        lock.lock()
        defer { lock.unlock() }
        return bytes
    }
}

@Suite("CaptionPipeline model download and free space")
@MainActor
struct CaptionPipelineStorageTests {
    private func makePipeline(storage: FakeStorage?, pendingDownload: Int? = 626, soundDetector: FakeSoundDetector? = nil) -> (CaptionPipeline, FakeEngine, FakeAudioCapturer) {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        engine.pendingDownload = pendingDownload
        var freeSpace: (@Sendable () -> Int64?)?
        if let storage {
            freeSpace = { storage.available() }
        }
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            soundDetector: soundDetector,
            recovery: AutoRecoveryPolicy(),
            audioWatchdog: .disabled,
            network: FakeNetworkMonitor(.wifi),
            availableStorageBytes: freeSpace
        )
        return (pipeline, engine, audio)
    }

    @Test("a phone without room for the model says so, with how much to free, and doesn't start the download")
    func notEnoughRoom() async {
        let storage = FakeStorage(megabytes: 300)
        let (pipeline, engine, _) = makePipeline(storage: storage)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        let why = pipeline.phase.failure?.engineUnavailability
        #expect(why?.kind == .notEnoughStorage)
        #expect(why?.downloadMegabytes == 626)
        #expect(why?.missingMegabytes == StorageSpaceGate.requiredMegabytes(forDownloadOf: 626) - 300)
        #expect(engine.prepareCount == 0)
        // Retrying on a timer can't free up space.
        #expect(pipeline.scheduledRetry == nil)
        #expect(pipeline.phase.failure?.suggestsOtherEngine == true)
        #expect(pipeline.phase.failure?.isRetryableInApp == true)
    }

    @Test("while the model waits for room on the phone the microphone stays on for sound alerts")
    func soundsWhileWaitingForRoom() async {
        let (pipeline, _, _) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .notEnoughStorage)
        #expect(pipeline.isListeningForSoundsOnly)
    }

    @Test("sound alerts switched off while sounds are the fallback of a failure close the microphone, and on again reopen it")
    func fallbackClosesWithTheSwitch() async {
        let (pipeline, _, audio) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.isListeningForSoundsOnly)
        #expect(!pipeline.soundsOnlyChosen)
        var phaseChanges = 0
        pipeline.onPhaseChange = { _ in phaseChanges += 1 }

        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(!pipeline.stats.soundDetectionRunning)
        #expect(!pipeline.soundsOnlyShown)
        #expect(audio.calls.last == "stopCapture")
        #expect(phaseChanges == 1)

        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .notEnoughStorage)
    }

    @Test("a microphone that fails to open when alerts come back is tried again by the next switch on")
    func fallbackReopenRetriesAfterAFailedOpen() async {
        let (pipeline, _, audio) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        audio.startError = TestError()
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(!pipeline.isListeningForSoundsOnly)
        audio.startError = nil
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
    }

    @Test("alerts switched off in the fallback, then Stop, do not reopen the microphone when they come back")
    func fallbackSwitchedOffThenStopStaysClosed() async {
        let (pipeline, _, _) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        pipeline.stop()
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!pipeline.isListeningForSoundsOnly)
    }

    @Test("alerts off through a retry that fails again, then on, open the microphone again")
    func fallbackReopensAfterARetryUnderOff() async {
        let (pipeline, _, _) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        await pipeline.retry()
        #expect(!pipeline.isListeningForSoundsOnly)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
    }

    @Test("captions that fail while alerts are off, then alerts on, open the microphone")
    func fallbackOpensWhenAlertsComeOnAfterTheFailure() async {
        let (pipeline, _, _) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.soundAlerts = SoundAlertPreferences(isEnabled: false)
        await pipeline.start(settings: settings)
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .notEnoughStorage)
        #expect(!pipeline.isListeningForSoundsOnly)
        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
    }

    @Test("sound alerts switched off while only sounds are listened for give the classifier no more sound")
    func soundsOnlyStopsWithTheSwitch() async {
        let detector = FakeSoundDetector()
        let (pipeline, _, audio) = makePipeline(storage: FakeStorage(megabytes: 300), soundDetector: detector)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.isListeningForSoundsOnly)
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen == 1 })

        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: false))
        audio.push([Float](repeating: 0.1, count: 1_024))
        audio.push([Float](repeating: 0.1, count: 1_024))
        try? await Task.sleep(for: .milliseconds(200))
        #expect(detector.chunksSeen == 1)

        pipeline.setSoundAlertPreferences(SoundAlertPreferences(isEnabled: true))
        audio.push([Float](repeating: 0.1, count: 1_024))
        #expect(await eventually { detector.chunksSeen >= 2 })
    }

    @Test("enough room, nothing to download, an unknown size, or no way to check: it goes ahead")
    func proceeds() async {
        let cases: [(FakeStorage?, Int?)] = [
            (FakeStorage(megabytes: 20_000), 626),
            (FakeStorage(megabytes: 10), nil),
            (FakeStorage(megabytes: 10), 0),
            (FakeStorage(megabytes: nil), 626),
            (nil, 626),
        ]
        for (storage, pending) in cases {
            let (pipeline, engine, _) = makePipeline(storage: storage, pendingDownload: pending)
            defer { pipeline.stop() }
            await pipeline.start(settings: .default)
            #expect(pipeline.phase.isListening)
            #expect(engine.prepareCount == 1)
        }
    }

    @Test("a model compiled on the phone needs room for twice its download, and a return to the app waits for that much")
    func roomForTheCompile() async {
        let storage = FakeStorage(megabytes: 1_400)
        let (pipeline, engine, _) = makePipeline(storage: storage, pendingDownload: 819)
        defer { pipeline.stop() }
        engine.pendingInstall = 1_638
        await pipeline.start(settings: .default)
        let why = pipeline.phase.failure?.engineUnavailability
        #expect(why?.kind == .notEnoughStorage)
        #expect(why?.missingMegabytes == StorageSpaceGate.requiredMegabytes(forDownloadOf: 1_638) - 1_400)
        #expect(engine.prepareCount == 0)

        storage.set(megabytes: Int64(StorageSpaceGate.requiredMegabytes(forDownloadOf: 819) + 10))
        await pipeline.appDidBecomeActive()
        #expect(engine.prepareCount == 0)

        storage.set(megabytes: Int64(StorageSpaceGate.requiredMegabytes(forDownloadOf: 1_638) + 10))
        await pipeline.appDidBecomeActive()
        #expect(pipeline.phase.isListening)
    }

    @Test("coming back to the app after freeing up room starts the download by itself")
    func freedUpRoom() async {
        let storage = FakeStorage(megabytes: 300)
        let (pipeline, engine, audio) = makePipeline(storage: storage)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .notEnoughStorage)

        // Back on screen without having freed anything: stays put, quietly,
        // without even restarting the microphone to find out again.
        let callsBefore = audio.calls.count
        await pipeline.appDidBecomeActive()
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .notEnoughStorage)
        #expect(engine.prepareCount == 0)
        #expect(audio.calls.count == callsBefore)

        storage.set(megabytes: 20_000)
        await pipeline.appDidBecomeActive()
        #expect(pipeline.phase.isListening)
        #expect(engine.prepareCount == 1)
    }

    @Test("coming back to the app leaves every other state alone")
    func otherStatesUntouched() async {
        let (listening, engine, _) = makePipeline(storage: FakeStorage(megabytes: 20_000))
        defer { listening.stop() }
        await listening.start(settings: .default)
        await listening.appDidBecomeActive()
        #expect(listening.phase.isListening)
        #expect(engine.prepareCount == 1)

        let (idle, idleEngine, _) = makePipeline(storage: FakeStorage(megabytes: 20_000))
        defer { idle.stop() }
        await idle.appDidBecomeActive()
        #expect(idle.phase == .idle)
        #expect(idleEngine.prepareCount == 0)
    }
}

@Suite("CaptionPipeline lines cut off mid-sentence")
@MainActor
struct CaptionPipelineOpenLineTests {
    private func startWithOpenLine() async -> (CaptionPipeline, FakeEngine, UUID) {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        await pipeline.start(settings: .default)
        let utterance = UUID()
        engine.emit(TranscriptToken(utteranceID: utterance, text: "הרופא אמר ש", isFinal: false, timestamp: Date().timeIntervalSince1970))
        _ = await eventually { pipeline.segments.count == 1 }
        return (pipeline, engine, utterance)
    }

    @Test("pausing finishes the line that was being written")
    func pauseFinishesLine() async {
        let (pipeline, _, _) = await startWithOpenLine()
        defer { pipeline.stop() }
        #expect(pipeline.segments.first?.isCommitted == false)
        #expect(pipeline.stats.hasOpenLine)

        pipeline.pause()
        #expect(pipeline.segments.first?.isCommitted == true)
        #expect(pipeline.segments.first?.text == "הרופא אמר ש" + CaptionStabilizer.cutOffMark)
        #expect(pipeline.stats.segmentsCommitted == 1)
        #expect(pipeline.stats.hasOpenLine == false)
    }

    @Test("stopping finishes it too, and a line already final isn't counted twice")
    func stopFinishesLine() async {
        let (pipeline, engine, _) = await startWithOpenLine()
        defer { pipeline.stop() }
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "כן", isFinal: true, timestamp: Date().timeIntervalSince1970))
        _ = await eventually { pipeline.segments.count == 2 }
        #expect(pipeline.stats.segmentsCommitted == 1)

        pipeline.stop()
        let allFinished = pipeline.segments.allSatisfy { $0.isCommitted }
        #expect(allFinished)
        #expect(pipeline.stats.segmentsCommitted == 2)
    }
}

@Suite("CaptionPipeline retry only after a failure")
@MainActor
struct CaptionPipelineRetryGuardTests {
    @Test("a retry asked for while starting or listening is ignored, so nothing prepares twice")
    func retryIgnoredUnlessFailed() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        var phaseWhenAsked: PipelinePhase?
        engine.duringPrepare = {
            phaseWhenAsked = pipeline.phase
            Task { await pipeline.retry() }
        }
        await pipeline.start(settings: .default)
        try? await Task.sleep(for: .milliseconds(150))
        #expect(phaseWhenAsked?.isTransitioning == true)
        #expect(pipeline.phase.isListening)
        #expect(engine.prepareCount == 1)

        await pipeline.retry()
        #expect(engine.prepareCount == 1)
        #expect(pipeline.phase.isListening)
    }
}

private final class BeamLog {
    private(set) var values: [Int] = []
    func add(_ beam: Int) { values.append(beam) }
}

@Suite("CaptionPipeline home computer loss")
@MainActor
struct CaptionPipelineHomeLossTests {
    private func rig() -> (CaptionPipeline, FakeAudioCapturer, FakeEngine, FakeEngine) {
        let home = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        let audio = FakeAudioCapturer()
        // The microphone here goes quiet after each burst of speech, which
        // the stall check rightly calls a failure after 6 s. On two busy
        // threads 40 s of speech had not all been taken in by then, and
        // captions failed with the rest unheard.
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { $0.engine == .homeServer ? home : phone },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        return (pipeline, audio, home, phone)
    }

    private var homeSettings: AppSettings {
        var settings = AppSettings.default
        settings.engine = .homeServer
        return settings
    }

    private func speech(seconds: Double, level: Float = 0.2) -> [[Float]] {
        (0..<Int(seconds * 10)).map { _ in
            (0..<1_600).map { $0 % 2 == 0 ? level : -level }
        }
    }

    private func lose(_ home: FakeEngine, _ pipeline: CaptionPipeline) async {
        home.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "gone"))
        #expect(await eventually { pipeline.isCoveringForCloud && pipeline.phase.isListening })
    }

    private func listen(_ pipeline: CaptionPipeline, _ audio: FakeAudioCapturer, _ home: FakeEngine, line: String = "hello there") async {
        await pipeline.start(settings: homeSettings)
        #expect(pipeline.phase.isListening)
        audio.push([Float](repeating: 0, count: 1_600))
        home.emit(TranscriptToken(utteranceID: UUID(), text: line, isFinal: true, timestamp: 1_000))
        #expect(await eventually { pipeline.segments.count == 1 })
    }

    @Test("speech said after the home computer's last line, before the phone took over, is captioned by the phone first")
    func replaysTheLostSpeech() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home)
        for chunk in speech(seconds: 10) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 10.05 })
        await lose(home, pipeline)
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { phone.samplesSeen.contains(0.5) })

        let heard = phone.samplesSeen
        let live = heard.firstIndex(of: 0.5) ?? 0
        #expect(heard[..<live].filter { abs($0) == 0.2 }.count == 160_000)
        #expect(heard[live...].allSatisfy { $0 == 0.5 })
    }

    @Test("a stretch with no speech in it is not replayed")
    func silenceIsNotReplayed() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home)
        for _ in 0..<100 { audio.push([Float](repeating: 0, count: 1_600)) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 10.05 })
        await lose(home, pipeline)
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { phone.samplesSeen.count >= 1_600 })

        #expect(phone.samplesSeen.count == 1_600)
    }

    @Test("no more than about twenty seconds are replayed")
    func replayIsCapped() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home)
        for chunk in speech(seconds: 40) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 40.05 })
        await lose(home, pipeline)
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { phone.samplesSeen.count >= 1_600 + 320_000 })
        try? await Task.sleep(for: .milliseconds(100))

        #expect(phone.samplesSeen.count == 320_000 + 1_600)
    }

    @Test("a replayed line that repeats the home computer's last line is dropped")
    func repeatedLineDropped() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })

        phone.emit(TranscriptToken(utteranceID: UUID(), text: "at noon tomorrow", isFinal: true, timestamp: 1_001))
        phone.emit(TranscriptToken(utteranceID: UUID(), text: "bring the keys", isFinal: true, timestamp: 1_002))
        #expect(await eventually { pipeline.segments.count == 2 })

        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "bring the keys"])
    }

    @Test("after a replay with no words, a live line that starts like the last line keeps its opening words")
    func liveLineAfterSilentReplayKeepsItsStart() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })
        let heard = phone.samplesSeen.count
        for chunk in speech(seconds: 10) { audio.push(chunk) }
        #expect(await eventually { phone.samplesSeen.count >= heard + 160_000 })

        phone.emit(TranscriptToken(utteranceID: UUID(), text: "at noon tomorrow we leave", isFinal: true, timestamp: 1_001))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "at noon tomorrow we leave"])
    }

    @Test("a replayed partial that grows past the overlap keeps the new words")
    func growingPartialKeepsNewWords() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })
        let id = UUID()
        phone.emit(TranscriptToken(utteranceID: id, text: "tomorrow", isFinal: false, timestamp: 1_001))
        phone.emit(TranscriptToken(utteranceID: id, text: "tomorrow bring the keys", isFinal: false, timestamp: 1_002))
        phone.emit(TranscriptToken(utteranceID: id, text: "tomorrow bring the keys", isFinal: true, timestamp: 1_003))
        #expect(await eventually { pipeline.segments.count == 2 })

        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "bring the keys"])
    }

    @Test("one phone line of the overlap plus new speech shows the overlap once")
    func mergedOverlapAndNewSpeech() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })
        phone.emit(TranscriptToken(utteranceID: UUID(), text: "at noon tomorrow bring the keys", isFinal: true, timestamp: 1_001))
        #expect(await eventually { pipeline.segments.count == 2 })

        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "bring the keys"])
    }

    @Test("a new line equal to the last word of the previous line is not lost")
    func newLineEqualToLastWordIsKept() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })
        phone.emit(TranscriptToken(utteranceID: UUID(), text: "tomorrow", isFinal: true, timestamp: 1_001))
        #expect(await eventually { pipeline.segments.count == 2 })

        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "tomorrow"])
    }

    @Test("a new line equal to the first words of the previous line is not lost")
    func newLineEqualToFirstWordsIsKept() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })
        phone.emit(TranscriptToken(utteranceID: UUID(), text: "see you", isFinal: true, timestamp: 1_001))
        #expect(await eventually { pipeline.segments.count == 2 })

        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "see you"])
    }

    @Test("a final that comes long after its speech does not move the replay start forward")
    func slowFinalKeepsReplayStart() async {
        let (pipeline, audio, home, phone) = rig()
        defer { pipeline.stop() }
        await pipeline.start(settings: homeSettings)
        audio.push([Float](repeating: 0, count: 1_600))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 0.05 })
        let id = UUID()
        home.emit(TranscriptToken(utteranceID: id, text: "hello", isFinal: false, timestamp: 1_000))
        #expect(await eventually { pipeline.stats.tokensReceived >= 1 })
        for chunk in speech(seconds: 8) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 8.05 })
        home.emit(TranscriptToken(utteranceID: id, text: "hello there", isFinal: true, timestamp: 1_001))
        #expect(await eventually { pipeline.segments.count == 1 })
        await lose(home, pipeline)
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { phone.samplesSeen.contains(0.5) })

        let heard = phone.samplesSeen
        let live = heard.firstIndex(of: 0.5) ?? 0
        #expect(heard[..<live].filter { abs($0) == 0.2 }.count == 128_000)
    }

    @Test("a new line that starts with the last word of the previous line keeps that word")
    func oneSharedWordIsKept() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home, line: "see you at noon tomorrow")
        for chunk in speech(seconds: 5) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5.05 })
        await lose(home, pipeline)
        #expect(await eventually { phone.samplesSeen.count >= 80_000 })
        phone.emit(TranscriptToken(utteranceID: UUID(), text: "tomorrow we go", isFinal: true, timestamp: 1_001))
        #expect(await eventually { pipeline.segments.count == 2 })

        #expect(pipeline.segments.map(\.text) == ["see you at noon tomorrow", "tomorrow we go"])
    }

    @Test("the replay hand-over holds a bounded number of chunks")
    func replayBufferIsBounded() {
        #expect(CaptionPipeline.replayBufferLimit(replaySamples: 320_000) == 100 + AudioFanOut.defaultBufferLimit)
        #expect(CaptionPipeline.replayBufferLimit(replaySamples: 0) == AudioFanOut.defaultBufferLimit)
    }

    @Test("stopping while the phone is taking over replays nothing")
    func stopCancelsReplay() async {
        let (pipeline, audio, home, phone) = rig()
        await listen(pipeline, audio, home)
        for chunk in speech(seconds: 10) { audio.push(chunk) }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 10.05 })
        let gate = PrepareGate()
        phone.prepareGate = gate
        home.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "gone"))
        #expect(await eventually { phone.heldPrepares == 1 })
        pipeline.stop()
        await gate.open()
        try? await Task.sleep(for: .milliseconds(200))

        #expect(phone.samplesSeen.isEmpty)
        #expect(pipeline.phase == .idle)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

@Suite("CaptionPipeline splits a line when another person starts talking in it")
@MainActor
struct CaptionPipelineSpeakerSplitTests {
    private let voiceA = [Float](repeating: 0.5, count: 24_000)
    private let voiceB = [Float](repeating: -0.5, count: 24_000)

    private func start(settings: AppSettings = .default) async -> (CaptionPipeline, FakeEngine, FakeAudioCapturer) {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        await pipeline.start(settings: settings)
        return (pipeline, engine, audio)
    }

    @Test("an answer right after the question, with no pause, becomes its own line for the other person", .timeLimit(.minutes(1)))
    func answerWithoutPause() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = UUID()
        engine.emit(token(id, "how are you today"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        let first = pipeline.segments.first?.speakerClusterID

        engine.emit(token(id, "how are you today I am fine thanks"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 && pipeline.segments[safe: 1]?.speakerClusterID != nil })
        #expect(pipeline.segments.map(\.text) == ["how are you today", "I am fine thanks"])
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == first)
        #expect(pipeline.segments[safe: 1]?.speakerClusterID != first)
        #expect(pipeline.segments[safe: 0]?.isCommitted == true)
        #expect(pipeline.segments[safe: 1]?.isCommitted == false)

        engine.emit(token(id, "How are you today? I am fine, thanks for asking.", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments.count == 2)
        #expect(pipeline.segments[safe: 1]?.text == "I am fine, thanks for asking.")
        #expect(pipeline.segments[safe: 1]?.speakerClusterID != first)
    }

    @Test("someone cutting in mid-sentence takes the words said after, once two windows agree", .timeLimit(.minutes(1)))
    func cutOffMidSentence() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let hello = UUID()
        engine.emit(token(hello, "hello"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        let a = pipeline.segments.first?.speakerClusterID
        engine.emit(token(hello, "hello", final: true))
        #expect(await eventually { pipeline.segments[safe: 0]?.isCommitted == true })
        let reply = UUID()
        engine.emit(token(reply, "hi"))
        #expect(await eventually { pipeline.segments.count == 2 })
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments[safe: 1]?.speakerClusterID != nil })
        let b = pipeline.segments[safe: 1]?.speakerClusterID
        engine.emit(token(reply, "hi", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(a != b)

        let long = UUID()
        engine.emit(token(long, "I was going to say"))
        #expect(await eventually { pipeline.segments.count == 3 })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments[safe: 2]?.speakerClusterID == a })

        engine.emit(token(long, "I was going to say that you never listen"))
        audio.push(voiceB)
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 3)
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)

        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 4 })
        #expect(pipeline.segments[safe: 2]?.text == "I was going to say")
        #expect(pipeline.segments[safe: 3]?.text == "that you never listen")
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
        #expect(await eventually { pipeline.segments[safe: 3]?.speakerClusterID == b })
    }

    @Test("one stray window of another voice neither splits a line nor renames it", .timeLimit(.minutes(1)))
    func strayWindowChangesNothing() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let hello = UUID()
        engine.emit(token(hello, "hello"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        let a = pipeline.segments.first?.speakerClusterID
        engine.emit(token(hello, "hello", final: true))
        #expect(await eventually { pipeline.segments[safe: 0]?.isCommitted == true })
        let reply = UUID()
        engine.emit(token(reply, "hi"))
        #expect(await eventually { pipeline.segments.count == 2 })
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments[safe: 1]?.speakerClusterID != nil })
        engine.emit(token(reply, "hi", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })

        let long = UUID()
        engine.emit(token(long, "this is a long sentence that one person says"))
        #expect(await eventually { pipeline.segments.count == 3 })
        for window in [voiceA, voiceA, voiceB, voiceA, voiceA] {
            audio.push(window)
            #expect(await voicesRead(pipeline, audio))
        }
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 7 })
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 3)
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
    }

    /// Every pushed chunk has been taken and no voice is still being read, so
    /// what the voices change has happened. A fixed pause guessed at this and
    /// lost on a loaded machine.
    private func voicesRead(_ pipeline: CaptionPipeline, _ audio: FakeAudioCapturer) async -> Bool {
        await eventually { pipeline.stats.audioChunksReceived == audio.chunksPushed && !pipeline.isReadingVoice }
    }

    private func startLine(_ pipeline: CaptionPipeline, _ engine: FakeEngine, _ audio: FakeAudioCapturer, text: String, voice: [Float]) async -> UUID {
        let id = UUID()
        engine.emit(token(id, text))
        #expect(await eventually { pipeline.segments.last?.text == text })
        audio.push(voice)
        #expect(await eventually { pipeline.segments.last?.speakerClusterID != nil })
        return id
    }

    @Test("a revised sentence after a split does not put the first person's words in the second line", .timeLimit(.minutes(1)))
    func revisedSentenceKeepsWordsOnce() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are", voice: voiceA)
        engine.emit(token(id, "how are fine thanks"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["how are", "fine thanks"])
        engine.emit(token(id, "Who are fine thanks a lot", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["how are", "fine thanks a lot"])
    }

    @Test("a sentence the engine rewrites from the start is not shown twice after a split", .timeLimit(.minutes(1)))
    func rewrittenSentenceNotShownTwice() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "i scream", voice: voiceA)
        engine.emit(token(id, "i scream is cold today"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["i scream", "is cold today"])
        engine.emit(token(id, "Ice cream is cold today, yes it is.", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["i scream", "is cold today, yes it is."])
    }

    private func knownSecondPerson(_ pipeline: CaptionPipeline, _ engine: FakeEngine, _ audio: FakeAudioCapturer) async -> (a: Int?, b: Int?) {
        let hello = await startLine(pipeline, engine, audio, text: "hello", voice: voiceA)
        let a = pipeline.segments.first?.speakerClusterID
        engine.emit(token(hello, "hello", final: true))
        #expect(await eventually { pipeline.segments[safe: 0]?.isCommitted == true })
        let reply = await startLine(pipeline, engine, audio, text: "hi", voice: voiceB)
        let b = pipeline.segments[safe: 1]?.speakerClusterID
        engine.emit(token(reply, "hi", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        return (a, b)
    }

    @Test("a reply shorter than one window, known voice, mixed with the end of the question, still gets its own line", .timeLimit(.minutes(1)))
    func quickReplyInsideOneWindow() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, b) = await knownSecondPerson(pipeline, engine, audio)
        #expect(a != b)
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        engine.emit(token(id, "how are you yes sure"))
        audio.push(Array(voiceA.prefix(7_000)) + Array(voiceB.prefix(17_000)))
        audio.push([Float](repeating: 0, count: 8_000))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5 })
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 3)
        engine.emit(token(id, "How are you? Yes, sure.", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["hello", "hi", "how are you", "Yes, sure."])
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
        #expect(pipeline.segments[safe: 3]?.speakerClusterID == b)
    }

    @Test("a reply of one window of the second voice ending the line is split off when the engine finishes it", .timeLimit(.minutes(1)))
    func quickReplyOneWholeWindow() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, b) = await knownSecondPerson(pipeline, engine, audio)
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        engine.emit(token(id, "how are you yes sure"))
        audio.push(Array(voiceB.prefix(12_000)) + [Float](repeating: 0, count: 12_000))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "How are you? Yes, sure.", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["hello", "hi", "how are you", "Yes, sure."])
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
        #expect(pipeline.segments[safe: 3]?.speakerClusterID == b)
    }

    @Test("a stray window of another voice right before the engine finishes a line with no words in it changes nothing", .timeLimit(.minutes(1)))
    func strayWindowWithNoWordsBeforeFinal() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, _) = await knownSecondPerson(pipeline, engine, audio)
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "How are you?", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["hello", "hi", "How are you?"])
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
    }

    @Test("one person talking keeps their lines and ids exactly", .timeLimit(.minutes(1)))
    func onePersonUnchanged() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let first = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        engine.emit(token(first, "how are you today my friend"))
        audio.push(voiceA)
        audio.push(voiceA)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(first, "How are you today, my friend?", final: true))
        #expect(await eventually { pipeline.segments[safe: 0]?.isCommitted == true })
        let second = await startLine(pipeline, engine, audio, text: "I am here", voice: voiceA)
        engine.emit(token(second, "I am here", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.id) == [first, second])
        #expect(pipeline.segments.map(\.text) == ["How are you today, my friend?", "I am here"])
        #expect(Set(pipeline.segments.map(\.speakerClusterID)).count == 1)
    }

    @Test("one window of a very different sound in the middle of a line does not split it or open a speaker for good", .timeLimit(.minutes(1)))
    func loneNewSoundDoesNotSplit() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "this is a sentence", voice: voiceA)
        let a = pipeline.segments.last?.speakerClusterID
        engine.emit(token(id, "this is a sentence that goes on"))
        audio.push([Float](repeating: 0.25, count: 24_000))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 3 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "this is a sentence that goes on and on"))
        audio.push(voiceA)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "This is a sentence that goes on and on.", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["This is a sentence that goes on and on."])
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == a)
    }

    @Test("a short reply that fills only part of a window still names its own line after the person stops", .timeLimit(.minutes(1)))
    func shortReplyLineGetsItsVoice() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (_, b) = await knownSecondPerson(pipeline, engine, audio)
        let id = UUID()
        engine.emit(token(id, "yes sure"))
        #expect(await eventually { pipeline.segments.count == 3 })
        audio.push(Array(voiceB.prefix(12_800)))
        audio.push([Float](repeating: 0, count: 8_000))
        #expect(await eventually { pipeline.segments.last?.speakerClusterID == b })
        engine.emit(token(id, "Yes, sure.", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.last?.speakerClusterID == b)
    }

    @Test("a word fix that adds a word to the first line does not eat a word of the second", .timeLimit(.minutes(1)))
    func fixAddingAWordKeepsTheCutRight() async {
        var settings = AppSettings.default
        settings.wordFixes = [WordFix(heard: "cannot", written: "can not")]
        let (pipeline, engine, audio) = await start(settings: settings)
        defer { pipeline.stop() }
        let id = UUID()
        engine.emit(token(id, "I cannot go"))
        #expect(await eventually { pipeline.segments.last?.text == "I can not go" })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments.last?.speakerClusterID != nil })
        engine.emit(token(id, "I cannot go but he said yes"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["I can not go", "but he said yes"])
        engine.emit(token(id, "I cannot go but he said yes please", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["I can not go", "but he said yes please"])
    }

    @Test("a confirmed change waits for the engine's words and still splits when they come", .timeLimit(.minutes(1)))
    func confirmedChangeWaitsForWords() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        let a = pipeline.segments.last?.speakerClusterID
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 1)
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == a)
        engine.emit(token(id, "how are you fine thanks"))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["how are you", "fine thanks"])
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == a)
        #expect(await eventually { pipeline.segments[safe: 1]?.speakerClusterID != nil })
        #expect(pipeline.segments[safe: 1]?.speakerClusterID != a)
    }

    @Test("a confirmed change whose words never come leaves the line with the voice heard most", .timeLimit(.minutes(1)))
    func confirmedChangeWithoutWords() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        let a = pipeline.segments.last?.speakerClusterID
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "How are you?", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["How are you?"])
        #expect(pipeline.segments[safe: 0]?.speakerClusterID != a)
    }

    @Test("a line the engine went quiet on still splits when the second voice is heard and the words come", .timeLimit(.minutes(1)))
    func provisionallyFinishedLineStillSplits() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are", voice: voiceA)
        let a = pipeline.segments.last?.speakerClusterID
        pipeline.commitStaleSegments(now: 1_000 + CaptionStabilizer.defaultSilenceCommitThreshold + 0.5)
        #expect(pipeline.segments[safe: 0]?.isCommitted == true)
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "how are fine thanks"))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["how are", "fine thanks"])
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == a)
        engine.emit(token(id, "How are fine thanks a lot", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["how are", "fine thanks a lot"])
    }

    @Test("a final that brings the first words past a confirmed boundary still splits the line", .timeLimit(.minutes(1)))
    func finalBringsTheWords() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        let a = pipeline.segments.last?.speakerClusterID
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "How are you? Fine thanks.", final: true))
        #expect(await eventually { pipeline.segments.last?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["How are you?", "Fine thanks."])
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == a)
        #expect(pipeline.segments[safe: 1]?.speakerClusterID != a)
    }

    @Test("a doubtful window between two windows of another voice breaks the run", .timeLimit(.minutes(1)))
    func doubtfulWindowBreaksTheRun() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, _) = await knownSecondPerson(pipeline, engine, audio)
        let id = await startLine(pipeline, engine, audio, text: "this is a sentence", voice: voiceA)
        engine.emit(token(id, "this is a sentence that goes on"))
        audio.push(voiceB)
        engine.emit(token(id, "this is a sentence that goes on and on"))
        audio.push([Float](repeating: 0.3, count: 24_000))
        engine.emit(token(id, "this is a sentence that goes on and on and on"))
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 7.5 })
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 3)
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
    }

    @Test("a doubtful window the voices match only loosely does not count as a second window of that voice", .timeLimit(.minutes(1)))
    func doubtfulWindowOfAKnownVoiceIsNotAMatch() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, _) = await knownSecondPerson(pipeline, engine, audio)
        let id = await startLine(pipeline, engine, audio, text: "this is a sentence", voice: voiceA)
        engine.emit(token(id, "this is a sentence that goes on"))
        audio.push(voiceB)
        engine.emit(token(id, "this is a sentence that goes on and on"))
        audio.push([Float](repeating: 0.35, count: 24_000))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 6 })
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 3)
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
    }

    @Test("a revised word count in the first part (can not / cannot) keeps the second person's first words", .timeLimit(.minutes(1)))
    func joinedWordsInTheFirstPart() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "can not", voice: voiceA)
        engine.emit(token(id, "can not go tomorrow"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        engine.emit(token(id, "Cannot go tomorrow", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["can not", "go tomorrow"])
    }

    @Test("a window embedded after its line was split does not relabel the first part", .timeLimit(.minutes(1)))
    func lateWindowAfterSplit() async {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: embedder, recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        await pipeline.start(settings: .default)
        for _ in 0..<3 { embedder.release() }
        let id = UUID()
        engine.emit(token(id, "how are you"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        let a = pipeline.segments.first?.speakerClusterID
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        audio.push(voiceB)
        #expect(await eventually { embedder.callsStarted == 4 })
        engine.emit(token(id, "how are you fine thanks"))
        #expect(await eventually { pipeline.segments.count == 2 })
        embedder.release()
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == a)
        pipeline.stop()
    }

    @Test("a rewritten final that drops one of the spoken words does not take the second person's first word", .timeLimit(.minutes(1)))
    func finalDroppingASpokenWord() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "we will see you soon", voice: voiceA)
        engine.emit(token(id, "we will see you soon ok bye"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        engine.emit(token(id, "We see soon ok bye now", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["we will see you soon", "ok bye now"])
    }

    @Test("a rewrite of the first speaker's words does not swallow the whole second reply", .timeLimit(.minutes(1)))
    func rewriteDoesNotSwallowTheReply() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "we should go and get food", voice: voiceA)
        engine.emit(token(id, "we should go and get food ok thanks"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        engine.emit(token(id, "we go get get water", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments[safe: 1]?.text == "water")
    }

    @Test("a final much shorter than the words already said does not stop the captions", .timeLimit(.minutes(1)))
    func finalShorterThanSpokenWords() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "one two three four five", voice: voiceA)
        engine.emit(token(id, "one two three four five six seven"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        engine.emit(token(id, "Hello", final: true))
        #expect(await eventually { pipeline.segments[safe: 1]?.isCommitted == true })
        #expect(pipeline.segments.count == 2)
    }

    @Test("a line whose words were cleared from the screen is not split afterwards", .timeLimit(.minutes(1)))
    func clearedSuccessorIsNotSplit() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        engine.emit(token(id, "how are you fine thanks"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        pipeline.clearTranscript()
        engine.emit(token(id, "how are you fine thanks and then"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push(voiceA)
        audio.push(voiceA)
        engine.emit(token(id, "how are you fine thanks and then some more words"))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 7 })
        #expect(await voicesRead(pipeline, audio))
        #expect(pipeline.segments.count == 1)
    }

    @Test("a revision before the cut moves the cut with it", .timeLimit(.minutes(1)))
    func revisionBeforeTheCut() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "can not", voice: voiceA)
        engine.emit(token(id, "cannot go"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "cannot go tomorrow"))
        #expect(await eventually { pipeline.segments[safe: 1]?.text == "go tomorrow" })
        #expect(pipeline.segments.map(\.text) == ["cannot", "go tomorrow"])
    }

    @Test("a keyword on the second person's part moves its highlight and does not alert again", .timeLimit(.minutes(1)))
    func keywordFollowsTheSplit() async throws {
        var settings = AppSettings.default
        settings.languageCode = "en"
        settings.keywordAlerts = [KeywordAlert(phrase: "medicine")]
        let (pipeline, engine, audio) = await start(settings: settings)
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        engine.emit(token(id, "how are you take medicine"))
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["how are you", "take medicine"])
        let kept = try #require(pipeline.segments[safe: 0]?.id)
        let rest = try #require(pipeline.segments[safe: 1]?.id)
        #expect(!pipeline.keywordHitSegmentIDs.contains(kept))
        #expect(pipeline.keywordHitSegmentIDs.contains(rest))
        engine.emit(token(id, "how are you take medicine now"))
        #expect(await eventually { pipeline.segments[safe: 1]?.text == "take medicine now" })
        #expect(pipeline.keywordHits.count == 1)
    }

    @Test("a keyword that arrives with the words that complete a waiting split is read on the lines after the split", .timeLimit(.minutes(1)))
    func keywordScanAfterRetriedSplit() async throws {
        var settings = AppSettings.default
        settings.languageCode = "en"
        settings.keywordAlerts = [KeywordAlert(phrase: "medicine")]
        let (pipeline, engine, audio) = await start(settings: settings)
        defer { pipeline.stop() }
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 4.5 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "how are you take medicine now"))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(await eventually { pipeline.keywordHits.count == 1 })
        #expect(pipeline.keywordHits.first?.segmentID == pipeline.segments[safe: 1]?.id)
        let kept = try #require(pipeline.segments[safe: 0]?.id)
        let rest = try #require(pipeline.segments[safe: 1]?.id)
        #expect(!pipeline.keywordHitSegmentIDs.contains(kept))
        #expect(pipeline.keywordHitSegmentIDs.contains(rest))
    }

    @Test("a different known voice starting a new run moves the cut to its own start", .timeLimit(.minutes(1)))
    func newRunMovesTheBoundary() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        _ = await knownSecondPerson(pipeline, engine, audio)
        let third = await startLine(pipeline, engine, audio, text: "ok", voice: [Float](repeating: 0.25, count: 24_000))
        engine.emit(token(third, "ok", final: true))
        #expect(await eventually { pipeline.segments[safe: 2]?.isCommitted == true })
        let id = await startLine(pipeline, engine, audio, text: "this is a sentence", voice: voiceA)
        engine.emit(token(id, "this is a sentence that goes on"))
        audio.push(voiceB)
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "this is a sentence that goes on and on"))
        audio.push([Float](repeating: 0.25, count: 24_000))
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "this is a sentence that goes on and on now yes"))
        audio.push([Float](repeating: 0.25, count: 24_000))
        #expect(await eventually { pipeline.segments.count == 5 })
        #expect(pipeline.segments[safe: 3]?.text == "this is a sentence that goes on")
        #expect(pipeline.segments[safe: 4]?.text == "and on now yes")
    }

    @Test("the first part of a split line keeps the speaker the screen shows, not an older one", .timeLimit(.minutes(1)))
    func keptPartKeepsTheShownSpeaker() async {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        let (a, _) = await knownSecondPerson(pipeline, engine, audio)
        let id = UUID()
        engine.emit(TranscriptToken(utteranceID: id, text: "how are you", isFinal: false, timestamp: 1_000, speakerClusterID: 7))
        #expect(await eventually { pipeline.segments.count == 3 })
        audio.push(voiceA)
        #expect(await eventually { pipeline.segments[safe: 2]?.speakerClusterID == a })
        engine.emit(token(id, "how are you fine thanks"))
        audio.push(voiceB)
        audio.push(voiceB)
        #expect(await eventually { pipeline.segments.count == 4 })
        #expect(pipeline.segments[safe: 2]?.speakerClusterID == a)
        #expect(pipeline.segments[safe: 3]?.speakerClusterID != a)
    }

    @Test("a window of a third voice while a change waits for words does not replace the voice stored for the new line", .timeLimit(.minutes(1)))
    func thirdVoiceDuringAWait() async throws {
        let (pipeline, engine, audio) = await start()
        defer { pipeline.stop() }
        _ = await knownSecondPerson(pipeline, engine, audio)
        let id = await startLine(pipeline, engine, audio, text: "how are you", voice: voiceA)
        audio.push(voiceB)
        audio.push(voiceB)
        audio.push([Float](repeating: 0.25, count: 24_000))
        #expect(await eventually { pipeline.stats.audioSecondsReceived >= 9 })
        #expect(await voicesRead(pipeline, audio))
        engine.emit(token(id, "how are you fine thanks"))
        #expect(await eventually { pipeline.segments.count == 4 })
        let fourth = try #require(pipeline.segments[safe: 3])
        let heard = pipeline.nameSpeaker(of: fourth, name: "Dana", onlyThisLine: true)
        #expect(heard == [0, 1, 0])
    }
}
