import Foundation
import Testing
@testable import OzenKit

@Suite("A speaker change after a guest's first words are visible")
@MainActor
struct HiddenVoiceTurnTests {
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
