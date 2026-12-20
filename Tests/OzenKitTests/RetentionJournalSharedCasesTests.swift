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
}
