import Foundation
import Testing
@testable import OzenKit

@Suite("Saved conversation files shared cases")
struct SavedConversationSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/saved-conversations.json")

    private func observed(_ item: [String: Any]) throws -> [String: Any] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-saved-cases-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID(uuidString: item["id"] as! String)!
        try Data((item["file"] as! String).utf8).write(to: dir.appendingPathComponent("\(id.uuidString).json"))
        let store = TranscriptHistoryStore(directoryURL: dir)
        let rows = store.listSummaries()
        let stars = store.starredLines().map(\.segment.text)
        guard let record = store.load(id: id) else {
            return ["loaded": false, "lines": [String](), "listed": rows.count, "starredLines": stars]
        }
        let row = rows.first
        return [
            "loaded": true,
            "lines": record.segments.map(\.text),
            "speakers": record.segments.map { $0.speakerName.map { $0 as Any } ?? NSNull() },
            "starred": record.segments.filter(\.isStarred).map(\.text),
            "title": record.title ?? NSNull(),
            "titleIsAutomatic": record.titleIsAutomatic,
            "languageCode": record.languageCode ?? NSNull(),
            "fromRecording": record.fromRecording,
            "cutShort": record.cutShort,
            "utcOffsetSeconds": record.utcOffsetSeconds ?? NSNull(),
            "engine": record.engine.rawValue,
            "timeZone": record.timeZoneIdentifier ?? NSNull(),
            "listed": rows.count,
            "rowLines": row?.segmentCount ?? -1,
            "rowStarred": row?.starredCount ?? -1,
            "rowSpeakers": row?.speakerNames ?? [String](),
            "starredLines": stars,
        ]
    }

    private static func text(_ value: Any?) -> String {
        guard let value, JSONSerialization.isValidJSONObject([value]) else { return "missing" }
        return String(decoding: (try? JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys])) ?? Data(), as: UTF8.self)
    }

    @Test("every saved file reads the same on this platform as in the shared table")
    func sharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let cases = table["cases"] as! [[String: Any]]
        var gaps = 0
        for item in cases {
            let note = item["note"] as! String
            var expected = item["expected"] as! [String: Any]
            for (key, value) in (item["swift"] as? [String: Any]) ?? [:] { expected[key] = value }
            if item["gap"] != nil { gaps += 1 }
            let actual = try observed(item)
            let loaded = expected["loaded"] as! Bool
            if !loaded { expected = expected.filter { ["loaded", "lines"].contains($0.key) } }
            for (key, wanted) in expected {
                #expect(Self.text(actual[key]) == Self.text(wanted), "\(note): \(key) was \(Self.text(actual[key])), table says \(Self.text(wanted))")
            }
            #expect(actual["listed"] as? Int == (loaded ? 1 : 0), "\(note): history list")
            if loaded {
                #expect(Self.text(actual["rowSpeakers"]) == Self.text(expected["rowSpeakers"] ?? [String]()), "\(note): row speakers")
                #expect(actual["rowLines"] as? Int == (expected["lines"] as! [String]).count, "\(note): row line count")
                #expect(actual["rowStarred"] as? Int == (expected["starred"] as! [String]).count, "\(note): row star count")
            }
            #expect(Self.text(actual["starredLines"]) == Self.text(loaded ? expected["starred"] : [String]()), "\(note): starred list")
        }
        #expect(cases.count >= 25 && gaps >= 2)
    }
}
