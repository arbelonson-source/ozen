import Testing
@testable import OzenKit

@MainActor
@Suite("Sounds only during file transcription and voice recording")
struct SoundsOnlyRecordingTests {
    @Test("Choosing sounds kept for a recording keeps the same microphone and cancels the waiting start")
    func chooseKeptSounds() async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(
            engines: [.whisperKit: engine], soundDetector: FakeSoundDetector()
        )
        defer { pipeline.stop() }
        pipeline.beginRecordingTranscription()
        await pipeline.start(settings: .default)
        await pipeline.listenForSoundsOnly(forRecording: true)
        try #require(pipeline.isListeningForSoundsOnly && pipeline.soundsOnlyStarts == 0)
        let before = audio.calls
        await pipeline.listenForSoundsOnly()
        #expect(audio.calls == before)
        #expect(pipeline.soundsOnlyStarts == 1 && audio.isCapturing)
        pipeline.endRecordingTranscription()
        #expect(!(await eventually(within: .milliseconds(500)) {
            !pipeline.isListeningForSoundsOnly || engine.prepareCount > 0
        }))
    }

    enum FileCase: CaseIterable, Sendable {
        case heldStart, queuedStart, newerStart, temporaryAlerts
    }

    @Test("Only a newer manual Sounds only choice supersedes a caption start held for a file",
          .timeLimit(.minutes(2)), arguments: FileCase.allCases)
    func fileTranscription(_ order: FileCase) async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(
            engines: [.whisperKit: engine], soundDetector: FakeSoundDetector()
        )
        defer { pipeline.stop() }
        pipeline.beginRecordingTranscription()
        await pipeline.start(settings: .default)
        #expect(pipeline.phase == .idle && engine.prepareCount == 0)

        if order == .queuedStart { pipeline.endRecordingTranscription() }
        await pipeline.listenForSoundsOnly(forRecording: order == .temporaryAlerts)
        #expect(pipeline.isListeningForSoundsOnly && audio.isCapturing)
        #expect(pipeline.soundsOnlyStarts == (order == .temporaryAlerts ? 0 : 1))
        if order == .newerStart {
            var later = AppSettings.default
            later.preferredInputUID = "builtin"
            await pipeline.start(settings: later)
        }
        if order != .queuedStart {
            #expect(pipeline.isTranscribingRecording)
            #expect(engine.prepareCount == 0 && pipeline.isListeningForSoundsOnly)
            pipeline.endRecordingTranscription()
        }
        #expect(!pipeline.isTranscribingRecording)

        switch order {
        case .heldStart, .queuedStart:
            #expect(!(await eventually(within: .milliseconds(500)) {
                !pipeline.isListeningForSoundsOnly || engine.prepareCount > 0
            }))
            #expect(engine.prepareCount == 0 && pipeline.phase == .idle)
            #expect(pipeline.soundsOnlyChosen && pipeline.isListeningForSoundsOnly)
            #expect(pipeline.soundsOnlyStarts == 1 && audio.isCapturing)
        case .newerStart, .temporaryAlerts:
            #expect(await eventually { pipeline.phase == .listening })
            #expect(engine.prepareCount == 1)
            #expect(!pipeline.isListeningForSoundsOnly && audio.isCapturing)
            if order == .newerStart { #expect(audio.preparedFor == ["builtin"]) }
        }
    }

    @Test("Sound setup finishing during a voice sample waits for the full sample and honors Stop",
          .timeLimit(.minutes(2)), arguments: [false, true])
    func duringEnrollment(stop: Bool) async throws {
        let (pipeline, audio, _) = makePipeline(soundDetector: FakeSoundDetector())
        audio.requiresPreparedSession = true
        audio.holdPrepare = true
        let opening = Task { await pipeline.listenForSoundsOnly() }
        defer {
            audio.holdPrepare = false
            audio.releasePrepare()
            pipeline.stop()
        }
        try #require(await eventually { audio.isHoldingPrepare })
        audio.holdPrepare = false
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 0.5) }
        defer { recording.cancel() }
        try #require(await eventually { pipeline.isRecordingVoice && audio.isCapturing })
        let before = audio.calls.count
        audio.releasePrepare()
        await opening.value
        try #require(!audio.calls.dropFirst(before).contains("startCapture"))
        #expect(pipeline.isRecordingVoice && audio.isCapturing)
        #expect(!pipeline.isListeningForSoundsOnly && pipeline.soundsOnlyStarts == 0)

        audio.push([Float](repeating: 0.125, count: 8_000))
        if stop { pipeline.stop() }
        let samples = await recording.value
        #expect(samples.count == 8_000)
        #expect(samples.allSatisfy { $0 == 0.125 })
        #expect(!pipeline.isRecordingVoice)
        #expect(audio.endSessionWhileCapturing == 0)
        let starts = audio.calls.dropFirst(before).filter { $0 == "startCapture" }.count
        #expect(starts == (stop ? 0 : 1))
        #expect(pipeline.soundsOnlyStarts == (stop ? 0 : 1))
        #expect(pipeline.soundsOnlyChosen == !stop)
        #expect(pipeline.isListeningForSoundsOnly == !stop)
        #expect(audio.isCapturing == !stop)
    }
}
