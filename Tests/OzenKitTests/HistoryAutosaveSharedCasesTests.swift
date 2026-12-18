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
            let loaded = (item["iphoneLoaded"] ?? item["loaded"]) as! [String: Any]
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
}
