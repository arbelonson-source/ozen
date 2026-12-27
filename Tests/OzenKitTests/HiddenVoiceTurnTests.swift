import Foundation
import Observation
import Testing
@testable import OzenKit

@Suite("A speaker change after a guest's first words are visible")
@MainActor
struct HiddenVoiceTurnTests {
    @Test("A weak reader window holds the partial until the next window identifies the speaker",
          arguments: [true, false], [true, false])
    func weakReaderAtDeadline(guest: Bool, lateFinal: Bool) async throws {
        try await checkDeadline(guest: guest, lateFinal: lateFinal, lateWindow: false)
    }

    @Test("A provisional caption waits when the next voice sample has not arrived", arguments: [true, false])
    func provisionalReader(guest: Bool) async throws {
        try await checkDeadline(guest: guest, lateFinal: true, lateWindow: true)
    }

    private func checkDeadline(guest: Bool, lateFinal: Bool, lateWindow: Bool) async throws {
        struct Reader: SpeakerEmbedding {
            let scores: [Float]
            var embeddingLength: Int? { 512 }

            func embed(samples: [Float], sampleRate: Double) -> [Float]? {
                guard let x = samples.first, let index = scores.firstIndex(of: x) else { return nil }
                // Same reader direction, shared voice features and independent noise.
                let y: Float = index == 1 ? 0.45 : 0.50
                var voice = [Float](repeating: 0, count: 512)
                voice[0] = x
                voice[1] = y
                voice[index + 2] = (1 - x * x - y * y).squareRoot()
                return voice
            }
        }
        let clock = TestClock(), audio = FakeAudioCapturer()
        let reader = Reader(scores: [0.676, 0.345, guest ? 0.25 : 0.627])
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in FakeEngine() }, embedder: reader,
            recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        defer { pipeline.stop() }
        var settings = AppSettings.default
        let profile: [Float] = [1] + [Float](repeating: 0, count: 511)
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: profile, hidden: true)]
        settings.keywordAlerts = [KeywordAlert(phrase: "Tomorrow")]
        await pipeline.start(settings: settings)
        var alerts: [UUID] = []
        pipeline.onKeywordHits = { _, line in alerts.append(line.id) }
        let deadline = clock.now + (lateFinal ? 6.1 : HiddenVoice.longestWait)
        withObservationTracking {
            _ = pipeline.segments
            _ = pipeline.keywordHits
        } onChange: {
            if !guest || clock.now <= deadline { Issue.record("A caption or alert escaped before guest confirmation") }
        }

        let id = UUID(), text = "Tomorrow morning at nine"
        var partial = token(id, lateFinal ? "Tomorrow morning" : text, at: clock.now)
        if lateFinal {
            partial.speechStartSample = 0
            partial.speechEndSample = 48_000
        }
        pipeline.handle(token: partial)
        // At four seconds only the first two 1.5-second windows have scores.
        audio.push(Array(repeating: reader.scores[0], count: 24_000))
        audio.push(Array(repeating: reader.scores[1], count: 24_000))
        if !lateWindow { audio.push(Array(repeating: reader.scores[2], count: 16_000)) }
        let expectedChunks = lateWindow ? 2 : 3
        try #require(await eventually { pipeline.stats.speechChunks == expectedChunks && !pipeline.isReadingVoice })
        clock.advance(HiddenVoice.longestWait)
        pipeline.commitStaleSegments()
        #expect(pipeline.segments.isEmpty)
        #expect(alerts.isEmpty)

        if lateWindow {
            clock.advance(2.1)
            pipeline.commitStaleSegments()
            #expect(pipeline.segments.isEmpty)
            #expect(alerts.isEmpty)
            audio.push(Array(repeating: reader.scores[2], count: 16_000))
        }
        clock.advance(0.5)
        audio.push(Array(repeating: reader.scores[2], count: 8_000))
        try #require(await eventually { pipeline.stats.speechChunks == 4 && !pipeline.isReadingVoice })
        let expected = guest ? [id] : []
        var final = token(id, text, final: true, at: clock.now)
        if lateFinal {
            clock.advance(1.6)
            pipeline.commitStaleSegments()
            #expect(pipeline.segments.isEmpty)
            #expect(alerts.isEmpty)
            clock.advance(0.5)
            final.speechStartSample = 0
            final.speechEndSample = 72_000
        } else {
            #expect(pipeline.segments.map(\.id) == expected)
        }
        pipeline.handle(token: final)
        #expect(pipeline.segments.map(\.id) == expected)
        #expect(pipeline.committedLineCount == expected.count)
        #expect(pipeline.keywordHits.map(\.segmentID) == expected)
        #expect(alerts == expected)
    }

    @Test("Only the guest can extend a visible partial on the same utterance", arguments: [true, false])
    func sameUtteranceAfterDeadline(reader: Bool) async throws {
        let clock = TestClock()
        let (pipeline, audio, _) = makePipeline(now: { clock.now })
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        await pipeline.start(settings: settings)

        let id = UUID()
        let prefix = "The last bus leaves at six"
        let extended = prefix + " and the train at seven"
        pipeline.handle(token: token(id, prefix, at: clock.now))
        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        audio.push(Array(repeating: -0.5, count: 24_000))
        try #require(await eventually {
            pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 1
        })
        clock.advance(HiddenVoice.longestWait)
        pipeline.commitStaleSegments()
        try #require(pipeline.segments.map(\.text) == [prefix])
        try #require(pipeline.segments.first?.isCommitted == false)

        var snapshots: [[String]] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            snapshots.append(pipeline?.segments.map(\.text) ?? [])
        }
        pipeline.handle(token: token(id, extended, at: clock.now))
        #expect(pipeline.segments.map(\.text) == [prefix])
        let window = [Float](repeating: reader ? 0.5 : -0.5, count: 24_000)
        for index in 1...2 {
            clock.advance(1.5)
            audio.push(window)
            try #require(await eventually {
                pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + 1 + index
            })
        }
        pipeline.handle(token: token(id, extended, final: true, at: clock.now))
        clock.advance(HiddenVoice.longestWait)
        pipeline.commitStaleSegments()

        let expected = reader ? prefix : extended
        #expect(snapshots.allSatisfy { $0 == [prefix] || $0 == [expected] })
        #expect(snapshots.last == [expected])
        #expect(pipeline.segments.map(\.text) == [expected])
        #expect(pipeline.segments.first?.isSettled == true)
        #expect(pipeline.committedLineCount == 1)
    }
}
