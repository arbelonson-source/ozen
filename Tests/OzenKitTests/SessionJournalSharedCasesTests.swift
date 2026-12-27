import Foundation
import Testing
@testable import OzenKit

@Suite("Session journal shared cases")
struct SessionJournalSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/session-journal.json")
    private let temporary = TemporaryFolder("ozen-journal-shared")

    private static func text(_ item: [String: Any]) -> String {
        String(repeating: item["text"] as! String, count: item["repeat"] as? Int ?? 1) + (item["suffix"] as? String ?? "")
    }

    private static func uuid(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
    }

    @Test("the journal keeps, clips, restores and trims lines the same on this platform")
    func journal() throws {
        let cases = (try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any])["cases"] as! [[String: Any]]
        var failures: [String] = []
        for item in cases {
            let url = temporary.url.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent("journal.log")
            var journal = SessionJournal(fileURL: url)
            for op in item["ops"] as! [[String: Any]] {
                if let line = op["append"] as? String {
                    journal.append(String(repeating: line, count: op["repeat"] as? Int ?? 1), at: (op["at"] as! NSNumber).doubleValue)
                } else if op["restart"] != nil {
                    journal.flush()
                    let onDisk = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                    for wanted in op["onDisk"] as? [String] ?? [] where !onDisk.contains(wanted) { failures.append("\(item["note"] as! String): \(wanted) is not in the file after the flush") }
                    for unwanted in op["absentFromDisk"] as? [String] ?? [] where onDisk.contains(unwanted) { failures.append("\(item["note"] as! String): \(unwanted) is still in the file after the flush") }
                    journal = SessionJournal(fileURL: url)
                } else if let raw = op["raw"] as? String {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try Data(raw.utf8).write(to: url)
                } else if let word = op["removeContaining"] as? String {
                    journal.removeEntries { $0.contains(word) }
                } else if let conversation = op["removeConversation"] as? [String: Any] {
                    let summary = TranscriptSessionSummary(id: Self.uuid(conversation["id"] as! Int), startedAt: (conversation["startedAt"] as! NSNumber).doubleValue, endedAt: (conversation["endedAt"] as? NSNumber)?.doubleValue, segmentCount: 1, preview: "", engine: .whisperKit)
                    journal.removeCaptionLines(of: summary, running: conversation["running"] as! Bool, nextStartedAt: (conversation["next"] as? NSNumber)?.doubleValue)
                } else if let bulk = op["bulk"] as? [String: Any] {
                    for number in 1...(bulk["count"] as! Int) {
                        journal.append(String(repeating: "x", count: bulk["length"] as! Int), at: Double(number))
                    }
                }
            }
            let entries = journal.entries()
            let note = item["note"] as! String
            if let wanted = item["entries"] as? [[String: Any]] {
                let actual = entries.map { "\($0.at) \($0.text)" }
                let expected = wanted.map { "\(($0["at"] as! NSNumber).doubleValue) \(Self.text($0))" }
                let same = entries.count == wanted.count && zip(entries, wanted).allSatisfy { abs($0.at - ($1["at"] as! NSNumber).doubleValue) < 1e-9 && $0.text == Self.text($1) }
                if !same { failures.append("\(note): table \(expected), Swift \(actual)") }
            } else {
                let actual = [entries.count, Int(entries.first?.at ?? -1), Int(entries.last?.at ?? -1)]
                let expected = [item["count"] as! Int, item["firstAt"] as! Int, item["lastAt"] as! Int]
                if actual != expected { failures.append("\(note): table \(expected), Swift \(actual)") }
            }
            if let report = item["report"] as? [String: Any] {
                let changes = report["changes"] as? [[String: Any]] ?? []
                let actual = journal.reportLines(utcOffsetAt: { time in
                    changes.last { time >= ($0["from"] as! NSNumber).doubleValue }.map { $0["offset"] as! Int } ?? report["offset"] as! Int
                })
                if actual != report["lines"] as! [String] { failures.append("\(note): table \(report["lines"]!), Swift \(actual)") }
            }
        }
        #expect(cases.count > 15)
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }
}
