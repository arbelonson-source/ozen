import Foundation
import Testing
@testable import OzenKit

@Suite("Voice evidence shared cases")
struct VoiceEvidenceSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/voice-evidence.json")

    private static func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    private static func steps(_ value: Any?) -> [(amplitude: Float, count: Int)] {
        (value as! [[NSNumber]]).map { (amplitude: $0[0].floatValue, count: $0[1].intValue) }
    }

    private static func unwrap(_ value: Any) -> Any? {
        value is NSNull ? nil : value
    }

    @Test("every chunk is decided voiced, unvoiced or unknown the same way, and the voice model is reset after exactly three silent chunks")
    func voiceDecisions() throws {
        let table = try Self.table()
        let chunk = table["chunkSamples"] as! Int
        let cases = table["voice"] as! [[String: Any]]
        for item in cases {
            let note = item["note"] as! String
            let scores = (item["scores"] as! [Any]).map { Self.unwrap($0).map { ($0 as! NSNumber).floatValue } }
            var calls = 0
            var forgets = 0
            let intake = SpeechIntake(voiceScorer: { _ in
                defer { calls += 1 }
                return calls < scores.count ? scores[calls] : 0.1
            }, forgetVoice: { forgets += 1 })
            var length = 0
            for step in Self.steps(item["steps"]) {
                intake.append([Float](repeating: step.amplitude, count: step.count * chunk))
                length += step.count * chunk
            }
            let expect = item["expect"] as! [String: Any]
            #expect(forgets == expect["forgets"] as! Int, "\(note): forgets")
            #expect(calls == expect["scoreCalls"] as! Int, "\(note): scored chunks")
            let counts = (expect["voicedPrefix"] as! [Any]).map { Self.unwrap($0).map { ($0 as! NSNumber).intValue } }
            let heard = (expect["hasVoicePrefix"] as! [Any]).map { Self.unwrap($0).map { ($0 as! NSNumber).boolValue } }
            #expect(counts.count * chunk == length, "\(note): table length")
            for (index, wanted) in counts.enumerated() {
                #expect(intake.voicedChunks(upTo: (index + 1) * chunk) == wanted, "\(note): voiced chunks in the first \(index + 1)")
                #expect(intake.hasVoice(upTo: (index + 1) * chunk) == heard[index], "\(note): voice in the first \(index + 1)")
            }
        }
        #expect(cases.count >= 15)
    }

    @Test("a line ends at the same pause, except where the iPhone needs the full pause")
    func pauses() throws {
        let table = try Self.table()
        let block = table["blockSamples"] as! Int
        let cases = table["pauses"] as! [[String: Any]]
        for item in cases {
            let intake = SpeechIntake(pauseSamples: (table["pauseBlocks"] as! Int) * block)
            for step in Self.steps(item["signal"]) {
                for _ in 0..<step.count { intake.append([Float](repeating: step.amplitude, count: block)) }
            }
            let wanted = (item["expect"] as! [NSNumber]).map { $0.intValue * block }
            #expect(intake.status().pauses == wanted, "\(item["note"] as! String)")
        }
        #expect(cases.count >= 8)
    }
}
