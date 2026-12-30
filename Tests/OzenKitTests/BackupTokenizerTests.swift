import Foundation
import Testing
@testable import OzenKit

struct BackupTokenizerTests {
    @Test("every offered backup has a tokenizer and unknown models cannot borrow one")
    func families() throws {
        let root = FileManager.default.temporaryDirectory
        for option in WhisperModelCatalog.options {
            let tokenizer = try #require(BackupTokenizer(variant: option.variant, cache: root, model: root))
            if option.variant.contains("turbo") || option.variant.contains("large-v3") {
                #expect(tokenizer.family == "large-v3")
            }
        }
        #expect(BackupTokenizer(variant: "small_216MB", cache: root, model: root)?.family == "small")
        #expect(BackupTokenizer(variant: "unknown", cache: root, model: root) == nil)
    }

    @Test("a first load needs both tokenizer files for its family but no success marker")
    func firstLoadFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-tokenizer-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let small = try #require(BackupTokenizer(variant: "small_216MB", cache: root, model: root))
        let large = try #require(BackupTokenizer(variant: "large-v3", cache: root, model: root))
        let turbo = try #require(BackupTokenizer(variant: "ozen-turbo-hebrew-a3-8bit", cache: root, model: root))
        let folder = root.appendingPathComponent("models/openai/whisper-large-v3")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = folder.appendingPathComponent("tokenizer.json")
        let config = folder.appendingPathComponent("tokenizer_config.json")
        try Data("{}".utf8).write(to: data)
        #expect(!large.hasCachedFiles())
        try Data("{}".utf8).write(to: config)
        #expect(large.hasCachedFiles())
        #expect(turbo.hasCachedFiles())
        #expect(!large.ready)
        #expect(!small.hasCachedFiles())
        try FileManager.default.removeItem(at: data)
        #expect(!large.hasCachedFiles())
        try Data("{}".utf8).write(to: data)
        try Data("{".utf8).write(to: config)
        #expect(!turbo.hasCachedFiles())
        #expect(!FileManager.default.fileExists(atPath: config.path))
        #expect(FileManager.default.fileExists(atPath: data.path))

        try Data("{".utf8).write(to: data)
        try Data("{".utf8).write(to: config)
        #expect(!large.hasCachedFiles())
        #expect(!FileManager.default.fileExists(atPath: data.path))
        #expect(!FileManager.default.fileExists(atPath: config.path))
    }

    @Test("only the matching, prepared tokenizer and configuration make a backup ready")
    func matchingFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-tokenizer-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let model = root.appendingPathComponent("base")
        let base = try #require(BackupTokenizer(variant: "base", cache: root, model: model))
        let tiny = try #require(BackupTokenizer(variant: "tiny", cache: root, model: root.appendingPathComponent("tiny")))
        let directory = root.appendingPathComponent("models/openai/whisper-base")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = directory.appendingPathComponent("tokenizer.json")
        let config = directory.appendingPathComponent("tokenizer_config.json")
        try Data([1]).write(to: data)
        try Data([2]).write(to: config)
        #expect(!base.ready)
        try base.markPrepared()
        #expect(base.ready)
        #expect(!tiny.ready)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: config.path)
        #expect(!base.ready)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: config.path)
        #expect(base.ready)
        try Data().write(to: data)
        #expect(!base.ready)
        try FileManager.default.removeItem(at: config)
        #expect(!base.ready)
    }
}
