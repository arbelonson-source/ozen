import Foundation
import Testing
@testable import OzenKit

@Suite("Live captions with a saved reader")
@MainActor
struct HiddenVoiceLivePipelineTests {
    private let partial = "Meet me"
    private let finalText = "Meet me at the station"

    private func hearTwoWindows(_ sample: Float, audio: FakeAudioCapturer, pipeline: CaptionPipeline) async throws {
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        audio.push(Array(repeating: sample, count: 24_000))
        audio.push(Array(repeating: sample, count: 24_000))
        try #require(await eventually {
            pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 2
        })
    }

    private func timedFinal(_ id: UUID) -> TranscriptToken {
        TranscriptToken(
            utteranceID: id, text: finalText, isFinal: true, timestamp: 1_000,
            speechStartSample: 0, speechEndSample: 48_000
        )
    }

    @Test("A hidden reader never appears, whether the final arrives before or after identification", arguments: [true, false])
    func hiddenReader(finalFirst: Bool) async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        await pipeline.start(settings: settings)
        var shown: [[String]] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.append(pipeline?.segments.map(\.text) ?? [])
        }

        let id = UUID()
        engine.emit(token(id, partial))
        try #require(await eventually { pipeline.stats.tokensReceived == 1 })
        #expect(pipeline.segments.isEmpty)
        if finalFirst {
            engine.emit(timedFinal(id))
            try #require(await eventually { pipeline.stats.tokensReceived == 2 })
            #expect(pipeline.segments.isEmpty)
        }
        try await hearTwoWindows(0.5, audio: audio, pipeline: pipeline)
        if !finalFirst {
            engine.emit(token(id, finalText, final: true))
            try #require(await eventually { pipeline.stats.tokensReceived == 2 })
        }
        pipeline.commitStaleSegments(now: 1_010)
        #expect(shown.allSatisfy { $0.isEmpty })
        #expect(pipeline.segments.isEmpty)
        #expect(pipeline.committedLineCount == 0)
    }

    @Test("Editing another saved voice keeps an unfinished reader line open to a guest", arguments: [true, false])
    func guestAfterUnrelatedProfileEdit(rename: Bool) async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        var settings = AppSettings.default
        let reader = SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)
        var other = SpeakerProfile(name: "Visitor", embedding: [0, 0, 1], hidden: true)
        settings.speakerProfiles = [reader, other]
        await pipeline.start(settings: settings)

        let id = UUID()
        pipeline.handle(token: token(id, partial))
        try await hearTwoWindows(0.5, audio: audio, pipeline: pipeline)
        if rename { other.name = "Neighbor" } else { other.hidden = false }
        pipeline.setSpeakerProfiles([reader, other])
        #expect(pipeline.segments.isEmpty)

        // One window of a new voice keeps the continuation on the same line.
        audio.push(Array(repeating: -0.5, count: 24_000))
        try #require(await eventually { pipeline.stats.speechChunks == 3 && !pipeline.isReadingVoice })
        pipeline.handle(token: token(id, finalText, final: true))
        #expect(pipeline.segments.map(\.id) == [id])
        #expect(pipeline.segments.map(\.text) == [finalText])
        #expect(pipeline.committedLineCount == 1)
    }

    @Test("A guest can correct the train time on a new line within a second")
    func quickGuestTimeCorrection() async throws {
        let clock = TestClock()
        let (pipeline, audio, _) = makePipeline(now: { clock.now })
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        await pipeline.start(settings: settings)
        let ids = [UUID(), UUID()]
        let lines = ["The train leaves at 10:30", "The train leaves at 10:35"]
        for index in ids.indices {
            clock.advance(0.8)
            pipeline.handle(token: TranscriptToken(
                utteranceID: ids[index], text: lines[index], isFinal: true, timestamp: clock.now,
                speechStartSample: index * 12_800, speechEndSample: (index + 1) * 12_800
            ))
            audio.push(Array(repeating: -0.5, count: 8_000))
            audio.push(Array(repeating: 0, count: 4_800))
            try #require(await eventually { pipeline.committedLineCount == index + 1 })
        }
        #expect(pipeline.segments.map(\.id) == ids)
        #expect(pipeline.segments.map(\.text) == lines)
    }

    @Test("A guest saying the same words is shown once their voice is heard")
    func guest() async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        await pipeline.start(settings: settings)
        var shown: [[String]] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.append(pipeline?.segments.map(\.text) ?? [])
        }
        let id = UUID()
        engine.emit(token(id, partial))
        engine.emit(timedFinal(id))
        try #require(await eventually { pipeline.stats.tokensReceived == 2 })
        #expect(shown.allSatisfy { $0.isEmpty })
        #expect(pipeline.segments.isEmpty)
        try await hearTwoWindows(-0.5, audio: audio, pipeline: pipeline)
        #expect(shown.allSatisfy { $0.isEmpty || $0 == [partial] || $0 == [finalText] })
        #expect(shown.last == [finalText])
        #expect(pipeline.segments.map(\.text) == [finalText])
        #expect(pipeline.segments.first?.isCommitted == true)
    }

    @Test("Ten readbacks stay hidden between two identical guest captions and alerts")
    func tenReadbacksBetweenGuestLines() async throws {
        let clock = TestClock()
        let (pipeline, audio, _) = makePipeline(now: { clock.now })
        defer { if pipeline.phase != .idle { pipeline.stop() } }
        var settings = AppSettings.default
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        settings.keywordAlerts = [KeywordAlert(phrase: "Meet")]
        await pipeline.start(settings: settings)
        var presented = Set<UUID>()
        var alerts: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            presented.formUnion(pipeline?.segments.map(\.id) ?? [])
        }
        pipeline.onKeywordHits = { _, line in alerts.append(line.id) }
        var guests: [UUID] = []
        for turn in 0...11 {
            let id = UUID()
            let guest = turn == 0 || turn == 11
            if guest { guests.append(id) }
            pipeline.handle(token: token(id, partial, at: clock.now))
            pipeline.handle(token: TranscriptToken(
                utteranceID: id, text: finalText, isFinal: true, timestamp: clock.now,
                speechStartSample: turn * 48_000, speechEndSample: (turn + 1) * 48_000
            ))
            try await hearTwoWindows(guest ? -0.5 : 0.5, audio: audio, pipeline: pipeline)
            clock.advance(3)
            pipeline.commitStaleSegments()
            #expect(pipeline.segments.map(\.id) == guests)
        }
        pipeline.stop()
        #expect(presented == Set(guests))
        #expect(alerts == guests)
        #expect(pipeline.keywordHits.map(\.segmentID) == guests)
        #expect(pipeline.segments.map(\.id) == guests)
        #expect(pipeline.segments.map(\.text) == [finalText, finalText])
        #expect(pipeline.committedLineCount == 2)
    }

    @Test("A stale readback waits for the final words and keeps a corrected time", arguments: [true, false])
    func staleReadback(corrected: Bool) async throws {
        let clock = TestClock()
        let (pipeline, _, _) = makePipeline(now: { clock.now })
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        await pipeline.start(settings: settings)
        let guest = "Avi is coming tomorrow at 10:30"
        let changed = "Avi is coming tomorrow at 10:35"
        pipeline.handle(token: token(UUID(), guest, final: true, at: clock.now))
        clock.advance(5)
        pipeline.commitStaleSegments()
        try #require(pipeline.segments.map(\.text) == [guest])

        var snapshots: [[String]] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            snapshots.append(pipeline?.segments.map(\.text) ?? [])
        }
        let id = UUID()
        pipeline.handle(token: token(id, corrected ? guest : "Avi is coming", at: clock.now))
        clock.advance(6)
        pipeline.commitStaleSegments()
        #expect(pipeline.segments.map(\.text) == [guest])
        #expect(pipeline.committedLineCount == 1)
        clock.advance(1)
        pipeline.handle(token: token(id, corrected ? changed : guest, final: true, at: clock.now))
        clock.advance(HiddenVoice.longestWait)
        pipeline.commitStaleSegments()
        let expected = corrected ? [guest, changed] : [guest]
        #expect(snapshots.allSatisfy { $0 == [guest] || $0 == expected })
        #expect(pipeline.segments.map(\.text) == expected)
        #expect(pipeline.committedLineCount == expected.count)
        if corrected {
            #expect(pipeline.segments.last?.id == id)
            #expect(pipeline.segments.last?.isSettled == true)
        }
    }

    @Test("A short readback never flashes and a distinct final survives", arguments: ["Yes!", "Yesterday"])
    func shortReadbackNeverFlashes(finalText: String) async throws {
        try await checkShortReadback(shown: "Yes!", partial: "Ye", finalText: finalText)
    }

    @Test("A repeated number stays off screen, but a different final is shown", arguments: ["42", "43"])
    func singleNumberReadback(finalText: String) async throws {
        try await checkShortReadback(shown: "42", partial: "42", finalText: finalText)
    }

    private func checkShortReadback(shown: String, partial: String, finalText: String) async throws {
        let clock = TestClock()
        let (pipeline, audio, _) = makePipeline(now: { clock.now })
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        await pipeline.start(settings: settings)
        let guest = UUID()
        let reader = UUID()
        let ids = finalText == shown ? [guest] : [guest, reader]
        let words = finalText == shown ? [shown] : [shown, finalText]
        pipeline.onCaptionsChanged = { [weak pipeline] in
            let lines = pipeline?.segments ?? []
            let guestOnly = lines.map(\.id) == [guest] && lines.map(\.text) == [shown]
            #expect(guestOnly || (lines.map(\.id) == ids && lines.map(\.text) == words))
        }
        pipeline.handle(token: token(guest, shown, final: true, at: clock.now))
        clock.advance(5)
        pipeline.commitStaleSegments()
        try #require(pipeline.segments.map(\.id) == [guest])

        pipeline.handle(token: token(reader, partial, at: clock.now))
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        audio.push(Array(repeating: 0.5, count: 24_000))
        try #require(await eventually { pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 1 })
        clock.advance(6)
        pipeline.commitStaleSegments()
        #expect(pipeline.segments.map(\.id) == [guest])
        pipeline.handle(token: token(reader, finalText, final: true, at: clock.now))
        clock.advance(HiddenVoice.longestWait)
        pipeline.commitStaleSegments()
        #expect(pipeline.segments.map(\.id) == ids)
        #expect(pipeline.segments.map(\.text) == words)
        #expect(pipeline.segments.last?.isSettled == true)
        #expect(pipeline.committedLineCount == words.count)
    }

    @Test("Stopping after four more lines never brings back a provisional readback")
    func stopAfterNewerLines() async throws {
        let clock = TestClock()
        let (pipeline, _, _) = makePipeline(now: { clock.now })
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        await pipeline.start(settings: settings)
        let first = "Avi is coming tomorrow at 10:30"
        let later = ["What about lunch?", "We can eat here", "Good idea", "See you then"]
        let repeatID = UUID()
        pipeline.onCaptionsChanged = { [weak pipeline] in
            #expect(pipeline?.segments.contains(where: { $0.id == repeatID }) == false)
        }
        pipeline.handle(token: token(UUID(), first, final: true, at: clock.now))
        clock.advance(5)
        pipeline.commitStaleSegments()
        try #require(pipeline.segments.map(\.text) == [first])
        pipeline.handle(token: token(repeatID, first, at: clock.now))
        clock.advance(6)
        pipeline.commitStaleSegments()
        for words in later {
            pipeline.handle(token: token(UUID(), words, final: true, at: clock.now))
        }
        clock.advance(5)
        pipeline.commitStaleSegments()
        try #require(pipeline.segments.map(\.text) == [first] + later)
        pipeline.stop()
        #expect(pipeline.segments.map(\.text) == [first] + later)
        #expect(pipeline.committedLineCount == 5)
    }

    private struct WeakEndingVoices: SpeakerEmbedding {
        let similarity: Float
        var embeddingLength: Int? { 512 }
        var recommendedSimilarityThreshold: Float { 0.5 }

        func embed(samples: [Float], sampleRate: Double) -> [Float]? {
            let (score, shared, axis): (Float, Float, Int) = switch samples.first {
            case 0.5?: (similarity, 0.50, 2)
            case 0.4?: (0.22, 0.45, 3)
            case 0.3?: (0.42, 0, 3)
            default: (0, 0, 4)
            }
            var voice = [Float](repeating: 0, count: 512)
            voice[0] = score
            voice[1] = shared
            voice[axis] = (1 - score * score - shared * shared).squareRoot()
            return voice
        }
    }

    private let repeated = "Avi is coming tomorrow at 10:30"

    private func readAfterGuest(
        _ final: String, similarity: Float = 0.70,
        previewAge: TimeInterval = HiddenVoice.longestWait, finalDelay: TimeInterval = 0,
        lastSample: Float = 0.4, moveFinal: Bool = false,
        earlierReads: [TimeInterval] = [], openingSample: Float = 0.5
    ) async throws -> (
        pipeline: CaptionPipeline, audio: FakeAudioCapturer, clock: TestClock,
        guest: UUID, reader: UUID, updates: [[UUID]], alerts: [UUID], guestUpdatedAt: TimeInterval
    ) {
        let audio = FakeAudioCapturer(), engine = FakeEngine(), clock = TestClock()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: WeakEndingVoices(similarity: similarity),
            recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        var settings = AppSettings.default
        let profile: [Float] = [1] + [Float](repeating: 0, count: 511)
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: profile, hidden: true)]
        settings.keywordAlerts = [KeywordAlert(phrase: "Avi")]
        await pipeline.start(settings: settings)
        var updates: [[UUID]] = []
        var alerts: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            updates.append(pipeline?.segments.map(\.id) ?? [])
        }
        pipeline.onKeywordHits = { _, line in alerts.append(line.id) }

        let guest = UUID()
        pipeline.handle(token: token(guest, repeated, final: true, at: clock.now))
        clock.advance(HiddenVoice.longestWait)
        pipeline.commitStaleSegments()
        try #require(pipeline.segments.map(\.id) == [guest])
        try #require(pipeline.segments.first?.isSettled == true)
        let guestUpdatedAt = pipeline.segments[0].lastUpdateTimestamp
        for (index, readAge) in earlierReads.enumerated() {
            clock.advance(readAge - (clock.now - guestUpdatedAt))
            let id = UUID()
            pipeline.handle(token: token(id, repeated, at: clock.now))
            for window in 1...2 {
                audio.push(Array(repeating: 0.5, count: 24_000))
                try #require(await eventually {
                    pipeline.stats.speechChunks == index * 2 + window && !pipeline.isReadingVoice
                })
            }
            pipeline.handle(token: TranscriptToken(
                utteranceID: id, text: repeated, isFinal: true, timestamp: clock.now,
                speechStartSample: index * 48_000, speechEndSample: (index + 1) * 48_000
            ))
        }
        clock.advance(previewAge - (clock.now - guestUpdatedAt))
        let age = clock.now - pipeline.segments[0].lastUpdateTimestamp
        try #require(abs(age - previewAge) < 0.001)

        let reader = UUID()
        let start = earlierReads.count * 48_000 + (moveFinal ? 24_000 : 0)
        pipeline.handle(token: TranscriptToken(
            utteranceID: reader, text: repeated, isFinal: false, timestamp: clock.now,
            speechStartSample: moveFinal ? 0 : nil, speechEndSample: moveFinal ? start : nil
        ))
        let windows: [Float] = (moveFinal ? [0.2] : []) + [openingSample, openingSample, lastSample]
        for (index, sample) in windows.enumerated() {
            audio.push(Array(repeating: sample, count: 24_000))
            try #require(await eventually {
                pipeline.stats.speechChunks == earlierReads.count * 2 + index + 1 && !pipeline.isReadingVoice
            })
        }
        clock.advance(finalDelay)
        pipeline.handle(token: TranscriptToken(
            utteranceID: reader, text: final, isFinal: true, timestamp: clock.now,
            speechStartSample: start, speechEndSample: start + 72_000
        ))
        clock.advance(HiddenVoice.longestWait)
        pipeline.commitStaleSegments()
        return (pipeline, audio, clock, guest, reader, updates, alerts, guestUpdatedAt)
    }

    @Test("An exact readback with a weak last window never appears or alerts")
    func weakEndingReadback() async throws {
        let result = try await readAfterGuest(repeated)
        defer { result.pipeline.stop() }
        #expect(result.updates.allSatisfy { $0 == [result.guest] })
        #expect(result.alerts == [result.guest])
        #expect(result.pipeline.keywordHits.map(\.segmentID) == [result.guest])
        #expect(result.pipeline.segments.map(\.id) == [result.guest])
        #expect(result.pipeline.segments.map(\.text) == [repeated])
        #expect(result.pipeline.committedLineCount == 1)
    }

    @Test("A late final keeps a recent readback hidden", arguments: [Float(0.3), 0.4])
    func readbackStartingBeforeAgeLimit(last: Float) async throws {
        let result = try await readAfterGuest(repeated, previewAge: 19, finalDelay: 2, lastSample: last)
        defer { result.pipeline.stop() }
        #expect(result.updates.allSatisfy { $0 == [result.guest] })
        #expect(result.alerts == [result.guest])
        #expect(result.pipeline.keywordHits.map(\.segmentID) == [result.guest])
        #expect(result.pipeline.segments.map(\.id) == [result.guest])
        #expect(result.pipeline.committedLineCount == 1)
    }

    @Test("A late final on different audio cannot use the preview's time")
    func readbackOnNewAudio() async throws {
        let result = try await readAfterGuest(repeated, previewAge: 19, finalDelay: 2, moveFinal: true)
        defer { result.pipeline.stop() }
        let ids = [result.guest, result.reader]
        #expect(result.pipeline.segments.map(\.id) == ids)
        #expect(result.alerts == ids)
    }

    @Test("A marginal match cannot extend the readback window")
    func lateGuestRepeat() async throws {
        let result = try await readAfterGuest(repeated, similarity: 0.51, previewAge: 19, finalDelay: 2, lastSample: 0.3)
        defer { result.pipeline.stop() }
        let ids = [result.guest, result.reader]
        #expect(result.pipeline.segments.map(\.id) == ids)
        #expect(result.alerts == ids)
    }

    @Test("A repeat that starts more than 20 seconds later is kept")
    func repeatStartingAfterAgeLimit() async throws {
        let result = try await readAfterGuest(repeated, previewAge: 21, finalDelay: 2)
        defer { result.pipeline.stop() }
        let ids = [result.guest, result.reader]
        #expect(result.pipeline.segments.map(\.id) == ids)
        #expect(result.pipeline.segments.map(\.text) == [repeated, repeated])
        #expect(result.alerts == ids)
        #expect(result.pipeline.committedLineCount == 2)
    }

    @Test("A guest who only just matches the reader can repeat the same words")
    func guestRepeatsAfterMarginalMatches() async throws {
        let result = try await readAfterGuest(repeated, similarity: 0.51)
        defer { result.pipeline.stop() }
        let ids = [result.guest, result.reader]
        #expect(result.pipeline.segments.map(\.id) == ids)
        #expect(result.alerts == ids)
    }

    @Test("A provisional repeat with a weak ending can still change the time", arguments: [false, true])
    func weakEndingChangedTime(late: Bool) async throws {
        let changed = "Avi is coming tomorrow at 10:35"
        let result = try await readAfterGuest(changed, previewAge: late ? 19 : 4, finalDelay: late ? 2 : 0)
        defer { result.pipeline.stop() }
        let ids = [result.guest, result.reader]
        #expect(result.updates.last == ids)
        #expect(result.alerts == ids)
        #expect(result.pipeline.keywordHits.map(\.segmentID) == ids)
        #expect(result.pipeline.segments.map(\.id) == ids)
        #expect(result.pipeline.segments.map(\.text) == [repeated, changed])
        #expect(result.pipeline.segments.allSatisfy { $0.isSettled })
        #expect(result.pipeline.committedLineCount == 2)
    }

    @Test("A guest can correct the time after a weak-ended readback")
    func guestCorrectionAfterWeakEnding() async throws {
        let result = try await readAfterGuest(repeated)
        let pipeline = result.pipeline
        defer { pipeline.stop() }
        let id = UUID()
        let correction = "Avi is coming tomorrow at 10:45"
        pipeline.handle(token: token(id, "Avi is coming", at: result.clock.now))
        result.audio.push(Array(repeating: -0.5, count: 24_000))
        try #require(await eventually { pipeline.stats.speechChunks == 4 && !pipeline.isReadingVoice })
        pipeline.handle(token: TranscriptToken(
            utteranceID: id, text: correction, isFinal: true, timestamp: result.clock.now,
            speechStartSample: 72_000, speechEndSample: 96_000
        ))
        result.clock.advance(HiddenVoice.longestWait)
        pipeline.commitStaleSegments()
        #expect(pipeline.segments.first?.id == result.guest)
        #expect(pipeline.segments.last?.id == id)
        #expect(pipeline.segments.last?.text == correction)
        #expect(pipeline.segments.last?.isSettled == true)
        #expect(pipeline.keywordHits.last?.segmentID == id)
    }

    @Test("A reader who keeps repeating a caption stays hidden when the last words are faint")
    func repeatedReadbacks() async throws {
        let result = try await readAfterGuest(repeated, previewAge: 32, earlierReads: [8, 16, 24])
        defer { result.pipeline.stop() }
        #expect(result.updates.allSatisfy { $0 == [result.guest] })
        #expect(result.alerts == [result.guest])
        #expect(result.pipeline.keywordHits.map(\.segmentID) == [result.guest])
        #expect(result.pipeline.segments.map(\.id) == [result.guest])
        #expect(result.pipeline.segments.map(\.text) == [repeated])
        #expect(result.pipeline.segments.first?.lastUpdateTimestamp == result.guestUpdatedAt)
        #expect(result.pipeline.committedLineCount == 1)
    }

    @Test("A late final can still belong to a continuous readback")
    func repeatedBeforeDeadline() async throws {
        let result = try await readAfterGuest(repeated, previewAge: 43, finalDelay: 2, earlierReads: [8, 16, 24])
        defer { result.pipeline.stop() }
        #expect(result.updates.allSatisfy { $0 == [result.guest] })
        #expect(result.alerts == [result.guest])
        #expect(result.pipeline.segments.map(\.id) == [result.guest])
    }

    @Test("A correction after three readbacks stays visible")
    func correctedAfterReadbacks() async throws {
        let changed = "Avi is coming tomorrow at 10:35"
        let result = try await readAfterGuest(changed, previewAge: 32, earlierReads: [8, 16, 24])
        defer { result.pipeline.stop() }
        #expect(result.pipeline.segments.map(\.text) == [repeated, changed])
        #expect(result.alerts == [result.guest, result.reader])
    }

    @Test("A guest or a repeat after more than 20 seconds of silence stays visible", arguments: [false, true])
    func visibleAfterRepeatedReadbacks(guestSpeaks: Bool) async throws {
        let result = try await readAfterGuest(
            repeated, previewAge: guestSpeaks ? 32 : 45, lastSample: guestSpeaks ? -0.5 : 0.4,
            earlierReads: [8, 16, 24], openingSample: guestSpeaks ? -0.5 : 0.5
        )
        defer { result.pipeline.stop() }
        let ids = [result.guest, result.reader]
        #expect(result.updates.last == ids)
        #expect(result.alerts == ids)
        #expect(result.pipeline.keywordHits.map(\.segmentID) == ids)
        #expect(result.pipeline.segments.map(\.id) == ids)
        #expect(result.pipeline.segments.map(\.text) == [repeated, repeated])
        #expect(result.pipeline.segments.first?.lastUpdateTimestamp == result.guestUpdatedAt)
        #expect(result.pipeline.committedLineCount == 2)
    }

    @Test("An enrolled voice is visible by default, even before a voice window is ready")
    func visibleByDefault() async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        let reader = SpeakerProfile(name: "Reader", embedding: [1, 0, 0])
        #expect(!reader.hidden)
        settings.speakerProfiles = [reader]
        await pipeline.start(settings: settings)
        var shown: [[String]] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.append(pipeline?.segments.map(\.text) ?? [])
        }
        let id = UUID()
        engine.emit(token(id, partial))
        try #require(await eventually { pipeline.stats.tokensReceived == 1 })
        #expect(pipeline.segments.map(\.text) == [partial])
        #expect(pipeline.segments.first?.isCommitted == false)
        engine.emit(timedFinal(id))
        try #require(await eventually { pipeline.stats.tokensReceived == 2 })
        #expect(pipeline.segments.map(\.text) == [finalText])
        #expect(pipeline.segments.first?.isCommitted == true)
        try await hearTwoWindows(0.5, audio: audio, pipeline: pipeline)
        #expect(shown.first == [partial])
        #expect(shown.last == [finalText])
        #expect(shown.allSatisfy { $0 == [partial] || $0 == [finalText] })
        #expect(pipeline.segments.map(\.text) == [finalText])
    }
}
