import Foundation
import Testing
@testable import OzenKit

@Suite("AutoRecoveryPolicy")
struct AutoRecoveryPolicyTests {
    private func failure(_ kind: PipelineFailure.Kind, engine: EngineUnavailability.Kind? = nil) -> PipelineFailure {
        PipelineFailure(kind: kind, detail: "", engineUnavailability: engine.map { EngineUnavailability(kind: $0, detail: "") })
    }

    @Test("only failures that can clear up on their own are retried")
    func classification() {
        #expect(AutoRecoveryPolicy.schedule(for: failure(.microphonePermissionDenied)) == .never)
        #expect(AutoRecoveryPolicy.schedule(for: failure(.engineUnavailable, engine: .permissionDenied)) == .never)
        #expect(AutoRecoveryPolicy.schedule(for: failure(.engineUnavailable, engine: .languageNotSupportedOnDevice)) == .never)
        #expect(AutoRecoveryPolicy.schedule(for: failure(.transcriptionStopped)) == .glitch)
        #expect(AutoRecoveryPolicy.schedule(for: failure(.audioSessionFailed)) == .microphone)
        #expect(AutoRecoveryPolicy.schedule(for: failure(.noAudioInputs)) == .microphone)
        #expect(AutoRecoveryPolicy.schedule(for: failure(.engineUnavailable, engine: .temporarilyUnavailable)) == .glitch)
        #expect(AutoRecoveryPolicy.schedule(for: failure(.engineUnavailable, engine: .modelDownloadFailed)) == .download)
        #expect(AutoRecoveryPolicy.schedule(for: failure(.engineUnavailable, engine: .modelLoadFailed)) == .loadFailure)
        #expect(AutoRecoveryPolicy.schedule(for: failure(.engineUnavailable, engine: .cloudKeyNeeded)) == .never)
        #expect(AutoRecoveryPolicy.schedule(for: failure(.engineUnavailable, engine: .cloudOutOfCredit)) == .never)
        #expect(AutoRecoveryPolicy.schedule(for: failure(.engineUnavailable, engine: .noInternet)) == .glitch)
    }

    @Test("a plain ws:// address out on the internet is not retried on a timer, which cannot change the address")
    func plainAddressNotRetried() {
        let plain = PipelineFailure(
            kind: .engineUnavailable, detail: "",
            engineUnavailability: EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.needsEncryption)
        )
        #expect(AutoRecoveryPolicy.schedule(for: plain) == .never)
        #expect(AutoRecoveryPolicy.schedule(for: failure(.engineUnavailable, engine: .homeServerUnreachable)) == .glitch)
    }

    @Test("a computer that answered wrongly is retried like one that did not answer")
    func answeredWronglyStillRetried() {
        let wrong = PipelineFailure(
            kind: .engineUnavailable, detail: "",
            engineUnavailability: EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.answeredWronglyPrefix + "server said busy")
        )
        #expect(AutoRecoveryPolicy.schedule(for: wrong) == .glitch)
    }

    @Test("a computer that cannot caption the language is not retried on a timer: the same question gets the same answer")
    func unsupportedLanguageNotRetried() {
        let why = PipelineFailure(
            kind: .engineUnavailable, detail: "",
            engineUnavailability: EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.unsupportedLanguage)
        )
        #expect(AutoRecoveryPolicy.schedule(for: why) == .never)
    }

    @Test("no saved address is not retried on a timer, since only a new address helps")
    func missingAddressNotRetried() {
        let none = PipelineFailure(
            kind: .engineUnavailable, detail: "",
            engineUnavailability: EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.noAddress)
        )
        #expect(AutoRecoveryPolicy.schedule(for: none) == .never)
    }

    @Test("a microphone another app holds is retried on a slow tail, not given up on")
    func microphoneTail() {
        for kind in [PipelineFailure.Kind.audioSessionFailed, .noAudioInputs] {
            var policy = AutoRecoveryPolicy()
            let held = failure(kind)
            let delays = (0..<12).map { _ in policy.nextDelay(for: held) }
            #expect(Array(delays.prefix(4)) == [1, 3, 8, 20])
            #expect((delays[4] ?? 0) >= 30)
            #expect(delays[11] != nil)
            var count = 12
            while policy.nextDelay(for: held) != nil { count += 1 }
            #expect(count == 40)
        }
    }

    @Test("a stopped recognizer still gives up on the glitch schedule")
    func stoppedStillStops() {
        var policy = AutoRecoveryPolicy()
        let stopped = failure(.transcriptionStopped)
        let delays = (0..<5).map { _ in policy.nextDelay(for: stopped) }
        #expect(delays == [1, 3, 8, 20, nil])
    }

    @Test("a download streak still stops at ten tries")
    func downloadStreakStops() {
        var policy = AutoRecoveryPolicy(downloadDelays: Array(repeating: 15, count: 20))
        let download = failure(.engineUnavailable, engine: .modelDownloadFailed)
        var count = 0
        while policy.nextDelay(for: download) != nil { count += 1 }
        #expect(count == 10)
    }

    @Test("glitches back off through their delays and then stop")
    func glitchBackoff() {
        var policy = AutoRecoveryPolicy(glitchDelays: [1, 3, 8], downloadDelays: [60])
        let stopped = failure(.transcriptionStopped)
        let delays = (0..<4).map { _ in policy.nextDelay(for: stopped) }
        #expect(delays == [1, 3, 8, nil])
        #expect(policy.attempts == 3)
    }

    @Test("a download waits longer between tries than a glitch")
    func downloadBackoff() {
        var policy = AutoRecoveryPolicy()
        let first = policy.nextDelay(for: failure(.engineUnavailable, engine: .modelDownloadFailed))
        #expect((first ?? 0) >= 15)
    }

    @Test("a model that won't load gets two tries, not the full glitch schedule")
    func loadFailureCap() {
        var policy = AutoRecoveryPolicy(glitchDelays: [1, 3, 8, 20], downloadDelays: [], microphoneTailDelays: [])
        let broken = failure(.engineUnavailable, engine: .modelLoadFailed)
        let delays = (0..<3).map { _ in policy.nextDelay(for: broken) }
        #expect(delays == [1, 3, nil])
    }

    @Test("a new kind of trouble gets its own fresh tries, not runoff from an unrelated one")
    func differentKindGetsFreshBudget() {
        var policy = AutoRecoveryPolicy(glitchDelays: [1, 3, 8, 20], downloadDelays: [15], microphoneTailDelays: [])
        let glitch = failure(.transcriptionStopped)
        let loadFailure = failure(.engineUnavailable, engine: .modelLoadFailed)

        // Exhaust the glitch schedule entirely.
        _ = (0..<4).map { _ in policy.nextDelay(for: glitch) }
        #expect(policy.nextDelay(for: glitch) == nil)

        // An unrelated model-load failure right after still gets its own
        // first try, not zero because the glitch budget ran out.
        #expect(policy.nextDelay(for: loadFailure) == 1)
        #expect(policy.nextDelay(for: loadFailure) == 3)
        #expect(policy.nextDelay(for: loadFailure) == nil)
    }

    @Test("a problem that keeps switching kind still stops retrying eventually")
    func alternatingKindsStillExhausts() {
        var policy = AutoRecoveryPolicy(glitchDelays: [1, 3, 8, 20], downloadDelays: [15], microphoneTailDelays: [])
        let download = failure(.engineUnavailable, engine: .modelDownloadFailed)
        let loadFailure = failure(.engineUnavailable, engine: .modelLoadFailed)

        var sawNil = false
        var retries = 0
        for i in 0..<(policy.maxAttemptsAcrossSchedules * 2) {
            let delay = policy.nextDelay(for: i.isMultiple(of: 2) ? download : loadFailure)
            if delay == nil {
                sawNil = true
                break
            }
            retries += 1
        }
        #expect(sawNil)
        // The streak gets every one of its tries, not one fewer.
        #expect(retries == policy.maxAttemptsAcrossSchedules)
        #expect(policy.overallAttempts <= policy.maxAttemptsAcrossSchedules)

        // After a reset (a minute of healthy listening) the next streak
        // starts with the whole budget again.
        policy.reset()
        retries = 0
        for i in 0..<(policy.maxAttemptsAcrossSchedules * 2) {
            guard policy.nextDelay(for: i.isMultiple(of: 2) ? download : loadFailure) != nil else { break }
            retries += 1
        }
        #expect(retries == policy.maxAttemptsAcrossSchedules)
    }

    @Test("reset starts the count over, and the disabled policy never retries")
    func resetAndDisabled() {
        var policy = AutoRecoveryPolicy(glitchDelays: [1], downloadDelays: [], microphoneTailDelays: [])
        let stopped = failure(.transcriptionStopped)
        _ = policy.nextDelay(for: stopped)
        #expect(policy.nextDelay(for: stopped) == nil)
        policy.reset()
        #expect(policy.nextDelay(for: stopped) == 1)

        var disabled = AutoRecoveryPolicy.disabled
        #expect(disabled.nextDelay(for: stopped) == nil)
    }
}

/// A clock the test moves by hand, for the "healthy for a minute" rule.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: TimeInterval = 1_000

    var now: TimeInterval { lock.withLock { value } }

    func advance(_ seconds: TimeInterval) {
        lock.withLock { value += seconds }
    }
}

@Suite("CaptionPipeline automatic recovery")
@MainActor
struct CaptionPipelineRecoveryTests {
    private let fast = AutoRecoveryPolicy(glitchDelays: [0.01, 0.01], downloadDelays: [0.01], microphoneTailDelays: [])

    private func makeRecoveringPipeline(
        audio: FakeAudioCapturer = FakeAudioCapturer(),
        engine: FakeEngine = FakeEngine(),
        policy: AutoRecoveryPolicy,
        clock: TestClock = TestClock()
    ) -> CaptionPipeline {
        CaptionPipeline(
            audio: audio,
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: policy,
            audioWatchdog: .disabled,
            now: { clock.now }
        )
    }

    @Test("the recognizer dropping out mid-conversation recovers by itself")
    func recoversFromEngineDropout() async {
        let engine = FakeEngine()
        let pipeline = makeRecoveringPipeline(engine: engine, policy: fast)
        defer { pipeline.stop() }
        let retries = ManualTicks()
        pipeline.retrySleep = { await retries.sleep($0) }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.isListening)

        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil && retries.sleepers == 1 })
        #expect(pipeline.scheduledRetry?.attempt == 1)
        retries.releaseOldest()
        #expect(await eventually { pipeline.phase.isListening })
        #expect(pipeline.scheduledRetry == nil)
    }

    @Test("the retry is due the delay after now, the time Diagnostics counts down to")
    func retryIsDueAfterTheDelay() async {
        let engine = FakeEngine()
        let clock = TestClock()
        let pipeline = makeRecoveringPipeline(
            engine: engine, policy: AutoRecoveryPolicy(glitchDelays: [30], downloadDelays: [], microphoneTailDelays: []), clock: clock
        )
        await pipeline.start(settings: .default)
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.scheduledRetry != nil })
        #expect(pipeline.scheduledRetry == ScheduledRetry(at: clock.now + 30, attempt: 1))
    }

    @Test("captions started by hand drop the retry that was lined up, so nothing says they are recovering on their own")
    func handStartDropsTheLinedUpRetry() async {
        let engine = FakeEngine()
        let pipeline = makeRecoveringPipeline(
            engine: engine, policy: AutoRecoveryPolicy(glitchDelays: [30], downloadDelays: [], microphoneTailDelays: []), clock: TestClock()
        )
        await pipeline.start(settings: .default)
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.scheduledRetry != nil })
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.isListening)
        #expect(pipeline.scheduledRetry == nil)
        #expect(!pipeline.isRecoveringByItself)
    }

    @Test("a failure waiting for a retry, handed over to a recording, does not fire meanwhile")
    func handedOverRetryDoesNotFire() async {
        let engine = FakeEngine()
        let pipeline = makeRecoveringPipeline(
            engine: engine, policy: AutoRecoveryPolicy(glitchDelays: [0.2], downloadDelays: [], microphoneTailDelays: []), clock: TestClock()
        )
        await pipeline.start(settings: .default)
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.scheduledRetry != nil })
        var handover = CaptionsHandover()
        let step = handover.begin(phase: pipeline.phase, soundAlertsOn: false, waitingForRetry: pipeline.isRecoveringByItself)
        #expect(step == .stop)
        pipeline.stop()
        pipeline.beginRecordingTranscription()
        try? await Task.sleep(for: .milliseconds(500))
        #expect(pipeline.scheduledRetry == nil)
        #expect(pipeline.phase == .idle)
        let back = handover.comeback(phase: pipeline.phase)
        #expect(back == .start)
        pipeline.endRecordingTranscription()
        #expect(pipeline.phase == .idle)
    }

    @Test("a step of getting ready is logged with how long the step before took, not a clock reading")
    func stepLinesSayHowLongTheStepBeforeTook() async {
        let engine = FakeEngine(progressUpdates: [
            EnginePreparationProgress(stage: .downloadingModel, fraction: 0.5),
            EnginePreparationProgress(stage: .loadingModel),
        ])
        let pipeline = makeRecoveringPipeline(engine: engine, policy: .disabled)
        var took: [Double] = []
        pipeline.onEvent = { event in
            if case .step(_, let afterSeconds?) = event.kind { took.append(afterSeconds) }
        }
        await pipeline.start(settings: .default)
        #expect(!took.isEmpty)
        #expect(took.allSatisfy { (0..<60).contains($0) }, "\(took)")
    }

    @Test("a mid-stream cloud error that needs a person is reported specifically, not retried as a generic glitch")
    func cloudErrorMidStreamReportedSpecifically() async {
        let engine = FakeEngine()
        let pipeline = makeRecoveringPipeline(engine: engine, policy: fast)
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.isListening)

        engine.endStream(throwing: CloudSpeechError.keyRejected)
        #expect(await eventually { pipeline.phase.failure != nil })
        #expect(pipeline.phase.failure?.kind == .engineUnavailable)
        #expect(pipeline.phase.failure?.engineUnavailability?.kind == .cloudKeyNeeded)
        #expect(pipeline.scheduledRetry == nil)
    }

    @Test("retries stop when the schedule runs out, leaving the failure for a person")
    func givesUp() async {
        let audio = FakeAudioCapturer()
        audio.startError = TestError()
        let pipeline = makeRecoveringPipeline(audio: audio, policy: fast)
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)

        // Initial attempt plus the two scheduled retries.
        #expect(await eventually { audio.calls.filter { $0 == "startCapture" }.count == 3 && pipeline.scheduledRetry == nil })
        try? await Task.sleep(for: .milliseconds(80))
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 3)
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
    }

    @Test("a denied microphone is never retried")
    func permissionNotRetried() async {
        let audio = FakeAudioCapturer()
        audio.permissionAnswer = .denied
        let pipeline = makeRecoveringPipeline(audio: audio, policy: fast)
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.failure?.kind == .microphonePermissionDenied)
        #expect(pipeline.scheduledRetry == nil)
    }

    @Test("stopping by hand cancels a retry that was waiting")
    func stopCancels() async {
        let engine = FakeEngine()
        let pipeline = makeRecoveringPipeline(engine: engine, policy: AutoRecoveryPolicy(glitchDelays: [0.15], downloadDelays: [], microphoneTailDelays: []))
        await pipeline.start(settings: .default)
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.scheduledRetry != nil })
        pipeline.stop()
        #expect(pipeline.scheduledRetry == nil)
        try? await Task.sleep(for: .milliseconds(250))
        #expect(pipeline.phase == .idle)
    }

    @Test("during a phone call nothing is retried; when the call ends, recovery starts fresh")
    func waitsOutInterruption() async {
        let audio = FakeAudioCapturer()
        audio.startError = TestError()
        let pipeline = makeRecoveringPipeline(audio: audio, policy: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []))
        pipeline.systemInterruptionChanged(active: true)
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.failure != nil)
        #expect(pipeline.scheduledRetry == nil)

        audio.startError = nil
        pipeline.systemInterruptionChanged(active: false)
        #expect(pipeline.scheduledRetry != nil)
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("a minute of healthy listening earns a fresh set of attempts")
    func healthyListeningResets() async {
        let engine = FakeEngine()
        let clock = TestClock()
        let pipeline = makeRecoveringPipeline(engine: engine, policy: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: [], healthyListeningSeconds: 60), clock: clock)
        defer { pipeline.stop() }
        let retries = ManualTicks()
        pipeline.retrySleep = { await retries.sleep($0) }
        await pipeline.start(settings: .default)

        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil && retries.sleepers == 1 })
        retries.releaseOldest()
        #expect(await eventually { pipeline.phase.isListening && pipeline.scheduledRetry == nil })

        clock.advance(61)
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil && retries.sleepers == 1 })
        #expect(pipeline.scheduledRetry != nil)
        retries.releaseOldest()
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("captions stopped and started again by hand get a fresh set of attempts")
    func stopGivesFreshAttempts() async {
        let engine = FakeEngine()
        let pipeline = makeRecoveringPipeline(
            engine: engine, policy: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []), clock: TestClock()
        )
        defer { pipeline.stop() }
        let retries = ManualTicks()
        pipeline.retrySleep = { await retries.sleep($0) }
        await pipeline.start(settings: .default)
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil && retries.sleepers == 1 })
        retries.releaseOldest()
        #expect(await eventually { pipeline.phase.isListening && pipeline.scheduledRetry == nil })

        pipeline.stop()
        await pipeline.start(settings: .default)
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil && retries.sleepers == 1 })
        retries.releaseOldest()
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("a restart for new settings gets a fresh set of attempts too")
    func restartGivesFreshAttempts() async {
        let engine = FakeEngine()
        let pipeline = makeRecoveringPipeline(
            engine: engine, policy: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []), clock: TestClock()
        )
        defer { pipeline.stop() }
        let retries = ManualTicks()
        pipeline.retrySleep = { await retries.sleep($0) }
        await pipeline.start(settings: .default)
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil && retries.sleepers == 1 })
        retries.releaseOldest()
        #expect(await eventually { pipeline.phase.isListening && pipeline.scheduledRetry == nil })

        await pipeline.restart(settings: .default)
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil && retries.sleepers == 1 })
        retries.releaseOldest()
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("a phone call holds off the retry that was lined up: captions don't start during the call", .timeLimit(.minutes(1)))
    func phoneCallHoldsTheLinedUpRetry() async throws {
        let engine = FakeEngine()
        let pipeline = makeRecoveringPipeline(
            engine: engine, policy: AutoRecoveryPolicy(glitchDelays: [0.3], downloadDelays: [], microphoneTailDelays: []), clock: TestClock()
        )
        await pipeline.start(settings: .default)
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.scheduledRetry != nil })
        let prepares = engine.prepareCount

        pipeline.systemInterruptionChanged(active: true)
        #expect(pipeline.scheduledRetry == nil)
        try await Task.sleep(for: .seconds(0.8))
        #expect(pipeline.phase.failure != nil)
        #expect(engine.prepareCount == prepares)
    }

    @Test("the end of a phone call gives captions stopped before it a fresh set of attempts")
    func phoneCallEndGivesFreshAttempts() async {
        let engine = FakeEngine()
        let pipeline = makeRecoveringPipeline(
            engine: engine, policy: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []), clock: TestClock()
        )
        defer { pipeline.stop() }
        let retries = ManualTicks()
        pipeline.retrySleep = { await retries.sleep($0) }
        await pipeline.start(settings: .default)
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil && retries.sleepers == 1 })
        #expect(retries.asked == [0.01])
        retries.releaseOldest()
        #expect(await eventually { pipeline.phase.isListening && pipeline.scheduledRetry == nil })
        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil })
        #expect(pipeline.scheduledRetry == nil)

        pipeline.systemInterruptionChanged(active: true)
        pipeline.systemInterruptionChanged(active: false)
        #expect(pipeline.scheduledRetry != nil)
        #expect(await eventually { retries.sleepers == 1 })
        #expect(retries.asked == [0.01, 0.01])
        retries.releaseOldest()
        #expect(await eventually { pipeline.phase.isListening })
    }

    @Test("failing again right after a recovery does not get a fresh set of attempts")
    func quickRefailExhausts() async {
        let engine = FakeEngine()
        let pipeline = makeRecoveringPipeline(engine: engine, policy: AutoRecoveryPolicy(glitchDelays: [0.01], downloadDelays: [], microphoneTailDelays: []))
        defer { pipeline.stop() }
        let retries = ManualTicks()
        pipeline.retrySleep = { await retries.sleep($0) }
        await pipeline.start(settings: .default)

        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil && retries.sleepers == 1 })
        retries.releaseOldest()
        #expect(await eventually { pipeline.phase.isListening && pipeline.scheduledRetry == nil })

        engine.endStream(throwing: TestError())
        #expect(await eventually { pipeline.phase.failure != nil })
        #expect(pipeline.scheduledRetry == nil)
    }
}
