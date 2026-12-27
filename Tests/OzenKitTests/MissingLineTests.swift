import Testing
@testable import OzenKit
import Foundation

@MainActor
@Suite("A line that has not arrived yet")
struct MissingLineTests {
    private func idle() async -> (CaptionPipeline, GatedEmbedder) {
        let engine = FakeEngine()
        let embedder = GatedEmbedder()
        let pipeline = CaptionPipeline(audio: FakeAudioCapturer(), engineFactory: { _ in engine }, embedder: embedder, recovery: .disabled, audioWatchdog: .disabled, now: { 1_000 })
        await pipeline.start(settings: .default)
        return (pipeline, embedder)
    }

    @Test("waiting on a line that never comes ends in a failed wait, not a crash")
    func waitingOnAMissingLineFailsTheWait() async {
        let (pipeline, _) = await idle()
        defer { pipeline.stop() }

        let arrived = await eventually(within: .milliseconds(100)) { pipeline.segments[safe: 0]?.speakerClusterID != nil }
        let committed = await eventually(within: .milliseconds(100)) { pipeline.segments.count == 1 && pipeline.segments[safe: 0]?.isCommitted == true }

        #expect(!arrived)
        #expect(!committed)
    }

    @Test("asking for a line that is not there reports it and stops the test instead of crashing")
    func askingForAMissingLineStopsTheTest() async {
        let (pipeline, _) = await idle()
        defer { pipeline.stop() }

        withKnownIssue {
            _ = try pipeline.segment(at: 0)
        }

        #expect(pipeline.segments.isEmpty)
    }
}
