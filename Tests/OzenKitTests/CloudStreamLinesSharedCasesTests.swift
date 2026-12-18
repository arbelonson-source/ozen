import Foundation
import Testing
@testable import OzenKit

@Suite("Cloud stream lines shared cases")
struct CloudStreamLinesSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/cloud-stream-lines.json")

    private static func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    @Test("word pieces become the same caption lines on this platform")
    func lines() throws {
        let cases = try Self.table()["cases"] as! [[String: Any]]
        var failures: [String] = []
        for item in cases {
            var lines = CloudStreamLines(spaced: item["spaced"] as? Bool ?? true)
            var order: [UUID] = []
            for step in item["steps"] as! [[String: Any]] {
                let at = (step["at"] as! NSNumber).doubleValue
                var tokens: [TranscriptToken] = []
                if step["finish"] as? Bool == true {
                    tokens = lines.finish(at: at)
                } else if step["cutOff"] as? Bool == true {
                    tokens = lines.cutOff(at: at).map { [$0] } ?? []
                } else {
                    let pieces = (step["tokens"] as! [[String: Any]]).map {
                        CloudStreamToken(text: $0["t"] as! String, isFinal: $0["f"] as! Bool, speaker: $0["s"] as? String, startMs: $0["a"] as? Int, endMs: $0["b"] as? Int)
                    }
                    tokens = lines.take(pieces, at: at)
                }
                let actual = tokens.map { token -> String in
                    if !order.contains(token.utteranceID) { order.append(token.utteranceID) }
                    return "\([token.text, "\(token.isFinal)", "\(token.startsNewSpeakerTurn)", "\(token.isCutOff)", "\(order.firstIndex(of: token.utteranceID)!)"])"
                }
                let expected = (step["out"] as! [[Any]]).map { row in
                    "\([row[0] as! String, "\(row[1] as! Bool)", "\(row[2] as! Bool)", "\(row[3] as! Bool)", "\(row[4] as! Int)"])"
                }
                if actual != expected { failures.append("\(item["note"] as! String), at \(at): table \(expected), Swift \(actual)") }
            }
        }
        #expect(cases.count > 15)
        #expect(failures.isEmpty, "\(failures.joined(separator: "\n"))")
    }

    @Test("the engines wait and give up after the same times on this platform")
    func constants() throws {
        let table = try Self.table()["constants"] as! [String: Any]
        let actual: [String: Double] = [
            "pauseSeconds": CloudSpeechEngine.pauseSeconds,
            "livePassSeconds": CloudSpeechEngine.livePassSeconds,
            "maxUtteranceSeconds": CloudSpeechEngine.maxUtteranceSeconds,
            "failuresBeforeStopping": Double(CloudSpeechEngine.failuresBeforeStopping),
            "defaultStallSeconds": CloudStreamEngine<SonioxSpeech>.defaultStallSeconds,
            "defaultApprovalSeconds": CloudSpeechEngine.defaultApprovalSeconds
        ]
        #expect(Set(actual.keys) == Set(table.keys))
        for (name, value) in actual { #expect(value == (table[name] as! NSNumber).doubleValue, "\(name)") }
    }
}
