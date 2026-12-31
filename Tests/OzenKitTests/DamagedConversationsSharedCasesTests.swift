import Foundation
import Testing
@testable import OzenKit

@Suite("Expired files that cannot be read")
struct DamagedConversationsSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/retention-damaged-files.json")
    private let day: TimeInterval = 86_400
    private let now: TimeInterval = 2_000_000_000

    @Test("History waits for a full scan and counts only damaged files that can be deleted")
    func retentionAfterSearch() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptHistoryStore(directoryURL: directory)
        let open = UUID()
        for id in [open, UUID()] {
            let file = directory.appendingPathComponent("\(id.uuidString).json")
            try Data("{".utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now - 40 * day)], ofItemAtPath: file.path)
        }
        let search = store.historyForDisplay(query: "missing", protecting: [open])
        #expect(search.summaries.isEmpty)
        #expect(search.damagedDates == nil)
        let full = store.historyForDisplay(query: "", protecting: [open])
        #expect(full.unreadable == 2)
        let dates = try #require(full.damagedDates)
        let count = HistoryRetention.month.expiringCount(in: full.summaries, damagedDates: dates, now: now)
        #expect(count == 1)
        #expect(store.deleteConversations(inactiveBefore: now - 30 * day, protecting: [open]) == count)
    }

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
        let recent = UUID()
        for item in cases {
            let id = UUID()
            let ageDays = (item["ageDays"] as! NSNumber).doubleValue
            let name = item["name"] as! String
            let url: URL
            if let content = item["content"] as? String {
                url = directory.appendingPathComponent(name == "uuid" ? "\(id.uuidString).json" : "damaged-\(id.uuidString).json")
                try Data(content.utf8).write(to: url)
            } else {
                let date = now - ageDays * day
                let started = (item["startDaysAgo"] as? Double).map { now - $0 * day } ?? (date - 60)
                let line = (item["lineDaysAgo"] as? Double).map { now - $0 * day } ?? (date - 60)
                let ended = item["endTime"] as? Double ?? date
                let record = TranscriptSessionRecord(
                    id: name == "copied" || name == "recent" ? recent : id, startedAt: started, endedAt: ended, engine: .whisperKit, modelVariant: nil, inputName: nil,
                    segments: [SavedSegment(id: UUID(), text: "Gone soon", speakerName: nil, speakerClusterID: nil, startTimestamp: line, isCommitted: true)]
                )
                url = directory.appendingPathComponent("\(name == "copied" ? id : record.id).json")
                if name == "copied" {
                    try JSONEncoder().encode(record).write(to: url)
                } else {
                    _ = try store.save(record)
                }
            }
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now - ageDays * day)], ofItemAtPath: url.path)
            files.append(url)
            if item["protected"] as! Bool { protected.insert(id) }
        }
        let (summaries, scanned, _) = store.historyForDisplay(query: "", protecting: protected)
        let dates = try #require(scanned)
        let count = HistoryRetention.month.expiringCount(in: summaries, damagedDates: dates, now: now)
        #expect(count == cases.filter { $0["gone"] as! Bool }.count)
        let damagedOnly = HistoryRetention.month.expiringCount(in: [], damagedDates: dates, now: now)
        #expect(damagedOnly == cases.filter { $0["content"] is String && ($0["gone"] as! Bool) }.count)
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

    @Test("a deleted damaged file takes the marked caption lines of its conversation from the journal, and a kept file keeps them")
    func damagedFileTakesItsJournalLines() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-damaged-journal-\(UUID())", isDirectory: true)
        let directory = root.appendingPathComponent("history", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = TranscriptHistoryStore(directoryURL: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let journal = SessionJournal(fileURL: root.appendingPathComponent("journal.log"))
        let damaged = UUID()
        let newer = UUID()
        func write(_ text: String, named name: String) throws {
            let url = directory.appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now - 40 * day)], ofItemAtPath: url.path)
        }
        try write("not a conversation", named: "\(damaged.uuidString).json")
        try write("{\"version\": 99}", named: "\(newer.uuidString).json")
        func header(_ id: UUID) -> String { "PROBLEM MARKED: engine whisperKit model - lang he microphone - conversation \(id.uuidString)" }
        let lines = [
            "listening", header(damaged), "  line (1): the damaged one's words",
            header(newer), "  line (1): the newer one's words", "stopped",
        ]
        for (index, text) in lines.enumerated() { journal.append(text, at: now - 40 * day + TimeInterval(index)) }
        store.deleteConversations(inactiveBefore: now - 30 * day, journal: journal)
        #expect(journal.entries().map(\.text) == ["listening", header(damaged), header(newer), "  line (1): the newer one's words", "stopped"])
    }

    @Test("a file kept because this build cannot tell what it is gets one log line with its name only")
    func keptFileIsLoggedByName() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-damaged-kept-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptHistoryStore(directoryURL: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(UUID().uuidString).json")
        try Data("{\"version\": 99, \"title\": \"secret dinner\"}".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: now - 40 * day)], ofItemAtPath: url.path)
        var logged: [String] = []
        #expect(store.deleteConversations(inactiveBefore: now - 30 * day, log: { logged.append($0) }) == 0)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(logged.count == 1)
        #expect(logged.first?.contains(url.lastPathComponent) == true)
        #expect(logged.first?.contains("secret") == false && logged.first?.contains("dinner") == false)
    }
}

private final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func add(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}
