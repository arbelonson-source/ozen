import Foundation
import Testing
@testable import OzenKit

@Suite("Saved voices shared cases")
struct SavedVoicesSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/saved-voices.json")

    private static func apply(_ steps: [[String]], to settings: inout AppSettings) {
        for step in steps {
            switch step[0] {
            case "save": settings.languageCode = "en"
            case "hide", "show":
                for index in settings.speakerProfiles.indices where settings.speakerProfiles[index].name == step[1] {
                    settings.speakerProfiles[index].hidden = step[0] == "hide"
                }
            case "rename":
                for index in settings.speakerProfiles.indices where settings.speakerProfiles[index].name == step[1] {
                    settings.speakerProfiles[index].name = step[2]
                }
            case "delete": settings.speakerProfiles.removeAll { $0.name == step[1] }
            case "newPrint": settings.speakerProfiles.append(.another(of: step[1], embedding: [0.5, 0.5], among: settings.speakerProfiles))
            default: Issue.record("no such step \(step[0])")
            }
        }
    }

    @Test("a saved voice and the choice not to caption the person outlive old files, newer files, a rename, a merge, a delete and a second recording")
    func sharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let cases = table["cases"] as! [[String: Any]]
        for item in cases {
            let note = item["note"] as! String
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-saved-voices-\(UUID())", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let url = dir.appendingPathComponent("ozen-settings.json")
            try JSONSerialization.data(withJSONObject: ["speakerProfiles": item["file"]!]).write(to: url)
            let store = SettingsStore(fileURL: url)
            if item["locked"] != nil { try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path) }
            var settings = store.load()
            if item["locked"] != nil {
                #expect(settings.speakerProfiles.isEmpty, "\(note): the file was read though locked")
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
            Self.apply(item["ops"] as! [[String]], to: &settings)
            try store.save(settings)
            if let steps = item["then"] as? [[String]] {
                Self.apply(steps, to: &settings)
                try store.save(settings)
            }
            let wanted = item["prints"] as! [[Any]]
            for round in ["first save", "second save"] {
                let written = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
                let voices = written["speakerProfiles"] as! [[String: Any]]
                #expect(voices.map { $0["name"] as? String } == wanted.map { $0[0] as? String }, "\(note) (\(round)): voices")
                for (voice, want) in zip(voices, wanted) {
                    let hidden = want[1] as! Bool
                    #expect(Set(voice.keys) == Set(["id", "name", "embedding"] + (hidden ? ["hidden"] : [])), "\(note) (\(round)): keys of \(want[0])")
                    if hidden { #expect(voice["hidden"] as? Bool == true, "\(note) (\(round)): hidden of \(want[0])") }
                }
                let again = SettingsStore(fileURL: url)
                let loaded = again.load()
                let people = SavedSpeaker.grouping(loaded.speakerProfiles)
                #expect(people.filter(\.isHidden).map(\.name) == item["hiddenPeople"] as! [String], "\(note) (\(round)): people not captioned")
                try again.save(loaded)
            }
        }
        #expect(cases.count >= 25)
    }
}
