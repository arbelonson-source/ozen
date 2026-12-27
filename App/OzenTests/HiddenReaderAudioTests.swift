import Foundation
import Observation
import OzenKit
import OzenPlatform
import Testing

@Suite("Real speaker audio in live captions")
struct HiddenReaderAudioTests {
    @Test("Only the guest reaches captions and name alerts for the same words", arguments: [true, false])
    func readerAndGuest(reader: Bool) async throws {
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
        let windows = reader ? [first, second] : [guest, guest]
        try await Self.replay(windows, embedder: embedder, settings: settings, reader: reader)
    }

    @MainActor
    private static func replay(_ windows: [[Float]], embedder: CAMPlusPlusSpeakerEmbedder,
                               settings: AppSettings, reader: Bool) async throws {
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
        var shown: [String] = []
        var alerts: [String] = []
        pipeline.onCaptionsChanged = { [weak pipeline] in
            shown.append(contentsOf: pipeline?.segments.map(\.text) ?? [])
        }
        pipeline.onKeywordHits = { _, line in alerts.append(line.text) }
        if reader {
            withObservationTracking {
                _ = pipeline.segments
                _ = pipeline.keywordHits
            } onChange: {
                Issue.record("The hidden reader reached the caption or alert state")
            }
        }

        let id = UUID()
        let words = "Dana is coming tomorrow"
        engine.emit(token(id, "Dana is", at: clock.now))
        engine.emit(TranscriptToken(
            utteranceID: id, text: words, isFinal: true, timestamp: clock.now,
            speechStartSample: 0, speechEndSample: 48_000
        ))
        try #require(await eventually { pipeline.stats.tokensReceived == 2 })
        #expect(shown.isEmpty && alerts.isEmpty)
        #expect(pipeline.segments.isEmpty)

        let before = pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount }
        for window in windows { audio.push(window) }
        try #require(await eventually {
            pipeline.speakerClusters.reduce(0) { $0 + $1.sampleCount } == before + windows.count
        })
        let expected = reader ? [] : [words]
        #expect(pipeline.segments.map(\.text) == expected)
        #expect(pipeline.committedLineCount == expected.count)
        clock.advance(HiddenVoice.longestWait * 2)
        pipeline.commitStaleSegments()
        pipeline.stop()
        #expect(pipeline.segments.map(\.text) == expected)
        #expect(pipeline.committedLineCount == expected.count)
        #expect(pipeline.keywordHits.count == expected.count)
        #expect(shown.allSatisfy { expected.contains($0) })
        #expect(shown.last == expected.last)
        #expect(alerts == expected)
    }
}
