import Foundation
import Testing
@testable import OzenKit

@Suite("Sound alerts only: a microphone permission found off after a call")
@MainActor
struct SoundsOnlyPermissionReasonTests {
    private func makePipeline(audio: FakeAudioCapturer) -> CaptionPipeline {
        CaptionPipeline(
            audio: audio,
            engineFactory: { FakeEngine(kind: $0.engine) },
            embedder: FakeEmbedder(),
            soundDetector: FakeSoundDetector(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
    }

    private func stopCause(of pipeline: CaptionPipeline) -> StoppedCaptionsNotice.Cause? {
        StoppedCaptionsNotice.cause(
            phase: pipeline.phase,
            retryScheduled: pipeline.isRecoveringByItself,
            systemInterrupted: false,
            interruptedByCall: false,
            callEndedDuringInterruption: false,
            soundsOnlyChosen: pipeline.soundsOnlyShown,
            soundsOnlyStopped: pipeline.soundsOnlyStoppedByItself
        )
    }

    private func endCallWithPermissionOff(_ pipeline: CaptionPipeline, _ audio: FakeAudioCapturer) async {
        audio.startError = NSError(domain: "FakeAudio", code: 3)
        audio.permissionAnswer = .denied
        pipeline.systemInterruptionChanged(active: false)
        #expect(await eventually { pipeline.soundsOnlyStoppedByItself || pipeline.phase.failure != nil })
    }

    @Test("the away notice asks for the microphone permission, not for sound alerts to be turned on again", .timeLimit(.minutes(1)), arguments: [false, true])
    func permissionIsNamed(askedDuringCall: Bool) async {
        let audio = FakeAudioCapturer()
        let pipeline = makePipeline(audio: audio)
        defer { pipeline.stop() }
        pipeline.soundsOnlyRetryWait = { _ in }
        if !askedDuringCall { await pipeline.listenForSoundsOnly() }
        pipeline.systemInterruptionChanged(active: true)
        if askedDuringCall { await pipeline.listenForSoundsOnly() }

        await endCallWithPermissionOff(pipeline, audio)

        #expect(!pipeline.soundsOnlyStoppedByItself)
        #expect(!pipeline.soundsOnlyChosen && !pipeline.isListeningForSoundsOnly)
        #expect(pipeline.phase.failure?.kind == .microphonePermissionDenied)
        let cause = stopCause(of: pipeline)
        #expect(cause.map(StoppedCaptionsNotice.action(for:)) == .allowMicrophone)
        let content = Localization.$override.withValue(.english) { cause.map(StoppedCaptionsNotice.content(for:)) }
        #expect(content?.title == "Sound alerts stopped")
        #expect(content?.body == "Ozen doesn’t have permission to listen. Open the app to fix it.")
    }

    @Test("once the permission is back, a microphone that then stops for good is told as that", .timeLimit(.minutes(1)))
    func laterStopIsTheMicrophone() async {
        let audio = FakeAudioCapturer()
        let pipeline = makePipeline(audio: audio)
        defer { pipeline.stop() }
        pipeline.soundsOnlyRetryWait = { _ in }
        await pipeline.listenForSoundsOnly()
        pipeline.systemInterruptionChanged(active: true)
        await endCallWithPermissionOff(pipeline, audio)

        audio.startError = nil
        audio.permissionAnswer = .granted
        await pipeline.retry()
        #expect(pipeline.isListeningForSoundsOnly)
        #expect(stopCause(of: pipeline) == nil)

        for _ in 0...CaptionPipeline.soundsOnlyRetrySeconds.count {
            #expect(await eventually { pipeline.isListeningForSoundsOnly || pipeline.soundsOnlyStoppedByItself })
            audio.onCaptureLost?()
        }
        #expect(await eventually { pipeline.soundsOnlyStoppedByItself })
        #expect(pipeline.phase.failure == nil)
        #expect(stopCause(of: pipeline) == .soundAlertsStopped)
    }
}
