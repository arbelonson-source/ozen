import Foundation
import Testing
@testable import OzenKit

@Suite("Expired files that cannot be read")
struct DamagedConversationsSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/retention-damaged-files.json")
    private let day: TimeInterval = 86_400
    private let now: TimeInterval = 2_000_000_000

    @Test("expired files go whether or not they can be read, as in the shared table")
    func sharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let retentionDays = (table["retentionDays"] as! NSNumber).doubleValue
        let cases = table["cases"] as! [[String: Any]]
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-damaged-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptHistoryStore(directoryURL: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var files: [URL] = []
        var protected: Set<UUID> = []
        for item in cases {
            let id = UUID()
            let ageDays = (item["ageDays"] as! NSNumber).doubleValue
            let name = item["name"] as! String
            let url: URL
            if let content = item["content"] as? String {
                url = directory.appendingPathComponent(name == "uuid" ? "\(id.uuidString).json" : "damaged-\(id.uuidString).json")
                try Data(content.utf8).write(to: url)
            } else {
                let ended = now - ageDays * day
                let record = TranscriptSessionRecord(
                    id: id, startedAt: ended - 60, endedAt: ended, engine: .whisperKit, modelVariant: nil, inputName: nil,
                    segments: [SavedSegment(id: UUID(), text: "Gone soon", speakerName: nil, speakerClusterID: nil, startTimestamp: ended - 60, isCommitted: true)]
                )
                _ = try store.save(record)
                url = directory.appendingPathComponent("\(id.uuidString).json")
            }
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now - ageDays * day)], ofItemAtPath: url.path)
            files.append(url)
            if item["protected"] as! Bool { protected.insert(id) }
        }
        store.deleteConversations(inactiveBefore: now - retentionDays * day, protecting: protected)
        for (item, url) in zip(cases, files) {
            let gone = item["gone"] as! Bool
            #expect(FileManager.default.fileExists(atPath: url.path) != gone, "\(item["note"] ?? "")")
        }
    }

    @Test("a delete the phone refuses is logged by file name, never by what the conversation said")
    func refusedDeleteIsLogged() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-damaged-log-\(UUID())", isDirectory: true)
        let store = TranscriptHistoryStore(directoryURL: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let url = directory.appendingPathComponent("\(UUID().uuidString).json")
        try Data("secret words said in the kitchen, cut off mid".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now - 40 * day)], ofItemAtPath: url.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        var logged: [String] = []
        let deleted = store.deleteConversations(inactiveBefore: now - 30 * day, log: { logged.append($0) })
        #expect(deleted == 0)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(logged.count == 1)
        #expect(logged.first?.hasPrefix("delete failed") == true)
        #expect(logged.first?.contains("secret") == false && logged.first?.contains("kitchen") == false)
    }

    @Test("the writer tells its log of a delete the phone refuses when it deletes what has expired")
    func writerLogsRefusedDelete() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-damaged-writer-\(UUID())", isDirectory: true)
        let store = TranscriptHistoryStore(directoryURL: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            try? FileManager.default.removeItem(at: directory)
        }
        let logged = LockedLines()
        let writer = TranscriptHistoryWriter(store: store, log: { logged.add($0) })
        let url = directory.appendingPathComponent("\(UUID().uuidString).json")
        try Data("secret words said in the kitchen, cut off mid".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now - 40 * day)], ofItemAtPath: url.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
        #expect(writer.deleteExpiredNow(retention: .month, now: now, protecting: []) == 0)
        #expect(logged.all.count == 1)
        #expect(logged.all.first?.contains("secret") == false)
    }
}

private final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}
