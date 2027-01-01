import Foundation
import Testing
@testable import OzenKit

@MainActor
struct HiddenVoiceJoinedTests {
    @Test("A reply joins a reader's draft before or after hiding ends")
    func joined() async throws {
        for seed in (0..<30).reversed() {
            let audio = FakeAudioCapturer()
            let engine = FakeEngine()
            engine.reportsSpeechPositions = true
            let pipeline = CaptionPipeline(
                audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder(),
                recovery: .disabled, audioWatchdog: .disabled, now: { 1000 }
            )
            defer { pipeline.stop() }
            var settings = AppSettings.default
            settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [1, 0, 0], hidden: true)]
            await pipeline.start(settings: settings)
            let id = UUID()
            var end = 0
            func hear(_ level: Float, _ count: Int) async throws {
                let chunks = pipeline.stats.audioChunksReceived + 1
                audio.push(Array(repeating: level, count: count))
                end += count
                let target = end
                try #require(await eventually {
                    engine.samplesSeen.count == target && pipeline.stats.audioChunksReceived == chunks && !pipeline.isReadingVoice
                })
            }
            func write(_ words: String, final: Bool) {
                pipeline.handle(token: TranscriptToken(
                    utteranceID: id, text: words, isFinal: final, timestamp: 1000,
                    speechStartSample: 0, speechEndSample: end
                ))
            }
            func edit() {
                if seed % 2 == 0 {
                    settings.speakerProfiles[0].hidden = false
                } else {
                    settings.speakerProfiles = []
                    pipeline.forgetSpeakerName("Reader")
                }
                pipeline.setSpeakerProfiles(settings.speakerProfiles)
            }
            try await hear(0.5, 24_000)
            try await hear(0.5, 24_000)
            let draft = "Lunch is ready"
            write(draft, final: false)
            if seed % 4 < 2 { edit() }
            let reply = seed < 16 || (26...27).contains(seed)
            if seed < 20 || seed >= 24 { try await hear(0, 1_600 * (1 + seed * 7 % 6)) }
            let length = [3, 8, 14, 15, 20, 40][seed * 5 % 6]
            if reply || seed >= 20 { try await hear(reply || seed >= 28 ? -0.5 : 0.5, length * 1_600) }
            if seed % 4 >= 2 { edit() }
            #expect(pipeline.segments.isEmpty)
            try await hear(0, 4_800)
            let final: String
            switch seed {
            case 28, 29: final = "Lunch is served Yes please"
            case 26, 27: final = "Dinner is ready Yes please"
            case 24, 25: final = draft
            default: final = reply ? draft + " Yes please" : draft + " now"
            }
            write(final, final: true)
            #expect(pipeline.segments.map(\.text) == (reply ? ["Yes please"] : []), "seed \(seed)")
            #expect(pipeline.committedLineCount == (reply ? 1 : 0))
        }
    }
}
