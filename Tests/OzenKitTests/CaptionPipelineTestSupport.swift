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
    var onInputRemoved: (@MainActor (String) -> Void)?
    var onCaptureLost: (@MainActor () -> Void)?
    var isRecoveringSession = false

    var permissionAnswer: AudioPermission = .granted
    /// The system's question stays open, as behind a lock screen.
    var permissionIsPending = false
    var isAllowed: Bool { permissionAnswer == .granted && !permissionIsPending }
    var prepareError: Error?
    var inputSelectionError: Error?
    var startError: Error?
    /// Like the real session: capture can't start before one is prepared.
    var requiresPreparedSession = false
    private(set) var isPrepared = false
    var calls: [String] = []
    /// Kept out of `calls` on purpose: tests read `calls.last` to see that
    /// capture was stopped, and handing the session back comes after that.
    private(set) var endSessionCalls = 0
    private(set) var firstSessionEnd: ContinuousClock.Instant?
    /// The real system refuses to end a session while capture still runs,
    /// and the session would then stay active: such calls are counted.
    private(set) var endSessionWhileCapturing = 0
    private var continuation: AsyncStream<[Float]>.Continuation?
    private var timedContinuation: AsyncStream<RecordedChunk>.Continuation?

    /// Whether capture runs: what `push` hands to nothing while it does not.
    var isCapturing: Bool { continuation != nil || timedContinuation != nil }

    func requestPermission() async -> AudioPermission {
        calls.append("requestPermission")
        while permissionIsPending { try? await Task.sleep(for: .milliseconds(5)) }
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
        if let inputSelectionError { throw inputSelectionError }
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

    func startTimedCapture() throws -> AsyncStream<RecordedChunk> {
        _ = try startCapture()
        continuation = nil
        let (stream, continuation) = AsyncStream<RecordedChunk>.makeStream()
        timedContinuation = continuation
        return stream
    }

    func stopCapture() {
        calls.append("stopCapture")
        continuation?.finish()
        continuation = nil
        timedContinuation?.finish()
        timedContinuation = nil
    }

    func endSession() {
        if endSessionCalls == 0 { firstSessionEnd = .now }
        endSessionCalls += 1
        if isCapturing { endSessionWhileCapturing += 1 }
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

    func push(_ samples: [Float]) { push(samples, began: ProcessInfo.processInfo.systemUptime) }

    func push(_ samples: [Float], began: Double?) {
        guard isCapturing else { return }
        chunksPushed += 1
        continuation?.yield(samples)
        timedContinuation?.yield(RecordedChunk(samples: samples, began: began))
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
    /// Waits in `prepare` for a download held elsewhere; throwing ends the
    /// preparation as cancelled, before anything is loaded.
    var downloadWait: (@Sendable () async throws -> Void)?
    /// Runs when `cancelDownload` is asked, like a store withdrawing.
    var onCancelDownload: (@Sendable () async -> Void)?
    var duringFitMeasurement: (@MainActor @Sendable () async -> Void)?

    func fitPassMeasurement() async -> LivePassMeasurement? {
        await duringFitMeasurement?()
        return nil
    }

    private var reporter: (@Sendable (EnginePreparationProgress) -> Void)?
    /// Sends a progress report through the callback of the latest
    /// `prepare`, even after that preparation has returned, like a download
    /// held elsewhere that still reports to a caller that left.
    func reportLate(_ update: EnginePreparationProgress) {
        lock.withLock { reporter }?(update)
    }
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
    var reportsSpeechPositions = false
    var intakeProgress: UndecodedSpeechFlag?
    var intakeSamples: Int? { intakeProgress?.samples }
    var hasUndecodedSpeech: Bool {
        get { intakeProgress?.isWaiting ?? lock.withLock { undecoded } }
        set { lock.withLock { undecoded = newValue } }
    }
    private var undecoded = false
    private var finals = 0
    var finalsYielded: Int { lock.withLock { finals } }
    func countFinalWithoutDelivering() { lock.withLock { finals += 1 } }
    private var decodeReport: (@Sendable (Int, Int) -> Void)?

    /// Parks `setDecodeProgress` until the test opens it.
    var decodeProgressGate: PrepareGate?
    private(set) var streamsStarted = 0

    var duringPhoneModelCheck: (@MainActor () -> Void)?

    func setPhoneModelCheck(_ check: @escaping @Sendable () async -> Bool) async {
        lock.withLock { phoneModelCheck = check }
        if let duringPhoneModelCheck { await MainActor.run { duringPhoneModelCheck() } }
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
        lock.withLock { prepares += 1; reporter = progress; preparing += 1 }
        defer { lock.withLock { preparing -= 1; if preparing == 0 { cancelPending = false } } }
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
        if let downloadWait {
            do {
                try await downloadWait()
            } catch {
                lock.withLock { cancelPending = false }
                return .unavailable(.modelDownloadFailed, "cancelled")
            }
        }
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
    private var preparing = 0

    func cancelDownload() async {
        lock.withLock {
            downloadCancels += 1
            cancelPending = preparing > 0
        }
        await afterProgressGate?.open()
        await onCancelDownload?()
    }

    private(set) var pendingDownloadChecks = 0
    /// Free space the download needs at its peak; nil means the download.
    var pendingInstall: Int?

    var pendingInstallGate: PrepareGate?
    var heldInstalls: Int { lock.withLock { heldInstallChecks } }
    private var heldInstallChecks = 0

    func pendingInstallMegabytes() async -> Int? {
        if let pendingInstallGate {
            lock.withLock { heldInstallChecks += 1 }
            await pendingInstallGate.wait()
            lock.withLock { heldInstallChecks -= 1 }
        }
        return lock.withLock { pendingInstall ?? pendingDownload }
    }

    /// Runs on the main actor each time `pendingDownloadMegabytes` is asked.
    var duringPendingDownloadCheck: (@MainActor () -> Void)?

    /// Holds every `pendingDownloadMegabytes` after the first `checksBeforePendingGate` at this gate.
    var pendingCheckGate: PrepareGate?
    var checksBeforePendingGate = 0
    var heldChecks: Int { lock.withLock { heldPendingChecks } }
    private var heldPendingChecks = 0

    func pendingDownloadMegabytes() async -> Int? {
        if let duringPendingDownloadCheck {
            await MainActor.run { duringPendingDownloadCheck() }
        }
        let (number, answer) = lock.withLock { () -> (Int, Int?) in
            pendingDownloadChecks += 1
            return (pendingDownloadChecks, pendingDownload)
        }
        if let pendingCheckGate, number > checksBeforePendingGate {
            lock.withLock { heldPendingChecks += 1 }
            await pendingCheckGate.wait()
            lock.withLock { heldPendingChecks -= 1 }
        }
        return answer
    }

    func stream(languageCode: String, audio: AsyncStream<[Float]>) -> AsyncThrowingStream<TranscriptToken, Error> {
        lock.withLock { streamsStarted += 1; finals = 0 }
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

    func emit(_ token: TranscriptToken, counted: Bool = true) {
        if counted && token.isFinal { lock.withLock { finals += 1 } }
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
/// a session while the model loads. A hold that nobody ends is let go with
/// no embedding after `longestHold`: it pins one of the few threads Swift
/// runs async work on, and a pile of them must not stall the whole run.
/// Each such give-up is counted, because the pipeline skips a window that
/// gets no embedding and the test could then pass without ever processing
/// it. A test that releases the gate ends with `expectNoHoldTimedOut()`.
final class GatedEmbedder: SpeakerEmbedding, @unchecked Sendable {
    static let longestHold: DispatchTimeInterval = .seconds(30)
    private let gate = DispatchSemaphore(value: 0)
    let embeddingLength: Int?

    init(embeddingLength: Int? = nil) { self.embeddingLength = embeddingLength }

    private let lock = NSLock()
    private var entered = 0
    private var gaveUp = 0
    var callsStarted: Int { lock.withLock { entered } }
    var timedOut: Int { lock.withLock { gaveUp } }

    func embed(samples: [Float], sampleRate: Double) -> [Float]? {
        lock.withLock { entered += 1 }
        guard gate.wait(timeout: .now() + Self.longestHold) == .success else {
            lock.withLock { gaveUp += 1 }
            return nil
        }
        return FakeEmbedder().embed(samples: samples, sampleRate: sampleRate)
    }

    func expectNoHoldTimedOut(sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(timedOut == 0, "a held embedding was given up after \(Self.longestHold) with no result, so its window was skipped and the test did not process it", sourceLocation: sourceLocation)
    }

    func release() { gate.signal() }
}

/// Scripted sound classifier: the test pushes observations by hand.
final class FakeSoundDetector: SoundEventDetecting, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: AsyncStream<[SoundObservation]>.Continuation?
    private(set) var chunksSeen = 0

    func observations(audio: AsyncStream<[Float]>) -> AsyncStream<SoundObservation> {
        readings(audio: audio, availability: { _ in }).individualObservations()
    }

    func readings(audio: AsyncStream<[Float]>, availability: @escaping @Sendable (Bool) -> Void) -> AsyncStream<[SoundObservation]> {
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
        pushReading([observation])
    }

    func pushReading(_ reading: [SoundObservation]) {
        lock.withLock { continuation }?.yield(reading)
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
func makePipeline(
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
func token(_ id: UUID, _ text: String, final: Bool = false, at time: TimeInterval = 1_000) -> TranscriptToken {
    TranscriptToken(utteranceID: id, text: text, isFinal: final, timestamp: time)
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

struct NaNEmbedder: SpeakerEmbedding {
    func embed(samples: [Float], sampleRate: Double) -> [Float]? {
        [.nan, 0, 0]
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

final class BeamLog {
    private(set) var values: [Int] = []
    func add(_ beam: Int) { values.append(beam) }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

struct MissingLineError: Error, CustomStringConvertible {
    let index: Int
    let count: Int
    var description: String { "no line at index \(index), only \(count) so far" }
}

extension CaptionPipeline {
    func segment(at index: Int) throws -> TranscriptSegment {
        guard let line = segments[safe: index] else {
            Issue.record("expected a line at index \(index), only \(segments.count) so far")
            throw MissingLineError(index: index, count: segments.count)
        }
        return line
    }
}
