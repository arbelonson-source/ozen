import Foundation
import Testing
@testable import OzenKit

@Suite("Retention and the journal shared cases")
struct RetentionJournalSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/retention-journal-lines.json")
    private let temporary = TemporaryFolder("ozen-retention-journal")
    private let day: TimeInterval = 86_400
    private let now: TimeInterval = 2_000_000_000

    @Test("deleting expired conversations takes their marked caption lines from the journal, as in the shared table")
    func sharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let retentionDays = (table["retentionDays"] as! NSNumber).doubleValue
        var failures: [String] = []
        for item in table["cases"] as! [[String: Any]] {
            let folder = temporary.url.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let store = TranscriptHistoryStore(directoryURL: folder.appendingPathComponent("history", isDirectory: true))
            let journal = SessionJournal(fileURL: folder.appendingPathComponent("journal.log"))
            var protected: Set<UUID> = []
            for conversation in item["conversations"] as! [[String: Any]] {
                let started = now - (conversation["startedDaysAgo"] as! NSNumber).doubleValue * day
                let ended = (conversation["endedDaysAgo"] as? NSNumber).map { now - $0.doubleValue * day }
                let record = TranscriptSessionRecord(
                    id: UUID(), startedAt: started, endedAt: ended, engine: .whisperKit, modelVariant: nil, inputName: nil,
                    segments: [SavedSegment(id: UUID(), text: "Words", speakerName: nil, speakerClusterID: nil, startTimestamp: started, isCommitted: true, isStarred: conversation["starred"] as! Bool)]
                )
                _ = try store.save(record)
                if conversation["protected"] as! Bool { protected.insert(record.id) }
            }
            for entry in item["journal"] as! [[String: Any]] {
                journal.append(entry["text"] as! String, at: now - (entry["daysAgo"] as! NSNumber).doubleValue * day)
            }
            store.deleteConversations(inactiveBefore: now - retentionDays * day, protecting: protected, journal: journal)
            let actual = journal.entries().map(\.text)
            let expected = item["left"] as! [String]
            if actual != expected { failures.append("\(item["note"] as! String): table \(expected), Swift \(actual)") }
        }
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }

    @Test("an expired conversation and an expired damaged file both take their marked lines in one deletion, and a recent one keeps them")
    func readableAndDamagedTogether() throws {
        let folder = temporary.url.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let history = folder.appendingPathComponent("history", isDirectory: true)
        let store = TranscriptHistoryStore(directoryURL: history)
        let journal = SessionJournal(fileURL: folder.appendingPathComponent("journal.log"))
        let old = UUID()
        let recent = UUID()
        for (id, endedDaysAgo) in [(old, 40.0), (recent, 2.0)] {
            let ended = now - endedDaysAgo * day
            let record = TranscriptSessionRecord(
                id: id, startedAt: ended - 60, endedAt: ended, engine: .whisperKit, modelVariant: nil, inputName: nil,
                segments: [SavedSegment(id: UUID(), text: "Words", speakerName: nil, speakerClusterID: nil, startTimestamp: ended - 60, isCommitted: true)]
            )
            _ = try store.save(record)
        }
        let damaged = UUID()
        let damagedURL = history.appendingPathComponent("\(damaged.uuidString).json")
        try Data("not a conversation".utf8).write(to: damagedURL)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now - 40 * day)], ofItemAtPath: damagedURL.path)
        func header(_ id: UUID) -> String { "PROBLEM MARKED: engine whisperKit model - lang he microphone - conversation \(id.uuidString)" }
        let lines = [header(old), "  line (1): old words", header(damaged), "  line (1): damaged words", header(recent), "  line (1): recent words"]
        for (index, text) in lines.enumerated() { journal.append(text, at: now - 40 * day + TimeInterval(index)) }
        #expect(store.deleteConversations(inactiveBefore: now - 30 * day, journal: journal) == 2)
        #expect(journal.entries().map(\.text) == [header(old), header(damaged), header(recent), "  line (1): recent words"])
    }
}
