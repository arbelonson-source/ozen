import Foundation
import Testing
@testable import OzenKit

@MainActor
@Suite("The life of a line on the caption screen, shared cases")
struct LineLifeSharedCasesTests {
    private struct Table: Decodable {
        let cases: [Case]
    }

    private struct Case: Decodable {
        let name: String
        let steps: [Step]
        let shown: [[String]]
        let finished: Int
        let readOut: Int
        let names: [String]?
        let told: [String]?
    }

    private struct Step: Decodable {
        let hear: String?
        let text: String?
        let final: Bool?
        let at: TimeInterval?
        let quiet: TimeInterval?
        let fix: String?
        let heard: String?
        let written: String?
        let `do`: String?
    }

    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/line-life.json")

    private static func seen(_ line: TranscriptSegment) -> String {
        (line.isSettled ? "done: " : line.isCommitted ? "closed: " : "open: ") + line.text
    }

    @Test("every shared case shows the same lines after every change", .timeLimit(.minutes(3)))
    func sharedTable() async throws {
        let table = try JSONDecoder().decode(Table.self, from: Data(contentsOf: Self.file))
        #expect(table.cases.count >= 13)
        for item in table.cases {
            try await run(item)
        }
    }

    private func run(_ item: Case) async throws {
        let engine = FakeEngine()
        let (pipeline, _, _) = makePipeline(engines: [.whisperKit: engine])
        defer { pipeline.stop() }
        var settings = AppSettings.default
        if let names = item.names { settings.keywordAlerts = names.map { KeywordAlert(phrase: $0) } }
        await pipeline.start(settings: settings)
        var told: [String] = []
        pipeline.onKeywordHits = { hits, line in told += hits.map { "\($0.match.matchedText) in \(line.text)" } }
        var shown: [[String]] = [[]]
        pipeline.onCaptionsChanged = {
            let now = pipeline.segments.map(Self.seen)
            if shown.last != now { shown.append(now) }
        }
        var lines: [String: UUID] = [:]
        var heard = 0
        for step in item.steps {
            if let name = step.hear {
                let id = lines[name] ?? UUID()
                lines[name] = id
                heard += 1
                engine.emit(TranscriptToken(utteranceID: id, text: try #require(step.text), isFinal: step.final ?? false, timestamp: try #require(step.at)))
                #expect(await eventually { pipeline.stats.tokensReceived == heard }, "\(item.name): piece \(heard) never arrived")
            } else if let quiet = step.quiet {
                pipeline.commitStaleSegments(now: quiet)
            } else if let name = step.fix {
                let fix = WordFix(heard: try #require(step.heard), written: try #require(step.written))
                #expect(pipeline.correctWord(inSegment: try #require(lines[name]), with: fix) != nil, "\(item.name): the word was not fixed")
            } else {
                switch step.do {
                case "stop": pipeline.stop()
                case "pause": pipeline.pause()
                case "clear": pipeline.clearTranscript()
                default: Issue.record("\(item.name): unknown step")
                }
            }
        }
        #expect(Array(shown.dropFirst()) == item.shown, "\(item.name)")
        if let wanted = item.told { #expect(told == wanted, "\(item.name): told") }
        #expect(pipeline.stats.segmentsCommitted == item.finished, "\(item.name): finished")
        #expect(pipeline.committedLineCount == item.readOut, "\(item.name): read out")
    }
}
