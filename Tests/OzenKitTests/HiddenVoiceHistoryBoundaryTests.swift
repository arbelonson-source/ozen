import Foundation
import Testing
@testable import OzenKit

@Suite("Captions in progress when saving history begins")
@MainActor
struct HiddenVoiceHistoryBoundaryTests {
    private var settings: AppSettings {
        var settings = AppSettings.default
        settings.saveHistory = false
        settings.speakerProfiles = [SpeakerProfile(name: "Reader", embedding: [0, 0, 1], hidden: true)]
        return settings
    }

    @Test("A parked readback and a final awaiting voice checks stay private when both appear later")
    func pendingLines() async throws {
        let clock = TestClock()
        let (pipeline, _, _) = makePipeline(now: { clock.now })
        defer { pipeline.stop() }
        await pipeline.start(settings: settings)

        let first = UUID(), parked = UUID(), held = UUID(), guest = UUID()
        let original = "Avi is coming tomorrow at 10:30"
        pipeline.handle(token: token(first, original, final: true, at: clock.now))
        clock.advance(HiddenVoice.longestWait)
        pipeline.commitStaleSegments()
        try #require(pipeline.segments.map(\.id) == [first])

        pipeline.handle(token: token(parked, original, at: clock.now))
        clock.advance(CaptionStabilizer.defaultSilenceCommitThreshold)
        pipeline.commitStaleSegments()
        pipeline.handle(token: token(held, "I will bring lunch", final: true, at: clock.now))
        try #require(pipeline.segments.map(\.id) == [first])
        pipeline.excludePendingFromHistory()
        #expect(pipeline.historyExcludedIDs == [parked, held])

        pipeline.handle(token: token(parked, "Avi is coming tomorrow at 10:35", final: true, at: clock.now))
        pipeline.handle(token: token(guest, "Where should we meet?", final: true, at: clock.now))
        clock.advance(HiddenVoice.longestWait)
        pipeline.commitStaleSegments()
        #expect(Set(pipeline.segments.map(\.id)) == [first, parked, held, guest])
        #expect(pipeline.historyExcludedIDs == [parked, held])
    }

    @Test("A new ID created by a speaker change inherits privacy until the transcript is cleared")
    func splitAfterEnablingHistory() async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: settings)
        let id = UUID()
        let question = "how are you today"
        let answer = "I am fine thanks"
        let both = question + " " + answer
        pipeline.handle(token: token(id, question))
        audio.push(Array(repeating: 0.5, count: 24_000))
        try #require(await eventually {
            pipeline.stats.audioChunksReceived == audio.chunksPushed && !pipeline.isReadingVoice
        })
        try #require(pipeline.segments.isEmpty)
        pipeline.excludePendingFromHistory()
        #expect(pipeline.historyExcludedIDs == [id])

        pipeline.handle(token: token(id, both))
        let secondVoice = [Float](repeating: -0.5, count: 24_000)
        audio.push(secondVoice)
        audio.push(secondVoice)
        try #require(await eventually {
            pipeline.stats.audioChunksReceived == audio.chunksPushed && !pipeline.isReadingVoice
        })
        #expect(pipeline.historyExcludedIDs.count == 2)
        pipeline.handle(token: token(id, both, final: true))
        try #require(pipeline.segments.map(\.text) == [question, answer])
        #expect(pipeline.historyExcludedIDs == Set(pipeline.segments.map(\.id)))

        pipeline.clearTranscript()
        #expect(pipeline.historyExcludedIDs.isEmpty)
    }

    @Test("A phone replay replaces a private home server preview without excluding the next guest")
    func replayAfterEnablingHistory() async throws {
        let home = FakeEngine(kind: .homeServer)
        let phone = FakeEngine(kind: .whisperKit)
        phone.reportsSpeechPositions = true
        let (pipeline, audio, _) = makePipeline(engines: [.homeServer: home, .whisperKit: phone])
        defer { pipeline.stop() }
        var homeSettings = settings
        homeSettings.engine = .homeServer
        await pipeline.start(settings: homeSettings)

        let held = UUID(), replacement = UUID(), guest = UUID()
        let window = [Float](repeating: 0.5, count: 24_000)
        audio.push(window)
        audio.push(window)
        try #require(await eventually {
            home.samplesSeen.count == 48_000 && pipeline.stats.audioChunksReceived == 2 && !pipeline.isReadingVoice
        })
        home.emit(TranscriptToken(
            utteranceID: held, text: "Avi is coming", isFinal: false, timestamp: 1_000,
            speechStartSample: 0, speechEndSample: 48_000
        ))
        try #require(await eventually { pipeline.stats.tokensReceived == 1 })
        try #require(pipeline.segments.isEmpty)
        pipeline.excludePendingFromHistory()
        try #require(pipeline.historyExcludedIDs.contains(held))

        home.endStream(throwing: EngineUnavailability(kind: .homeServerUnreachable, detail: "gone"))
        try #require(await eventually { pipeline.isCoveringForCloud && phone.samplesSeen.count == 48_000 })
        phone.emit(TranscriptToken(
            utteranceID: replacement, text: "Avi is coming tomorrow", isFinal: true, timestamp: 1_003,
            speechStartSample: 0, speechEndSample: 48_000
        ))
        try #require(await eventually { pipeline.segments.map(\.id) == [replacement] })

        audio.push([Float](repeating: -0.5, count: 24_000))
        try #require(await eventually { phone.samplesSeen.count == 72_000 })
        phone.emit(TranscriptToken(
            utteranceID: guest, text: "Where should we meet?", isFinal: true, timestamp: 1_005,
            speechStartSample: 48_000, speechEndSample: 72_000
        ))
        try #require(await eventually { pipeline.segments.map(\.id) == [replacement, guest] })
        let eligible = pipeline.segments.filter { !pipeline.historyExcludedIDs.contains($0.id) }
        #expect(eligible.map(\.id) == [guest])
    }

    @Test("Speech before saving began stays private even if its first caption arrives afterward",
          arguments: [true, false])
    func firstTokenAfterEnablingHistory(timed: Bool) async throws {
        let (pipeline, audio, _) = makePipeline()
        defer { pipeline.stop() }
        await pipeline.start(settings: settings)

        let delayed = UUID(), guest = UUID()
        audio.push([Float](repeating: 0.5, count: 24_000))
        try #require(await eventually { pipeline.stats.audioChunksReceived == 1 && !pipeline.isReadingVoice })
        try #require(pipeline.stats.tokensReceived == 0)
        pipeline.excludePendingFromHistory()
        pipeline.handle(token: TranscriptToken(
            utteranceID: delayed, text: "The bus leaves at six", isFinal: true, timestamp: 1_002,
            speechStartSample: timed ? 0 : nil, speechEndSample: timed ? 24_000 : nil
        ))
        try #require(pipeline.segments.map(\.id) == [delayed])

        audio.push([Float](repeating: -0.5, count: 24_000))
        try #require(await eventually { pipeline.stats.audioChunksReceived == 2 && !pipeline.isReadingVoice })
        pipeline.handle(token: TranscriptToken(
            utteranceID: guest, text: "I can meet you there", isFinal: true, timestamp: 1_004,
            speechStartSample: timed ? 24_000 : nil, speechEndSample: timed ? 48_000 : nil
        ))
        try #require(pipeline.segments.map(\.id) == [delayed, guest])
        let eligible = pipeline.segments.filter { !pipeline.historyExcludedIDs.contains($0.id) }
        #expect(eligible.map(\.id) == [guest])
    }
}
