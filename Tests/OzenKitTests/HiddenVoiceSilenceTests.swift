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
          arguments: [0, 9_600, 35_200, 35_201, 36_000, 36_400])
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

        let background: Float = quietSamples == 9_600 ? 0.0035 : 0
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
        let room: Float = quietSamples == 36_400 ? 0.0005 : 0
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

    @Test("A small rise or a changing voice before a loud word cannot be trimmed as room noise")
    func quietVoice() {
        var detector = EnergyVoiceDetector()
        for _ in 0..<6 { detector.isSpeech(Array(repeating: 0.0035, count: 1_600)) }
        detector.isSpeech(Array(repeating: 0.016, count: 1_600))
        #expect(detector.roomBeforeRise(samples: 9_600) == nil)
        detector.isSpeech(Array(repeating: 0.25, count: 1_600))
        #expect(detector.roomBeforeRise(samples: 11_200) == nil)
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
