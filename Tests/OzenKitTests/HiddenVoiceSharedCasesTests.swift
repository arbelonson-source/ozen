import Foundation
import Testing
@testable import OzenKit

@Suite("Hidden voice shared cases")
struct HiddenVoiceSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/hidden-voice.json")

    private static func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    private static func vector(_ value: Any?) -> [Float] {
        (value as! [NSNumber]).map(\.floatValue)
    }

    private static func score(_ value: Any?) -> Float? {
        if value as? String == "nan" { return .nan }
        return (value as? NSNumber)?.floatValue
    }

    private static func prints(_ item: [String: Any]) -> [SpeakerProfile] {
        (item["saved"] as! [[String: Any]]).map {
            SpeakerProfile(name: $0["name"] as! String, embedding: vector($0["v"]), hidden: $0["hidden"] as! Bool)
        }
    }

    @Test("both phones hold the same numbers")
    func bar() throws {
        let bar = try Self.table()["bar"] as! [String: NSNumber]
        #expect(HiddenVoice.hiddenFrom == bar["hidden"]!.floatValue)
        #expect(HiddenVoice.lead == bar["lead"]!.floatValue)
        #expect(HiddenVoice.someoneElseBelow == bar["someoneElse"]!.floatValue)
        #expect(HiddenVoice.windowsInARow == bar["windowsInARow"]!.intValue)
        #expect(HiddenVoice.longestWait == bar["longestWait"]!.doubleValue)
    }

    @Test("a window is the hidden person's only against their saved prints and with a clear lead")
    func windows() throws {
        let cases = try Self.table()["windows"] as! [[String: Any]]
        for item in cases {
            let note = item["note"] as! String
            let saved = Self.prints(item)
            let unnamed = (item["unnamed"] as? [[NSNumber]] ?? []).map { $0.map(\.floatValue) }
            let window = Self.vector(item["window"])
            #expect(HiddenVoice.window(window, saved: saved, unnamed: unnamed).rawValue == item["expect"] as! String, "\(note)")
            guard let named = item["named"] as? String else { continue }
            var clusterer = EmbeddingClusterer(similarityThreshold: 0.45)
            for profile in saved { clusterer.enroll(name: profile.name, embedding: profile.embedding) }
            let id = clusterer.assign(embedding: window)
            #expect(clusterer.clusters.first { $0.id == id }?.name == named, "\(note): the name on the line today")
        }
        #expect(cases.count >= 21)
    }

    @Test("the same answer from the two scores")
    func scores() throws {
        let cases = try Self.table()["scores"] as! [[String: Any]]
        for item in cases {
            let answer = HiddenVoice.window(hidden: Self.score(item["hidden"])!, other: Self.score(item["other"]))
            #expect(answer.rawValue == item["expect"] as! String, "\(item["note"] as! String)")
        }
        #expect(cases.count >= 12)
    }

    @Test("a line is hidden only after two clear windows in a row and never once someone else was heard")
    func lines() throws {
        let cases = try Self.table()["lines"] as! [[String: Any]]
        for item in cases {
            let windows = (item["windows"] as! [String]).map { HiddenVoice.Window(rawValue: $0)! }
            let answer = HiddenVoice.line(windows, ended: item["ended"] as! Bool, waited: (item["waited"] as! NSNumber).doubleValue)
            #expect(answer.rawValue == item["expect"] as! String, "\(item["note"] as! String)")
        }
        #expect(cases.count >= 23)
    }
}
