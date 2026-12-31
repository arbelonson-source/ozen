import Testing
@testable import OzenKit
import Foundation

@MainActor
private func makePipeline(audio: FakeAudioCapturer) -> CaptionPipeline {
    CaptionPipeline(
        audio: audio,
        engineFactory: { settings in FakeEngine(kind: settings.engine) },
        embedder: FakeEmbedder(),
        soundDetector: FakeSoundDetector(),
        recovery: .disabled,
        audioWatchdog: .disabled
    )
}

@MainActor
@Suite("Sounds only without microphone permission")
struct SoundsOnlyPermissionDeniedTests {
    @Test("a denied microphone shows the same failure with the Settings link that captions show")
    func deniedShowsTheMicrophoneFailure() async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.permissionAnswer = .denied
        let pipeline = makePipeline(audio: audio)
        defer { pipeline.stop() }
        var told: [PipelineFailure.Kind] = []
        pipeline.onPhaseChange = { if let kind = $0.failure?.kind { told.append(kind) } }
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.phase.failure?.kind == .microphonePermissionDenied)
        #expect(pipeline.phase.failure?.needsSystemSettings == true)
        #expect(!pipeline.soundsOnlyChosen)
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(told.contains(.microphonePermissionDenied))
    }

    @Test("a microphone turned off in Settings while captions ran ends in the same failure")
    func deniedAfterListeningShowsTheMicrophoneFailure() async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        let pipeline = makePipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(pipeline.phase.isListening)
        audio.permissionAnswer = .denied
        audio.startError = NSError(domain: "FakeAudio", code: 3)
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.phase.failure?.kind == .microphonePermissionDenied)
        #expect(!pipeline.soundsOnlyChosen)
        #expect(!pipeline.isListeningForSoundsOnly)
    }

    @Test("A denied sounds-only tap during caption setup closes Settings once and releases the late session", .timeLimit(.minutes(1)))
    func deniedDuringCaptionSetup() async throws {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.holdPrepare = true
        let pipeline = makePipeline(audio: audio)
        defer {
            audio.holdPrepare = false
            audio.releasePrepare()
            pipeline.stop()
        }
        let starting = Task { await pipeline.start(settings: .default) }
        try #require(await eventually { audio.isHoldingPrepare })
        audio.holdPrepare = false
        audio.permissionAnswer = .denied
        await pipeline.listenForSoundsOnly()

        let refusal = pipeline.phase.failure
        #expect(refusal?.kind == .microphonePermissionDenied)
        #expect(refusal?.soundsOnlyRetry != nil)
        #expect(pipeline.soundsOnlyStarts == 1)
        #expect(!pipeline.soundsOnlyChosen)
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(!audio.isCapturing)

        let releases = audio.endSessionCalls
        audio.releasePrepare()
        await starting.value
        #expect(audio.endSessionCalls > releases)
        #expect(!audio.isCapturing)
        #expect(pipeline.phase.failure == refusal)
        #expect(pipeline.soundsOnlyStarts == 1)
    }

    @Test("nothing runs after the refusal, so the battery is not watched for it")
    func batteryIsNotWatched() async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.permissionAnswer = .denied
        let pipeline = makePipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.listenForSoundsOnly()
        #expect(!BatteryAdvisor.watches(pipeline.phase, soundsOnly: pipeline.soundsOnlyChosen))
        let other = PipelinePhase.failed(PipelineFailure(kind: .audioSessionFailed, detail: ""))
        #expect(BatteryAdvisor.watches(other))
    }

    @Test("a refusal that is not a missing permission still just leaves sounds-only off")
    func otherRefusalKeepsThePhase() async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.prepareError = NSError(domain: "AVAudioSession", code: 561_017_449)
        let pipeline = makePipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.phase.failure == nil)
        #expect(!pipeline.soundsOnlyChosen)
    }

    @Test("Restoring microphone access retries only sound alerts, even after a second refusal")
    func restoreSoundsOnly() async throws {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.permissionAnswer = .denied
        let pipeline = makePipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.listenForSoundsOnly()
        let failure = try #require(pipeline.phase.failure)
        let notice = StoppedCaptionsNotice.content(for: .failed(failure))
        #expect(notice.title == StoppedCaptionsNotice.content(for: .soundAlertsStopped).title)
        let captions = PipelineFailure(kind: .microphonePermissionDenied, detail: "")
        #expect(notice.body == StoppedCaptionsNotice.content(for: .failed(captions)).body)
        #expect(notice.title != StoppedCaptionsNotice.content(for: .failed(captions)).title)
        await pipeline.retryAfterTap(settings: .default)
        #expect(pipeline.phase.failure == failure)
        audio.permissionAnswer = .granted
        await pipeline.retryAfterTap(settings: .default)
        #expect(pipeline.isListeningForSoundsOnly)
        #expect(pipeline.soundsOnlyChosen)
        #expect(!pipeline.phase.isListening)
        #expect(pipeline.phase.failure == nil)
    }

    @Test("A request made during a call dismisses Settings on denial or success after the call")
    func deferredRequest() async {
        for answer in [AudioPermission.denied, .granted] {
            let audio = FakeAudioCapturer()
            audio.requiresPreparedSession = true
            audio.permissionAnswer = answer
            let pipeline = makePipeline(audio: audio)
            defer { pipeline.stop() }
            pipeline.systemInterruptionChanged(active: true)
            await pipeline.listenForSoundsOnly()
            #expect(pipeline.soundsOnlyStarts == 0)
            pipeline.systemInterruptionChanged(active: false)
            let finished = await eventually { pipeline.phase.failure != nil || pipeline.isListeningForSoundsOnly }
            #expect(finished)
            #expect(pipeline.soundsOnlyStarts == 1)
            #expect(pipeline.isListeningForSoundsOnly == (answer == .granted))
            #expect((pipeline.phase.failure?.kind == .microphonePermissionDenied) == (answer == .denied))
        }
    }

    @Test("A request made during a call that is refused at first still dismisses Settings once its retry listens", .timeLimit(.minutes(1)))
    func deferredRequestRetried() async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.prepareError = NSError(domain: "AVAudioSession", code: 561_017_449)
        let pipeline = makePipeline(audio: audio)
        defer { pipeline.stop() }
        let gate = PrepareGate()
        pipeline.soundsOnlyRetryWait = { _ in await gate.wait() }
        pipeline.systemInterruptionChanged(active: true)
        await pipeline.listenForSoundsOnly()
        pipeline.systemInterruptionChanged(active: false)
        #expect(await eventually { audio.calls.contains("prepareSession") })
        #expect(pipeline.soundsOnlyChosen)
        #expect(!pipeline.isListeningForSoundsOnly)
        #expect(pipeline.soundsOnlyStarts == 0)
        audio.prepareError = nil
        await gate.open()
        #expect(await eventually { pipeline.isListeningForSoundsOnly })
        #expect(pipeline.soundsOnlyStarts == 1)
    }

    @Test("Sound alerts kept on while a recording is transcribed don't dismiss Settings, where its screen may be open")
    func keptForARecordingIsNotARequest() async {
        let pipeline = makePipeline(audio: FakeAudioCapturer())
        defer { pipeline.stop() }
        await pipeline.listenForSoundsOnly(forRecording: true)
        #expect(pipeline.isListeningForSoundsOnly)
        #expect(pipeline.soundsOnlyStarts == 0)
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.soundsOnlyStarts == 1)
    }

    @Test("Sound alerts coming back after a voice sample are not a new request", .timeLimit(.minutes(1)))
    func voiceSampleResumeIsNotARequest() async {
        let audio = FakeAudioCapturer()
        let pipeline = makePipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.isListeningForSoundsOnly)
        #expect(pipeline.soundsOnlyStarts == 1)
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 0.5) }
        #expect(await eventually { pipeline.isRecordingVoice && audio.calls.filter { $0 == "startCapture" }.count == 2 })
        audio.push([Float](repeating: 0.1, count: 8_000))
        _ = await recording.value
        #expect(pipeline.isListeningForSoundsOnly)
        #expect(pipeline.soundsOnlyStarts == 1)
    }

    @Test("A settings change after the refusal keeps the sound-alerts retry and starts no captions")
    func settingsChangeKeepsSoundsOnlyRetry() async throws {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        audio.permissionAnswer = .denied
        let pipeline = makePipeline(audio: audio)
        defer { pipeline.stop() }
        await pipeline.listenForSoundsOnly()
        let failure = try #require(pipeline.phase.failure)
        audio.permissionAnswer = .granted
        await pipeline.restart(settings: .default)
        #expect(pipeline.phase.failure == failure)
        #expect(!pipeline.phase.isListening)
        await pipeline.retryAfterTap(settings: .default)
        #expect(pipeline.isListeningForSoundsOnly)
        #expect(!pipeline.phase.isListening)
    }
}
