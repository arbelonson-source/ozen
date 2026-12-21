import Foundation
import Testing
@testable import OzenKit

@Suite("History autosave shared cases")
struct HistoryAutosaveSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/history-autosave.json")
    private let temporary = TemporaryFolder("ozen-autosave-shared")

    private static func uuid(_ high: Int, _ low: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-%04d-%012d", high, low))!
    }

    private static func record(_ item: [String: Any]) -> TranscriptSessionRecord {
        let number = item["id"] as! Int
        let starred = item["starred"] as? [Int] ?? []
        return TranscriptSessionRecord(
            id: uuid(0, number),
            startedAt: 100,
            endedAt: item["ended"] as? Bool == true ? 200 : nil,
            engine: .whisperKit,
            modelVariant: nil,
            inputName: nil,
            segments: (item["lines"] as! [String]).enumerated().map { index, text in
                SavedSegment(id: uuid(number, index), text: text, speakerName: nil, speakerClusterID: nil, startTimestamp: 100 + Double(index), isCommitted: true, isStarred: starred.contains(index))
            },
            title: item["title"] as? String,
            titleIsAutomatic: item["automatic"] as? Bool ?? false
        )
    }

    @Test("a conversation is saved, named, kept and deleted the same on this platform")
    func autosave() throws {
        let cases = (try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any])["cases"] as! [[String: Any]]
        var failures: [String] = []
        for item in cases {
            let writer = TranscriptHistoryWriter(store: TranscriptHistoryStore(directoryURL: temporary.url.appendingPathComponent(UUID().uuidString, isDirectory: true)))
            for op in item["ops"] as! [[String: Any]] {
                if let save = op["save"] as? [String: Any] {
                    writer.saveInBackground(Self.record(save))
                } else if let save = op["saveNow"] as? [String: Any] {
                    writer.saveNow(Self.record(save))
                } else if let rename = op["rename"] as? [String: Any] {
                    writer.renameNow(id: Self.uuid(0, rename["id"] as! Int), title: rename["title"] as! String)
                } else if let number = op["delete"] as? Int {
                    try writer.deleteNow(id: Self.uuid(0, number))
                }
            }
            let loaded = item["loaded"] as! [String: Any]
            for (key, wanted) in loaded {
                let number = Int(key)!
                let record = try writer.loadNow(id: Self.uuid(0, number))
                let note = "\(item["note"] as! String), conversation \(number)"
                guard let wanted = wanted as? [String: Any] else {
                    if record != nil { failures.append("\(note): table nothing, Swift a conversation") }
                    continue
                }
                guard let record else {
                    failures.append("\(note): table a conversation, Swift nothing")
                    continue
                }
                var actual: [String: Any] = ["title": record.title as Any? ?? NSNull(), "lines": record.segments.map(\.text)]
                if wanted["automatic"] != nil { actual["automatic"] = record.titleIsAutomatic }
                if wanted["starred"] != nil { actual["starred"] = record.segments.indices.filter { record.segments[$0].isStarred } }
                if NSDictionary(dictionary: actual) != NSDictionary(dictionary: wanted) { failures.append("\(note): table \(wanted), Swift \(actual)") }
            }
        }
        #expect(cases.count > 10)
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }

    @Test("a refused cache delete is retried after the conversation is gone")
    func retryCacheDelete() throws {
        let file = Self.file.deletingLastPathComponent().appendingPathComponent("history-cache-delete.json")
        let cases = try JSONDecoder().decode([String: [[String: String]]].self, from: Data(contentsOf: file))
        let fm = FileManager.default
        for item in try #require(cases["cases"]) {
            let dir = temporary.url.appendingPathComponent(UUID().uuidString, isDirectory: true)
            let store = TranscriptHistoryStore(directoryURL: dir)
            let saved = Self.record(["id": 1, "lines": ["needle"]])
            try store.save(saved)
            let kept = Self.record(["id": 2, "lines": ["other"], "title": "kept"])
            if item["delete"] != "all" { try store.save(kept) }
            let cache = dir.appendingPathComponent("summaries", isDirectory: true)
            let paths = [".json", ".search-v8.txt", ".search-v1.txt"].map {
                cache.appendingPathComponent(saved.id.uuidString + $0)
            }
            try fm.copyItem(at: paths[1], to: paths[2])
            let recordDates = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])
                .compactMap { try $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }
            let newer = (recordDates.max() ?? Date()).addingTimeInterval(5)
            for path in paths.dropFirst() { try fm.setAttributes([.modificationDate: newer], ofItemAtPath: path.path) }
            #expect(store.search("needle").count == 1)
            try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: cache.path)
            defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cache.path) }
            switch item["delete"] {
            case "one": try store.delete(id: saved.id)
            case "all": try store.deleteAll()
            case "expired": #expect(store.deleteConversations(inactiveBefore: 200) == 1)
            default: Issue.record("unknown delete case")
            }
            #expect(store.search("needle").isEmpty)
            #expect(store.deleteConversations(inactiveBefore: 200) == 0)
            try #require(paths.allSatisfy { fm.fileExists(atPath: $0.path) })
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cache.path)
            if item["retry"] == "launch" {
                _ = TranscriptHistoryStore(directoryURL: dir)
            } else {
                #expect(store.deleteConversations(inactiveBefore: 200) == 0)
            }
            if item["delete"] != "all" {
                #expect(fm.fileExists(atPath: cache.appendingPathComponent(kept.id.uuidString + ".json").path))
                #expect(fm.fileExists(atPath: cache.appendingPathComponent(kept.id.uuidString + ".search-v8.txt").path))
            }
            for path in paths {
                #expect(!fm.fileExists(atPath: path.path), "left behind after \(item): \(path.lastPathComponent)")
            }
        }
    }
}
