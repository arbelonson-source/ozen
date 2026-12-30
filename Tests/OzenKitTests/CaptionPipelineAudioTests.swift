import Testing
@testable import OzenKit
import Foundation
import Observation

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

@Suite("CaptionPipeline dead microphone")
@MainActor
struct CaptionPipelineAudioStallTests {
    private let quickWatchdog = AudioStallWatchdog(stallSeconds: 0.5)

    @Test("a slow speaker-voice step is not mistaken for a dead microphone", .timeLimit(.minutes(2)))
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
        embedder.expectNoHoldTimedOut()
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
        embedder.expectNoHoldTimedOut()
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
        let ticks = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        func second() async throws {
            try #require(await eventually { ticks.sleepers == 1 })
            ticks.releaseOldest()
            try #require(await eventually { ticks.sleepers == 1 || pipeline.phase.failure != nil })
        }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0, count: 1_600))
        try #require(await eventually { pipeline.chunksArrived == 1 })
        for _ in 1...3 { try await second() }
        try #require(pipeline.phase.isListening)
        pipeline.stop()
        // A Bluetooth microphone can take a second or two to deliver its
        // first audio after a start.
        await pipeline.start(settings: .default)
        for after in 1...3 {
            try await second()
            try #require(pipeline.phase.isListening, Comment(rawValue: "\(after) s after the restart"))
        }
        #expect(ticks.asked.allSatisfy { $0 == CaptionPipeline.idleCheckSeconds })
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

    @Test("session teardown notifications cannot buy unlimited new sets of retries", .timeLimit(.minutes(1)))
    func boundedChangeRetries() async throws {
        let clock = TestClock()
        let (pipeline, audio, _) = makePipeline(now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        for _ in 1...2 {
            audio.onCaptureLost?()
            clock.advance(31)
            audio.onInputsChanged?()
            try #require(await eventually { pipeline.phase.isListening })
        }
        audio.onCaptureLost?()
        clock.advance(31)
        audio.onInputsChanged?()
        let restarted = await eventually(within: .milliseconds(250)) { pipeline.phase.isListening }
        #expect(!restarted)
        #expect(audio.preparedFor.count == 3)
        await pipeline.retryAfterTap()
        audio.onCaptureLost?()
        audio.onInputsChanged?()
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

    private func sendSecond(_ level: Float, to pipeline: CaptionPipeline, audio: FakeAudioCapturer, ticks: ManualTicks) async throws {
        let before = pipeline.stats.audioChunksReceived
        audio.push([Float](repeating: level, count: 16_000))
        try #require(await eventually { pipeline.stats.audioChunksReceived == before + 1 && ticks.sleepers == 1 })
        ticks.releaseOldest()
        try #require(await eventually { ticks.sleepers == 1 || pipeline.phase.failure != nil })
    }

    @Test("eight seconds of zeros stop captions even while a voice embedding is held", .timeLimit(.minutes(2)))
    func zerosDuringEmbedding() async throws {
        let audio = FakeAudioCapturer()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in FakeEngine() }, embedder: embedder,
            recovery: .disabled, audioWatchdog: AudioStallWatchdog(), now: { 1_000 }
        )
        defer {
            embedder.release()
            pipeline.stop()
            embedder.expectNoHoldTimedOut()
        }
        let ticks = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.5, count: 24_000))
        try #require(await eventually { embedder.callsStarted == 1 })
        for second in 1...8 {
            audio.push([Float](repeating: 0, count: 16_000))
            try #require(await eventually { pipeline.chunksArrived == second + 1 && ticks.sleepers == 1 })
            // The capture counter advances before the watchdog processes the samples.
            if second == 8 { try #require(await eventually { pipeline.microphoneIsSilent }) }
            ticks.releaseOldest()
            try #require(await eventually { ticks.sleepers == 1 || pipeline.phase.failure != nil })
            if second < 8 { try #require(pipeline.phase.isListening) }
        }
        #expect(pipeline.phase.failure?.silentInput == .builtIn)
        #expect(!audio.isCapturing)
    }

    @Test("a call postpones the last built-in microphone retry without granting another", .timeLimit(.minutes(2)))
    func builtInRetryAcrossCall() async throws {
        let policy = AutoRecoveryPolicy(glitchDelays: [1], downloadDelays: [], microphoneTailDelays: [])
        let (pipeline, audio, _) = makePipeline(recovery: policy, audioWatchdog: AudioStallWatchdog())
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        let retries = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        pipeline.retrySleep = { await retries.sleep($0) }
        await pipeline.start(settings: .default)
        for _ in 1...8 { try await sendSecond(0, to: pipeline, audio: audio, ticks: ticks) }
        try #require(pipeline.phase.failure?.silentInput == .builtIn)
        try #require(await eventually { retries.sleepers == 1 })
        pipeline.systemInterruptionChanged(active: true)
        try #require(await eventually { retries.sleepers == 0 })
        #expect(!audio.isCapturing)
        pipeline.systemInterruptionChanged(active: false)
        try #require(pipeline.scheduledRetry?.attempt == 1)
        try #require(await eventually { retries.sleepers == 1 })
        retries.releaseOldest()
        try #require(await eventually { pipeline.phase.isListening })
        for _ in 1...8 { try await sendSecond(0, to: pipeline, audio: audio, ticks: ticks) }
        try #require(pipeline.phase.failure?.silentInput == .builtIn)
        #expect(pipeline.scheduledRetry == nil)
        pipeline.systemInterruptionChanged(active: true)
        pipeline.systemInterruptionChanged(active: false)
        #expect(pipeline.scheduledRetry == nil)
    }

    @Test("eight seconds of exact zeros stop capture and use the normal microphone retry limit", .timeLimit(.minutes(2)))
    func zerosFail() async throws {
        let policy = AutoRecoveryPolicy(glitchDelays: [1], downloadDelays: [], microphoneTailDelays: [])
        let (pipeline, audio, _) = makePipeline(recovery: policy, audioWatchdog: AudioStallWatchdog())
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        let retries = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        pipeline.retrySleep = { await retries.sleep($0) }
        await pipeline.start(settings: .default)
        for attempt in 1...2 {
            for _ in 1...7 {
                try await sendSecond(0, to: pipeline, audio: audio, ticks: ticks)
                try #require(pipeline.phase.isListening)
            }
            try await sendSecond(0, to: pipeline, audio: audio, ticks: ticks)
            #expect(pipeline.stats.audioStalls == attempt)
            #expect(audio.calls.last == "stopCapture")
            try #require(pipeline.phase.failure?.kind == .audioSessionFailed)
            if attempt == 1 {
                try #require(await eventually { retries.sleepers == 1 })
                retries.releaseOldest()
                try #require(await eventually { pipeline.phase.isListening })
            }
        }
        #expect(pipeline.scheduledRetry == nil)
        #expect(retries.asked == [1])
    }

    @Test("an external mute stops captions until someone chooses a microphone", .timeLimit(.minutes(2)))
    func externalMute() async throws {
        let (pipeline, audio, _) = makePipeline(recovery: AutoRecoveryPolicy(), audioWatchdog: AudioStallWatchdog())
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        let retries = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        pipeline.retrySleep = { await retries.sleep($0) }
        audio.availableInputs.append(AudioInputDescriptor(uid: "usb", portName: "Desk mic", portType: .usb))
        var settings = AppSettings.default
        settings.preferredInputUID = "usb"
        await pipeline.start(settings: settings)
        for _ in 1...8 { try await sendSecond(0, to: pipeline, audio: audio, ticks: ticks) }
        let failure = try #require(pipeline.phase.failure)
        #expect(failure.inputName == "Desk mic")
        let message = Localization.$override.withValue(.english) { StoppedCaptionsNotice.content(for: .failed(failure)).body }
        #expect(message.contains("mute"))
        #expect(!audio.isCapturing)
        #expect(pipeline.scheduledRetry == nil)
        audio.onInputsChanged?()
        pipeline.systemInterruptionChanged(active: true)
        pipeline.systemInterruptionChanged(active: false)
        #expect(pipeline.scheduledRetry == nil)
        #expect(audio.preparedFor == ["usb"])
        #expect(pipeline.selectInput(uid: "builtin"))
        await pipeline.retryAfterTap()
        #expect(audio.preparedFor == ["usb", "builtin"])
        #expect(pipeline.phase.isListening)
    }

    private func muteUSB(_ pipeline: CaptionPipeline, _ audio: FakeAudioCapturer) async throws {
        let ticks = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        pipeline.routingSettleWait = { _ in }
        audio.requiresPreparedSession = true
        audio.availableInputs.append(AudioInputDescriptor(uid: "usb", portName: "Desk mic", portType: .usb))
        audio.inputInUse = "usb"
        var settings = AppSettings.default
        settings.preferredInputUID = "usb"
        await pipeline.start(settings: settings)
        try #require(audio.selectedInputUID == "usb" && audio.isCapturing)
        for _ in 1...8 { try await sendSecond(0, to: pipeline, audio: audio, ticks: ticks) }
        try #require(pipeline.phase.failure?.silentInput == .externalOrUnknown)
        try #require(!audio.isCapturing && audio.preparedFor.count == 1)
    }

    private func reportRoute(_ inputs: [AudioInputDescriptor], using uid: String, to audio: FakeAudioCapturer) {
        audio.inputInUse = uid
        audio.selectedInputUID = uid
        audio.simulateRouteChange(inputs: inputs)
    }

    private func requireNoRestart(_ audio: FakeAudioCapturer) async throws {
        let restarted = await eventually(within: .milliseconds(250)) { audio.preparedFor.count > 1 }
        try #require(!restarted)
        #expect(!audio.isCapturing)
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 1)
    }

    @Test("a confirmed unplug can precede the phone microphone appearing in the list", .timeLimit(.minutes(2)))
    func silentMicrophoneUnpluggedBeforeReplacementAppears() async throws {
        let (pipeline, audio, _) = makePipeline(recovery: AutoRecoveryPolicy(), audioWatchdog: AudioStallWatchdog())
        defer { pipeline.stop() }
        let phone = audio.availableInputs
        try await muteUSB(pipeline, audio)
        audio.onInputsChanged?()
        try #require(audio.preparedFor.count == 1)

        audio.inputInUse = nil
        audio.simulateRouteChange(inputs: [])
        audio.onInputRemoved?("usb")
        try #require(await eventually(within: .seconds(5)) { audio.calls.contains("refreshInputs") })
        try #require(pipeline.phase.failure?.silentInput == .externalOrUnknown && !audio.isCapturing)
        try #require(audio.preparedFor.count == 1)

        reportRoute(phone, using: "builtin", to: audio)
        try #require(await eventually(within: .seconds(5)) { pipeline.phase.isListening && audio.isCapturing })
        #expect(pipeline.selectedInputUID == "builtin")
        #expect(audio.preparedFor.count == 2)
    }

    enum UnplugTiming: CaseIterable, Sendable { case ordinary, duringCall, justBeforeCall }

    @Test("a silent USB mic leaving restarts on the phone exactly once, after any call", arguments: UnplugTiming.allCases)
    func silentUSBUnplugged(_ timing: UnplugTiming) async throws {
        let (pipeline, audio, _) = makePipeline(recovery: AutoRecoveryPolicy(), audioWatchdog: AudioStallWatchdog())
        defer { pipeline.stop() }
        let phone = audio.availableInputs
        try await muteUSB(pipeline, audio)
        if timing == .duringCall { pipeline.systemInterruptionChanged(active: true) }
        reportRoute(phone, using: "builtin", to: audio)
        audio.onInputRemoved?("usb")
        if timing == .justBeforeCall { pipeline.systemInterruptionChanged(active: true) }
        if timing == .ordinary {
            audio.onInputRemoved?("usb")
        } else {
            try await requireNoRestart(audio)
            pipeline.systemInterruptionChanged(active: false)
        }
        try #require(await eventually(within: .seconds(5)) { pipeline.phase.isListening && audio.isCapturing })
        #expect(pipeline.selectedInputUID == "builtin")
        let received = pipeline.stats.audioChunksReceived
        audio.push([Float](repeating: 0.25, count: 16_000))
        #expect(await eventually(within: .seconds(5)) { pipeline.stats.audioChunksReceived > received })
        #expect(audio.preparedFor.count == 2)
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 2)
    }

    enum BlockedUnplug: CaseIterable, Sendable { case connected, listOnly, unrelated, reconnected, returnedDuringCall, stopped }

    @Test("an unconfirmed or superseded USB removal leaves capture off", arguments: BlockedUnplug.allCases)
    func silentUSBStaysOff(_ change: BlockedUnplug) async throws {
        let (pipeline, audio, _) = makePipeline(recovery: AutoRecoveryPolicy(), audioWatchdog: AudioStallWatchdog())
        defer { pipeline.stop() }
        let phone = audio.availableInputs
        try await muteUSB(pipeline, audio)
        let attached = audio.availableInputs
        if change == .returnedDuringCall { pipeline.systemInterruptionChanged(active: true) }
        if change == .connected {
            audio.simulateRouteChange(inputs: attached)
            audio.onInputRemoved?("usb")
        } else {
            reportRoute(phone, using: "builtin", to: audio)
            if change != .listOnly { audio.onInputRemoved?(change == .unrelated ? "other" : "usb") }
        }
        if change == .reconnected || change == .returnedDuringCall {
            reportRoute(attached, using: "usb", to: audio)
        }
        if change == .returnedDuringCall { pipeline.systemInterruptionChanged(active: false) }
        if change == .stopped { pipeline.stop() }
        try await requireNoRestart(audio)
        if change == .stopped {
            #expect(pipeline.phase == .idle)
        } else {
            try #require(pipeline.phase.failure?.silentInput == .externalOrUnknown)
            await pipeline.retryAfterTap()
            #expect(pipeline.phase.isListening && audio.isCapturing)
            #expect(audio.calls.filter { $0 == "startCapture" }.count == 2)
        }
    }

    enum DelayedRoute: CaseIterable, Sendable { case settled, missing, different, changedPick, stopped }

    @Test("a delayed route after USB removal must confirm the requested microphone", arguments: DelayedRoute.allCases)
    func silentUSBDelayedRoute(_ route: DelayedRoute) async throws {
        let (pipeline, audio, _) = makePipeline(recovery: AutoRecoveryPolicy(), audioWatchdog: AudioStallWatchdog())
        defer { pipeline.stop() }
        let phone = audio.availableInputs
        try await muteUSB(pipeline, audio)
        let ended = audio.endSessionCalls
        let waited = TestSwitch(false)
        pipeline.routingSettleWait = { [weak pipeline] _ in
            guard let pipeline else { return }
            await MainActor.run {
                guard audio.preparedFor.count == 2, !waited.isOn else { return }
                waited.isOn = true
                #expect(!audio.isCapturing)
                switch route {
                case .settled:
                    audio.inputInUse = "builtin"
                case .missing:
                    break
                case .different:
                    // The picker can follow the actual route on refresh.
                    audio.selectedInputUID = "wired"
                    audio.inputInUse = "wired"
                case .changedPick:
                    pipeline.selectInput(uid: "wired")
                    // The route still reports the old input despite a new request.
                    audio.selectedInputUID = "builtin"
                    audio.inputInUse = "builtin"
                case .stopped:
                    pipeline.stop()
                    audio.inputInUse = "builtin"
                }
            }
        }
        let wired = AudioInputDescriptor(uid: "wired", portName: "Headset", portType: .wired)
        reportRoute(phone + [wired], using: "builtin", to: audio)
        audio.inputInUse = nil
        audio.onInputRemoved?("usb")
        try #require(await eventually(within: .seconds(5)) {
            (pipeline.phase.isListening && audio.isCapturing) || audio.endSessionCalls > ended
        })
        #expect(waited.isOn)
        #expect(audio.preparedFor.count == 2)
        #expect(audio.calls.filter { $0 == "startCapture" }.count == (route == .settled ? 2 : 1))
        if route == .missing {
            // One check before activation, one after it. No polling or capture.
            #expect(audio.calls.filter { $0 == "refreshInputs" }.count == 2)
        }
        if route == .settled {
            #expect(pipeline.phase.isListening && audio.isCapturing)
            #expect(pipeline.selectedInputUID == "builtin")
        } else if route == .stopped {
            #expect(pipeline.phase == .idle)
        } else {
            #expect(pipeline.phase.failure?.silentInput == .externalOrUnknown)
            #expect(!audio.isCapturing)
        }
    }

    @Test("USB returning during preparation cannot start capture until an explicit retry")
    func silentUSBReturnsDuringPrepare() async throws {
        let (pipeline, audio, _) = makePipeline(recovery: AutoRecoveryPolicy(), audioWatchdog: AudioStallWatchdog())
        defer {
            audio.releasePrepare()
            pipeline.stop()
        }
        let phone = audio.availableInputs
        try await muteUSB(pipeline, audio)
        let attached = audio.availableInputs
        audio.holdPrepare = true
        reportRoute(phone, using: "builtin", to: audio)
        audio.onInputRemoved?("usb")
        try #require(await eventually(within: .seconds(5)) { audio.isHoldingPrepare })
        let ended = audio.endSessionCalls
        // Preparation sees the restored mic before a route event can warn the app.
        audio.availableInputs = attached
        audio.inputInUse = "usb"
        audio.selectedInputUID = "usb"
        audio.holdPrepare = false
        audio.releasePrepare()
        try #require(await eventually(within: .seconds(5)) {
            audio.endSessionCalls > ended && pipeline.phase.failure?.silentInput == .externalOrUnknown
        })
        #expect(!audio.isCapturing)
        #expect(audio.calls.filter { $0 == "startCapture" }.count == 1)
        await pipeline.retryAfterTap()
        #expect(pipeline.phase.isListening && audio.isCapturing)
        #expect(audio.selectedInputUID == "usb")
    }

    @Test("each microphone gets eight seconds, including a route change without a picker change", .timeLimit(.minutes(2)), arguments: [true, false])
    func freshSilenceWindow(picker: Bool) async throws {
        let (pipeline, audio, _) = makePipeline(audioWatchdog: AudioStallWatchdog())
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        audio.availableInputs.append(AudioInputDescriptor(uid: "bt", portName: "Headset", portType: .bluetooth))
        await pipeline.start(settings: .default)
        for _ in 1...7 { try await sendSecond(0, to: pipeline, audio: audio, ticks: ticks) }
        if picker {
            try #require(pipeline.selectInput(uid: "bt"))
        } else {
            audio.inputInUse = "bt"
            audio.onInputsChanged?()
        }
        for _ in 1...7 {
            try await sendSecond(0, to: pipeline, audio: audio, ticks: ticks)
            try #require(pipeline.phase.isListening)
        }
        try await sendSecond(0, to: pipeline, audio: audio, ticks: ticks)
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
    }

    @Test("route notifications cannot restart an exhausted silent microphone", .timeLimit(.minutes(2)))
    func silentRetryLimit() async throws {
        let clock = TestClock()
        let (pipeline, audio, _) = makePipeline(audioWatchdog: AudioStallWatchdog(), now: { clock.now })
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        await pipeline.start(settings: .default)
        for _ in 1...8 { try await sendSecond(0, to: pipeline, audio: audio, ticks: ticks) }
        try #require(pipeline.phase.failure != nil && pipeline.scheduledRetry == nil)
        audio.holdPrepare = true
        for _ in 1...3 {
            clock.advance(31)
            audio.onInputsChanged?()
        }
        let restarted = await eventually(within: .milliseconds(250)) { audio.isHoldingPrepare }
        audio.releasePrepare()
        #expect(!restarted)
        #expect(audio.preparedFor.count == 1)
    }

    @Test("zeros that give way to real audio before eight seconds do not fail", .timeLimit(.minutes(2)))
    func zerosThenAudio() async throws {
        let (pipeline, audio, _) = makePipeline(audioWatchdog: AudioStallWatchdog())
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        await pipeline.start(settings: .default)
        for sent in 1...20 {
            try await sendSecond(sent % 7 == 0 ? 0.01 : 0, to: pipeline, audio: audio, ticks: ticks)
            try #require(pipeline.phase.isListening)
        }
        #expect(pipeline.stats.audioStalls == 0)
    }

    @Test("zeros during a call or session recovery do not count toward a failure", .timeLimit(.minutes(2)), arguments: [true, false])
    func zerosDuringCall(phoneCall: Bool) async throws {
        let (pipeline, audio, _) = makePipeline(audioWatchdog: AudioStallWatchdog())
        defer { pipeline.stop() }
        let ticks = ManualTicks()
        pipeline.staleCommitSleep = { await ticks.sleep($0) }
        await pipeline.start(settings: .default)
        func listen(_ seconds: Int) async throws {
            for _ in 0..<seconds {
                try await sendSecond(0, to: pipeline, audio: audio, ticks: ticks)
                try #require(pipeline.phase.isListening)
                #expect(pipeline.stats.audioStalls == 0)
            }
        }
        try await listen(7)
        if phoneCall {
            pipeline.systemInterruptionChanged(active: true)
            pipeline.systemInterruptionChanged(active: false)
            try await listen(7)
            pipeline.systemInterruptionChanged(active: true)
            try await listen(12)
            pipeline.systemInterruptionChanged(active: false)
        } else {
            audio.isRecoveringSession = true
            try await listen(12)
            audio.isRecoveringSession = false
        }
        try await listen(7)
        try await sendSecond(0, to: pipeline, audio: audio, ticks: ticks)
        #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
        #expect(pipeline.stats.audioStalls == 1)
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

@Suite("CaptionPipeline after the phone has spoken")
@MainActor
struct CaptionPipelineSpeakingSessionTests {
    @Test("with captions stopped, the session is handed back once")
    func stoppedHandsItBack() {
        let (pipeline, audio, _) = makePipeline()
        #expect(pipeline.phase == .idle)
        pipeline.releaseSessionAfterSpeaking()
        #expect(audio.endSessionCalls == 1)
    }

    @Test("captions paused by hand have it handed back too")
    func pausedHandsItBack() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.pause(releasingAudio: true)
        let before = audio.endSessionCalls
        pipeline.releaseSessionAfterSpeaking()
        #expect(audio.endSessionCalls == before + 1)
    }

    @Test("a phrase that ends during voice enrollment hands the session back after recording with captions paused")
    func pausedReleaseWaitsForVoiceRecording() async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        pipeline.pause(releasingAudio: true)
        let before = audio.endSessionCalls
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 1) }
        try #require(await eventually { pipeline.isRecordingVoice && audio.isCapturing })
        pipeline.releaseSessionAfterSpeaking()
        #expect(audio.endSessionCalls == before)
        audio.push([Float](repeating: 0.1, count: 16_000))
        _ = await recording.value
        #expect(pipeline.phase == .paused)
        #expect(audio.endSessionCalls == before + 1)
        #expect(audio.endSessionWhileCapturing == 0)
    }

    @Test("ending voice enrollment waits for a second phrase to finish")
    func enrollmentEndsDuringAnotherPhrase() async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 1) }
        try #require(await eventually { pipeline.isRecordingVoice && audio.isCapturing })
        let before = audio.endSessionCalls
        pipeline.releaseSessionAfterSpeaking()
        #expect(audio.endSessionCalls == before)

        pipeline.isSpeechBusy = { true }
        audio.push([Float](repeating: 0.1, count: 16_000))
        _ = await recording.value
        #expect(!pipeline.isRecordingVoice)
        #expect(audio.endSessionCalls == before)

        pipeline.isSpeechBusy = { false }
        pipeline.releaseSessionAfterSpeaking()
        #expect(audio.endSessionCalls == before + 1)
    }

    @Test("while captions are listening, the session stays")
    func listeningKeepsIt() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase == .listening)
        pipeline.releaseSessionAfterSpeaking()
        #expect(audio.endSessionCalls == 0)
    }
}
