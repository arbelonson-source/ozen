import Testing
@testable import OzenKit

@Suite("Choosing Sounds only during a call")
@MainActor
struct SoundsOnlyCallChoiceTests {
    @Test("A tap during caption loading waits for the call to end unless Stop cancels it",
          .timeLimit(.minutes(1)), arguments: [false, true])
    func whileLoading(stopDuringCall: Bool) async {
        let audio = FakeAudioCapturer()
        audio.requiresPreparedSession = true
        let gate = PrepareGate()
        let engine = FakeEngine(availability: .unavailable(.modelLoadFailed, "Load failed"))
        engine.prepareGate = gate
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder(),
            soundDetector: FakeSoundDetector(), recovery: .disabled, audioWatchdog: .disabled
        )
        defer { pipeline.stop() }

        let starting = Task { await pipeline.start(settings: .default) }
        guard await eventually(within: .seconds(10), { engine.heldPrepares == 1 }) else {
            await gate.open()
            await starting.value
            Issue.record("Caption loading did not reach the gate")
            return
        }
        pipeline.systemInterruptionChanged(active: true)
        let beforeTap = audio.calls.count
        await pipeline.listenForSoundsOnly()
        #expect(pipeline.soundsOnlyWaitsForCall)
        #expect(pipeline.soundsOnlyChoiceToSave(handedOver: false) == nil)
        #expect(!pipeline.isListeningForSoundsOnly)
        if stopDuringCall { pipeline.stop() }

        await gate.open()
        await starting.value
        #expect(pipeline.soundsOnlyWaitsForCall == !stopDuringCall)
        #expect(pipeline.soundsOnlyStarts == 0)
        #expect(!audio.calls.dropFirst(beforeTap).contains("startCapture"))
        #expect(!audio.isCapturing)

        pipeline.systemInterruptionChanged(active: false)
        if stopDuringCall {
            #expect(!(await eventually(within: .milliseconds(500)) {
                audio.calls.dropFirst(beforeTap).contains("startCapture")
            }))
            #expect(!pipeline.isListeningForSoundsOnly)
            #expect(pipeline.soundsOnlyStarts == 0)
        } else {
            #expect(await eventually(within: .seconds(10)) { pipeline.isListeningForSoundsOnly })
            #expect(pipeline.soundsOnlyStarts == 1)
        }
        #expect(!pipeline.soundsOnlyWaitsForCall)
        #expect(pipeline.soundsOnlyChoiceToSave(handedOver: false) == !stopDuringCall)
        #expect(pipeline.soundsOnlyChosen == !stopDuringCall)
        #expect(audio.isCapturing == !stopDuringCall)
        #expect(pipeline.phase == .idle)
        #expect(engine.streamsStarted == 0)
    }
}
