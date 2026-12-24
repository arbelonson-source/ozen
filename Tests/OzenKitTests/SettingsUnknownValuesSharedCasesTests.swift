import Foundation
import Testing
@testable import OzenKit

@Suite("Settings unknown values shared cases")
struct SettingsUnknownValuesSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/settings-unknown-values.json")

    private static func reads(_ settings: AppSettings) -> [String: String] {
        [
            "engine": settings.engine.rawValue,
            "cloudProvider": settings.cloudProvider.rawValue,
            "retention": settings.historyRetention.rawValue,
        ]
    }

    private static func change(_ settings: inout AppSettings, _ key: String, to raw: String) throws {
        switch key {
        case "languageCode": settings.languageCode = raw
        case "retention": settings.historyRetention = try #require(HistoryRetention(rawValue: raw))
        case "engine": settings.engine = try #require(TranscriptionEngineKind(rawValue: raw))
        case "cloudProvider": settings.cloudProvider = try #require(CloudProvider(rawValue: raw))
        default: Issue.record("unknown change \(key)")
        }
    }

    private static func saved(at url: URL) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }

    @Test("a value this version can't read is written back until the person changes it")
    func sharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let cases = table["cases"] as! [[String: Any]]
        var failures: [String] = []
        for item in cases {
            let note = item["note"] as! String
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-unknown-values-\(UUID())", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let url = dir.appendingPathComponent("ozen-settings.json")
            try JSONSerialization.data(withJSONObject: item["file"]!).write(to: url)
            let store = SettingsStore(fileURL: url)
            var settings = store.load()
            if Self.reads(settings) != item["reads"] as! [String: String] {
                failures.append("\(note): reads \(Self.reads(settings))")
            }
            for pair in item["changes"] as! [[String]] {
                try Self.change(&settings, pair[0], to: pair[1])
            }
            try store.save(settings)
            let wanted = item["saved"] as! [String: String]
            for round in ["first save", "second save"] {
                let written = try Self.saved(at: url)
                for (key, value) in wanted where written[key] as? String != value {
                    failures.append("\(note) (\(round)): \(key) written as \(written[key] ?? "nothing"), table says \(value)")
                }
                let again = SettingsStore(fileURL: url)
                try again.save(again.load())
            }
        }
        #expect(cases.count >= 10)
        #expect(failures.isEmpty, Comment(rawValue: failures.joined(separator: "\n")))
    }
}
