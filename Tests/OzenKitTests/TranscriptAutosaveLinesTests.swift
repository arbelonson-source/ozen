import Dispatch
import Foundation
import Testing
@testable import OzenKit

@Suite("Autosave encodes only the lines that changed")
struct TranscriptAutosaveLinesTests {
    private let scorer = CaptionConfidence.Scorer(engine: .whisperKit, model: "ivrit-large-v3-turbo-8bit")

    private func lineID(_ index: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index))!
    }

    private func line(_ index: Int, _ text: String? = nil, committed: Bool = true) -> SavedSegment {
        SavedSegment(
            id: lineID(index),
            text: text ?? "line \(index) with a few words, \"quoted\" / and \\ slashed",
            speakerName: index % 3 == 0 ? nil : "Speaker \(index % 3)",
            speakerClusterID: index % 3 == 0 ? nil : index % 3,
            startTimestamp: 1_000.5 + Double(index),
            isCommitted: committed,
            isStarred: index % 7 == 0,
            confidence: index % 2 == 0 ? 0.8 : nil,
            scoredBy: index % 5 == 0 ? scorer : nil
        )
    }

    private func record(_ id: UUID, _ lines: [SavedSegment], title: String? = nil, ended: Bool = false) -> TranscriptSessionRecord {
        TranscriptSessionRecord(
            id: id, startedAt: 1_000, endedAt: ended ? 9_000.25 : nil, engine: .whisperKit, modelVariant: "small", inputName: "mic",
            segments: lines, title: title, languageCode: "he", utcOffsetSeconds: 7_200, timeZoneIdentifier: "Asia/Jerusalem"
        )
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-autosave-lines-\(UUID())")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        try body(dir)
    }

    private func file(_ id: UUID, in dir: URL) -> URL {
        dir.appendingPathComponent("\(id.uuidString).json")
    }

    private func canonical(_ data: Data) throws -> Data {
        let object = try JSONSerialization.jsonObject(with: data)
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .fragmentsAllowed])
    }

    private func expectWrittenWhole(_ store: TranscriptHistoryStore, _ dir: URL, _ record: TranscriptSessionRecord, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let expected = try store.keepingSavedDetails(of: record)
        let written = try Data(contentsOf: file(record.id, in: dir))
        #expect(try canonical(written) == canonical(JSONEncoder().encode(expected)), "the file must hold what encoding the whole conversation writes", sourceLocation: sourceLocation)
        let decoded = try JSONDecoder().decode(TranscriptSessionRecord.self, from: written)
        #expect(decoded == expected, sourceLocation: sourceLocation)
        #expect(zip(decoded.segments, expected.segments).allSatisfy { $0.text.unicodeScalars.elementsEqual($1.text.unicodeScalars) }, "every line's letters as they were given", sourceLocation: sourceLocation)
    }

    @Test("a long conversation's later autosaves encode only their new and changed lines")
    func laterAutosavesEncodeOnlyChangedLines() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let writer = TranscriptHistoryWriter(store: store, queue: DispatchQueue(label: "test.autosave-lines"))
            let id = UUID()
            var lines = (0..<1_000).map { line($0) }
            writer.saveInBackground(record(id, lines + [line(1_000, "still being", committed: false)]))
            writer.waitUntilIdle()
            let first = store.linesEncoded
            var latest = record(id, lines)
            for step in 1...30 {
                lines.append(line(999 + step))
                latest = record(id, lines + [line(1_000 + step, "still being said \(step)", committed: false)])
                writer.saveInBackground(latest)
            }
            writer.waitUntilIdle()
            let later = store.linesEncoded - first
            #expect(later <= 30 * 2, "30 autosaves that each add a line and change the unfinished one encoded \(later) lines")
            try expectWrittenWhole(store, dir, latest)
        }
    }

    @Test("every kind of change to a saved line is written")
    func everyChangeIsWritten() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let id = UUID()
            let base = (0..<12).map { line($0) }
            let changes: [(inout SavedSegment) -> Void] = [
                { $0.text += " fixed" },
                { $0.speakerName = "Dana" },
                { $0.speakerName = nil },
                { $0.speakerClusterID = 9 },
                { $0.startTimestamp += 0.001 },
                { $0.isCommitted.toggle() },
                { $0.isStarred.toggle() },
                { $0.confidence = 0.25 },
                { $0.confidence = nil },
                { $0.scoredBy = CaptionConfidence.Scorer(engine: .cloud) },
                { $0.scoredBy = nil },
            ]
            try store.save(record(id, base))
            for (index, change) in changes.enumerated() {
                var changed = base
                change(&changed[5])
                try store.save(record(id, changed))
                try expectWrittenWhole(store, dir, record(id, changed))
                try store.save(record(id, base))
                try expectWrittenWhole(store, dir, record(id, base))
                #expect(store.load(id: id)?.segments == base, "change \(index) taken back")
            }
        }
    }

    @Test("letters that read the same but are stored differently are written as given")
    func canonicallyEqualTextIsWrittenAsGiven() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let id = UUID()
            let composed = SavedSegment(id: lineID(1), text: "caf\u{E9} \u{5E9}\u{5C1}\u{5BC}", speakerName: "Ren\u{E9}", speakerClusterID: nil, startTimestamp: 1, isCommitted: true)
            var decomposed = composed
            decomposed.text = "cafe\u{301} \u{5E9}\u{5BC}\u{5C1}"
            decomposed.speakerName = "Rene\u{301}"
            #expect(composed == decomposed)
            try store.save(record(id, [composed]))
            try store.save(record(id, [decomposed]))
            try expectWrittenWhole(store, dir, record(id, [decomposed]))
            let saved = try #require(store.load(id: id)?.segments.first)
            #expect(saved.speakerName?.unicodeScalars.elementsEqual("Rene\u{301}".unicodeScalars) == true)
        }
    }

    @Test("a time or confidence that differs only in its sign is written as it is")
    func signedZeroIsWritten() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let id = UUID()
            var line = SavedSegment(id: lineID(1), text: "zero", speakerName: nil, speakerClusterID: nil, startTimestamp: 0, isCommitted: true, confidence: 0)
            try store.save(record(id, [line]))
            line.confidence = -0.0
            line.startTimestamp = -0.0
            try store.save(record(id, [line]))
            let written = try JSONDecoder().decode(TranscriptSessionRecord.self, from: Data(contentsOf: file(id, in: dir)))
            let saved = try #require(written.segments.first)
            #expect(saved.confidence?.bitPattern == Float(-0.0).bitPattern)
            #expect(saved.startTimestamp.bitPattern == Double(-0.0).bitPattern)
        }
    }

    @Test("the file is the whole encoding whatever the conversation's details hold")
    func trickyDetails() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let id = UUID()
            let lines = (0..<5).map { line($0) }
            for title in [#""segments":[]"#, #"a\"segments\":[]"#, #"}],"segments":["#, "\u{5E9}\u{5D9}\u{5D7}\u{5D4} \u{202B}x\u{202C}"] {
                try store.save(record(id, lines, title: title))
                try expectWrittenWhole(store, dir, record(id, lines, title: title))
            }
            let bare = TranscriptSessionRecord(startedAt: 5, engine: .cloud, modelVariant: nil, inputName: nil, segments: lines)
            try store.save(bare)
            try expectWrittenWhole(store, dir, bare)
            var done = record(id, lines + [line(5)], title: "Done", ended: true)
            done.cutShort = true
            done.fromRecording = true
            try store.save(done)
            try expectWrittenWhole(store, dir, done)
        }
    }

    @Test("two conversations saved in turn are each written whole")
    func twoConversationsInTurn() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let first = UUID()
            let second = UUID()
            let shared = (0..<20).map { line($0) }
            for step in 0..<4 {
                let a = record(first, Array(shared.prefix(10 + step)))
                let b = record(second, shared.prefix(12 + step).map { var line = $0; line.text += " second"; return line })
                try store.save(a)
                try store.save(b)
                try expectWrittenWhole(store, dir, a)
                try expectWrittenWhole(store, dir, b)
            }
        }
    }

    @Test("an autosave the disk refused leaves the last file, and the next one writes the whole conversation")
    func refusedAutosaveThenWhole() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let id = UUID()
            var lines = (0..<50).map { line($0) }
            try store.save(record(id, lines), throttleCaches: true)
            let before = try Data(contentsOf: file(id, in: dir))
            lines[3].text = "named later"
            lines.append(line(50))
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
            #expect(throws: (any Error).self) { try store.save(record(id, lines), throttleCaches: true) }
            #expect(try Data(contentsOf: file(id, in: dir)) == before)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            lines.append(line(51))
            try store.save(record(id, lines), throttleCaches: true)
            try expectWrittenWhole(store, dir, record(id, lines))
            #expect(TranscriptHistoryStore(directoryURL: dir).load(id: id)?.segments[3].text == "named later")
        }
    }

    @Test("deleting a conversation, or all of them, lets go of its encoded lines")
    func deletingForgetsTheEncodedLines() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let kept = record(UUID(), (0..<5).map { line($0) })
            for forget in [{ try store.delete(id: kept.id) }, { try store.deleteAll() }] {
                try store.save(kept)
                try forget()
                let before = store.linesEncoded
                try store.save(kept)
                #expect(store.linesEncoded - before == 5, "the deleted words were still held to be written from")
            }
        }
    }

    @Test("deleting another conversation keeps the lines of the one being saved")
    func deletingAnotherKeepsTheLines() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let live = record(UUID(), (0..<5).map { line($0) })
            try store.save(live)
            try store.delete(id: UUID())
            let before = store.linesEncoded
            try store.save(live)
            #expect(store.linesEncoded == before)
        }
    }

    @Test("an autosave of a 20,000-line conversation writes far less than the whole file")
    func autosaveOfAHugeConversationWritesOnlyWhatChanged() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let id = UUID()
            var lines = (0..<20_000).map { line($0) }
            try store.save(record(id, lines))
            let fileSize = try Data(contentsOf: file(id, in: dir)).count
            var perAutosave: [Int] = []
            for step in 1...5 {
                lines.append(line(20_000 + step))
                let before = store.conversationBytesWritten
                try store.save(record(id, lines), throttleCaches: true)
                perAutosave.append(store.conversationBytesWritten - before)
            }
            print("MEASURE file \(fileSize) bytes, bytes written per autosave \(perAutosave)")
            #expect(perAutosave.allSatisfy { $0 < fileSize / 20 }, "each autosave wrote \(perAutosave) bytes of a \(fileSize)-byte file")
            try expectWrittenWhole(store, dir, record(id, lines))
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasSuffix(".json") }.count == 1)
        }
    }

    @Test("a patched save still holds exactly the whole conversation, whatever changed")
    func patchedSaveHoldsTheWholeConversation() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let id = UUID()
            var lines = (0..<3_000).map { line($0) }
            try store.save(record(id, lines))
            lines[10].text += " fixed early"
            try store.save(record(id, lines))
            try expectWrittenWhole(store, dir, record(id, lines))
            lines.removeFirst(5)
            try store.save(record(id, lines))
            try expectWrittenWhole(store, dir, record(id, lines))
            lines.append(line(5_000, "café", committed: false))
            try store.save(record(id, lines, ended: true))
            try expectWrittenWhole(store, dir, record(id, lines, ended: true))
            #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).allSatisfy { !$0.hasSuffix(".patch") })
            #expect(TranscriptHistoryStore(directoryURL: dir).load(id: id)?.segments.count == lines.count)
        }
    }
}
