import Foundation
import Testing
@testable import OzenKit

@Suite("Quiet room guard shared cases")
struct SilencePhraseGuardSharedCasesTests {
    private struct Table: Decodable {
        let cases: [Case]
    }

    private struct Case: Decodable {
        let what: String
        let names: [String]
        let lines: [Line]
    }

    private struct Line: Decodable {
        let text: String
        let at: TimeInterval
        let line: String?
        let live: Bool?
        let voicedChunks: Int?
        let shown: Bool
    }

    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/silence-phrase-guard.json")

    @Test("every case in the shared table shows the same lines on this platform")
    func sharedTable() throws {
        let table = try JSONDecoder().decode(Table.self, from: Data(contentsOf: Self.file))
        for item in table.cases {
            var guardian = SilencePhraseGuard()
            guardian.setListedWords(item.names)
            var ids: [String: UUID] = [:]
            let shown = item.lines.map { line in
                let id = line.line.map { ids[$0] ?? UUID() } ?? UUID()
                if let name = line.line { ids[name] = id }
                return guardian.admits(
                    TranscriptToken(utteranceID: id, text: line.text, isFinal: line.live != true, timestamp: line.at, voicedChunks: line.voicedChunks),
                    at: line.at
                )
            }
            #expect(shown == item.lines.map(\.shown), "\(item.what)")
        }
        #expect(table.cases.count > 12)
    }
}
