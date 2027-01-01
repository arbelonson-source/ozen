import Foundation
import Testing
@testable import OzenKit

@Suite("Smoke alarm shared cases", .serialized)
struct SmokeAlarmSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/smoke-alarm-pattern.json")
    private static let rate = 16_000

    private static func number(_ value: Any?) -> Double {
        (value as! NSNumber).doubleValue
    }

    private static func quiet(_ seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(Double(rate) * seconds))
    }

    private static func tone(_ hertz: Double, _ seconds: Double, _ level: Double) -> [Float] {
        let sampleRate = Double(rate)
        return (0..<Int(sampleRate * seconds)).map { Float(level * sin(2 * Double.pi * hertz * (Double($0) / sampleRate))) }
    }

    private static func square(_ hertz: Double, _ seconds: Double) -> [Float] {
        let harmonics = Array(stride(from: 1.0, to: 7_800 / hertz, by: 2.0))
        return (0..<Int(Double(rate) * seconds)).map { i in
            let time = Double(i) / Double(rate)
            var sum = 0.0
            for k in harmonics { sum += sin(2 * Double.pi * k * hertz * time) / k }
            return Float(0.1 * sum)
        }
    }

    private static func slide(_ from: Double, _ to: Double, _ seconds: Double) -> [Float] {
        let count = Int(Double(rate) * seconds)
        var phase = 0.0
        return (0..<count).map { i in
            phase += 2 * Double.pi * (from + (to - from) * Double(i) / Double(count)) / Double(rate)
            return Float(0.1 * sin(phase))
        }
    }

    private static func wobble(_ hertz: Double, _ seconds: Double, _ perSecond: Double, _ start: Double) -> [Float] {
        var phase = 0.0
        return (0..<Int(Double(rate) * seconds)).map { i in
            let time = start + Double(i) / Double(rate)
            phase += 2 * Double.pi * hertz * (1 + 0.05 * sin(2 * Double.pi * perSecond * time)) / Double(rate)
            return Float(0.1 * sin(phase))
        }
    }

    private static func build(_ segments: [[String: Any]]) -> [Float] {
        var sound: [Float] = []
        for part in segments {
            if let seconds = part["quiet"] {
                sound += quiet(number(seconds))
            } else if let hertz = part["tone"] {
                sound += tone(number(hertz), number(part["seconds"]), number(part["level"]))
            } else if let hertz = part["square"] {
                sound += square(number(hertz), number(part["seconds"]))
            } else if let range = part["slide"] as? [Any] {
                sound += slide(number(range[0]), number(range[1]), number(part["seconds"]))
            } else if let hertz = part["wobble"] {
                sound += wobble(number(hertz), number(part["seconds"]), number(part["perSecond"]), number(part["from"]))
            } else if let beeps = part["beeps"] as? [String: Any] {
                let hertz = number(beeps["hertz"]), on = number(beeps["on"]), off = number(beeps["off"])
                let beep = beeps["wave"] as! String == "square" ? square(hertz, on) : tone(hertz, on, 0.1)
                for _ in 0..<(beeps["count"] as! Int) { sound += beep + quiet(off) }
                sound += quiet(number(beeps["pause"]) - off)
            } else if let times = part["repeat"] as? Int {
                let once = build(part["parts"] as! [[String: Any]])
                for _ in 0..<times { sound += once }
            }
        }
        return sound
    }

    private static func withNoise(_ sound: [Float], _ level: Double, seed: UInt64) -> [Float] {
        var state = seed
        return sound.map { sample in
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            z ^= z >> 31
            return sample + Float(level * (Double(z >> 11) / 9_007_199_254_740_992.0 * 2 - 1))
        }
    }

    private static func heardAt(_ sound: [Float], chunk: Int, add: ([Float]) -> Bool) -> [Double] {
        var heard: [Double] = []
        for (index, start) in stride(from: 0, to: sound.count, by: chunk).enumerated() where add(Array(sound[start..<min(start + chunk, sound.count)])) {
            heard.append(Double(index + 1) * Double(chunk) / Double(rate))
        }
        return heard
    }

    private static func mismatches(_ key: String, absent: [Double]?, listen: () -> ([Float]) -> Bool) throws -> (failures: [String], yes: Int, no: Int) {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        #expect(rate == table["rate"] as! Int)
        var failures: [String] = []
        var yes = 0, no = 0
        for item in table["cases"] as! [[String: Any]] {
            var sound = build(item["signal"] as! [[String: Any]])
            if let echo = item["echo"] as? [String: Any] {
                let delay = echo["delaySamples"] as! Int
                let gain = Float(number(echo["gain"]))
                for i in delay..<sound.count { sound[i] += gain * sound[i - delay] }
                // Verify that the first gap really contains a fading tail.
                let end = rate / 10
                let first = sound[end..<(end + delay)].map { abs($0) }.max()!
                let next = sound[(end + delay)..<(end + 2 * delay)].map { abs($0) }.max()!
                #expect(first > 0 && abs(next / first - gain) < 0.001)
            }
            if let level = item["noise"] { sound = withNoise(sound, number(level), seed: UInt64(table["noiseSeed"] as! Int)) }
            let heard = heardAt(sound, chunk: table["chunk"] as! Int, add: listen())
            let id = item["id"] as! String
            let wanted = (item[key] as? [Any]).map { $0.map(number) } ?? absent
            if let wanted {
                if wanted.count != heard.count || zip(wanted, heard).contains(where: { abs($0 - $1) > 0.001 }) { failures.append("\(id): table \(wanted), Swift \(heard)") }
            } else {
                failures.append("\(id): table has no answer, Swift \(heard)")
            }
            if heard.isEmpty { no += 1 } else { yes += 1 }
        }
        return (failures, yes, no)
    }

    @Test("every signal raises the same smoke alarm alerts at the same moments as on the other phone")
    func cases() throws {
        let result = try Self.mismatches("alertAt", absent: nil) { let pattern = SmokeAlarmPattern(); return { pattern.add($0) } }
        #expect(result.failures.isEmpty, "\(result.failures.joined(separator: "\n"))")
        #expect(result.yes >= 15 && result.no >= 20, "\(result.yes) alerting, \(result.no) silent")
    }

    @Test("every signal raises the same carbon monoxide alarm alerts at the same moments as on the other phone")
    func monoxideCases() throws {
        let result = try Self.mismatches("monoxideAt", absent: []) { let pattern = CarbonMonoxideAlarmPattern(); return { pattern.add($0) } }
        #expect(result.failures.isEmpty, "\(result.failures.joined(separator: "\n"))")
        #expect(result.yes >= 8 && result.no >= 40, "\(result.yes) alerting, \(result.no) silent")
    }
}
