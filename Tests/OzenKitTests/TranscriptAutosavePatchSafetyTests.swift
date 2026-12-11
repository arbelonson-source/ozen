import Dispatch
import Foundation
import Testing
@testable import OzenKit

@Suite("A patched autosave never loses or leaks a conversation")
struct TranscriptAutosavePatchSafetyTests {
    private func line(_ index: Int) -> SavedSegment {
        SavedSegment(
            id: UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", index))!,
            text: "line \(index) with a few words, \"quoted\" / and \\ slashed",
            speakerName: "Speaker \(index % 3)",
            speakerClusterID: index % 3,
            startTimestamp: 1_000.5 + Double(index),
            isCommitted: true,
            isStarred: index % 7 == 0,
            confidence: nil,
            scoredBy: nil
        )
    }

    private func record(_ id: UUID, _ lines: [SavedSegment], ended: Bool = false) -> TranscriptSessionRecord {
        TranscriptSessionRecord(
            id: id, startedAt: 1_000, endedAt: ended ? 9_000.25 : nil, engine: .whisperKit, modelVariant: "small", inputName: "mic",
            segments: lines, title: nil, languageCode: "he", utcOffsetSeconds: 7_200, timeZoneIdentifier: "Asia/Jerusalem"
        )
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-patch-safety-\(UUID())")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        try body(dir)
    }

    private func file(_ id: UUID, in dir: URL) -> URL { dir.appendingPathComponent("\(id.uuidString).json") }
    private func patchFile(_ id: UUID, in dir: URL) -> URL { dir.appendingPathComponent("\(id.uuidString).json.patch") }

    private func leftovers(_ dir: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".patch") }
    }

    private func expectWhole(_ store: TranscriptHistoryStore, _ dir: URL, _ record: TranscriptSessionRecord, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let expected = try store.keepingSavedDetails(of: record)
        let decoded = try JSONDecoder().decode(TranscriptSessionRecord.self, from: Data(contentsOf: file(record.id, in: dir)))
        #expect(decoded == expected, sourceLocation: sourceLocation)
    }

    private func bigConversation(_ store: TranscriptHistoryStore, in dir: URL, _ id: UUID, lines count: Int = 3_000) throws -> [SavedSegment] {
        let lines = (0..<count).map { line($0) }
        try store.save(record(id, lines))
        #expect(try Data(contentsOf: file(id, in: dir)).count > TranscriptHistoryStore.patchFloor)
        return lines
    }

    @Test("deleting a conversation removes the copy a crash left beside it")
    func deleteRemovesLeftoverPatch() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let id = UUID()
            _ = try bigConversation(store, in: dir, id)
            try FileManager.default.copyItem(at: file(id, in: dir), to: patchFile(id, in: dir))
            try store.delete(id: id)
            #expect(leftovers(dir).isEmpty)
            #expect(!FileManager.default.fileExists(atPath: file(id, in: dir).path))
        }
    }

    @Test("deleting everything removes every copy a crash left, even of a conversation already gone")
    func deleteAllRemovesLeftoverPatches() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let id = UUID()
            _ = try bigConversation(store, in: dir, id)
            try FileManager.default.copyItem(at: file(id, in: dir), to: patchFile(id, in: dir))
            try FileManager.default.copyItem(at: file(id, in: dir), to: patchFile(UUID(), in: dir))
            try store.deleteAll()
            #expect(leftovers(dir).isEmpty)
        }
    }

    @Test("a leftover copy is never read as a conversation, and the list and a load clear it")
    func leftoverIsNeverARecord() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let kept = UUID()
            _ = try bigConversation(store, in: dir, kept)
            let orphan = UUID()
            try FileManager.default.copyItem(at: file(kept, in: dir), to: patchFile(orphan, in: dir))
            #expect(store.load(id: orphan) == nil)
            #expect(leftovers(dir).isEmpty)
            try FileManager.default.copyItem(at: file(kept, in: dir), to: patchFile(orphan, in: dir))
            #expect(store.listSummaries().map(\.id) == [kept])
            #expect(leftovers(dir).isEmpty)
            try FileManager.default.copyItem(at: file(kept, in: dir), to: patchFile(orphan, in: dir))
            #expect(store.search("quoted").map(\.id) == [kept])
            #expect(try store.loadThrowing(id: orphan) == nil)
            #expect(leftovers(dir).isEmpty)
        }
    }

    @Test("a crash after the copy, or after the patch, leaves the old conversation, and the next save is whole and clean")
    func crashLeftoversThenNextSave() throws {
        for stage in ["copied", "patched"] {
            try withDirectory { dir in
                let store = TranscriptHistoryStore(directoryURL: dir)
                let id = UUID()
                var lines = try bigConversation(store, in: dir, id)
                let old = try Data(contentsOf: file(id, in: dir))
                try old.write(to: patchFile(id, in: dir))
                if stage == "patched" {
                    let handle = try FileHandle(forWritingTo: patchFile(id, in: dir))
                    try handle.seek(toOffset: UInt64(old.count / 2))
                    try handle.write(contentsOf: Data("{garbage".utf8))
                    try handle.close()
                }
                #expect(try Data(contentsOf: file(id, in: dir)) == old)
                #expect(store.load(id: id)?.segments.count == lines.count)
                try old.write(to: patchFile(id, in: dir))
                lines.append(line(9_000))
                try store.save(record(id, lines))
                try expectWhole(store, dir, record(id, lines))
                #expect(leftovers(dir).isEmpty)
            }
        }
    }

    @Test("a failure at any step of the patch leaves the file whole and no copy behind")
    func failureAtEachStep() throws {
        for step in ["copied", "patched", "verified"] {
            try withDirectory { dir in
                var store = TranscriptHistoryStore(directoryURL: dir)
                let id = UUID()
                var lines = try bigConversation(store, in: dir, id)
                store.patchStepHook = { name in if name == step { throw CocoaError(.fileWriteOutOfSpace) } }
                lines.append(line(9_000))
                let before = store.conversationBytesWritten
                try store.save(record(id, lines))
                #expect(store.conversationBytesWritten - before > TranscriptHistoryStore.patchFloor, "step \(step) falls back to the whole file")
                try expectWhole(store, dir, record(id, lines))
                #expect(leftovers(dir).isEmpty)
            }
        }
    }

    @Test("a file that no longer holds what the memory says is written whole, not patched")
    func changedUnderneathIsWrittenWhole() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let id = UUID()
            var lines = try bigConversation(store, in: dir, id)
            let url = file(id, in: dir)
            let stamp = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]
            var bytes = try Data(contentsOf: url)
            bytes[bytes.count / 2] ^= 0x01
            try bytes.write(to: url)
            try FileManager.default.setAttributes([.modificationDate: stamp as Any], ofItemAtPath: url.path)
            lines.append(line(9_000))
            let before = store.conversationBytesWritten
            try store.save(record(id, lines))
            try expectWhole(store, dir, record(id, lines))
            #expect(store.conversationBytesWritten - before > TranscriptHistoryStore.patchFloor)
            #expect(leftovers(dir).isEmpty)
        }
    }

    @Test("a save that is shorter than the last, or ends the conversation, still holds exactly what it should")
    func shorterAndEnded() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let id = UUID()
            var lines = try bigConversation(store, in: dir, id)
            let longer = try Data(contentsOf: file(id, in: dir)).count
            lines.removeLast(500)
            try store.save(record(id, lines))
            try expectWhole(store, dir, record(id, lines))
            #expect(try Data(contentsOf: file(id, in: dir)).count < longer)
            try store.save(record(id, lines, ended: true))
            try expectWhole(store, dir, record(id, lines, ended: true))
            #expect(leftovers(dir).isEmpty)
        }
    }

    @Test("a refused autosave of a long conversation leaves the last file and no copy, and the next one is whole")
    func refusedLongAutosave() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let id = UUID()
            var lines = try bigConversation(store, in: dir, id)
            let before = try Data(contentsOf: file(id, in: dir))
            lines.append(line(9_000))
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
            #expect(throws: (any Error).self) { try store.save(record(id, lines)) }
            #expect(try Data(contentsOf: file(id, in: dir)) == before)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
            #expect(leftovers(dir).isEmpty)
            lines.append(line(9_001))
            try store.save(record(id, lines))
            try expectWhole(store, dir, record(id, lines))
        }
    }

    @Test("two conversations saved at once from two stores on one folder both stay whole")
    func concurrentConversations() throws {
        try withDirectory { dir in
            let first = TranscriptHistoryStore(directoryURL: dir)
            let second = TranscriptHistoryStore(directoryURL: dir)
            let a = UUID()
            let b = UUID()
            var aLines = try bigConversation(first, in: dir, a)
            var bLines = try bigConversation(second, in: dir, b)
            for step in 0..<12 {
                aLines.append(line(10_000 + step))
                bLines.append(line(20_000 + step))
                let aRecord = record(a, aLines)
                let bRecord = record(b, bLines)
                DispatchQueue.concurrentPerform(iterations: 2) { which in
                    _ = try? (which == 0 ? first : second).save(which == 0 ? aRecord : bRecord)
                }
            }
            try expectWhole(first, dir, record(a, aLines))
            try expectWhole(second, dir, record(b, bLines))
            #expect(leftovers(dir).isEmpty)
        }
    }

    @Test("the last save kept for patching is one conversation's, and none above the limit")
    func keptSaveIsBounded() throws {
        let kept = TranscriptEncodedLines()
        var biggest = 0
        for conversation in 0..<40 {
            let size = 200 + (conversation % 5) * 100
            let data = try kept.encode(record(UUID(), (0..<size).map { line($0) }))
            biggest = max(biggest, data.count)
            #expect(kept.heldOutputBytes == data.count)
        }
        #expect(kept.heldOutputBytes <= biggest)
        let capped = TranscriptEncodedLines(outputLimit: 1_000)
        let id = UUID()
        _ = try capped.encode(record(id, (0..<200).map { line($0) }))
        #expect(capped.lastOutput(of: id) == nil)
        #expect(capped.heldOutputBytes == 0)
    }

    @Test("the folder's edit counts stay bounded however many conversations are saved, and old memories are distrusted")
    func editCountsAreBounded() {
        let edits = TranscriptFolderEdits()
        let first = edits.version(of: "first.json")
        for index in 0..<(TranscriptFolderEdits.trackedLimit * 4) { edits.bump("\(index).json") }
        #expect(edits.trackedKeys <= TranscriptFolderEdits.trackedLimit)
        #expect(edits.version(of: "first.json").epoch != first.epoch)
    }
}
