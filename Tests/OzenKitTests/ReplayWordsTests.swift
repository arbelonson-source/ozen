import Foundation
import Testing
@testable import OzenKit

@MainActor
struct ReplayWordsTests {
    private static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures/logic")

    private struct Example: Decodable {
        let before: String
        let finished: Bool
        let answer: String
        let replay: [String]
        let live: [String]
    }

    @Test(arguments: [-8_000, 0, 16_000], [false, true])
    func replayBoundary(offset: Int, final: Bool) async throws {
        let data = try Data(contentsOf: Self.folder.appendingPathComponent("replay-words.json"))
        for row in try JSONDecoder().decode([Example].self, from: data) {
            let cloud = FakeEngine(kind: .cloud)
            let phone = FakeEngine(kind: .whisperKit)
            phone.reportsSpeechPositions = true
            let (pipeline, audio, _) = makePipeline(engines: [.cloud: cloud, .whisperKit: phone])
            defer { pipeline.stop() }
            var settings = AppSettings.default
            settings.engine = .cloud
            await pipeline.start(settings: settings)
            let chunk: [Float] = (0..<1_600).map { $0 % 2 == 0 ? 0.2 : -0.2 }
            for _ in 0..<30 { audio.push(chunk) }
            try #require(await eventually { pipeline.stats.audioSecondsReceived >= 2.99 })
            cloud.emit(token(UUID(), row.before, final: row.finished))
            try #require(await eventually { pipeline.segments.count == 1 })
            cloud.endStream(throwing: EngineUnavailability(kind: .noInternet, detail: "gone"))
            try #require(await eventually { pipeline.isCoveringForCloud && pipeline.phase.isListening })
            audio.push([Float](repeating: 0.5, count: 1_600))
            try #require(await eventually { phone.samplesSeen.contains(0.5) })
            let length = try #require(phone.samplesSeen.firstIndex(of: 0.5))
            try #require(length >= 8_000)
            for _ in 0..<20 { audio.push(chunk) }
            try #require(await eventually { phone.samplesSeen.count >= length + 32_000 })
            let count = pipeline.stats.tokensReceived
            phone.emit(TranscriptToken(utteranceID: UUID(), text: row.answer, isFinal: final, timestamp: 1_001,
                                       speechStartSample: length + offset, speechEndSample: length + offset + 8_000))
            try #require(await eventually { pipeline.stats.tokensReceived > count })
            #expect(pipeline.segments.map(\.text) == (offset < 0 ? row.replay : row.live), "\(row.answer)")
        }
    }

    @Test func clearJoined() async throws {
        let data = try Data(contentsOf: Self.folder.appendingPathComponent("clear-joined.json"))
        for row in try JSONDecoder().decode([[String]].self, from: data) {
            let engine = FakeEngine()
            let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
            defer { pipeline.stop() }
            await pipeline.start(settings: .default)
            let id = UUID()
            engine.emit(token(id, row[0]))
            try #require(await eventually { pipeline.segments.count == 1 })
            pipeline.clearTranscript()
            engine.emit(token(id, row[1], final: true))
            try #require(await eventually { pipeline.segments.last?.isCommitted == true })
            #expect(pipeline.segments.map(\.text) == [row[2]])
            let record = TranscriptSessionRecord.make(
                from: pipeline.segments, speakerName: { _ in nil }, id: UUID(), startedAt: 1_000,
                endedAt: nil, engine: .whisperKit, modelVariant: nil, inputName: nil
            )
            #expect(record.segments.map(\.text) == [row[2]])
        }
    }
}
