import Testing
@testable import OzenKit

@MainActor
struct SoundsOnlyPreparationTests {
    private func make(_ audio: FakeAudioCapturer, _ engine: FakeEngine) -> CaptionPipeline {
        audio.requiresPreparedSession = true
        return CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder(),
            soundDetector: FakeSoundDetector(), recovery: .disabled, audioWatchdog: .disabled
        )
    }

    @Test("A late caption setup leaves the microphone chosen for sound alerts alone", .timeLimit(.minutes(2)))
    func staleCaptionSetup() async {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let pipeline = make(audio, engine)
        audio.holdPrepare = true
        let captions = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { audio.isHoldingPrepare })
        audio.holdPrepare = false
        await pipeline.listenForSoundsOnly()
        #expect(audio.isCapturing && pipeline.isListeningForSoundsOnly)
        let releases = audio.endSessionCalls
        audio.releasePrepare()
        await captions.value
        #expect(engine.streamsStarted == 0)
        #expect(pipeline.phase == .idle && pipeline.soundsOnlyChosen)
        #expect(pipeline.isListeningForSoundsOnly && audio.isCapturing)
        #expect(pipeline.soundsOnlyStarts == 1)
        #expect(audio.endSessionCalls == releases)
        #expect(audio.endSessionWhileCapturing == 0)
        pipeline.stop()
        #expect(!audio.isCapturing && !pipeline.soundsOnlyChosen)
        #expect(audio.endSessionCalls == releases + 1)
    }

    @Test("A call beginning during the switch to sound alerts delays capture unless stopped",
          .timeLimit(.minutes(2)), arguments: [false, true])
    func interruptedSoundsSetup(stop: Bool) async throws {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let gate = PrepareGate()
        engine.prepareGate = gate
        let pipeline = make(audio, engine)
        let captions = Task { await pipeline.start(settings: .default) }
        #expect(await eventually { engine.heldPrepares == 1 })
        audio.startError = TestError()
        audio.holdPrepare = true
        var returned = false
        let opening = Task { @MainActor in
            await pipeline.listenForSoundsOnly()
            returned = true
        }
        #expect(await eventually { audio.isHoldingPrepare || returned })
        let reachedSetup = audio.isHoldingPrepare
        if reachedSetup { pipeline.systemInterruptionChanged(active: true) }
        if stop || !reachedSetup { pipeline.stop() }
        let releases = audio.endSessionCalls
        let attempts = audio.calls.filter { $0 == "startCapture" }.count
        audio.startError = nil
        audio.holdPrepare = false
        audio.releasePrepare()
        await opening.value
        await gate.open()
        await captions.value
        defer { pipeline.stop() }
        try #require(reachedSetup, "The sounds-only tap returned before opening the microphone")
        #expect(audio.calls.filter { $0 == "startCapture" }.count == attempts)
        #expect(engine.streamsStarted == 0)
        #expect(!audio.isCapturing && !pipeline.isListeningForSoundsOnly)
        #expect(pipeline.soundsOnlyStarts == 0)
        if stop {
            #expect(audio.endSessionCalls == releases + 1)
            #expect(!pipeline.soundsOnlyWaitsForCall && !pipeline.soundsOnlyChosen)
        }
        pipeline.systemInterruptionChanged(active: false)
        if stop {
            #expect(!audio.isCapturing && !pipeline.isListeningForSoundsOnly)
            #expect(pipeline.soundsOnlyStarts == 0)
        } else {
            #expect(await eventually { pipeline.isListeningForSoundsOnly && pipeline.soundsOnlyStarts == 1 })
            #expect(audio.isCapturing && pipeline.soundsOnlyChosen)
            #expect(pipeline.phase == .idle)
        }
        #expect(audio.endSessionWhileCapturing == 0)
    }
}
