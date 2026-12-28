import Foundation
import Testing
@testable import OzenKit

@MainActor
struct PhoneModelPauseTests {
    @Test("Deleting the reader discards unclassified audio but keeps speech after deletion")
    func deleteDuringLoad() async throws {
        let audio = FakeAudioCapturer()
        let current = FakeEngine()
        let replacement = FakeEngine()
        let gate = PrepareGate()
        replacement.prepareGate = gate
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { $0.whisperModelVariant == "replacement" ? replacement : current },
            embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled
        )
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        await pipeline.start(settings: settings)
        settings.whisperModelVariant = "replacement"
        let switching = Task { await pipeline.restart(settings: settings) }
        defer {
            switching.cancel()
            pipeline.stop()
        }
        #expect(await eventually { replacement.heldPrepares == 1 && audio.isCapturing })
        audio.push(Array(repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.recentAudioSamples.count == 24_000 })
        pipeline.setSpeakerProfiles([])
        audio.push(Array(repeating: -0.5, count: 24_000))
        #expect(await eventually { pipeline.recentAudioSamples.count == 48_000 })
        await gate.open()
        try #require(await eventually { pipeline.phase == .listening && replacement.samplesSeen.count >= 24_000 })
        #expect(pipeline.activeSettings?.speakerProfiles.isEmpty == true)
        #expect(replacement.samplesSeen.count == 24_000)
        #expect(replacement.samplesSeen.allSatisfy { $0 == -0.5 })
    }

    @Test("Picking the running model again leaves unfinished speech on the same stream", arguments: [true, false])
    func undoWhileWaiting(finalQueued: Bool) async throws {
        let audio = FakeAudioCapturer()
        let current = FakeEngine()
        let replacement = FakeEngine()
        let waits = ManualTicks()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { $0.whisperModelVariant == "replacement" ? replacement : current },
            embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled
        )
        pipeline.switchBackSleep = { await waits.sleep($0) }
        defer { pipeline.stop() }
        var original = AppSettings.default
        original.engine = .whisperKit
        await pipeline.start(settings: original)
        try #require(current.streamsStarted == 1)
        if finalQueued { current.countFinalWithoutDelivering() } else { current.hasUndecodedSpeech = true }
        var next = original
        next.whisperModelVariant = "replacement"
        let switching = Task { await pipeline.restart(settings: next) }
        defer { switching.cancel() }
        try #require(await eventually { waits.sleepers == 1 })

        original.handPickedWhisperVariant = original.whisperModelVariant
        await pipeline.restart(settings: original)
        waits.releaseOldest()
        await switching.value
        #expect(current.streamsStarted == 1)
        #expect(replacement.prepareCount == 0)
        #expect(!audio.calls.contains("stopCapture"))
        #expect(current.finalsYielded == (finalQueued ? 1 : 0))
        current.hasUndecodedSpeech = false
        current.emit(token(UUID(), "Meet at noon", final: true), counted: !finalQueued)
        #expect(await eventually { pipeline.segments.map(\.text) == ["Meet at noon"] })
        await pipeline.restart(settings: original)
        #expect(current.streamsStarted == 2)
    }

    @Test("A model change waits for a pause, respects Stop, and filters speech heard while loading", arguments: [true, false])
    func switchAtPause(stop: Bool) async throws {
        let audio = FakeAudioCapturer()
        let current = FakeEngine()
        let ready = FakeEngine()
        let clock = TestClock()
        let waits = ManualTicks()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { $0.whisperModelVariant == "small" ? ready : current },
            embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        pipeline.switchBackSleep = { await waits.sleep($0) }
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.whisperModelVariant = "base"
        let hidden = SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)
        var shown: [String] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.append(contentsOf: pipeline?.segments.map(\.text) ?? [])
        }
        ready.duringPrepare = {
            #expect(audio.isCapturing)
            for _ in 0..<2 { audio.push(Array(repeating: 0.5, count: 24_000)) }
        }
        await pipeline.start(settings: settings)
        let id = UUID()
        pipeline.handle(token: token(id, "Meet", at: clock.now))
        try #require(pipeline.segments.map(\.text) == ["Meet"])
        settings.whisperModelVariant = "small"
        let switching = Task { await pipeline.restart(settings: settings) }
        defer { switching.cancel() }
        try #require(await eventually { waits.sleepers == 1 || ready.prepareCount > 0 })
        try #require(ready.prepareCount == 0)
        #expect(audio.isCapturing)
        if stop {
            pipeline.stop()
            waits.releaseOldest()
            await switching.value
            #expect(ready.prepareCount == 0)
            #expect(!audio.isCapturing)
            return
        }
        pipeline.handle(token: token(id, "Meet at noon", final: true, at: clock.now))
        pipeline.setSpeakerProfiles([hidden])
        clock.advance(1)
        waits.releaseOldest()
        try #require(await eventually { ready.prepareCount == 1 && pipeline.phase == .listening })
        #expect(pipeline.activeSettings?.speakerProfiles == [hidden])
        #expect(pipeline.segments.map(\.text) == ["Meet at noon"])
        try #require(await eventually { ready.samplesSeen.count == 48_000 })
        try #require(await eventually { pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } >= 2 })
        pipeline.handle(token: TranscriptToken(
            utteranceID: UUID(), text: "Private words", isFinal: true, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: 48_000
        ))
        pipeline.stop()
        #expect(!shown.contains("Private words"))
        #expect(pipeline.segments.map(\.text) == ["Meet at noon"])
    }

    enum ReaderChange: CaseIterable { case hidden, reveal, revealAfterStart, deleteAfterReveal, deleteAfterStart }

    @Test("Edits through the first late caption keep buffered reader speech private", arguments: ReaderChange.allCases)
    func revealWhilePreparing(change: ReaderChange) async throws {
        let audio = FakeAudioCapturer()
        let current = FakeEngine()
        let replacement = FakeEngine()
        let gate = PrepareGate()
        replacement.prepareGate = gate
        replacement.reportsSpeechPositions = true
        let clock = TestClock()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { $0.whisperModelVariant == "replacement" ? replacement : current },
            embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        settings.keywordAlerts = [KeywordAlert(phrase: "Meet")]
        var shown = Set<UUID>()
        var alerts: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.formUnion(pipeline?.segments.map(\.id) ?? [])
        }
        pipeline.onKeywordHits = { _, line in alerts.append(line.id) }
        await pipeline.start(settings: settings)
        settings.whisperModelVariant = "replacement"
        let switching = Task { await pipeline.restart(settings: settings) }
        defer { switching.cancel() }
        #expect(await eventually { replacement.heldPrepares == 1 && audio.isCapturing })
        func speak(_ sample: Float) {
            for _ in 0..<2 { audio.push(Array(repeating: sample, count: 24_000)) }
        }
        speak(0.5)
        #expect(await eventually { pipeline.recentAudioSamples.count == 48_000 })
        let late = change == .revealAfterStart || change == .deleteAfterStart
        var profiles = settings.speakerProfiles
        if !late {
            if change != .deleteAfterReveal {
                speak(-0.5)
                #expect(await eventually { pipeline.recentAudioSamples.count == 96_000 })
            }
            if change != .hidden {
                profiles[0].hidden = false
                pipeline.setSpeakerProfiles(profiles)
            }
            if change == .deleteAfterReveal { speak(-0.5) }
            speak(0.5)
            #expect(await eventually { pipeline.recentAudioSamples.count == 144_000 })
        }
        await gate.open()
        try #require(await eventually { pipeline.phase == .listening && replacement.samplesSeen.count >= 48_000 })
        if late || change == .deleteAfterReveal {
            if change == .revealAfterStart { profiles[0].hidden = false } else { profiles = [] }
            pipeline.setSpeakerProfiles(profiles)
        }
        if late {
            speak(-0.5)
            speak(0.5)
        }
        try #require(await eventually { replacement.samplesSeen.count == 144_000 })
        #expect(pipeline.activeSettings?.speakerProfiles == profiles)
        try #require(await eventually { pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } >= 6 })

        let ids = [UUID(), UUID(), UUID()]
        let lines = ["Meet by the door", "Meet after lunch", "Meet at the station"]
        for index in lines.indices {
            replacement.emit(TranscriptToken(
                utteranceID: ids[index], text: lines[index], isFinal: true, timestamp: clock.now,
                speechStartSample: index * 48_000, speechEndSample: (index + 1) * 48_000
            ))
        }
        try #require(await eventually { pipeline.stats.tokensReceived == lines.count })
        clock.advance(5)
        pipeline.commitStaleSegments()
        pipeline.stop()
        let expected = change == .hidden ? [ids[1]] : [ids[1], ids[2]]
        #expect(shown == Set(expected))
        #expect(pipeline.segments.map(\.id) == expected)
        #expect(pipeline.committedLineCount == expected.count)
        #expect(alerts == expected)
        #expect(pipeline.keywordHits.map(\.segmentID) == expected)
    }

    @Test("Enrolling a voice during a switch resumes the chosen model unless stopped", arguments: [true, false])
    func enrollWhileWaiting(stop: Bool) async throws {
        let audio = FakeAudioCapturer()
        let current = FakeEngine()
        let replacement = FakeEngine()
        let waits = ManualTicks()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { $0.whisperModelVariant == "small" ? replacement : current },
            embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled
        )
        pipeline.switchBackSleep = { await waits.sleep($0) }
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.whisperModelVariant = "base"
        await pipeline.start(settings: settings)
        current.hasUndecodedSpeech = true
        settings.whisperModelVariant = "small"
        let switching = Task { await pipeline.restart(settings: settings) }
        defer { switching.cancel() }
        try #require(await eventually { waits.sleepers == 1 })
        let recording = Task { await pipeline.captureEnrollmentSamples(seconds: 0.5) }
        defer { recording.cancel() }
        try #require(await eventually { pipeline.isRecordingVoice && audio.isCapturing })
        waits.releaseOldest()
        await switching.value
        #expect(replacement.prepareCount == 0)
        if stop {
            pipeline.stop()
        } else {
            audio.push(Array(repeating: 0.5, count: 8_000))
        }
        _ = await recording.value
        #expect(pipeline.phase == (stop ? .idle : .listening))
        #expect(replacement.prepareCount == (stop ? 0 : 1))
        if !stop { #expect(pipeline.activeSettings?.whisperModelVariant == "small") }
    }

    @Test("A stopped or lost microphone stays released throughout a model change", arguments: [true, false], [true, false])
    func interruptionDuringModelChange(stop: Bool, duringPrepare: Bool) async throws {
        let audio = FakeAudioCapturer()
        let current = FakeEngine()
        let ready = FakeEngine()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { $0.whisperModelVariant == "small" ? ready : current },
            embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.whisperModelVariant = "base"
        await pipeline.start(settings: settings)
        try #require(pipeline.phase == .listening)

        let interrupt: @MainActor () -> Void = { [weak pipeline] in
            #expect(audio.isCapturing)
            if stop {
                pipeline?.stop()
            } else {
                audio.onCaptureLost?()
            }
        }
        if duringPrepare {
            ready.duringPrepare = interrupt
        } else {
            ready.duringPhoneModelCheck = interrupt
        }
        settings.whisperModelVariant = "small"
        await pipeline.restart(settings: settings)
        #expect(ready.prepareCount == 1)
        #expect(ready.streamsStarted == 0)
        #expect(!audio.isCapturing)
        if stop {
            #expect(pipeline.phase == .idle)
            ready.duringPrepare = nil
            ready.duringPhoneModelCheck = nil
            await pipeline.start(settings: settings)
            #expect(pipeline.phase == .listening)
        } else {
            #expect(pipeline.phase.failure?.kind == .audioSessionFailed)
        }
    }
}
