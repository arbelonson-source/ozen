import Foundation
import Observation
import OzenKit
import OzenPlatform
import Testing

@Suite("Real speaker audio in live captions")
struct HiddenReaderAudioTests {
    @Test("Only the guest reaches captions and name alerts for the same words", arguments: [true, false])
    func readerAndGuest(reader: Bool) async throws {
        try await Self.check([reader ? .reader : .guest])
    }

    @Test("The guest can repeat the same words after a hidden reader without losing a caption or alert")
    func returningGuest() async throws {
        try await Self.check([.guest, .reader, .guest])
    }

    private enum Voice: Equatable, Sendable { case reader, guest }

    private static func check(_ turns: [Voice]) async throws {
        let embedder = try #require(CAMPlusPlusSpeakerEmbedder())
        let fixture = try SpeakerFixtureLoading.load()
        try #require(fixture.sampleRate == 16_000)
        func window(_ key: String) throws -> [Float] {
            let clip = try #require(fixture.clips[key])
            let samples = try SpeakerFixtureLoading.readSamples(named: clip.wavFile)
            try #require(samples.count >= 24_000)
            return Array(samples.prefix(24_000))
        }

        let first = try window("speakerA_clip1")
        let second = try window("speakerA_clip2")
        let guest = try window("speakerB_clip1")
        var settings = AppSettings.default
        settings.speakerProfiles = try [first, second].map { samples in
            let voice = try #require(embedder.embed(samples: samples, sampleRate: fixture.sampleRate))
            return SpeakerProfile(name: "Reader", embedding: voice, hidden: true)
        }
        settings.keywordAlerts = [KeywordAlert(phrase: "Dana")]
        try await replay(turns, reader: [first, second], guest: guest, embedder: embedder, settings: settings)
    }

    @MainActor
    private static func replay(_ turns: [Voice], reader: [[Float]], guest: [Float],
                               embedder: CAMPlusPlusSpeakerEmbedder, settings: AppSettings) async throws {
        let audio = FakeAudioCapturer()
        let engine = FakeEngine()
        let clock = TestClock()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: embedder,
            recovery: .disabled, audioWatchdog: .disabled, now: { clock.now }
        )
        for profile in settings.speakerProfiles { pipeline.enroll(profile: profile) }
        await pipeline.start(settings: settings)
        defer { if pipeline.phase != .idle { pipeline.stop() } }
        let words = "Dana is coming tomorrow"
        var guests: [UUID] = []
        var shown: [UUID] = []
        var alerts: [UUID] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            let lines = pipeline?.segments ?? []
            let ids = lines.map(\.id)
            #expect(ids == shown || ids == guests)
            #expect(lines.allSatisfy { $0.isCommitted && $0.text == words })
            shown = ids
        }
        pipeline.onKeywordHits = { hits, line in
            #expect(hits.map(\.segmentID) == [line.id])
            #expect(line.text == words)
            alerts.append(line.id)
        }
        if turns == [.reader] {
            withObservationTracking {
                _ = pipeline.segments
                _ = pipeline.keywordHits
            } onChange: {
                Issue.record("The hidden reader reached the caption or alert state")
            }
        }

        @MainActor func checkGuests() {
            #expect(pipeline.segments.map(\.id) == guests)
            #expect(pipeline.segments.allSatisfy { $0.isCommitted && $0.text == words })
            #expect(pipeline.committedLineCount == guests.count)
            #expect(pipeline.keywordHits.map(\.segmentID) == guests)
            #expect(shown == guests)
            #expect(alerts == guests)
        }

        for (turn, voice) in turns.enumerated() {
            let id = UUID()
            engine.emit(token(id, "Dana is", at: clock.now))
            engine.emit(TranscriptToken(
                utteranceID: id, text: words, isFinal: true, timestamp: clock.now,
                speechStartSample: turn * 48_000, speechEndSample: (turn + 1) * 48_000
            ))
            try #require(await eventually { pipeline.stats.tokensReceived == (turn + 1) * 2 })
            checkGuests()

            if voice == .guest { guests.append(id) }
            let windows = voice == .reader ? reader : [guest, guest]
            let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
            for window in windows { audio.push(window) }
            try #require(await eventually {
                pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + windows.count
            })
            checkGuests()
            clock.advance(3)
        }
        clock.advance(HiddenVoice.longestWait * 2)
        pipeline.commitStaleSegments()
        pipeline.stop()
        checkGuests()
    }
}
