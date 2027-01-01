import Testing
@testable import OzenKit
import Foundation
import Observation

@Suite("CaptionPipeline tokens, segments and speakers")
@MainActor
struct CaptionPipelineTokenTests {
    final class Flag: @unchecked Sendable {
        var raised = false
    }

    @Test("audio coming in doesn't wake what watches for finished lines; a finished line does")
    func committedLineCountIsObservedOnItsOwn() async {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let chunksBefore = pipeline.stats.audioChunksReceived

        #expect(pipeline.listeningStartedAt == pipeline.stats.sessionStartedAt)
        let woken = Flag()
        withObservationTracking {
            _ = pipeline.committedLineCount
            _ = pipeline.listeningStartedAt
        } onChange: { woken.raised = true }
        for _ in 0..<5 {
            audio.push([Float](repeating: 0.01, count: 1_600))
        }
        #expect(await eventually { pipeline.stats.audioChunksReceived >= chunksBefore + 5 })
        #expect(!woken.raised)

        engine.emit(TranscriptToken(utteranceID: UUID(), text: "שלום", isFinal: true, timestamp: 1_000))
        #expect(await eventually { pipeline.committedLineCount == 1 })
        #expect(woken.raised)
    }

    @Test("a pass that reads the same words again doesn't wake what draws the captions; a new word and the finished line do")
    func unchangedPassDrawsNothing() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let line = UUID()
        func pass(_ text: String, final: Bool = false, at time: TimeInterval, confidence: Float) {
            engine.emit(TranscriptToken(utteranceID: line, text: text, isFinal: final, timestamp: time, confidence: confidence))
        }
        pass("two pills", at: 1_000, confidence: 0.8)
        #expect(await eventually { pipeline.segments.count == 1 })

        let woken = Flag()
        withObservationTracking { _ = pipeline.segments } onChange: { woken.raised = true }
        var passes = 0
        pipeline.onCaptionsChanged = { passes += 1 }
        pass("two pills", at: 1_000.6, confidence: 0.7)
        #expect(await eventually { passes == 1 })
        #expect(!woken.raised)

        pass("two pills now", at: 1_001.2, confidence: 0.7)
        #expect(await eventually { pipeline.segments.first?.text == "two pills now" })
        #expect(woken.raised)

        pass("two pills now", final: true, at: 1_001.4, confidence: 0.6)
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.segments.first?.confidence == 0.6)
        #expect(pipeline.segments.first?.lastUpdateTimestamp == 1_001.4)
    }

    @Test("a line that keeps reading the same still moves its time, so listening isn't taken for a quiet room")
    func unchangedPassesKeepTheTime() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let line = UUID()
        for time in stride(from: 1_000.0, through: 1_005, by: 0.5) {
            engine.emit(token(line, "two pills", at: time))
        }
        #expect(await eventually { (pipeline.segments.first?.lastUpdateTimestamp ?? 0) >= 1_004 })
    }

    @Test("a finished line can be rewritten by hand, a line still being heard cannot")
    func replaceTextOnlyOnFinishedLines() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        let done = UUID()
        engine.emit(token(done, "I saw aval", final: true))
        engine.emit(token(open, "and aval again", final: false))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.replaceText(ofSegment: done, with: "I saw Avi"))
        #expect(!pipeline.replaceText(ofSegment: open, with: "and Avi again"))
        #expect(pipeline.segments.map(\.text) == ["I saw Avi", "and aval again"])
    }

    @Test("the invisible direction mark the Hebrew model starts some lines with never reaches the saved line")
    func directionMarksAreDropped() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        engine.emit(token(UUID(), "\u{202B}שלום סבתא\u{202C}", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.segments.first?.text == "שלום סבתא")
    }

    @Test("the last sound heard is kept in memory for a marked problem, and forgotten when captions stop")
    func keepsRecentAudio() async {
        let audio = FakeAudioCapturer()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: FakeEngine()])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.phase == .listening })
        audio.push([0.25, -0.5, 0.75])
        #expect(await eventually { pipeline.recentAudioSamples == [0.25, -0.5, 0.75] })
        pipeline.stop()
        #expect(pipeline.recentAudioSamples.isEmpty)
    }

    @Test("sound heard before the next conversation began stays out of a problem marked in it, which gets what is heard after")
    func nextConversationStartsTheMarkedSoundAfresh() async {
        let audio = FakeAudioCapturer()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: FakeEngine()])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.phase == .listening })
        audio.push([0.25, -0.5, 0.75])
        #expect(await eventually { pipeline.recentAudioSamples == [0.25, -0.5, 0.75] })
        pipeline.forgetRecentSound()
        #expect(pipeline.recentAudioSamples.isEmpty)
        audio.push([0.125, 0.5])
        #expect(await eventually { pipeline.recentAudioSamples == [0.125, 0.5] })
    }

    @Test("sound heard while the voice reader works on a voice is kept at once, for a marked problem and the home computer's replay")
    func recentAudioDoesNotWaitForTheVoiceReader() async {
        let audio = FakeAudioCapturer()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in FakeEngine() }, embedder: embedder, recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.phase == .listening })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { embedder.callsStarted == 1 })
        audio.push([0.25, -0.5, 0.75])
        #expect(await eventually { pipeline.recentAudioSamples.count == 24_003 })
        #expect(Array(pipeline.recentAudioSamples.suffix(3)) == [0.25, -0.5, 0.75])
        embedder.release()
        pipeline.stop()
        embedder.expectNoHoldTimedOut()
    }

    @Test("only the last 30 seconds of sound are kept, as the troubleshooting guide tells her")
    func keepsOnlyTheLastHalfMinute() async throws {
        let audio = FakeAudioCapturer()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: FakeEngine()])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.phase == .listening })
        for second in 0..<31 {
            audio.push([Float](repeating: Float(second) / 1_000, count: 16_000))
        }
        #expect(await eventually { pipeline.recentAudioSamples.last == Float(30) / 1_000 })
        let kept = pipeline.recentAudioSamples
        #expect(kept.count == 30 * 16_000)
        #expect(kept.first == Float(1) / 1_000)
        pipeline.stop()
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let guide = try String(contentsOf: root.appendingPathComponent("docs/troubleshooting.md"), encoding: .utf8)
        #expect(guide.contains("keeps the last \(kept.count / 16_000) seconds of sound"))
    }

    @Test("the report's noise floor and margin are the voice detector's own, in decibels")
    func reportFloorAndMargin() async throws {
        let audio = FakeAudioCapturer()
        let (pipeline, _, _) = makePipeline(audio: audio, engines: [.whisperKit: FakeEngine()])
        await pipeline.start(settings: .default)
        #expect(await eventually { pipeline.phase == .listening })
        let chunk = [Float](repeating: 0.003, count: 688)
        var detector = EnergyVoiceDetector()
        _ = detector.isSpeech(chunk)
        audio.push(chunk)
        #expect(await eventually { pipeline.stats.noiseFloorDecibels != nil })
        let floor = try #require(pipeline.stats.noiseFloorDecibels)
        let margin = try #require(pipeline.stats.noiseMarginDecibels)
        #expect(abs(floor - Double(20 * log10(detector.noiseFloor))) < 0.01)
        #expect(abs(margin - Double(20 * log10(detector.currentNoiseFloorRatio))) < 0.01)
        // A new session starts at the cautious margin, about 8 dB.
        #expect(abs(margin - 8) < 0.1)
        pipeline.stop()
    }

    @Test("tokens become segments; the same utterance updates in place; final commits it")
    func tokensBecomeSegments() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let id = UUID()

        engine.emit(token(id, "שלום"))
        #expect(await eventually { pipeline.segments.count == 1 })
        engine.emit(token(id, "שלום סבתא"))
        #expect(await eventually { pipeline.segments.first?.text == "שלום סבתא" })
        #expect(pipeline.segments.first?.isCommitted == false)

        engine.emit(token(id, "שלום סבתא", final: true))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.segments.count == 1)
        #expect(pipeline.stats.tokensReceived == 3)
        #expect(pipeline.stats.segmentsCommitted == 1)
        #expect(pipeline.committedLineCount == 1)
    }

    @Test("a segment the engine never finalizes is committed by the stale timer")
    func staleCommit() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine], now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let id = UUID()
        engine.emit(token(id, "מילה", at: 1_000))
        #expect(await eventually { pipeline.segments.count == 1 })

        // Longer than the old 1.2 s threshold and longer than a Whisper
        // final pass takes: the line must still be open.
        pipeline.commitStaleSegments(now: 1_004.5)
        #expect(pipeline.segments.first?.isCommitted == false)
        #expect(pipeline.stats.hasOpenLine)

        pipeline.commitStaleSegments(now: 1_000 + CaptionStabilizer.defaultSilenceCommitThreshold + 0.5)
        #expect(pipeline.segments.first?.isCommitted == true)
        #expect(pipeline.stats.segmentsCommitted == 1)
        #expect(!pipeline.stats.hasOpenLine)
    }

    @Test("A busy decoder does not move a pending voice check past its usual deadline")
    func staleCommitKeepsVoiceDeadline() async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine], now: { 1_000 })
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        await pipeline.start(settings: settings)
        engine.hasUndecodedSpeech = true
        engine.emit(token(UUID(), "Tomorrow at ten", at: 1_000))
        try #require(await eventually { pipeline.stats.tokensReceived == 1 })
        #expect(pipeline.segments.isEmpty)
        pipeline.commitStaleSegments(now: 1_000 + CaptionStabilizer.defaultSilenceCommitThreshold)
        #expect(pipeline.segments.first?.isProvisionalCommit == true)
    }

    @Test("while listening, the stale timer commits such a line by itself", .timeLimit(.minutes(1)))
    func staleTimerRunsWhileListening() async {
        let engine = FakeEngine()
        let clock = TestClock()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine], audioWatchdog: .disabled, now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        engine.emit(token(UUID(), "מילה", at: clock.now))
        #expect(await eventually { pipeline.segments.count == 1 })
        clock.advance(CaptionStabilizer.defaultSilenceCommitThreshold + 0.5)
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.phase.isListening)
    }

    private func startWithBusyPreview(finalQueued: Bool) async throws -> (CaptionPipeline, FakeEngine) {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine], now: { 1_000 })
        await pipeline.start(settings: .default)
        engine.emit(token(UUID(), "מילה", at: 1_000))
        try #require(await eventually { pipeline.segments.count == 1 })
        if finalQueued { engine.countFinalWithoutDelivering() } else { engine.hasUndecodedSpeech = true }
        return (pipeline, engine)
    }

    @Test("a quiet preview stays open while its engine is busy, and closes as soon as it no longer is", arguments: [true, false])
    func staleCommitWaitsForBusyEngine(finalQueued: Bool) async throws {
        let (pipeline, engine) = try await startWithBusyPreview(finalQueued: finalQueued)
        defer { pipeline.stop() }
        pipeline.commitStaleSegments(now: 1_008)
        #expect(pipeline.segments.first?.isCommitted == false)

        if finalQueued {
            engine.emit(token(UUID(), "", final: true, at: 1_008), counted: false)
            try #require(await eventually { pipeline.stats.tokensReceived == 2 })
            #expect(pipeline.segments.first?.isCommitted == false)
        } else {
            engine.hasUndecodedSpeech = false
        }
        pipeline.commitStaleSegments(now: 1_008)
        #expect(pipeline.segments.first?.isCommitted == true)
    }

    @Test("an engine that stays busy cannot keep a preview open past two silence thresholds", arguments: [true, false])
    func staleCommitStopsWaitingForStuckEngine(finalQueued: Bool) async throws {
        let (pipeline, _) = try await startWithBusyPreview(finalQueued: finalQueued)
        defer { pipeline.stop() }
        pipeline.commitStaleSegments(now: 1_008)
        #expect(pipeline.segments.first?.isCommitted == false)

        pipeline.commitStaleSegments(now: 1_000 + 2 * CaptionStabilizer.defaultSilenceCommitThreshold)
        #expect(pipeline.segments.first?.isCommitted == true)
        #expect(pipeline.segments.first?.isProvisionalCommit == true)
    }

    @Test("a live update, a pause, then the engine's final: the line stays open until the final arrives")
    func finalPassIsNotRaced() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine], now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let id = UUID()
        engine.emit(token(id, "מה שלו", at: 1_000))
        #expect(await eventually { pipeline.segments.count == 1 })

        // A 1 s pause ends the utterance and the careful final pass takes
        // ~1 s more on a phone; the stale timer ticks in between.
        pipeline.commitStaleSegments(now: 1_002.2)
        #expect(pipeline.segments.first?.isCommitted == false)

        engine.emit(token(id, "מה שלומך?", final: true, at: 1_002.3))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.segments.first?.text == "מה שלומך?")
        #expect(pipeline.stats.segmentsCommitted == 1)
    }

    @Test("a slow engine's final after the safety net closed its line wakes VoiceOver again, yet the line is counted once")
    func lateFinalAfterTheSafetyNet() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine], now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let wait = CaptionStabilizer.defaultSilenceCommitThreshold + 0.5

        // The final comes straight after the guess, with a word changed:
        // VoiceOver read the guess, so it has to hear of the correction
        // now, not with whatever line finishes next.
        let corrected = UUID()
        engine.emit(token(corrected, "מה שלו", at: 1_000))
        #expect(await eventually { pipeline.segments.count == 1 })
        pipeline.commitStaleSegments(now: 1_000 + wait)
        #expect(pipeline.committedLineCount == 1)
        engine.emit(token(corrected, "מה שלומך?", final: true, at: 1_008))
        #expect(await eventually { pipeline.segments.first?.isSettled == true })
        #expect(pipeline.committedLineCount == 2)
        #expect(pipeline.stats.segmentsCommitted == 1)

        // Reopened by a live pass, closed by the safety net again, then
        // finished: still one line.
        let reopened = UUID()
        engine.emit(token(reopened, "ביום", at: 1_010))
        #expect(await eventually { pipeline.segments.count == 2 })
        pipeline.commitStaleSegments(now: 1_010 + wait)
        engine.emit(token(reopened, "ביום שלישי", at: 1_018))
        #expect(await eventually { pipeline.segments.last?.text == "ביום שלישי" })
        #expect(pipeline.segments.last?.isCommitted == false)
        pipeline.commitStaleSegments(now: 1_018 + wait)
        #expect(pipeline.committedLineCount == 4)
        engine.emit(token(reopened, "ביום שלישי בבוקר", final: true, at: 1_026))
        #expect(await eventually { pipeline.segments.last?.isSettled == true })
        #expect(pipeline.committedLineCount == 5)
        #expect(pipeline.stats.segmentsCommitted == 2)
    }

    @Test("a slow embedding names the line that was being said, not one that started meanwhile")
    func slowEmbeddingKeepsItsLine() async {
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: embedder, recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        let first = UUID()
        engine.emit(token(first, "שלום"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { embedder.callsStarted == 1 })

        let second = UUID()
        engine.emit(token(first, "שלום", final: true))
        engine.emit(token(second, "מה נשמע"))
        #expect(await eventually { pipeline.segments.count == 2 })
        embedder.release()

        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        #expect(pipeline.segments.last?.speakerClusterID == nil)
        embedder.expectNoHoldTimedOut()
    }

    @Test("deleting one of two saved prints under a name stops only that print naming anyone")
    func forgetOneProfile() {
        let (pipeline, _, _) = makePipeline()
        let good = SpeakerProfile(name: "Savta", embedding: [1, 0, 0])
        let wrong = SpeakerProfile(name: "Savta", embedding: [0, 1, 0])
        pipeline.enroll(profile: good)
        pipeline.enroll(profile: wrong)
        pipeline.forgetProfile(id: wrong.id)
        #expect(pipeline.speakerClusters.filter { $0.name == "Savta" }.count == 1)
        #expect(pipeline.speakerClusters.first { $0.name == "Savta" }?.centroid == [1, 0, 0])
    }

    @Test("audio windows are embedded and the pending utterance gets a speaker cluster")
    func speakerAssignment() async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        let id = UUID()
        engine.emit(token(id, "מי מדבר"))
        #expect(await eventually { pipeline.segments.count == 1 })

        // 1.5 s at 16 kHz is the embedding window; one positive-led window
        // is "speaker A".
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        #expect(pipeline.speakerClusters.count == 1)
        #expect(pipeline.stats.speakerClustersOpened == 1)
        #expect(pipeline.stats.audioSecondsReceived == 1.5)

        // A different voice on the next utterance opens a second cluster.
        let id2 = UUID()
        engine.emit(token(id, "מי מדבר", final: true))
        engine.emit(token(id2, "אני"))
        try #require(await eventually { pipeline.segments.count == 2 })
        audio.push([Float](repeating: -0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.last?.speakerClusterID == 1 })
        #expect(pipeline.speakerClusters.count == 2)
        #expect(pipeline.displayName(for: pipeline.segments[0]) != pipeline.displayName(for: pipeline.segments[1]))
    }

    @Test("clearing the captions starts the voices over: an unnamed voice is new again, named people stay")
    func clearingStartsVoicesOver() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        pipeline.enroll(profile: SpeakerProfile(name: "דנה", embedding: [0, 1, 0]))
        await pipeline.start(settings: .default)
        engine.emit(token(UUID(), "מי מדבר"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.speakerClusters.count == 2 })

        pipeline.clearTranscript()
        #expect(pipeline.speakerClusters.map(\.name) == ["דנה"])
    }

    @Test("a speaker found while a line is being written stays on it when the line is closed after a pause")
    func speakerSurvivesStaleCommit() async {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        engine.emit(token(UUID(), "מי מדבר"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })

        pipeline.commitStaleSegments(now: Date().timeIntervalSince1970 + 3_600)
        #expect(pipeline.segments.first?.isCommitted == true)
        #expect(pipeline.segments.first?.speakerClusterID != nil)
    }

    @Test("a custom embedder's own recommended threshold is used at the untouched app default, not CAM++'s")
    func embedderRecommendedThresholdUsedAtDefault() async {
        struct ThresholdTestEmbedder: SpeakerEmbedding {
            let recommendedSimilarityThreshold: Float = 0.75
            func embed(samples: [Float], sampleRate: Double) -> [Float]? {
                guard let first = samples.first else { return nil }
                // Cosine similarity of exactly 0.6 to each other: below this
                // embedder's own 0.75, but above CAM++'s 0.45 default.
                return first > 0 ? [1, 0] : [0.6, 0.8]
            }
        }
        let engine = FakeEngine()
        let audio = FakeAudioCapturer()
        // The lines' clock, as in makePipeline: on the real clock a line
        // stamped 1,000 is long stale, and the next tick closed it before
        // the voice windows could name it.
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: ThresholdTestEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)

        let id = UUID()
        engine.emit(token(id, "מי מדבר"))
        #expect(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.first?.speakerClusterID != nil })
        #expect(pipeline.speakerClusters.count == 1)

        let id2 = UUID()
        engine.emit(token(id, "מי מדבר", final: true))
        engine.emit(token(id2, "אני"))
        #expect(await eventually { pipeline.segments.count == 2 })
        // Below its own threshold but not by much: two windows of the new
        // voice make a speaker (a single one is held as a doubtful window).
        audio.push([Float](repeating: -0.5, count: 24_000))
        audio.push([Float](repeating: -0.5, count: 24_000))
        #expect(await eventually { pipeline.segments.last?.speakerClusterID == 1 })
        #expect(pipeline.speakerClusters.count == 2)
    }

    @Test("naming a speaker returns the centroid for persistence and renames the cluster")
    func nameSpeaker() async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let id = UUID()
        engine.emit(token(id, "היי"))
        try #require(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        try #require(await eventually { pipeline.segments.first?.speakerClusterID != nil })

        let centroid = pipeline.nameSpeaker(of: pipeline.segments[0], name: "סבתא")
        #expect(centroid == [1, 0, 0])
        #expect(pipeline.displayName(for: pipeline.segments[0]) == "סבתא")
    }

    @Test("an enrolled profile names the matching voice from its first window")
    func enrolledProfileNamesFirstUtterance() async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        pipeline.enroll(profile: SpeakerProfile(name: "דנה", embedding: [1, 0, 0]))
        await pipeline.start(settings: .default)
        let id = UUID()
        engine.emit(token(id, "היי"))
        try #require(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        try #require(await eventually { pipeline.segments.first?.speakerClusterID != nil })

        #expect(pipeline.displayName(for: pipeline.segments[0]) == "דנה")
        #expect(pipeline.stats.speakerClustersOpened == 0)
    }

    @Test("with no voice model to compare against, no saved voice print is called out of date")
    func noVoiceModelKeepsPrints() async {
        struct NoModel: SpeakerEmbedding {
            func embed(samples: [Float], sampleRate: Double) -> [Float]? { nil }
        }
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in FakeEngine() },
            embedder: NoModel(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        #expect(pipeline.canRecognize(SpeakerProfile(name: "דנה", embedding: [1, 0])))
    }

    @Test("a profile saved by a different, since-replaced embedder is not seeded as a phantom speaker")
    func mismatchedProfileLengthIsNotEnrolled() async throws {
        let engine = FakeEngine()
        let (pipeline, audio, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        // FakeEmbedder always returns length-3 vectors; this profile is
        // from a shorter, older embedder and can never match live speech.
        let old = SpeakerProfile(name: "דנה", embedding: [1, 0])
        #expect(!pipeline.canRecognize(old))
        #expect(pipeline.canRecognize(SpeakerProfile(name: "דנה", embedding: [1, 0, 0])))
        pipeline.enroll(profile: old)
        #expect(pipeline.speakerClusters.isEmpty)

        await pipeline.start(settings: .default)
        let id = UUID()
        engine.emit(token(id, "היי"))
        try #require(await eventually { pipeline.segments.count == 1 })
        audio.push([Float](repeating: 0.5, count: 24_000))
        try #require(await eventually { pipeline.segments.first?.speakerClusterID != nil })

        #expect(pipeline.displayName(for: pipeline.segments[0]) != "דנה")
        #expect(pipeline.stats.speakerClustersOpened == 1)
    }

    @Test("clearTranscript empties segments but keeps listening")
    func clearTranscript() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        engine.emit(token(UUID(), "x"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()

        #expect(pipeline.segments.isEmpty)
        #expect(pipeline.phase == .listening)
    }

    @Test("a sentence still being said when the screen is cleared keeps the words said after the tap, without the cleared ones")
    func clearMidSentence() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "את המספר של"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא"))
        engine.emit(token(open, "את המספר של הרופא שלך", final: true))
        engine.emit(token(UUID(), "שלום", final: true))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["הרופא שלך", "שלום"])
    }

    @Test("clearing twice in one sentence keeps neither cleared part and still shows what came after")
    func clearTwiceMidSentence() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "את המספר של"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא"))
        #expect(await eventually { pipeline.segments.map(\.text) == ["הרופא"] })
        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא שלך", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.map(\.text) == ["שלך"])
    }

    @Test("a second clear after the engine briefly sent a shorter version still keeps every cleared word away")
    func secondClearAfterShorterResend() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "את המספר של הרופא שלך"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא שלך מחר"))
        #expect(await eventually { pipeline.segments.map(\.text) == ["מחר"] })
        engine.emit(token(open, "את המספר של הרופא"))
        #expect(await eventually { pipeline.stats.tokensReceived == 3 })
        #expect(pipeline.segments.map(\.text) == ["מחר"])
        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא שלך מחר בבוקר", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.map(\.text) == ["בבוקר"])
    }

    @Test("a cleared sentence the engine rewrites heavily comes back whole rather than losing what followed")
    func clearMidSentenceRewritten() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "את המספר של"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "עם מספר שלו הרופא", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.map(\.text) == ["עם מספר שלו הרופא"])
    }

    @Test("a finished line that turns out to be only cleared words still finishes what was shown after the tap, at once")
    func clearedFinalFinishesTheLeftover() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "את המספר של"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "את המספר של הרופא שלך"))
        #expect(await eventually { pipeline.segments.map(\.text) == ["הרופא שלך"] })
        #expect(pipeline.segments.first?.isCommitted == false)
        engine.emit(token(open, "עם המספר של", final: true))
        #expect(await eventually(within: .seconds(2)) { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.segments.map(\.text) == ["הרופא שלך"])
    }

    @Test("clearing again after a rewrite came back whole keeps it away, instead of counting the first cleared words twice")
    func clearAgainAfterWholeRewrite() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "את המספר של"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "עם מספר שלו הרופא"))
        #expect(await eventually { pipeline.segments.map(\.text) == ["עם מספר שלו הרופא"] })
        pipeline.clearTranscript()
        engine.emit(token(open, "עם מספר שלו הרופא שלך", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.map(\.text) == ["שלך"])
    }

    @Test("a cleared sentence finished with a word written differently still keeps the cleared words away, and shows only what came after")
    func clearMidSentenceFinishedDifferently() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "אני צריך לקבוע תור לרופא עיניים"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "אני צריכה לקבוע תור לרופא עיניים ביום שלישי", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.map(\.text) == ["ביום שלישי"])

        let other = UUID()
        engine.emit(token(other, "את המספר של"))
        #expect(await eventually { pipeline.segments.count == 2 })
        pipeline.clearTranscript()
        engine.emit(token(other, "עם המספר של", final: true))
        engine.emit(token(UUID(), "שלום", final: true))
        #expect(await eventually { pipeline.segments.map(\.text) == ["שלום"] })
    }

    @Test("a cleared sentence finished with one cleared word left out still keeps the cleared words away")
    func clearMidSentenceFinishedWithAWordLeftOut() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "קבענו תור מחר"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "קבענו מחר בבוקר מוקדם", final: true))
        #expect(await eventually { pipeline.segments.count == 1 })
        #expect(pipeline.segments.map(\.text) == ["בבוקר מוקדם"])
    }

    @Test("a cleared sentence the cloud finishes as one line per speaker keeps the cleared words away from the second speaker's line too")
    func clearedSentenceSplitIntoSpeakerTurns() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "שלום מה שלומך אני בסדר"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "שלום מה שלומך", final: true))
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "אני בסדר גמור", isFinal: true, timestamp: 1_000, startsNewSpeakerTurn: true))
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "איפה היית", isFinal: true, timestamp: 1_000, startsNewSpeakerTurn: true))
        #expect(await eventually { pipeline.segments.count == 2 })
        #expect(pipeline.segments.map(\.text) == ["גמור", "איפה היית"])
    }

    @Test("words shown after a clear are not shown twice when the cloud finishes the sentence with a second speaker")
    func wordsShownAfterClearNotRepeatedBySpeakerTurn() async {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let open = UUID()
        engine.emit(token(open, "שלום מה שלומך אני"))
        #expect(await eventually { pipeline.segments.count == 1 })

        pipeline.clearTranscript()
        engine.emit(token(open, "שלום מה שלומך אני בסדר גמור"))
        #expect(await eventually { pipeline.segments.map(\.text) == ["בסדר גמור"] })
        engine.emit(token(open, "שלום מה", final: true))
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "שלומך אני בסדר גמור ואתה", isFinal: true, timestamp: 1_000, startsNewSpeakerTurn: true))
        engine.emit(token(UUID(), "איפה היית", final: true))
        #expect(await eventually { pipeline.segments.last?.text == "איפה היית" })
        #expect(pipeline.segments.map(\.text) == ["בסדר גמור", "ואתה", "איפה היית"])
    }
}

@Suite("CaptionPipeline thanks on a quiet room")
@MainActor
struct CaptionPipelineSilencePhraseTests {
    @Test("thanks invented again and again while nobody talks shows once, and real speech after it shows")
    func thanksLoop() async {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled)
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        for _ in 0..<4 {
            engine.emit(TranscriptToken(utteranceID: UUID(), text: "תודה.", isFinal: true, timestamp: 1))
        }
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "תודה. תודה. תודה.", isFinal: true, timestamp: 2))
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "מה שלומך היום?", isFinal: true, timestamp: 3))
        #expect(await eventually { pipeline.segments.map(\.text) == ["תודה.", "מה שלומך היום?"] })
    }

    @Test("a final suppressed as a repeated thanks still commits the words already shown, without waiting on the stale-commit safety net")
    func suppressedFinalStillCommits() async {
        let engine = FakeEngine()
        // The clock agrees with the tokens' times: against today's date every
        // line looked decades quiet, so on a slow CI machine the stale-commit
        // safety net finished it before the final and counted it twice.
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: FakeEmbedder(), recovery: .disabled, audioWatchdog: .disabled, now: { 1 })
        defer { pipeline.stop() }
        await pipeline.start(settings: .default)
        let id = UUID()
        engine.emit(TranscriptToken(utteranceID: id, text: "תודה", isFinal: false, timestamp: 0))
        #expect(await eventually { pipeline.segments.count == 1 })
        engine.emit(TranscriptToken(utteranceID: id, text: "תודה. תודה.", isFinal: true, timestamp: 1))
        #expect(await eventually { pipeline.segments.first?.isCommitted == true })
        #expect(pipeline.segments.first?.text == "תודה")
        // Counted as finished, so VoiceOver reads it now, not when the
        // next line ends.
        #expect(pipeline.committedLineCount == 1)
        #expect(pipeline.stats.segmentsCommitted == 1)
    }
}

@Suite("CaptionPipeline lines cut off mid-sentence")
@MainActor
struct CaptionPipelineOpenLineTests {
    private func startWithOpenLine() async -> (CaptionPipeline, FakeEngine, UUID) {
        let engine = FakeEngine()
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled,
            // Held still: on a busy machine the check for stale lines closed
            // the line before the test had paused or stopped anything.
            now: { 1_000 }
        )
        await pipeline.start(settings: .default)
        let utterance = UUID()
        engine.emit(TranscriptToken(utteranceID: utterance, text: "הרופא אמר ש", isFinal: false, timestamp: 1_000))
        _ = await eventually { pipeline.segments.count == 1 }
        return (pipeline, engine, utterance)
    }

    @Test("pausing finishes the line that was being written")
    func pauseFinishesLine() async {
        let (pipeline, _, _) = await startWithOpenLine()
        defer { pipeline.stop() }
        #expect(pipeline.segments.first?.isCommitted == false)
        #expect(pipeline.stats.hasOpenLine)

        pipeline.pause()
        #expect(pipeline.segments.first?.isCommitted == true)
        #expect(pipeline.segments.first?.text == "הרופא אמר ש" + CaptionStabilizer.cutOffMark)
        #expect(pipeline.stats.segmentsCommitted == 1)
        #expect(pipeline.stats.hasOpenLine == false)
    }

    @Test("stopping finishes it too, and a line already final isn't counted twice")
    func stopFinishesLine() async {
        let (pipeline, engine, _) = await startWithOpenLine()
        defer { pipeline.stop() }
        engine.emit(TranscriptToken(utteranceID: UUID(), text: "כן", isFinal: true, timestamp: 1_000))
        _ = await eventually { pipeline.segments.count == 2 }
        #expect(pipeline.stats.segmentsCommitted == 1)

        pipeline.stop()
        let allFinished = pipeline.segments.allSatisfy { $0.isCommitted }
        #expect(allFinished)
        #expect(pipeline.stats.segmentsCommitted == 2)
    }
}
