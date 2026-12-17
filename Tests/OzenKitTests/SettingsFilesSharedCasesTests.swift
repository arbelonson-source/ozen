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
            "keywords": settings.keywordAlerts.map { [$0.phrase, $0.isEnabled] as [Any] },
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
        ]
    }

    private static func text(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: [value]), as: UTF8.self)
    }

    @Test("every settings file is read into the same settings on this platform")
    func sharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let defaults = table["defaults"] as! [String: Any]
        let cases = table["cases"] as! [[String: Any]]
        var failures: [String] = []
        for item in cases {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-settings-files-\(UUID())", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let url = dir.appendingPathComponent("ozen-settings.json")
            let data = try (item["raw"] as? String).map { Data($0.utf8) } ?? JSONSerialization.data(withJSONObject: item["file"] as Any, options: [.fragmentsAllowed])
            try data.write(to: url)
            let store = SettingsStore(fileURL: url)
            let got = Self.seen(store.load(), setAside: FileManager.default.fileExists(atPath: store.damagedCopyURL.path))
            if item["ios"] != nil || item["android"] != nil { #expect(item["why"] is String, "\(item["note"] as! String): phones differ, say why") }
            let wanted = defaults.merging(item["expect"] as? [String: Any] ?? [:]) { $1 }.merging(item["ios"] as? [String: Any] ?? [:]) { $1 }
            for key in wanted.keys.sorted() where key != "flash" {
                if try Self.text(got[key]!) != Self.text(wanted[key]!) {
                    failures.append("\(item["note"] as! String): \(key) is \(got[key]!), table says \(wanted[key]!)")
                }
            }
        }
        #expect(cases.count > 50)
        #expect(failures.isEmpty, Comment(rawValue: failures.joined(separator: "\n")))
    }
}
