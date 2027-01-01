import Foundation
import Testing
@testable import OzenKit

@MainActor
struct CloudVoiceTimingTests {
    @Test("A late cloud result belongs to the speaker who was uploaded", arguments: [true, false], [10, 20, 40, 60])
    func replies(readerFirst: Bool, gap: Int) async throws {
        let guest = "Avi will bring the tickets"
        let reader = "Avi is reading the screen"
        let first = readerFirst ? reader : guest
        let second = readerFirst ? guest : reader
        let release = PrepareGate()
        let http = FakeCloudHTTP(answers: [
            .delayed {
                await release.wait()
                return CloudHTTPResponse(status: 200, body: Data(#"{"text":"\#(first)"}"#.utf8))
            },
            .status(200, #"{"text":"\#(second)"}"#)
        ])
        let engine = CloudSpeechEngine(provider: .groq, http: http, apiKey: { "gsk-test" })
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(
            audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder(),
            recovery: .disabled, audioWatchdog: .disabled
        )
        var settings = AppSettings.default
        settings.engine = .cloud
        settings.cloudProvider = .groq
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
        settings.keywordAlerts = [KeywordAlert(phrase: "Avi")]
        var alerts: [String] = []
        var shown = Set<String>()
        pipeline.onKeywordHits = { _, line in alerts.append(line.text) }
        pipeline.onCaptionsChanged = { [weak pipeline] in shown.formUnion(pipeline?.segments.map(\.text) ?? []) }
        await pipeline.start(settings: settings)
        defer {
            Task { await release.open() }
            pipeline.stop()
        }
        func hear(_ level: Float, _ ticks: Int) async throws {
            let target = pipeline.stats.audioChunksReceived + ticks
            for _ in 0..<ticks { audio.push(Array(repeating: level, count: 1_600)) }
            try #require(await eventually {
                pipeline.stats.audioChunksReceived == target && !pipeline.isReadingVoice
            })
        }
        let level: Float = readerFirst ? 0.5 : -0.5
        try await hear(level, 30)
        try await hear(0, gap)
        try #require(await eventually { http.transcriptionRequests.count == 1 })
        try await hear(-level, 30)
        try await hear(0, 2)
        await release.open()
        try await hear(0, 10)
        try #require(await eventually { pipeline.stats.tokensReceived == 2 })
        pipeline.commitStaleSegments(now: Date().timeIntervalSince1970 + 5)
        #expect(pipeline.segments.map(\.text) == [guest])
        #expect(shown == [guest])
        #expect(alerts == [guest])
    }
}
