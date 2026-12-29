import Foundation
import Testing
@testable import OzenKit

@Suite("Journal cleanup after deleting one saved conversation")
struct ManualJournalCleanupTests {
    private let temporary = TemporaryFolder("ozen-manual-cleanup")
    private var folder: URL { temporary.url.appendingPathComponent("history", isDirectory: true) }
    private var journalURL: URL { temporary.url.appendingPathComponent("journal.log") }
    private var history: TranscriptHistoryStore {
        TranscriptHistoryStore(directoryURL: folder, now: { Date(timeIntervalSince1970: 250) })
    }
    private let header = "PROBLEM MARKED: engine whisperKit model - lang he microphone -"

    private func delete(_ id: UUID, journal: SessionJournal) throws {
        try TranscriptHistoryWriter(store: history).deleteNow(id: id, journal: journal)
    }

    private func save(at time: TimeInterval, id: UUID = UUID()) throws -> UUID {
        let record = TranscriptSessionRecord(
            id: id, startedAt: time, endedAt: time + 5, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [SavedSegment(id: UUID(), text: "Example", speakerName: nil, speakerClusterID: nil, startTimestamp: time, isCommitted: true)]
        )
        try history.save(record)
        return id
    }

    @Test("a refused rewrite retries after reopening and preserves later and separately identified lines")
    func retriesManualDeletion() throws {
        let refused = SessionJournal(fileURL: journalURL, flushAfter: 600) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        let first = try save(at: 100)
        let kept = try save(at: 150.004)
        let last = try save(at: 200)
        refused.append(header, at: 110)
        refused.append("  line (1): old", at: 110)
        refused.append("  line (1 conversation \(kept.uuidString)): other owner", at: 111)
        refused.append("  line (1): boundary", at: 150)
        refused.append("\(header) conversation \(first.uuidString)", at: 170)
        refused.append("  line (1): tagged old", at: 170)
        refused.append(header, at: 240)
        refused.append("  line (1): last", at: 240)

        try delete(first, journal: refused)
        try delete(last, journal: refused)
        #expect(history.listSummaries().map(\.id) == [kept])
        #expect(refused.entries().filter { ProblemSnapshot.isCaptionLine($0.text) }.count == 5)

        let later = try save(at: 300)
        let reopened = SessionJournal(fileURL: journalURL)
        reopened.append(header, at: 310)
        reopened.append("  line (1): later", at: 310)
        let writer = TranscriptHistoryWriter(store: history)
        #expect(writer.deleteExpiredNow(retention: .forever, now: 320, protecting: [], journal: reopened) == 0)
        let lines = reopened.entries().map(\.text)
        #expect(lines.filter(ProblemSnapshot.isCaptionLine) == [
            "  line (1 conversation \(kept.uuidString)): other owner", "  line (1): boundary", "  line (1): later",
        ])
        #expect(lines.filter(ProblemSnapshot.isHeader).count == 4)
        #expect(history.listSummaries().map(\.id) == [later, kept])
    }

    @Test("manual cleanup bounds a previous expiry that had no next conversation")
    func olderPendingExpiry() throws {
        let refused = SessionJournal(fileURL: journalURL, flushAfter: 600) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        _ = try save(at: 10)
        refused.append(header, at: 20)
        refused.append("  line (1): expired", at: 20)
        #expect(history.deleteExpiredFiles(before: 50, protecting: [], onlyDamaged: false, journal: refused, log: { _ in }).count == 1)
        _ = try save(at: 100)
        refused.append(header, at: 110)
        refused.append("  line (1): kept", at: 110)
        let gone = try save(at: 200)
        refused.append(header, at: 210)
        refused.append("  line (1): deleted", at: 210)
        try delete(gone, journal: refused)
        let reopened = SessionJournal(fileURL: journalURL)
        history.retryJournalCleanup(reopened, log: { _ in })
        #expect(reopened.entries().map(\.text).filter(ProblemSnapshot.isCaptionLine) == ["  line (1): kept"])
    }

    @Test("a failed reservation keeps the conversation and the journal intact")
    func failedReservation() throws {
        let journal = SessionJournal(fileURL: journalURL)
        let id = try save(at: 100)
        journal.append("\(header) conversation \(id.uuidString)", at: 110)
        journal.append("  line (1): keep", at: 110)
        let queue = folder.appendingPathComponent(".pending-caption-removals")
        try Data("unreadable".utf8).write(to: queue)
        #expect(throws: (any Error).self) { try delete(id, journal: journal) }
        #expect(history.load(id: id) != nil)
        #expect(journal.entries().contains { $0.text == "  line (1): keep" })
        #expect(try Data(contentsOf: queue) == Data("unreadable".utf8))
    }

    @Test("an ambiguous history listing removes only marks with an explicit owner")
    func mismatchedCopyKeepsUnidentifiedLines() throws {
        let journal = SessionJournal(fileURL: journalURL)
        let id = try save(at: 100)
        let copy = folder.appendingPathComponent("\(UUID().uuidString).json")
        let record = try #require(history.load(id: id))
        try JSONEncoder().encode(record).write(to: copy)
        journal.append(header, at: 110)
        journal.append("  line (1): unknown", at: 110)
        journal.append("\(header) conversation \(id.uuidString)", at: 120)
        journal.append("  line (1): identified", at: 120)
        try delete(id, journal: journal)
        let lines = journal.entries().map(\.text).filter(ProblemSnapshot.isCaptionLine)
        #expect(lines == ["  line (1): unknown"])
        #expect(FileManager.default.fileExists(atPath: copy.path))
    }

    @Test("a retry spares a restored conversation with the same identifier")
    func restoredBeforeRetry() throws {
        let refused = SessionJournal(fileURL: journalURL, flushAfter: 600) { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        let id = try save(at: 100)
        refused.append("\(header) conversation \(id.uuidString)", at: 110)
        refused.append("  line (1): restored", at: 110)
        try delete(id, journal: refused)
        _ = try save(at: 100, id: id)
        let reopened = SessionJournal(fileURL: journalURL)
        TranscriptHistoryWriter(store: history).deleteExpiredNow(retention: .forever, now: 320, protecting: [], journal: reopened)
        #expect(reopened.entries().contains { $0.text == "  line (1): restored" })
        #expect(history.load(id: id) != nil)
    }
}
