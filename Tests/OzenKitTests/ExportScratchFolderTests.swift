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
}
