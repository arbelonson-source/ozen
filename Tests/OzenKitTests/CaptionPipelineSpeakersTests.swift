import Testing
@testable import OzenKit
import Foundation
import Observation

@Suite("CaptionPipeline enrollment capture")
@MainActor
struct CaptionPipelineEnrollmentTests {
    @Test("a voice sample recorded while captions wait to retry gives the microphone back to sound alerts", .timeLimit(.minutes(1)))
    func soundsAfterVoiceSampleWhileRetryWaits() async throws {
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
    func enrollmentPausesAndResumes() async throws {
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
    func enrollmentCancelledStopsAtOnce() async throws {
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
    func startDuringEnrollmentWaits() async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 0.5)
        }
        try #require(await eventually { audio.isCapturing })
        let startsBefore = audio.calls.filter { $0 == "startCapture" }.count

        await pipeline.start(settings: .default)
        await pipeline.resume(settings: .default)

        #expect(audio.calls.filter { $0 == "startCapture" }.count == startsBefore)
        audio.push([Float](repeating: 0.1, count: 8_000))
        #expect(await recording.value.count == 8_000)
        #expect(pipeline.isRecordingVoice == false)
        #expect(pipeline.phase.isListening)
        #expect(audio.isCapturing)
        #expect(audio.endSessionCalls == 0)
    }

    @Test("a voice recorded while captions are still starting brings them back afterwards instead of leaving them paused", .timeLimit(.minutes(1)))
    func enrollmentDuringStartResumes() async throws {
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
    func restartDuringEnrollmentWaits() async throws {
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
    func stopDropsRestartHeldForEnrollment() async throws {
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

    @Test("only a Start requested after Stop can bring captions back when a voice sample ends",
          .timeLimit(.minutes(1)), arguments: [false, true])
    func startAfterStopDuringEnrollment(startAgain: Bool) async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 1) }
        try #require(await eventually { pipeline.isRecordingVoice && audio.isCapturing })
        var earlier = AppSettings.default
        earlier.whisperModelVariant = "before-stop"
        await pipeline.resume(settings: earlier)
        await pipeline.restart(settings: earlier)
        pipeline.stop()
        if startAgain {
            var newer = AppSettings.default
            newer.whisperModelVariant = "after-stop"
            await pipeline.start(settings: newer)
        }
        #expect(pipeline.phase == .idle)
        _ = await recording.value

        #expect(!pipeline.isRecordingVoice)
        #expect(engine.prepareCount == (startAgain ? 2 : 1))
        #expect(audio.isCapturing == startAgain)
        #expect(audio.endSessionCalls == (startAgain ? 0 : 1))
        if startAgain {
            #expect(pipeline.phase.isListening)
            #expect(pipeline.activeSettings?.whisperModelVariant == "after-stop")
        } else {
            #expect(pipeline.phase == .idle)
        }
    }

    @Test("a resume or restart during a sample keeps the new engine and later speaker and microphone choices",
          arguments: [false, true])
    func requestedEngineDuringEnrollmentKeepsEdits(restart: Bool) async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.availableInputs.append(AudioInputDescriptor(uid: "bt", portName: "Headset", portType: .bluetooth))
        await pipeline.start(settings: .default)
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 1) }
        try #require(await eventually { pipeline.isRecordingVoice && audio.isCapturing })
        var changed = AppSettings.default
        changed.engine = .appleSpeech
        changed.preferredInputUID = "builtin"
        if restart {
            await pipeline.restart(settings: changed)
        } else {
            await pipeline.resume(settings: changed)
        }
        let reader = SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)
        pipeline.setSpeakerProfiles([reader])
        try #require(pipeline.selectInput(uid: "bt"))
        #expect(pipeline.phase == .paused)
        audio.push([Float](repeating: 0.1, count: 16_000))
        #expect(await recording.value.count == 16_000)

        #expect(pipeline.phase.isListening)
        #expect(pipeline.activeEngineKind == .appleSpeech)
        #expect(pipeline.activeSettings?.speakerProfiles == [reader])
        #expect(pipeline.activeSettings?.preferredInputUID == "bt")
        #expect(audio.preparedFor.last == "bt")
    }

    @Test("enrollment while idle leaves the pipeline idle afterwards")
    func enrollmentFromIdle() async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        try await audio.prepareSession(preferredInputUID: nil)
        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 0.5)
        }
        #expect(await eventually { audio.calls.contains("startCapture") })
        audio.push([Float](repeating: 0.1, count: 8_000))
        let samples = await recording.value

        #expect(samples.count == 8_000)
        #expect(pipeline.phase == .idle)
        #expect(audio.endSessionCalls == 0, "The session was already prepared before enrollment.")
    }

    @Test("a glitched buffer during enrollment is recorded as silence, so the voice print can still be made")
    func enrollmentGlitch() async throws {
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

        try #require(samples.count == 8_000)
        #expect(samples.allSatisfy { $0.isFinite })
        #expect(samples[100] == 0 && samples[101] == 0.1)
    }

    @Test("enrollment before captions ever ran sets up the audio session itself")
    func enrollmentWithoutSession() async throws {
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

    @Test("completing or cancelling a voice sample after Stop hands back the session it opened", arguments: [true, false])
    func stoppedEnrollmentReturnsAudio(cancel: Bool) async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        await pipeline.start(settings: .default)
        pipeline.stop()
        let before = audio.endSessionCalls
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 0.5) }
        try #require(await eventually { pipeline.isRecordingVoice && audio.isCapturing })
        #expect(audio.endSessionCalls == before)
        if cancel {
            recording.cancel()
        } else {
            audio.push([Float](repeating: 0.1, count: 8_000))
        }
        let samples = await recording.value
        #expect(samples.count == (cancel ? 0 : 8_000))
        #expect(pipeline.phase == .idle)
        #expect(!audio.isCapturing)
        #expect(audio.endSessionWhileCapturing == 0)
        #expect(audio.endSessionCalls == before + 1)
    }

    @Test("enrollment hands back the microphone between caption retries", arguments: [true, false])
    func enrollmentBetweenMicrophoneRetries(cancel: Bool) async throws {
        let (pipeline, audio, _) = makePipeline(recovery: AutoRecoveryPolicy(glitchDelays: [1_000]))
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        audio.inputSelectionError = TestError()
        await pipeline.start(settings: .default)
        try #require(pipeline.phase.failure?.kind == .audioSessionFailed)
        let retry = try #require(pipeline.scheduledRetry)
        let before = audio.endSessionCalls
        audio.inputSelectionError = nil

        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 0.5) }
        try #require(await eventually { pipeline.isRecordingVoice && audio.isCapturing })
        if cancel {
            recording.cancel()
        } else {
            audio.push([Float](repeating: 0.1, count: 8_000))
        }
        let samples = await recording.value
        #expect(samples.count == (cancel ? 0 : 8_000))
        #expect(!audio.isPrepared)
        #expect(audio.endSessionCalls == before + 1)
        #expect(audio.endSessionWhileCapturing == 0)
        #expect(pipeline.scheduledRetry == retry)

        await pipeline.retry()
        #expect(pipeline.phase.isListening)
        #expect(audio.isCapturing)
    }

    @Test("a spoken reply can finish after enrollment between microphone retries")
    func spokenReplyAfterEnrollmentFailure() async throws {
        let (pipeline, audio, _) = makePipeline(recovery: AutoRecoveryPolicy(glitchDelays: [1_000]))
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        audio.inputSelectionError = TestError()
        await pipeline.start(settings: .default)
        try #require(pipeline.phase.failure?.kind == .audioSessionFailed)
        audio.inputSelectionError = nil
        let before = audio.endSessionCalls
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 0.5) }
        try #require(await eventually { pipeline.isRecordingVoice && audio.isCapturing })
        pipeline.isSpeechBusy = { true }
        audio.push([Float](repeating: 0.1, count: 8_000))
        #expect(await recording.value.count == 8_000)
        #expect(audio.endSessionCalls == before)
        pipeline.isSpeechBusy = { false }
        pipeline.releaseSessionAfterSpeaking()
        #expect(audio.endSessionCalls == before + 1)
        #expect(!audio.isPrepared)
    }

    @Test("a retry stopped or refused after enrollment hands back the session once", arguments: [true, false])
    func retryAfterEnrollmentReleasesOnce(stop: Bool) async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        audio.permissionAnswer = .denied
        await pipeline.start(settings: .default)
        try #require(pipeline.phase.failure?.kind == .microphonePermissionDenied)
        audio.permissionAnswer = .granted
        let before = audio.endSessionCalls
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 0.5) }
        try #require(await eventually { pipeline.isRecordingVoice && audio.isCapturing })
        await pipeline.retry()
        audio.permissionAnswer = .denied
        if stop {
            pipeline.onPhaseChange = { [weak pipeline] phase in
                if phase.failure != nil { pipeline?.stop() }
            }
        }
        audio.push([Float](repeating: 0.1, count: 8_000))
        #expect(await recording.value.count == 8_000)
        if stop {
            #expect(pipeline.phase == .idle)
        } else {
            #expect(pipeline.phase.failure?.kind == .microphonePermissionDenied)
        }
        #expect(audio.endSessionCalls == before + 1)
        #expect(audio.endSessionWhileCapturing == 0)
    }

    @Test("a failed microphone start hands back the session set up for a voice sample")
    func failedEnrollmentReturnsAudio() async {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.startError = NSError(domain: "FakeAudio", code: 1)
        let samples = await pipeline.captureEnrollmentSamples(seconds: 0.5)
        #expect(samples.isEmpty)
        #expect(audio.calls.contains("prepareSession"))
        #expect(audio.endSessionCalls == 1)
    }

    @Test("a voice sample leaves the chosen sounds-only session listening")
    func enrollmentPreservesSoundsOnly() async throws {
        let (pipeline, audio, _) = makePipeline(soundDetector: FakeSoundDetector())
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        await pipeline.listenForSoundsOnly(settings: .default)
        try #require(pipeline.isListeningForSoundsOnly)
        let before = audio.endSessionCalls
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 0.5) }
        try #require(await eventually { pipeline.isRecordingVoice && audio.isCapturing })
        audio.push([Float](repeating: 0.1, count: 8_000))
        #expect(await recording.value.count == 8_000)
        #expect(pipeline.isListeningForSoundsOnly)
        #expect(audio.isCapturing)
        #expect(audio.endSessionCalls == before)
    }

    @Test("a microphone that delivers nothing ends the recording instead of hanging it", .timeLimit(.minutes(1)))
    func enrollmentStalls() async throws {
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
    func enrollmentCancelled() async throws {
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

    @Test("cancelling a voice sample leaves connected captions able to prepare again",
          .timeLimit(.minutes(1)), arguments: [TranscriptionEngineKind.cloud, .homeServer])
    func cancelEnrollmentResumesConnectedCaptions(kind: TranscriptionEngineKind) async throws {
        let engine = FakeEngine(kind: kind)
        engine.downloadWait = { try Task.checkCancellation() }
        let (pipeline, audio, _) = makePipeline(engines: [kind: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = kind
        await pipeline.start(settings: settings)
        try #require(pipeline.phase.isListening)

        var heard = 0.0
        let recording = Task { @MainActor in
            await pipeline.captureEnrollmentSamples(seconds: 2) { heard = $0 }
        }
        try #require(await eventually { pipeline.isRecordingVoice && audio.isCapturing })
        audio.push([Float](repeating: 0.1, count: 1_600))
        try #require(await eventually { heard > 0 })
        recording.cancel()
        let samples = await recording.value

        #expect(samples.count == 1_600)
        #expect(heard < 1)
        #expect(!pipeline.isRecordingVoice)
        #expect(engine.prepareCount == 2)
        try #require(pipeline.phase.isListening && pipeline.activeEngineKind == kind)
        audio.push([Float](repeating: 0.5, count: 1_600))
        #expect(await eventually { engine.samplesSeen.contains(0.5) })
    }

    @Test("Stop wins before or during a restart held for a cancelled voice sample",
          .timeLimit(.minutes(1)), arguments: [false, true])
    func stopWinsOverCancelledEnrollment(duringPrepare: Bool) async throws {
        let engine = FakeEngine(kind: .cloud)
        let (pipeline, audio, _) = makePipeline(engines: [.cloud: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .cloud
        await pipeline.start(settings: settings)
        try #require(pipeline.phase.isListening)
        let gate = PrepareGate()
        engine.prepareGate = gate
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 2) }
        try #require(await eventually { pipeline.isRecordingVoice && audio.isCapturing })
        await pipeline.restart(settings: settings)
        recording.cancel()
        if duringPrepare {
            #expect(await eventually(within: .seconds(5)) { engine.heldPrepares == 1 })
        }
        pipeline.stop()
        await gate.open()
        _ = await recording.value

        #expect(engine.prepareCount == (duringPrepare ? 2 : 1))
        #expect(pipeline.phase == .idle)
        #expect(!pipeline.isRecordingVoice)
        #expect(!audio.isCapturing)
    }

    @Test("a voice sample that begins while the phone's model is about to cover for the cloud brings the cover once it ends", .timeLimit(.minutes(1)))
    func coverWaitsForTheRecording() async throws {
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
    func enrollmentWithoutPermission() async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        audio.requiresPreparedSession = true
        audio.permissionAnswer = .denied
        let samples = await pipeline.captureEnrollmentSamples(seconds: 0.5)

        #expect(samples.isEmpty)
        #expect(!audio.calls.contains("prepareSession"))
        #expect(audio.endSessionCalls == 0)
    }

    @Test("an empty token for an unknown utterance creates no row")
    func emptyNewTokenIgnored() async throws {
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

@Suite("CaptionPipeline speaker names")
@MainActor
struct CaptionPipelineSpeakerNameTests {
    @Test("renaming and forgetting a saved speaker updates the lines already on screen")
    func renameAndForget() async throws {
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
        let segment = try pipeline.segment(at: 0)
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

    private func line(_ text: String, engine: FakeEngine, audio: FakeAudioCapturer, pipeline: CaptionPipeline, count: Int) async throws {
        engine.emit(token(UUID(), text))
        try #require(await eventually { pipeline.segments.count == count })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.segments[count - 1].speakerClusterID != nil })
    }

    @Test("correcting one line to a name another cluster already has moves only that line")
    func correctionToExistingNameMovesOnlyTheLine() async throws {
        let (pipeline, engine, audio) = await listening()
        defer { pipeline.stop() }
        try await line("שלום", engine: engine, audio: audio, pipeline: pipeline, count: 1)
        let danaID = pipeline.segments[safe: 0]?.speakerClusterID
        let yossiBefore = pipeline.speakerClusters.first { $0.name == "Yossi" }

        pipeline.nameSpeaker(of: try pipeline.segment(at: 0), name: "Yossi")
        try await line("מה נשמע", engine: engine, audio: audio, pipeline: pipeline, count: 2)

        #expect(pipeline.displayName(for: try pipeline.segment(at: 0)) == "Yossi")
        #expect(pipeline.displayName(for: try pipeline.segment(at: 1)) == "Dana")
        #expect(pipeline.segments[safe: 1]?.speakerClusterID == danaID)
        #expect(pipeline.speakerClusters.first { $0.name == "Yossi" } == yossiBefore)
        #expect(pipeline.speakerClusters.filter { $0.name == "Dana" }.count == 1)
    }

    @Test("a new name typed on a named voice's line opens a cluster from that line's own voice")
    func newNameOpensItsOwnCluster() async throws {
        let (pipeline, engine, audio) = await listening()
        defer { pipeline.stop() }
        try await line("שלום", engine: engine, audio: audio, pipeline: pipeline, count: 1)

        let print = pipeline.nameSpeaker(of: try pipeline.segment(at: 0), name: "Moshe")
        try await line("מה נשמע", engine: engine, audio: audio, pipeline: pipeline, count: 2)

        #expect(print == [1, 0, 0])
        #expect(pipeline.displayName(for: try pipeline.segment(at: 0)) == "Moshe")
        #expect(pipeline.displayName(for: try pipeline.segment(at: 1)) == "Dana")
        #expect(pipeline.speakerClusters.filter { $0.name == "Dana" }.count == 1)
    }

    @Test("a new name on a line whose own voice is no longer kept does not copy the old speaker's voice")
    func newNameWithoutTheLinesVoiceSavesNoPrint() async throws {
        let (pipeline, engine, audio) = await listening()
        defer { pipeline.stop() }
        try await line("שלום", engine: engine, audio: audio, pipeline: pipeline, count: 1)
        let earlier = try pipeline.segment(at: 0)
        pipeline.startNewConversation()

        let print = pipeline.nameSpeaker(of: earlier, name: "Moshe")

        #expect(print == nil)
        #expect(!pipeline.speakerClusters.contains { $0.name == "Moshe" })
        #expect(pipeline.displayName(for: earlier) == "Dana")
    }

    @Test("a new name on a line that opened after its voice was heard still gets that voice")
    func newNameOnLineHeardBeforeItOpenedKeepsTheVoice() async throws {
        let (pipeline, engine, audio) = await listening()
        defer { pipeline.stop() }
        let heardBefore = pipeline.speakerClusters.first { $0.name == "Dana" }?.sampleCount ?? 0
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { (pipeline.speakerClusters.first { $0.name == "Dana" }?.sampleCount ?? 0) > heardBefore })
        engine.emit(token(UUID(), "שלום", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(await eventually { pipeline.segments[safe: 0]?.speakerClusterID != nil })

        let print = pipeline.nameSpeaker(of: try pipeline.segment(at: 0), name: "Moshe")

        #expect(print == [1, 0, 0])
        #expect(pipeline.speakerClusters.contains { $0.name == "Moshe" })
    }

    @Test("a short line that opened and finished while its voice was still being read gets that voice and can be named", .timeLimit(.minutes(1)))
    func lineOpenedWhileTheVoiceWasBeingReadGetsTheVoice() async throws {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: embedder, recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { embedder.callsStarted == 1 })
        engine.emit(token(UUID(), "שלום", final: true))
        #expect(await eventually { pipeline.segments.count == 1 && pipeline.segments[safe: 0]?.isCommitted == true })
        #expect(pipeline.segments[safe: 0]?.speakerClusterID == nil)

        embedder.release()
        #expect(await eventually { pipeline.segments[safe: 0]?.speakerClusterID != nil })
        let print = pipeline.nameSpeaker(of: try pipeline.segment(at: 0), name: "Moshe")

        #expect(print == [1, 0, 0])
        #expect(pipeline.displayName(for: try pipeline.segment(at: 0)) == "Moshe")
        embedder.expectNoHoldTimedOut()
    }

    @Test("a short interjection that never opened a line does not name the next speaker's line", .timeLimit(.minutes(1)))
    func interjectionVoiceIsNotGivenToTheNextSpeakersLine() async throws {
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
        #expect(await eventually { embedder.callsStarted == 3 && pipeline.segments[safe: 0]?.speakerClusterID != nil })

        let print = pipeline.nameSpeaker(of: try pipeline.segment(at: 0), name: "Dana")

        #expect(print == [0, 1, 0])
        embedder.expectNoHoldTimedOut()
    }

    @Test("a voice an open line claimed is not passed on to the next line")
    func openLineKeepsItsOwnVoice() async throws {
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
        #expect(await eventually { pipeline.segments[safe: 0]?.speakerClusterID != nil })
        let first = pipeline.segments[safe: 0]?.speakerClusterID

        engine.emit(token(UUID(), "מה נשמע"))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(first != nil)
        #expect(pipeline.segments[safe: 1]?.speakerClusterID == nil)
        embedder.expectNoHoldTimedOut()
    }

    @Test("a voice given to a line that opened while it was being read is not also kept for the next line", .timeLimit(.minutes(1)))
    func claimedVoiceIsNotPassedOnStale() async throws {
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
        #expect(await eventually { pipeline.segments.count == 1 && pipeline.segments[safe: 0]?.isCommitted == true })
        embedder.release()
        #expect(await eventually { pipeline.segments[safe: 0]?.speakerClusterID != nil })
        #expect(pipeline.speakerClusters.count == 2)

        engine.emit(token(UUID(), "מה נשמע"))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments[safe: 1]?.speakerClusterID == nil)
        embedder.expectNoHoldTimedOut()
    }

    @Test("a line from before a quiet break can still be named")
    func lineFromAnEarlierConversationCanBeNamed() async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        try await line("שלום", engine: engine, audio: audio, pipeline: pipeline, count: 1)
        let earlier = try pipeline.segment(at: 0)
        pipeline.startNewConversation()

        let print = pipeline.nameSpeaker(of: earlier, name: "Cohen")

        #expect(print == [1, 0, 0])
        #expect(pipeline.displayName(for: earlier) == "Cohen")
    }

    @Test("fixing a spelling on a named voice's line still renames that voice everywhere")
    func spellingFixRenamesTheVoice() async throws {
        let (pipeline, engine, audio) = await listening()
        defer { pipeline.stop() }
        try await line("שלום", engine: engine, audio: audio, pipeline: pipeline, count: 1)

        pipeline.nameSpeaker(of: try pipeline.segment(at: 0), name: "Dane")
        try await line("מה נשמע", engine: engine, audio: audio, pipeline: pipeline, count: 2)

        #expect(pipeline.displayName(for: try pipeline.segment(at: 0)) == "Dane")
        #expect(pipeline.displayName(for: try pipeline.segment(at: 1)) == "Dane")
        #expect(!pipeline.speakerClusters.contains { $0.name == "Dana" })
    }

    @Test("a name one letter away, given to this line only, moves the line and leaves the voice its name")
    func nearNameForThisLineOnlyMovesTheLine() async throws {
        let (pipeline, engine, audio) = await listening()
        defer { pipeline.stop() }
        try await line("שלום", engine: engine, audio: audio, pipeline: pipeline, count: 1)
        #expect(pipeline.isRespelling("Dane", ofLine: try pipeline.segment(at: 0)))

        let print = pipeline.nameSpeaker(of: try pipeline.segment(at: 0), name: "Dane", onlyThisLine: true)
        try await line("מה נשמע", engine: engine, audio: audio, pipeline: pipeline, count: 2)

        #expect(print == [1, 0, 0])
        #expect(pipeline.displayName(for: try pipeline.segment(at: 0)) == "Dane")
        #expect(pipeline.displayName(for: try pipeline.segment(at: 1)) == "Dana")
        #expect(pipeline.speakerClusters.filter { $0.name == "Dana" }.count == 1)
    }
}

@Suite("CaptionPipeline speaker detection ignores silence")
@MainActor
struct CaptionPipelineSilenceSpeakerTests {
    @Test("silence and faint noise never open a speaker or label a line")
    func silenceOpensNothing() async throws {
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
    func shortReplyGetsRecentSpeaker() async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        let voice = try #require(pipeline.speakerClusters[safe: 0]).id

        let id = UUID()
        engine.emit(token(id, "כן", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.first?.speakerClusterID == voice)
    }

    @Test("a short reply after someone else's line does not take that person's voice")
    func shortReplyAfterAnotherLineStaysUnnamed() async throws {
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
    func splitTurnKeepsNoVoice() async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 1 })
        let voice = try #require(pipeline.speakerClusters[safe: 0]).id

        engine.emit(token(UUID(), "מה שלומך?", final: true))
        var reply = token(UUID(), "טוב, תודה", final: true)
        reply.startsNewSpeakerTurn = true
        engine.emit(reply)
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.first?.speakerClusterID == voice)
        #expect(pipeline.segments.last?.speakerClusterID == nil)
    }

    @Test("an old voice is not pinned on a line that starts much later")
    func staleVoiceNotUsed() async throws {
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

@Suite("CaptionPipeline broken voice prints")
@MainActor
struct CaptionPipelineNaNEmbeddingTests {
    @Test("a voice print full of NaNs is skipped instead of opening a phantom speaker")
    func nanSkipped() async throws {
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in FakeEngine() }, embedder: NaNEmbedder(), recovery: .disabled, audioWatchdog: .disabled)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        audio.push([Float](repeating: 0.5, count: 48_000))
        #expect(await eventually { pipeline.stats.audioChunksReceived == 1 && !pipeline.isReadingVoice })
        #expect(pipeline.speakerClusters.isEmpty)
    }

    @Test("damaged audio from the microphone is counted for the diagnostics report")
    func glitchedAudioCounted() async throws {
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
