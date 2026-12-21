import Foundation
import Testing
@testable import OzenKit

@Suite("Export all conversations: skipped conversations shared cases")
struct ExportAllSkipsSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/export-all-skips.json")

    private struct Case {
        let note: String
        let records: [TranscriptSessionRecord]
        let readable: Set<UUID>
        let expected: [String: Any]
    }

    private static func cases() throws -> [Case] {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        return (table["cases"] as! [[String: Any]]).map { item in
            let records = (item["conversations"] as! [[String: Any]]).map { entry -> (TranscriptSessionRecord, Bool) in
                let started = (entry["startedAt"] as! NSNumber).doubleValue
                let record = TranscriptSessionRecord(
                    startedAt: started,
                    endedAt: nil,
                    engine: .whisperKit,
                    modelVariant: "small",
                    inputName: nil,
                    segments: [SavedSegment(id: UUID(), text: entry["text"] as! String, speakerName: nil, speakerClusterID: nil, startTimestamp: started, isCommitted: true)]
                )
                return (record, entry["readable"] as! Bool)
            }
            return Case(note: item["note"] as! String, records: records.map(\.0), readable: Set(records.filter(\.1).map(\.0.id)), expected: item["expected"] as! [String: Any])
        }
    }

    @Test("only damaged conversation files count in an otherwise empty folder")
    func damagedFilesOnDisk() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        for item in table["folders"] as! [[String: Any]] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let names = item["names"] as! [String]
            for name in names { try Data("{}".utf8).write(to: directory.appendingPathComponent(name)) }
            let store = TranscriptHistoryStore(directoryURL: directory)
            let listed = store.listForExport()
            #expect(listed.summaries.isEmpty)
            #expect(listed.unreadable == (item["skipped"] as! NSNumber).intValue, "\(names)")
            let file = directory.appendingPathComponent("everything.txt")
            let result = try store.writeExportAllCounting(to: file, utcOffsetAt: { _ in 0 }, marksUncertain: false)
            #expect(result.skipped == (item["skipped"] as! NSNumber).intValue, "\(names)")
            #expect(!result.wroteAny)
            #expect(!FileManager.default.fileExists(atPath: file.path))
            try store.deleteAll()
            for name in names { #expect(!FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path)) }
        }
    }

    @Test("every set of conversations with some unreadable is written and counted as in the shared table")
    func sharedTable() throws {
        let cases = try Self.cases()
        #expect(cases.count >= 6)
        for item in cases {
            var text = ""
            let outcome = TranscriptHistoryStore.writeExportAllCounting(
                item.records.map(TranscriptSessionSummary.init(summarizing:)),
                load: { id in item.readable.contains(id) ? item.records.first { $0.id == id } : nil },
                utcOffsetAt: { _ in 0 },
                marksUncertain: false,
                write: { text += $0 }
            )
            let note = item.note
            #expect(outcome.wroteAny == item.expected["wroteAny"] as! Bool, "\(note): wroteAny")
            #expect(outcome.skipped == (item.expected["skipped"] as! NSNumber).intValue, "\(note): skipped was \(outcome.skipped)")
            var from = text.startIndex
            for readText in item.expected["readTexts"] as! [String] {
                let found = text.range(of: readText, range: from..<text.endIndex)
                #expect(found != nil, "\(note): \(readText) missing or out of order")
                if let found { from = found.upperBound }
            }
            for entry in item.records where !item.readable.contains(entry.id) {
                #expect(!text.contains(entry.segments[0].text), "\(note): unreadable \(entry.segments[0].text) was written")
            }
            if let wanted = item.expected["notice"] as? [String: String] {
                #expect(TranscriptHistoryStore.exportAllSkippedNotice(outcome.skipped, in: .hebrew) == wanted["hebrew"], "\(note): Hebrew notice")
                #expect(TranscriptHistoryStore.exportAllSkippedNotice(outcome.skipped, in: .english) == wanted["english"], "\(note): English notice")
                let line = try #require(TranscriptHistoryStore.exportAllSkippedNotice(outcome.skipped), "\(note)")
                #expect(text.hasSuffix("\n\n──────────\n\n" + line), "\(note): the file does not end with the notice")
            } else {
                #expect(!text.contains(TranscriptHistoryStore.exportAllSkippedNotice(max(outcome.skipped, 1)) ?? "?"), "\(note): a notice was written")
                if !outcome.wroteAny { #expect(text.isEmpty, "\(note): wrote with nothing readable") }
            }
        }
    }

    @Test("no skip, no line; a count gives the line")
    func noticeNeedsASkip() {
        #expect(TranscriptHistoryStore.exportAllSkippedNotice(0) == nil)
        #expect(TranscriptHistoryStore.exportAllSkippedNotice(5, in: .english) == "5 conversations could not be read")
    }
}
