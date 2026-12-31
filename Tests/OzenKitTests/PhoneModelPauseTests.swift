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

    @Test("Deleting a reader while a buffered final awaits its voice check keeps only the next guest", arguments: [false, true])
    func deleteAfterBufferedFinal(revealFirst: Bool) async throws {
        let audio = FakeAudioCapturer()
        let current = FakeEngine()
        let replacement = FakeEngine()
        let preparation = PrepareGate()
        replacement.prepareGate = preparation
        replacement.reportsSpeechPositions = true
        let voices = GatedEmbedder()
        let clock = TestClock()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { $0.whisperModelVariant == "replacement" ? replacement : current },
            embedder: voices, recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        settings.keywordAlerts = [KeywordAlert(phrase: "Meet")]
        var shown = Set<UUID>()
        var alerts: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in shown.formUnion(pipeline?.segments.map(\.id) ?? []) }
        pipeline.onKeywordHits = { _, line in alerts.append(line.id) }
        await pipeline.start(settings: settings)
        settings.whisperModelVariant = "replacement"
        let switching = Task { await pipeline.restart(settings: settings) }
        defer {
            switching.cancel()
            pipeline.stop()
            for _ in 0..<4 { voices.release() }
            voices.expectNoHoldTimedOut()
        }
        #expect(await eventually { replacement.heldPrepares == 1 && audio.isCapturing })
        for _ in 0..<2 { audio.push(Array(repeating: 0.5, count: 24_000)) }
        #expect(await eventually { pipeline.recentAudioSamples.count == 48_000 })
        if revealFirst {
            var visible = settings.speakerProfiles
            visible[0].hidden = false
            pipeline.setSpeakerProfiles(visible)
        }
        await preparation.open()
        try #require(await eventually {
            pipeline.phase == .listening && replacement.samplesSeen.count == 48_000 && voices.callsStarted == 1
        })
        let reader = UUID(), guest = UUID()
        let before = pipeline.stats.tokensReceived
        replacement.emit(TranscriptToken(
            utteranceID: reader, text: "Meet by the door", isFinal: true, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: 48_000
        ))
        try #require(await eventually { pipeline.stats.tokensReceived == before + 1 && pipeline.isReadingVoice })
        // A settled final can enter this snapshot only if its voice check is still pending.
        try #require(!pipeline.historyExcludedIDs.contains(reader))
        pipeline.excludePendingFromHistory()
        try #require(pipeline.historyExcludedIDs.contains(reader))
        try #require(shown.isEmpty && alerts.isEmpty && pipeline.segments.isEmpty)
        pipeline.setSpeakerProfiles([])
        #expect(shown.isEmpty && alerts.isEmpty && pipeline.segments.isEmpty)
        #expect(pipeline.committedLineCount == 0)

        for _ in 0..<4 { voices.release() }
        for _ in 0..<2 { audio.push(Array(repeating: -0.5, count: 24_000)) }
        try #require(await eventually { replacement.samplesSeen.count == 96_000 && !pipeline.isReadingVoice })
        replacement.emit(TranscriptToken(
            utteranceID: guest, text: "Meet after lunch", isFinal: true, timestamp: clock.now,
            speechStartSample: 48_000, speechEndSample: 96_000
        ))
        try #require(await eventually { pipeline.stats.tokensReceived == before + 2 })
        clock.advance(HiddenVoice.longestWait + 0.1)
        pipeline.commitStaleSegments()
        pipeline.stop()
        #expect(shown == [guest])
        #expect(pipeline.segments.map(\.id) == [guest])
        #expect(pipeline.committedLineCount == 1)
        #expect(alerts == [guest])
        #expect(pipeline.keywordHits.map(\.segmentID) == [guest])
    }

    @Test("A late speaker split respects the deleted reader's audio boundary", arguments: [false, true])
    func splitAfterReaderDeletion(afterBoundary: Bool) async throws {
        let audio = FakeAudioCapturer()
        let current = FakeEngine()
        let replacement = FakeEngine()
        let preparation = PrepareGate()
        replacement.prepareGate = preparation
        replacement.reportsSpeechPositions = true
        let voices = GatedEmbedder(embeddingLength: 3)
        let clock = TestClock()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { $0.whisperModelVariant == "replacement" ? replacement : current },
            embedder: voices, recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        let reader = SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)
        var settings = AppSettings.default
        settings.engine = .whisperKit
        settings.speakerProfiles = [reader]
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        var shown = Set<String>()
        var alerts: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in shown.formUnion(pipeline?.segments.map(\.text) ?? []) }
        pipeline.onKeywordHits = { _, line in alerts.append(line.id) }
        pipeline.enroll(profile: reader)
        await pipeline.start(settings: settings)
        settings.whisperModelVariant = "replacement"
        let switching = Task { await pipeline.restart(settings: settings) }
        defer {
            switching.cancel()
            pipeline.stop()
            for _ in 0..<6 { voices.release() }
            voices.expectNoHoldTimedOut()
        }
        func push(_ sample: Float) {
            for _ in 0..<2 { audio.push(Array(repeating: sample, count: 24_000)) }
        }
        let start = afterBoundary ? 48_000 : 0
        #expect(await eventually { replacement.heldPrepares == 1 && audio.isCapturing })
        if afterBoundary {
            push(0)
        } else {
            push(-0.5)
            push(0.5)
        }
        let buffered = afterBoundary ? 48_000 : 96_000
        #expect(await eventually { pipeline.recentAudioSamples.count == buffered })
        await preparation.open()
        try #require(await eventually { pipeline.phase == .listening && replacement.samplesSeen.count == buffered })
        if afterBoundary {
            try #require(await eventually { pipeline.stats.audioChunksReceived == 2 })
            pipeline.setSpeakerProfiles([])
            push(-0.5)
            push(0.5)
        }
        let id = UUID()
        let question = "are you coming tonight"
        let reply = "yes I will bring Dana tomorrow"
        @MainActor func say(_ text: String, through end: Int, final: Bool = false) async throws {
            let before = pipeline.stats.tokensReceived
            replacement.emit(TranscriptToken(
                utteranceID: id, text: text, isFinal: final, timestamp: clock.now,
                speechStartSample: start, speechEndSample: start + end
            ))
            try #require(await eventually { pipeline.stats.tokensReceived == before + 1 })
        }
        try #require(await eventually { voices.callsStarted == 1 && replacement.samplesSeen.count == start + 96_000 })
        try await say(question, through: 48_000)
        voices.release()
        voices.release()
        try #require(await eventually { voices.callsStarted == 3 })
        clock.advance(HiddenVoice.longestWait)
        pipeline.commitStaleSegments()
        try #require(pipeline.segments.map(\.text) == [question])
        try #require(pipeline.segments.first?.isCommitted == false)
        try await say(question + " yes I will", through: 72_000)
        voices.release()
        try #require(await eventually { voices.callsStarted == 4 })
        try await say(question + " " + reply, through: 96_000)
        if !afterBoundary {
            try #require(shown == [question] && alerts.isEmpty)
            pipeline.setSpeakerProfiles([])
            try #require(pipeline.segments.map(\.text) == [question] && alerts.isEmpty)
        }
        voices.release()
        try #require(await eventually { !pipeline.isReadingVoice })
        if afterBoundary {
            try #require(pipeline.segments.map(\.text) == [question, reply])
            let tail = try #require(pipeline.segments.last?.id)
            #expect(tail != id)
            try await say(question + " " + reply, through: 96_000, final: true)
            pipeline.stop()
            #expect(pipeline.segments.map(\.id) == [id, tail])
            #expect(pipeline.keywordHits.map(\.segmentID) == [tail])
            #expect(alerts.count == 1)
            return
        }
        #expect(shown == [question])
        #expect(alerts.isEmpty && pipeline.keywordHits.isEmpty)
        let guest = UUID()
        let fresh = "Dana is waiting outside"
        push(-0.5)
        voices.release()
        voices.release()
        try #require(await eventually { voices.callsStarted == 6 && !pipeline.isReadingVoice })
        replacement.emit(TranscriptToken(
            utteranceID: guest, text: fresh, isFinal: true, timestamp: clock.now,
            speechStartSample: 96_000, speechEndSample: 144_000
        ))
        try #require(await eventually { pipeline.segments.last?.id == guest })
        pipeline.stop()
        #expect(shown == [question, fresh])
        #expect(pipeline.segments.map(\.id) == [id, guest])
        #expect(pipeline.segments.map(\.text) == [question, fresh])
        #expect(pipeline.segments.allSatisfy { $0.isSettled })
        #expect(pipeline.committedLineCount == 2)
        #expect(alerts == [guest])
        #expect(pipeline.keywordHits.map(\.segmentID) == [guest])
    }

    enum ReaderChange: CaseIterable { case hidden, reveal, revealAfterStart, deleteAfterReveal, deleteAfterChecks, deleteAfterStart }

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
        let deletesRevealed = change == .deleteAfterReveal || change == .deleteAfterChecks
        var profiles = settings.speakerProfiles
        if !late {
            if !deletesRevealed {
                speak(-0.5)
                #expect(await eventually { pipeline.recentAudioSamples.count == 96_000 })
            }
            if change != .hidden {
                profiles[0].hidden = false
                pipeline.setSpeakerProfiles(profiles)
            }
            if deletesRevealed { speak(-0.5) }
            speak(0.5)
            #expect(await eventually { pipeline.recentAudioSamples.count == 144_000 })
        }
        await gate.open()
        try #require(await eventually { pipeline.phase == .listening && replacement.samplesSeen.count >= 48_000 })
        if change == .deleteAfterChecks {
            try #require(await eventually { pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } >= 6 && !pipeline.isReadingVoice })
        }
        if late || deletesRevealed {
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
