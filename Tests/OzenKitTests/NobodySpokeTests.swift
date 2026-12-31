import Foundation
import Testing
@testable import OzenKit

private final class HandTime: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: TimeInterval = 100
    var now: TimeInterval {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

@Suite("Nobody spoke for a while", .timeLimit(.minutes(2)))
@MainActor
struct NobodySpokeTests {
    @Test("a room that sends sound without speech counts as silent after five seconds, and speech ends that at once")
    func silence() async throws {
        let time = HandTime(), audio = FakeAudioCapturer(), engine = FakeEngine()
        let pipeline = CaptionPipeline(audio: audio, engineFactory: { _ in engine }, embedder: FakeEmbedder(), now: { time.now })
        #expect(!pipeline.nobodySpoke(for: 5, since: 0), "captions aren't running")
        await pipeline.start(settings: .default)
        #expect(!pipeline.nobodySpoke(for: 5, since: 100))
        time.now = 104
        audio.push([Float](repeating: 0, count: 1_600))
        #expect(await eventually { pipeline.stats.audioChunksReceived == 1 })
        #expect(!pipeline.nobodySpoke(for: 5, since: 100))
        time.now = 105
        #expect(pipeline.nobodySpoke(for: 5, since: 100), "quiet sound is not speech")
        #expect(!pipeline.nobodySpoke(for: 5, since: 101), "counted from the start of the call")

        let before = pipeline.stats.speechChunks
        for _ in 0..<8 { audio.push((0..<1_600).map { $0 % 2 == 0 ? 0.2 : -0.2 }) }
        #expect(await eventually { pipeline.stats.speechChunks > before && !pipeline.isReadingVoice })
        #expect(!pipeline.nobodySpoke(for: 5, since: 100))
        time.now = 110
        #expect(await eventually { pipeline.nobodySpoke(for: 5, since: 100) })
    }
}
