import Foundation
import Testing
@testable import OzenKit

/// The search text a save writes for History is worked out again only for
/// lines that are new or changed since the last save of that conversation.
/// Every two minutes of captions the whole conversation went through
/// `normalizedForSearch` again: about 58 µs a line on a laptop, over a
/// second at 20,000 lines, ahead of any save or History read waiting its
/// turn behind it.
@Suite("History's search text is worked out again only for the lines that changed")
struct TranscriptSearchLinesTests {
    private func lineID(_ index: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index))!
    }

    private func line(_ index: Int, _ text: String? = nil, name: String? = nil) -> SavedSegment {
        SavedSegment(
            id: lineID(index),
            text: text ?? "שורה \(index) על הרופאה, הכדורים ו־2,500 שקל",
            speakerName: name ?? (index % 3 == 0 ? nil : ["Speaker 2", "Mom"][index % 2]),
            speakerClusterID: index % 3 == 0 ? nil : index % 3,
            startTimestamp: 1_000 + Double(index),
            isCommitted: true
        )
    }

    private func record(_ id: UUID, _ lines: [SavedSegment], title: String? = nil) -> TranscriptSessionRecord {
        TranscriptSessionRecord(id: id, startedAt: 1_000, engine: .whisperKit, modelVariant: "small", inputName: "mic", segments: lines, title: title, languageCode: "he")
    }

    private func withStore(_ body: (TranscriptHistoryStore, URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-search-lines-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(TranscriptHistoryStore(directoryURL: dir), dir)
    }

    private func normalizations(_ body: () throws -> Void) rethrows -> Int {
        let count = TranscriptHistoryStore.SplitCount()
        try TranscriptHistoryStore.$normalizations.withValue(count) { try body() }
        return count.value
    }

    private func writtenSearchText(_ id: UUID, in dir: URL) throws -> String {
        try String(contentsOf: dir.appendingPathComponent("summaries/\(id.uuidString).search-v7.txt"), encoding: .utf8)
    }

    private func expectSameAsFromScratch(_ store: TranscriptHistoryStore, _ dir: URL, _ record: TranscriptSessionRecord, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let expected = TranscriptHistoryStore.searchableText(of: try store.keepingSavedDetails(of: record))
        let written = try writtenSearchText(record.id, in: dir)
        #expect(written.utf8.elementsEqual(expected.utf8), "the search text must be what working out the whole conversation writes", sourceLocation: sourceLocation)
    }

    @Test("a long conversation's next save works out the search text of its new and changed lines only")
    func laterSavesNormalizeOnlyChangedLines() throws {
        try withStore { store, dir in
            let id = UUID()
            var lines = (0..<2_000).map { line($0) }
            let first = try normalizations { try store.save(record(id, lines)) }
            #expect(first > 0)
            lines[1_999] = line(1_999, "השורה האחרונה השתנתה")
            lines.append(line(2_000, "ועוד שורה חדשה"))
            let later = try normalizations { try store.save(record(id, lines)) }
            #expect(later <= 4, "a save that changed one line and added one worked out \(later) lines again, against \(first) for the whole conversation")
            try expectSameAsFromScratch(store, dir, record(id, lines))
        }
    }

    @Test("every kind of change still reaches the search text")
    func everyChangeIsWritten() throws {
        try withStore { store, dir in
            let id = UUID()
            var lines = (0..<50).map { line($0) }
            var title: String?
            let changes: [(String, () -> Void)] = [
                ("a new line", { lines.append(self.line(50, "קפה עם סבתא")) }),
                ("a line's words", { lines[3] = self.line(3, "המילים של השורה הזו תוקנו") }),
                ("a speaker named", { lines[4] = self.line(4, nil, name: "Dana") }),
                ("every voice renamed", { lines = lines.map { var line = $0; if line.speakerName == "Mom" { line.speakerName = "Ima" }; return line } }),
                ("a title", { title = "ביקור אצל הרופאה" }),
                ("a line dropped", { lines.remove(at: 10) }),
                ("lines in a new order", { lines.swapAt(1, 2) }),
                ("the same letters stored apart", { lines[5] = self.line(5, "cafe\u{301} at noon"); lines[6] = self.line(6, "caf\u{E9} at noon") }),
                ("a stored-apart line given back", { lines[5] = self.line(5, "caf\u{E9} at noon") }),
                ("an empty title", { title = "" }),
            ]
            try store.save(record(id, lines, title: title))
            for (change, apply) in changes {
                apply()
                try store.save(record(id, lines, title: title))
                let expected = TranscriptHistoryStore.searchableText(of: try store.keepingSavedDetails(of: record(id, lines, title: title)))
                #expect(try writtenSearchText(id, in: dir).utf8.elementsEqual(expected.utf8), "after \(change)")
            }
            #expect(store.search("סבתא").map(\.id) == [id])
            #expect(store.search("Dana").map(\.id) == [id])
            #expect(store.search("Ima").map(\.id) == [id])
        }
    }

    @Test("two conversations saved in turn each get their whole search text")
    func twoConversationsInTurn() throws {
        try withStore { store, dir in
            let a = UUID(), b = UUID()
            let linesA = (0..<20).map { line($0) }
            let linesB = (0..<20).map { line($0, "שיחה אחרת \($0) בגינה") }
            try store.save(record(a, linesA))
            try store.save(record(b, linesB))
            try store.save(record(a, linesA + [line(20, "חזרנו לשיחה הראשונה")]))
            try expectSameAsFromScratch(store, dir, record(a, linesA + [line(20, "חזרנו לשיחה הראשונה")]))
            try expectSameAsFromScratch(store, dir, record(b, linesB))
        }
    }

    @Test("deleting a conversation, or all of them, lets go of its remembered search lines")
    func deletingForgets() throws {
        try withStore { store, _ in
            let id = UUID()
            let lines = (0..<30).map { line($0) }
            let whole = try normalizations { try store.save(record(id, lines)) }
            try store.delete(id: id)
            #expect(try normalizations { try store.save(record(id, lines)) } == whole)
            try store.deleteAll()
            #expect(try normalizations { try store.save(record(id, lines)) } == whole)
        }
    }
}
