import Foundation
import Testing
@testable import OzenKit

@Suite("Settings files shared cases")
struct SettingsFilesSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/settings-files.json")

    private static func seen(_ settings: AppSettings, setAside: Bool) -> [String: Any] {
        let rate = { (value: Float) in (Double(value) * 10_000).rounded() / 10_000 }
        return [
            "engine": settings.engine.rawValue,
            "languageCode": settings.languageCode,
            "cloudProvider": settings.cloudProvider.rawValue,
            "soundEnabled": settings.soundAlerts.isEnabled,
            "soundMinimum": settings.soundAlerts.minimumImportance.rawValue,
            "soundMuted": settings.soundAlerts.mutedIdentifiers.sorted(),
            "soundSensitive": settings.soundAlerts.sensitiveIdentifiers.sorted(),
            "keywords": settings.keywordAlerts.map { [$0.id.uuidString.lowercased(), $0.phrase, $0.isEnabled] as [Any] },
            "quietHours": [settings.quietHours.isEnabled, settings.quietHours.startHour, settings.quietHours.endHour] as [Any],
            "haptic": settings.hapticOnSpeechResume,
            "notifyInBackground": settings.notifyWhenInBackground,
            "onboarding": settings.hasCompletedOnboarding,
            "saveHistory": settings.saveHistory,
            "threshold": rate(settings.speakerSimilarityThreshold),
            "speechRate": rate(settings.speechRate),
            "retention": settings.historyRetention.rawValue,
            "appLanguage": settings.appLanguage.rawValue,
            "fontSize": settings.display.fontSize,
            "theme": settings.display.theme.rawValue,
            "setAside": setAside,
            "flash": settings.flashCameraLight,
        ]
    }

    private static func end(of value: [UInt8], from start: Int) -> Int {
        var i = start
        var depth = 0
        var inString = false
        while i < value.count {
            let c = value[i]
            if inString {
                if c == UInt8(ascii: "\\") { i += 1 } else if c == UInt8(ascii: "\"") { inString = false; if depth == 0 { return i + 1 } }
            } else if c == UInt8(ascii: "\"") {
                inString = true
            } else if c == UInt8(ascii: "{") || c == UInt8(ascii: "[") {
                depth += 1
            } else if c == UInt8(ascii: "}") || c == UInt8(ascii: "]") {
                if depth == 0 { return i }
                depth -= 1
                if depth == 0 { return i + 1 }
            } else if depth == 0, c == UInt8(ascii: ",") || c == UInt8(ascii: " ") || c == UInt8(ascii: "\n") {
                return i
            }
            i += 1
        }
        return i
    }

    private static func rawFiles(in text: Data) -> [Data?] {
        let bytes = [UInt8](text)
        let cases = Array("\"cases\"".utf8)
        guard let at = bytes.indices.first(where: { bytes[$0...].starts(with: cases) }),
              let open = bytes[at...].firstIndex(of: UInt8(ascii: "[")) else { return [] }
        var result: [Data?] = []
        var i = open + 1
        let key = Array("\"file\"".utf8)
        while i < bytes.count {
            while i < bytes.count, bytes[i] != UInt8(ascii: "{"), bytes[i] != UInt8(ascii: "]") { i += 1 }
            guard i < bytes.count, bytes[i] == UInt8(ascii: "{") else { break }
            let stop = end(of: bytes, from: i)
            var found: Data?
            var depth = 0
            var j = i
            var inString = false
            while j < stop {
                let c = bytes[j]
                if inString {
                    if c == UInt8(ascii: "\\") { j += 1 } else if c == UInt8(ascii: "\"") { inString = false }
                } else if c == UInt8(ascii: "\"") {
                    if depth == 1, bytes[j...].starts(with: key) {
                        var k = j + key.count
                        while bytes[k] == UInt8(ascii: ":") || bytes[k] == UInt8(ascii: " ") { k += 1 }
                        found = Data(bytes[k..<end(of: bytes, from: k)])
                        j = end(of: bytes, from: k)
                        continue
                    }
                    inString = true
                } else if c == UInt8(ascii: "{") || c == UInt8(ascii: "[") {
                    depth += 1
                } else if c == UInt8(ascii: "}") || c == UInt8(ascii: "]") {
                    depth -= 1
                }
                j += 1
            }
            result.append(found)
            i = stop
        }
        return result
    }

    private static func text(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: [value], options: [.sortedKeys]), as: UTF8.self)
    }

    @Test("every settings file is read into the same settings on this platform")
    func sharedTable() throws {
        let source = try Data(contentsOf: Self.file)
        let rawFiles = Self.rawFiles(in: source)
        let table = try JSONSerialization.jsonObject(with: source) as! [String: Any]
        let defaults = table["defaults"] as! [String: Any]
        let cases = table["cases"] as! [[String: Any]]
        var failures: [String] = []
        try #require(rawFiles.count == cases.count)
        for (index, item) in cases.enumerated() {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-settings-files-\(UUID())", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let url = dir.appendingPathComponent("ozen-settings.json")
            let data = try (item["raw"] as? String).map { Data($0.utf8) } ?? rawFiles[index] ?? JSONSerialization.data(withJSONObject: item["file"] as Any, options: [.fragmentsAllowed])
            try data.write(to: url)
            let store = SettingsStore(fileURL: url)
            let got = Self.seen(store.load(), setAside: FileManager.default.fileExists(atPath: store.damagedCopyURL.path))
            if item["ios"] != nil || item["android"] != nil { #expect(item["why"] is String, "\(item["note"] as! String): phones differ, say why") }
            let wanted = defaults.merging(item["expect"] as? [String: Any] ?? [:]) { $1 }.merging(item["ios"] as? [String: Any] ?? [:]) { $1 }
            try #require(Set(wanted.keys) == Set(got.keys), "\(item["note"] as! String): compared settings differ from the table's")
            for key in wanted.keys.sorted() {
                if try Self.text(got[key]!) != Self.text(wanted[key]!) {
                    failures.append("\(item["note"] as! String): \(key) is \(got[key]!), table says \(wanted[key]!)")
                }
            }
        }
        #expect(cases.count > 50)
        #expect(failures.isEmpty, Comment(rawValue: failures.joined(separator: "\n")))
    }

    @Test("the iPhone reads the file's own bytes, decimal points included")
    func exactBytes() throws {
        let source = try Data(contentsOf: Self.file)
        let table = try JSONSerialization.jsonObject(with: source) as! [String: Any]
        let cases = table["cases"] as! [[String: Any]]
        let rawFiles = Self.rawFiles(in: source)
        try #require(rawFiles.count == cases.count)
        for (index, item) in cases.enumerated() where item["file"] != nil {
            let data = try #require(rawFiles[index], "\(item["note"] as! String)")
            let again = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            #expect(try Self.text(again) == Self.text(item["file"]!), "\(item["note"] as! String)")
        }
        let hours = try #require(cases.firstIndex { ($0["note"] as? String)?.contains("(9.0)") == true })
        #expect(String(decoding: try #require(rawFiles[hours]), as: UTF8.self).contains("9.0"))
        let floor = try #require(cases.firstIndex { ($0["note"] as? String)?.contains("3.0 (decimal point)") == true })
        #expect(String(decoding: try #require(rawFiles[floor]), as: UTF8.self).contains("3.0"))
    }
}
