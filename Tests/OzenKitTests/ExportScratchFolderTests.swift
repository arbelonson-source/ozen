import Foundation
import Testing
@testable import OzenKit

@Suite("Export scratch folder")
struct ExportScratchFolderTests {
    private func scratch() -> ExportScratchFolder {
        ExportScratchFolder(root: FileManager.default.temporaryDirectory
            .appendingPathComponent("scratch-\(UUID().uuidString)", isDirectory: true))
    }

    @Test("clearing removes every exported file")
    func clearLeavesNothing() throws {
        let scratch = scratch()
        defer { scratch.clear() }
        for name in ["one.txt", "two.txt"] {
            let folder = try scratch.makeFolder()
            try Data("private words".utf8).write(to: folder.appendingPathComponent(name))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.root.path).count == 2)

        scratch.clear()

        let left = (try? FileManager.default.contentsOfDirectory(atPath: scratch.root.path)) ?? []
        #expect(left.isEmpty)
    }

    @Test("clearing when nothing was exported does nothing")
    func clearWithoutFolder() {
        let scratch = scratch()
        scratch.clear()
        #expect(!FileManager.default.fileExists(atPath: scratch.root.path))
    }

    @Test("each export gets its own folder inside the scratch folder")
    func foldersAreInside() throws {
        let scratch = scratch()
        defer { scratch.clear() }
        let first = try scratch.makeFolder()
        let second = try scratch.makeFolder()
        #expect(first != second)
        #expect(first.deletingLastPathComponent().standardizedFileURL == scratch.root.standardizedFileURL)
    }

    private func inside(_ url: URL, _ scratch: ExportScratchFolder) -> Bool {
        url.standardizedFileURL.path.hasPrefix(scratch.root.standardizedFileURL.path + "/")
    }

    @Test("a subtitle copy for sharing lives inside the scratch folder, so clearing it removes the words")
    func shareCopyIsClearedWithTheScratchFolder() throws {
        let scratch = scratch()
        defer { scratch.clear() }
        let url = try #require(scratch.writeShare("1\nprivate words\n", name: "a/b: c", fileExtension: "srt", key: UUID()))
        #expect(inside(url, scratch))
        #expect(url.lastPathComponent == "\(SharedFileName.make(from: "a/b: c")).srt")
        #expect(try String(contentsOf: url, encoding: .utf8) == "1\nprivate words\n")

        scratch.clear()

        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: scratch.root.path))
    }

    @Test("opening the same conversation again replaces its copy instead of adding another")
    func sameKeyReplacesTheCopy() throws {
        let scratch = scratch()
        defer { scratch.clear() }
        let key = UUID()
        let first = try #require(scratch.writeShare("old words", name: "visit", fileExtension: "srt", key: key))
        let second = try #require(scratch.writeShare("new words", name: "visit", fileExtension: "srt", key: key))
        #expect(first == second)
        #expect(try FileManager.default.contentsOfDirectory(atPath: scratch.root.path).count == 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: second.deletingLastPathComponent().path) == ["visit.srt"])
        #expect(try String(contentsOf: second, encoding: .utf8) == "new words")
    }

    @Test("a renamed conversation does not leave its old subtitle file beside the new one")
    func renamedConversationKeepsOneFile() throws {
        let scratch = scratch()
        defer { scratch.clear() }
        let key = UUID()
        scratch.writeShare("words", name: "before", fileExtension: "srt", key: key)
        let renamed = try #require(scratch.writeShare("words", name: "after", fileExtension: "srt", key: key))
        #expect(try FileManager.default.contentsOfDirectory(atPath: renamed.deletingLastPathComponent().path) == ["after.srt"])
    }

    @Test("two conversations each keep their own copy")
    func differentKeysKeepSeparateCopies() throws {
        let scratch = scratch()
        defer { scratch.clear() }
        let one = try #require(scratch.writeShare("one", name: "talk", fileExtension: "srt", key: UUID()))
        let two = try #require(scratch.writeShare("two", name: "talk", fileExtension: "srt", key: UUID()))
        #expect(one != two)
        #expect(try String(contentsOf: one, encoding: .utf8) == "one")
        #expect(try String(contentsOf: two, encoding: .utf8) == "two")
    }

    private final class Tally: @unchecked Sendable {
        private let lock = NSLock()
        private var missing = 0
        private var done = false
        func miss() { lock.lock(); missing += 1; lock.unlock() }
        func finish() { lock.lock(); done = true; lock.unlock() }
        var isDone: Bool { lock.lock(); defer { lock.unlock() }; return done }
        var misses: Int { lock.lock(); defer { lock.unlock() }; return missing }
    }

    @Test("rewriting a copy while someone reads it never leaves a moment without the file")
    func rewriteNeverLeavesTheFileMissing() throws {
        let scratch = scratch()
        defer { scratch.clear() }
        let key = UUID()
        let url = try #require(scratch.writeShare("first", name: "visit", fileExtension: "srt", key: key))
        let tally = Tally()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            while !tally.isDone {
                if !FileManager.default.fileExists(atPath: url.path) { tally.miss() }
            }
            group.leave()
        }
        for round in 0..<300 {
            scratch.writeShare("words \(round)", name: "visit", fileExtension: "srt", key: key)
        }
        tally.finish()
        group.wait()
        #expect(tally.misses == 0)
        #expect(try String(contentsOf: url, encoding: .utf8) == "words 299")
    }

    @Test("clearing keeps the copies of conversations that are still open")
    func clearingKeepsOpenConversations() throws {
        let scratch = scratch()
        defer { scratch.clear() }
        let open = UUID()
        let other = UUID()
        let openURL = try #require(scratch.writeShare("open words", name: "open", fileExtension: "srt", key: open))
        let otherURL = try #require(scratch.writeShare("other words", name: "other", fileExtension: "srt", key: other))
        let loose = try scratch.makeFolder()

        scratch.clear(keeping: [open])

        #expect(try String(contentsOf: openURL, encoding: .utf8) == "open words")
        #expect(!FileManager.default.fileExists(atPath: otherURL.path))
        #expect(!FileManager.default.fileExists(atPath: loose.path))
    }

    @Test("a deleted conversation's copy cannot come back from a write that was still running")
    func writeAfterDeleteWritesNothing() throws {
        let scratch = scratch()
        defer { scratch.clear() }
        let gone = UUID()
        let kept = UUID()
        let url = try #require(scratch.writeShare("words", name: "visit", fileExtension: "srt", key: gone))

        scratch.withdraw([gone])
        let late = scratch.writeShare("words again", name: "visit", fileExtension: "srt", key: gone)

        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(late == nil)
        #expect(!FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
        #expect(scratch.writeShare("fine", name: "visit", fileExtension: "srt", key: kept) != nil)
    }

    @Test("clearing everything leaves a withdrawn conversation withdrawn")
    func clearDoesNotReopenAWithdrawnConversation() {
        let scratch = scratch()
        defer { scratch.clear() }
        let gone = UUID()
        scratch.withdraw([gone])
        scratch.clear()
        #expect(scratch.writeShare("words", name: "visit", fileExtension: "srt", key: gone) == nil)
    }
}
