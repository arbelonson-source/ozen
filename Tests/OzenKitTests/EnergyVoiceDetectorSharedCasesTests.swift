import Foundation
import Testing
@testable import OzenKit

@Suite("Voice detector shared cases")
struct EnergyVoiceDetectorSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/energy-voice-detector.json")

    @Test("every chunk is voice or not the same way as in the shared table, and the floor and line end where it says")
    func sharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let cases = table["detectors"] as! [[String: Any]]
        for item in cases {
            let note = item["note"] as! String
            var detector = (item["detector"] as? String) == "whisper" ? EnergyVoiceDetector.forWhisperLines() : EnergyVoiceDetector()
            var heard = ""
            for step in item["steps"] as! [[String: Any]] {
                let amplitude = (step["amp"] as! NSNumber).floatValue
                let length = (step["length"] as? NSNumber)?.intValue ?? 1024
                let nan = (step["nan"] as? NSNumber)?.intValue ?? 0
                for _ in 0..<(step["chunks"] as! NSNumber).intValue {
                    var chunk = [Float](repeating: amplitude, count: length)
                    for index in 0..<nan { chunk[index] = .nan }
                    heard += detector.isSpeech(chunk) ? "1" : "0"
                }
            }
            #expect(heard == item["expect"] as! String, "\(note)")
            #expect(abs(detector.noiseFloor - (item["floor"] as! NSNumber).floatValue) < 2e-6, "\(note): floor")
            #expect(abs(detector.threshold - (item["threshold"] as! NSNumber).floatValue) < 2e-6, "\(note): line")
        }
        #expect(cases.count >= 20)
    }
}
