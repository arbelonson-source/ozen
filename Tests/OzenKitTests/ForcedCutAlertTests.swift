import Foundation
import Testing
@testable import OzenKit

@MainActor
struct ForcedCutAlertTests {
    @Test func lateFirstFinal() async {
        let (pipeline, _, _) = makePipeline()
        defer { pipeline.stop() }
        var settings = AppSettings.default
        settings.keywordAlerts = [KeywordAlert(phrase: "boarding pass")]
        await pipeline.start(settings: settings)
        let first = UUID()
        let second = UUID()
        pipeline.handle(token: token(first, "show your"))
        pipeline.handle(token: TranscriptToken(utteranceID: second, text: "pass please", isFinal: true,
                                               timestamp: 1001, continuesAfterCut: first))
        #expect(pipeline.keywordHits.isEmpty)
        pipeline.handle(token: token(first, "show your boarding", final: true))
        #expect(pipeline.keywordHits.map(\.segmentID) == [second])
    }

    @Test func phrasesAcrossTimedLines() async throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/forced-cut-alerts.json")
        for row in try JSONDecoder().decode([[String]].self, from: Data(contentsOf: file)) {
            let engine = FakeEngine()
            let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
            defer { pipeline.stop() }
            var settings = AppSettings.default
            settings.keywordAlerts = [KeywordAlert(phrase: row[0])]
            var delivered: [UUID] = []
            pipeline.onKeywordHits = { hits, _ in delivered += hits.map(\.segmentID) }
            await pipeline.start(settings: settings)
            var cloud = CloudStreamLines()
            func word(_ text: String, _ start: Int, _ voice: String = "A") -> CloudStreamToken {
                CloudStreamToken(text: text, isFinal: true, speaker: voice, startMs: start, endMs: start + 300)
            }
            var words = [word(row[1], 0)]
            if row[3] == "pause" { words.append(word(CloudStreamLines.endOfLine, 27000)) }
            words.append(word(" " + row[2], 28000, row[3] == "speaker" ? "B" : "A"))
            let lines = cloud.take(words, at: 1000)
            var first = try #require(lines.first)
            if row[3] == "cluster" { first.speakerClusterID = 1 }
            if row[3] == "preview" {
                engine.emit(token(first.utteranceID, row[1] + " " + row[2]))
                #expect(await eventually { pipeline.keywordHits.count == 1 })
            }
            engine.emit(first)
            #expect(await eventually { pipeline.segments.first?.isSettled == true })
            if row[3] == "conversation" { pipeline.startNewConversation() }
            if row[3] == "language" {
                settings.languageCode = "en"
                await pipeline.restart(settings: settings)
                #expect(await eventually { pipeline.phase.isListening })
            }
            if row[3] == "revision" {
                engine.emit(try #require(lines.last))
                #expect(await eventually { pipeline.keywordHits.count == 1 })
                _ = cloud.take([word(" please", 29000)], at: 1001)
            }
            var last = try #require(cloud.finish(at: 1002).first)
            if row[3] == "cluster" { last.speakerClusterID = 2 }
            let lastID = last.utteranceID
            engine.emit(last)
            #expect(await eventually { pipeline.segments.last?.id == lastID && pipeline.segments.last?.isCommitted == true })
            #expect(delivered == pipeline.keywordHits.map(\.segmentID))
            #expect(pipeline.keywordHits.count == Int(row[4]), "\(row)")
            if row[4] == "1" && !row[1].contains(row[0]) {
                #expect(pipeline.keywordHitSegmentIDs.contains(last.utteranceID))
            }
        }
    }
}
