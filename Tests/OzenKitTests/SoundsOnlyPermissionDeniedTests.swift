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
}
