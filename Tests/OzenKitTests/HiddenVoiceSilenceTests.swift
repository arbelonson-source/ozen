import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("Voice matching after a quiet stretch")
struct HiddenVoiceSilenceTests {
    enum Ending: CaseIterable, Sendable {
        case reader, profileChanged, untimedReader, overlappingUntimedReader, overlappingStop, samePreview
        case guest, replacement
    }

    @Test("A timed reader prefix stays private until a guest finishes or replaces it", arguments: Ending.allCases)
    func guestAfterQuietReaderTail(ending: Ending) async throws {
        struct Voices: SpeakerEmbedding {
            var embeddingLength: Int? { 512 }
            func embed(samples: [Float], sampleRate: Double) -> [Float]? {
                var voice = [Float](repeating: 0, count: 512)
                if samples.contains(0.0004) {
                    voice[0] = 0.48
                    voice[1] = 0.88
                } else {
                    voice[samples.first == 0.25 ? 0 : 2] = 1
                }
                return voice
            }
        }
        let audio = FakeAudioCapturer(), engine = FakeEngine(), clock = TestClock()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: Voices(),
            recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        let profile: [Float] = [1] + [Float](repeating: 0, count: 511)
        var other = profile
        other[0] = 0
        other[3] = 1
        settings.speakerProfiles = [
            SpeakerProfile(name: "Reader", embedding: profile, hidden: true),
            SpeakerProfile(name: "Other", embedding: other, hidden: true)
        ]
        settings.keywordAlerts = [KeywordAlert(phrase: "Tomorrow"), KeywordAlert(phrase: "train")]
        var alerts: [UUID] = []
        pipeline.onKeywordHits = { _, line in alerts.append(line.id) }
        await pipeline.start(settings: settings)
        let id = UUID()
        let overlap = [.overlappingUntimedReader, .overlappingStop, .samePreview].contains(ending)
        pipeline.handle(token: TranscriptToken(
            utteranceID: id, text: "Tomorrow", isFinal: false, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: overlap ? 52_800 : 35_200
        ))
        let readerAudio = [Float](repeating: 0.25, count: 35_200) + [Float](repeating: 0.0004, count: 12_800)
        let input = overlap ? readerAudio + [Float](repeating: -0.5, count: 4_800) : readerAudio
        for start in stride(from: 0, to: input.count, by: 1_600) {
            audio.push(Array(input[start..<(start + 1_600)]))
        }
        try #require(await eventually {
            pipeline.stats.audioChunksReceived == audio.chunksPushed && !pipeline.isReadingVoice &&
                engine.samplesSeen.count == input.count
        })
        #expect(engine.samplesSeen == input)
        #expect(pipeline.speakerClusters.map(\.sampleCount) == [2])
        clock.advance(HiddenVoice.longestWait)
        pipeline.commitStaleSegments()
        #expect(pipeline.segments.isEmpty)
        #expect(alerts.isEmpty)

        clock.advance(0.5)
        if ending == .profileChanged {
            settings.speakerProfiles[0].hidden = false
            pipeline.setSpeakerProfiles(settings.speakerProfiles)
            #expect(pipeline.segments.isEmpty)
        }
        let guest = ending == .guest || ending == .replacement
        let final = ending == .replacement ? "The train leaves at six" : (guest ? "Tomorrow morning at nine" : "Tomorrow")
        let nextVoice = guest || ending == .untimedReader
        if overlap {
            for _ in 0..<3 { audio.push(Array(repeating: -0.5, count: 1_600)) }
            for _ in 0..<9 { audio.push(Array(repeating: 0.0004, count: 1_600)) }
        } else {
            audio.push(Array(repeating: nextVoice ? -0.5 : 0.25, count: 24_000))
        }
        try #require(await eventually {
            pipeline.speakerClusters.map(\.sampleCount).reduce(0, +) == 3 && !pipeline.isReadingVoice
        })
        if overlap {
            #expect(pipeline.speakerClusters.count == 2)
            #expect(pipeline.segments.isEmpty)
            #expect(alerts.isEmpty)
        }
        if ending == .overlappingStop {
            pipeline.stop()
        } else {
            let untimed = ending == .untimedReader || ending == .overlappingUntimedReader
            pipeline.handle(token: TranscriptToken(
                utteranceID: id, text: final, isFinal: true, timestamp: clock.now,
                speechStartSample: untimed ? nil : (ending == .replacement ? 48_000 : 0),
                speechEndSample: untimed ? nil : (ending == .samePreview ? 52_800 : 72_000)
            ))
        }
        #expect(pipeline.segments.map(\.text) == (guest ? [final] : []))
        #expect(pipeline.committedLineCount == (guest ? 1 : 0))
        #expect(alerts == (guest ? [id] : []))
    }

    @Test("Two reader windows stay intact when speech starts within a microphone buffer",
          arguments: [0, 9_600, 10_880, 11_040, 23_520, 23_680, 23_840, 35_200, 35_201, 36_000, 36_400])
    func readerAfterSilence(quietSamples: Int) async throws {
        let clock = TestClock()
        let (pipeline, audio, _) = makePipeline(now: { clock.now })
        defer { pipeline.stop() }
        var settings = AppSettings.default
        // FakeEmbedder recognizes this voice only when the entire window
        // is 0.25. Carrying silence into the first window changes its ID.
        let reader = SpeakerProfile(name: "Reader", embedding: [0, 0, 1], hidden: true)
        settings.speakerProfiles = [reader]
        await pipeline.start(settings: settings)
        try #require(pipeline.phase.isListening)
        var shown: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.append(contentsOf: pipeline?.segments.map(\.id) ?? [])
        }

        let background: Float = [10_880, 11_040, 23_520, 23_680, 23_840].contains(quietSamples) ? 0.019 : (quietSamples == 9_600 ? 0.0035 : 0)
        for _ in 0..<(quietSamples / 1_600) {
            audio.push(Array(repeating: background, count: 1_600))
        }
        clock.advance(Double(quietSamples) / 16_000)
        let words = "We can meet tomorrow"
        let end = quietSamples + 48_000
        pipeline.handle(token: TranscriptToken(
            utteranceID: UUID(), text: words, isFinal: true, timestamp: clock.now,
            speechStartSample: quietSamples, speechEndSample: end
        ))
        let room: Float = quietSamples == 36_400 ? 0.0005 : background
        let speech = [Float](repeating: room, count: quietSamples % 1_600) + [Float](repeating: 0.25, count: 48_000)
        for start in stride(from: 0, to: speech.count, by: 1_600) {
            audio.push(Array(speech[start..<min(speech.count, start + 1_600)]))
        }
        try #require(await eventually {
            pipeline.stats.audioChunksReceived == audio.chunksPushed && !pipeline.isReadingVoice
        })
        clock.advance(HiddenVoice.longestWait + 0.1)
        pipeline.commitStaleSegments()
        #expect(pipeline.speakerClusters.map(\.sampleCount) == [2])
        #expect(pipeline.speakerClusters.first?.centroid == reader.embedding)
        #expect(pipeline.segments.isEmpty)
        #expect(shown.isEmpty)

        let guest = UUID()
        pipeline.handle(token: TranscriptToken(
            utteranceID: guest, text: words, isFinal: true, timestamp: clock.now,
            speechStartSample: end, speechEndSample: end + 24_000
        ))
        for _ in 0..<15 { audio.push(Array(repeating: -0.5, count: 1_600)) }
        try #require(await eventually {
            pipeline.stats.audioChunksReceived == audio.chunksPushed && !pipeline.isReadingVoice
        })
        #expect(pipeline.segments.map(\.id) == [guest])
        #expect(shown.last == guest)
    }

    enum LastWindow: CaseIterable, Sendable {
        case reader, guest, stalledReader, stalledGuest, lateGuest
    }

    @Test("A timed final waits for the last voice window without exposing an unfinished reader match",
          arguments: [683, 1_600], LastWindow.allCases)
    func bufferedFinal(bufferSize: Int, last: LastWindow) async throws {
        struct Voices: SpeakerEmbedding {
            var embeddingLength: Int? { 512 }
            var recommendedSimilarityThreshold: Float { 0.5 }
            func embed(samples: [Float], sampleRate: Double) -> [Float]? {
                var vector = [Float](repeating: 0, count: 512)
                if samples.contains(-0.5) {
                    vector[2] = 1
                } else {
                    let score: Float = samples.contains(0.4) ? 0.42 : (samples.contains(0.3) ? 0.345 : 0.9)
                    vector[0] = score
                    vector[1] = (1 - score * score).squareRoot()
                }
                return vector
            }
        }

        let clock = TestClock()
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in FakeEngine() }, embedder: Voices(),
            recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        let reader = SpeakerProfile(name: "Reader", embedding: [1] + [Float](repeating: 0, count: 511), hidden: true)
        settings.speakerProfiles = [reader]
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        await pipeline.start(settings: settings)
        try #require(pipeline.phase.isListening)
        var shown = false
        var alerted = false
        pipeline.onCaptionsChanged = { [weak pipeline] in
            if pipeline?.segments.isEmpty == false { shown = true }
        }
        pipeline.onKeywordHits = { hits, _ in if !hits.isEmpty { alerted = true } }
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        let start = 7_600
        let speechEnd = start + 72_000 + 10_400
        let end = speechEnd + 4_800
        let arrived = speechEnd + 12_800
        let id = UUID()
        let words = "Dana is coming tomorrow"
        var samples = [Float](repeating: 0.0002, count: start)
        let guest = last == .guest || last == .stalledGuest
        let stalled = last == .stalledReader || last == .stalledGuest || last == .lateGuest
        samples += [Float](repeating: 0.4, count: 24_000)
        samples += [Float](repeating: 0.6, count: 24_000)
        samples += [Float](repeating: stalled ? (guest ? -0.5 : 0.3) : 0.4, count: 24_000)
        samples += [Float](repeating: last == .guest ? -0.5 : 0.6, count: 10_400)
        samples += [Float](repeating: 0.0002, count: 13_600)
        let preview = start + 16_000
        var offset = 0
        func feed(through limit: Int) {
            while offset < limit {
                let next = min(offset + bufferSize, limit)
                audio.push(Array(samples[offset..<next]))
                offset = next
            }
        }
        feed(through: preview)
        try #require(await eventually { pipeline.stats.audioChunksReceived == audio.chunksPushed })
        pipeline.handle(token: TranscriptToken(
            utteranceID: id, text: "Dana is", isFinal: false, timestamp: clock.now,
            speechStartSample: start, speechEndSample: preview
        ))
        feed(through: arrived)
        try #require(await eventually {
            pipeline.stats.audioChunksReceived == audio.chunksPushed && !pipeline.isReadingVoice &&
                pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 3
        })
        clock.advance(Double(arrived - preview) / 16_000)
        pipeline.handle(token: TranscriptToken(
            utteranceID: id, text: words, isFinal: last != .lateGuest, timestamp: clock.now,
            speechStartSample: start, speechEndSample: end
        ))
        #expect(!shown && !alerted)
        #expect(pipeline.segments.isEmpty)
        if stalled {
            clock.advance(HiddenVoice.longestWait)
            pipeline.commitStaleSegments()
            #expect(shown == guest)
            #expect(alerted == guest)
        }
        feed(through: samples.count)
        try #require(await eventually {
            pipeline.stats.audioChunksReceived == audio.chunksPushed && !pipeline.isReadingVoice &&
                pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 4
        })
        pipeline.commitStaleSegments()
        #expect(shown == guest)
        #expect(alerted == guest)
        #expect(pipeline.segments.map(\.text) == (guest ? [words] : []))
        if last == .lateGuest {
            // The recognizer replaces the slow preview with a guest's
            // reply on the same ID, now scoped to the guest alone.
            audio.push(Array(repeating: -0.5, count: 24_000))
            try #require(await eventually {
                pipeline.stats.audioChunksReceived == audio.chunksPushed && !pipeline.isReadingVoice &&
                    pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 5
            })
            #expect(!shown && !alerted)
            clock.advance(1.5)
            let reply = "Dana is already here"
            pipeline.handle(token: TranscriptToken(
                utteranceID: id, text: reply, isFinal: true, timestamp: clock.now,
                speechStartSample: samples.count, speechEndSample: samples.count + 24_000
            ))
            #expect(pipeline.segments.map(\.text) == [reply])
            #expect(pipeline.keywordHits.map(\.segmentID) == [id])
            #expect(shown && alerted)
        }
    }

    enum ShortTail: CaseIterable, Sendable {
        case reader, previewedReader, guest, previewedGuest, savedGuest, separateGuest, shortGuest
        case unhiddenReader, unhiddenGuest, unhiddenSeparateGuest, similarGuest, closerGuest, renamedReader, renamedGuest
        case ambiguousGuest
    }

    @Test("A short last word stays with the hidden reader unless another voice is clear",
          arguments: ShortTail.allCases)
    func shortLastWord(tail: ShortTail) async throws {
        // Sample values mark who is speaking: 0.25 and 0.3 are the reader's
        // two full windows, 0.2 the reader's last word, negative a guest.
        struct Voices: SpeakerEmbedding {
            var embeddingLength: Int? { 512 }
            var recommendedSimilarityThreshold: Float { 0.5 }
            func embed(samples: [Float], sampleRate: Double) -> [Float]? {
                var vector = [Float](repeating: 0, count: 512)
                let savedGuest = samples.contains(-0.2), unknownGuest = samples.contains(-0.15)
                let shortGuest = samples.contains(-0.1), similarGuest = samples.contains(-0.08)
                let closerGuest = samples.contains(-0.06), ambiguousGuest = samples.contains(-0.07)
                let ending = savedGuest || unknownGuest || shortGuest || similarGuest || closerGuest || ambiguousGuest ||
                    samples.contains(0.2)
                let reader = samples.contains(0.25) || samples.contains(0.3)
                if ending && !reader {
                    if savedGuest {
                        vector[3] = 1
                    } else if unknownGuest {
                        vector[4] = 1
                    } else if ambiguousGuest {
                        vector[0] = samples.count < 24_000 ? 0.45 : 0.42
                        vector[1] = samples.count < 24_000 ? 0.40 : 0
                        vector[4] = (1 - vector[0] * vector[0] - vector[1] * vector[1]).squareRoot()
                    } else if similarGuest || (closerGuest && samples.count == 24_000) {
                        // One guest shares a feature. Padding favors the other saved voice.
                        vector[0] = 0.23
                        vector[2] = similarGuest ? 0.50 : 0.94
                        vector[similarGuest ? 4 : 3] = (1 - vector[0] * vector[0] - vector[2] * vector[2]).squareRoot()
                    } else {
                        vector[0] = shortGuest && samples.count < 24_000 ? 0.07 : 0.23
                        vector[2] = (1 - vector[0] * vector[0]).squareRoot()
                    }
                } else {
                    // A full window reaching the last word still hears the reader.
                    vector[0] = ending ? (unknownGuest ? 0.23 : 0.70) : (samples.contains(0.3) ? 0.69 : 0.79)
                    // The reader's two short excerpts have a feature in common.
                    if ending {
                        vector[2] = 0.30
                    } else if samples.count < 24_000 {
                        vector[2] = 0.50
                    }
                    vector[1] = (1 - vector[0] * vector[0] - vector[2] * vector[2]).squareRoot()
                }
                return vector
            }
        }

        let audio = FakeAudioCapturer(), engine = FakeEngine(), clock = TestClock()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: Voices(),
            recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        var reader = [Float](repeating: 0, count: 512)
        reader[0] = 1
        var other = [Float](repeating: 0, count: 512)
        other[3] = 1
        settings.speakerProfiles = [
            SpeakerProfile(name: "Reader", embedding: reader, hidden: true),
            SpeakerProfile(name: "Guest", embedding: other, hidden: false)
        ]
        if tail == .renamedReader {
            // A saved voice from another model must not break a name-only edit.
            settings.speakerProfiles.append(SpeakerProfile(name: "Other", embedding: [1, 0], hidden: true))
        }
        settings.keywordAlerts = [KeywordAlert(phrase: "Tomorrow")]
        await pipeline.start(settings: settings)
        try #require(pipeline.phase.isListening)
        var shown: [[String]] = []
        var alerts: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            if let texts = pipeline?.segments.map(\.text), !texts.isEmpty { shown.append(texts) }
        }
        pipeline.onKeywordHits = { hits, line in if !hits.isEmpty { alerts.append(line.id) } }

        let guest = [ShortTail.guest, .previewedGuest, .savedGuest, .shortGuest, .unhiddenGuest, .similarGuest, .closerGuest, .renamedGuest, .ambiguousGuest].contains(tail)
        let marker: Float = switch tail {
        case .savedGuest: -0.2
        case .shortGuest, .unhiddenGuest: -0.1
        case .similarGuest, .renamedGuest: -0.08
        case .closerGuest: -0.06
        case .ambiguousGuest: -0.07
        default: guest ? -0.15 : 0.2
        }
        let input = [Float](repeating: 0.25, count: 24_000) + [Float](repeating: 0.3, count: 24_000) +
            [Float](repeating: marker, count: 10_080) + [Float](repeating: 0.0002, count: 13_920)
        func feed(_ range: Range<Int>) async throws {
            for start in stride(from: range.lowerBound, to: range.upperBound, by: 1_600) {
                audio.push(Array(input[start..<(start + 1_600)]))
            }
            try #require(await eventually {
                pipeline.stats.audioChunksReceived == audio.chunksPushed && !pipeline.isReadingVoice &&
                    engine.samplesSeen.count == range.upperBound
            })
        }

        let id = UUID()
        try await feed(0..<48_000)
        if tail == .renamedReader || tail == .renamedGuest {
            settings.speakerProfiles[0].name = "Listener"
            pipeline.setSpeakerProfiles(settings.speakerProfiles)
        }
        if tail == .previewedReader || tail == .previewedGuest {
            pipeline.handle(token: TranscriptToken(
                utteranceID: id, text: "Tomorrow", isFinal: false, timestamp: clock.now,
                speechStartSample: 0, speechEndSample: 48_000
            ))
            #expect(pipeline.segments.isEmpty)
            #expect(alerts.isEmpty)
        }
        let separate = tail == .separateGuest || tail == .unhiddenSeparateGuest
        if separate {
            pipeline.handle(token: TranscriptToken(
                utteranceID: id, text: "Tomorrow", isFinal: true, timestamp: clock.now,
                speechStartSample: 0, speechEndSample: 48_000
            ))
            #expect(pipeline.segments.isEmpty)
            #expect(alerts.isEmpty)
        }
        try await feed(48_000..<input.count)
        if tail == .unhiddenReader || tail == .unhiddenGuest || tail == .unhiddenSeparateGuest {
            settings.speakerProfiles[0].hidden = false
            pipeline.setSpeakerProfiles(settings.speakerProfiles)
        }

        let words = "Tomorrow morning"
        let line = separate ? UUID() : id
        let visible = guest || separate
        pipeline.handle(token: TranscriptToken(
            utteranceID: line, text: words, isFinal: true, timestamp: clock.now,
            speechStartSample: separate ? 48_000 : 0, speechEndSample: 58_080
        ))
        try #require(await eventually { !pipeline.isReadingVoice })
        #expect(shown.first == (visible ? [words] : nil))
        #expect(pipeline.segments.map(\.text) == (visible ? [words] : []))
        #expect(alerts == (visible ? [line] : []))

        pipeline.stop()
        #expect(shown.first == (visible ? [words] : nil))
        #expect(pipeline.segments.map(\.text) == (visible ? [words] : []))
        #expect(alerts == (visible ? [line] : []))
        if separate { #expect(pipeline.committedLineCount == 1) }
    }

    @Test("A small rise or a changing voice before a loud word cannot be trimmed as room noise")
    func quietVoice() {
        var detector = EnergyVoiceDetector()
        for _ in 0..<6 { detector.isSpeech(Array(repeating: 0.0035, count: 1_600)) }
        let soft = [Float](repeating: 0.016, count: 1_600)
        let loud = [Float](repeating: 0.25, count: 1_600)
        detector.isSpeech(soft)
        #expect(detector.roomBeforeRise(samples: 9_600, chunk: soft, frame: 160) == nil)
        detector.isSpeech(loud)
        #expect(detector.roomBeforeRise(samples: 11_200, chunk: loud, frame: 160) == nil)
    }

    @Test("A single loud frame or a voice already underway does not erase quiet speech")
    func falseRise() {
        let click = [Float](repeating: 0.0035, count: 1_440) + [Float](repeating: 0.045, count: 160)
        let voice = [Float](repeating: 0.010, count: 1_280) + [Float](repeating: 0.030, count: 320)
        for chunk in [click, voice] {
            var detector = EnergyVoiceDetector()
            for _ in 0..<6 { detector.isSpeech(Array(repeating: 0.0035, count: 1_600)) }
            let heard = detector.isSpeech(chunk)
            #expect(heard)
            let rise = detector.roomBeforeRise(samples: 9_600, chunk: chunk, frame: 160)
            #expect(rise?.pending != false)
            let quiet = [Float](repeating: 0.0035, count: 1_600)
            detector.isSpeech(quiet)
            #expect(detector.roomBeforeRise(samples: 11_200, chunk: quiet, frame: 160, edge: rise) == nil)
        }
    }

    @Test("Only replies too short for a full voice window use the early check", arguments: [4, 9])
    func shortWindow(chunks: Int) async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        var settings = AppSettings.default
        let reader = SpeakerProfile(name: "Reader", embedding: [0, 0, 1], hidden: true)
        settings.speakerProfiles = [reader]
        await pipeline.start(settings: settings)
        for _ in 0..<chunks { audio.push(Array(repeating: 0.25, count: 1_600)) }
        for _ in 0..<3 { audio.push(Array(repeating: 0.0005, count: 1_600)) }
        try #require(await eventually {
            pipeline.stats.audioChunksReceived == audio.chunksPushed && !pipeline.isReadingVoice
        })
        #expect(pipeline.speakerClusters.count == (chunks == 4 ? 1 : 0))
        if chunks == 9 {
            for _ in 0..<3 { audio.push(Array(repeating: 0.0005, count: 1_600)) }
            try #require(await eventually { pipeline.speakerClusters.count == 1 })
        }
    }
}
