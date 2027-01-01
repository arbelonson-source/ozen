import Foundation
import Testing
@testable import OzenKit

private struct SeededNoise: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite("CarbonMonoxideAlarmPattern", .serialized)
struct CarbonMonoxideAlarmPatternTests {
    private let rate = 16_000

    private func tone(_ hertz: Double, _ seconds: Double, level: Double = 0.1) -> [Float] {
        let sampleRate = Double(rate)
        return (0..<Int(sampleRate * seconds)).map { Float(level * sin(2 * Double.pi * hertz * Double($0) / sampleRate)) }
    }

    private func square(_ hertz: Double, _ seconds: Double) -> [Float] {
        let harmonics = Array(stride(from: 1.0, to: 7_800 / hertz, by: 2.0))
        return (0..<Int(Double(rate) * seconds)).map { i in
            var sum = 0.0
            for k in harmonics { sum += sin(2 * Double.pi * k * hertz * Double(i) / Double(rate)) / k }
            return Float(0.1 * sum)
        }
    }

    private func quiet(_ seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(Double(rate) * seconds))
    }

    private func beeps(_ count: Int, hertz: Double = 3_100.0, on: Double = 0.1, off: Double = 0.1, pause: Double = 5.0, square wave: Bool = false) -> [Float] {
        let beep = wave ? square(hertz, on) : tone(hertz, on)
        var sound: [Float] = []
        for _ in 0..<count { sound += beep + quiet(off) }
        return sound + quiet(pause - off)
    }

    private func repeated(_ times: Int, _ cycle: [Float]) -> [Float] {
        var sound: [Float] = []
        for _ in 0..<times { sound += cycle }
        return sound
    }

    private func withNoise(_ sound: [Float], _ level: Double) -> [Float] {
        var noise = SeededNoise(state: 3)
        var out = sound
        for i in out.indices {
            let unit: Double = Double.random(in: 0..<1, using: &noise)
            out[i] += Float(level * (unit * 2 - 1))
        }
        return out
    }

    private func chunks(_ sound: [Float], _ size: Int) -> [[Float]] {
        stride(from: 0, to: sound.count, by: size).map { Array(sound[$0..<min($0 + size, sound.count)]) }
    }

    private func heardAt(_ sound: [Float], chunk: Int = 1_600) -> [Double] {
        let pattern = CarbonMonoxideAlarmPattern()
        var heard: [Double] = []
        for (index, part) in chunks(sound, chunk).enumerated() where pattern.add(part) {
            heard.append(Double(index + 1) * Double(chunk) / Double(rate))
        }
        return heard
    }

    private func heardAny(_ pattern: CarbonMonoxideAlarmPattern, _ sound: [Float]) -> Bool {
        var any = false
        for part in chunks(sound, 1_600) where pattern.add(part) { any = true }
        return any
    }

    @Test("a carbon monoxide alarm's four short beeps and pause are heard by their second round")
    func heardBySecondRound() {
        let heard = heardAt(repeated(3, beeps(4)))
        #expect(!heard.isEmpty, "never heard")
        #expect((7.0...10.5).contains(heard.first ?? 0), "heard at \(heard.first ?? 0) s")
    }

    @Test("the beeps are heard at the pitches carbon monoxide alarms use")
    func heardAtTheirPitches() {
        for hertz in [2_900.0, 3_100.0, 3_400.0, 3_700.0] {
            #expect(!heardAt(repeated(3, beeps(4, hertz: hertz))).isEmpty, "\(hertz) Hz")
        }
    }

    @Test("the beeps are still heard under noise as loud as the alarm")
    func heardUnderNoise() {
        #expect(!heardAt(withNoise(repeated(3, beeps(4)), 0.12)).isEmpty)
    }

    @Test("chunks of any size hear the same thing at the same moment")
    func chunkSizes() {
        let alarm = repeated(6, beeps(4))
        let tenths = heardAt(alarm, chunk: 1_600)
        #expect(!tenths.isEmpty)
        for chunk in [1, 160, 777, 4_096] {
            let other = heardAt(alarm, chunk: chunk)
            #expect(tenths.count == other.count, "chunk \(chunk)")
            for (a, b) in zip(tenths, other) {
                #expect(abs(a - b) <= 4_096.0 / Double(rate), "chunk \(chunk) heard at \(b) s, not \(a) s")
            }
        }
    }

    @Test("an alarm that keeps sounding is heard again after two more rounds")
    func heardAgain() {
        let heard = heardAt(repeated(8, beeps(4)))
        #expect(heard.count >= 3, "heard at \(heard)")
        for (a, b) in zip(heard, heard.dropFirst()) { #expect(b - a >= 9.0, "heard at \(a) s and again at \(b) s") }
    }

    @Test("a break in the sound starts the count again")
    func breakStartsAgain() {
        let pattern = CarbonMonoxideAlarmPattern()
        #expect(!heardAny(pattern, beeps(4)))
        _ = pattern.add([])
        #expect(!heardAny(pattern, beeps(4) + quiet(3.0)))
    }

    @Test("one round of four beeps, like a button pressed on a detector, is not a carbon monoxide alarm")
    func oneRound() {
        #expect(heardAt(beeps(4) + quiet(10.0)).isEmpty)
    }

    @Test("three, five or six short beeps a round are not the four-beep signal")
    func otherCounts() {
        #expect(heardAt(repeated(4, beeps(3))).isEmpty)
        #expect(heardAt(repeated(4, beeps(5))).isEmpty)
        #expect(heardAt(repeated(4, beeps(6))).isEmpty)
    }

    @Test("the half-second beeps of a smoke alarm are not a carbon monoxide alarm")
    func smokeTiming() {
        #expect(heardAt(repeated(4, beeps(3, on: 0.5, off: 0.5, pause: 1.5))).isEmpty)
        #expect(heardAt(repeated(4, beeps(4, on: 0.5, off: 0.5, pause: 1.5))).isEmpty)
    }

    @Test("even short beeps that never pause are not a carbon monoxide alarm")
    func evenBeeps() {
        #expect(heardAt(repeated(60, tone(3_100.0, 0.1) + quiet(0.1))).isEmpty)
        #expect(heardAt(repeated(8, beeps(4, pause: 1.5))).isEmpty)
    }

    @Test("rounds much further apart or much closer than the signal are not a carbon monoxide alarm")
    func roundSpacing() {
        #expect(heardAt(repeated(4, beeps(4, pause: 9.0))).isEmpty)
        #expect(heardAt(repeated(4, beeps(4, pause: 3.0))).isEmpty)
    }

    @Test("long beeps and wide gaps are not the signal's short beeps")
    func beepAndGapLengths() {
        #expect(heardAt(repeated(4, beeps(4, on: 0.35, off: 0.1))).isEmpty)
        #expect(heardAt(repeated(4, beeps(4, on: 0.1, off: 0.35))).isEmpty)
        #expect(heardAt(repeated(4, beeps(4, on: 0.03, off: 0.1))).isEmpty)
    }

    @Test("beeps of two pitches in one round are not one alarm")
    func twoPitches() {
        let round = tone(3_000.0, 0.1) + quiet(0.1) + tone(3_000.0, 0.1) + quiet(0.1) + tone(3_700.0, 0.1) + quiet(0.1) + tone(3_700.0, 0.1) + quiet(4.9)
        #expect(heardAt(repeated(4, round)).isEmpty)
    }

    @Test("the pattern under or over the beeper's pitch is not taken for one")
    func pitchLimits() {
        #expect(heardAt(repeated(4, beeps(4, hertz: 440.0))).isEmpty)
        #expect(heardAt(repeated(4, beeps(4, hertz: 1_500.0))).isEmpty)
        #expect(heardAt(repeated(4, beeps(4, hertz: 4_800.0))).isEmpty)
        #expect(heardAt(repeated(4, beeps(4, hertz: 520.0))).isEmpty)
    }

    @Test("a low 520 Hz square-wave alarm in the four-beep rhythm is heard through its harmonics in the beeper band")
    func lowSquareWave() {
        #expect(!heardAt(repeated(3, beeps(4, hertz: 520.0, square: true))).isEmpty)
    }

    @Test("a chime in the pause between rounds is not a carbon monoxide alarm")
    func chimeInPause() {
        #expect(heardAt(repeated(5, beeps(4, pause: 1.5) + tone(3_100.0, 0.1) + quiet(1.4))).isEmpty)
    }

    @Test("a steady tone, silence and plain noise are not a carbon monoxide alarm")
    func steadyAndQuiet() {
        #expect(heardAt(tone(3_100.0, 12.0)).isEmpty)
        #expect(heardAt(quiet(12.0)).isEmpty)
        #expect(heardAt(withNoise(quiet(12.0), 0.3)).isEmpty)
    }

    @Test("smoke alarm timing is still heard by the smoke alarm and not by this one")
    func notTheSmokeAlarm() {
        let alarm = repeated(3, beeps(3, on: 0.5, off: 0.5, pause: 1.5))
        let smoke = SmokeAlarmPattern()
        var smokeHeard = false
        for part in chunks(alarm, 1_600) where smoke.add(part) { smokeHeard = true }
        #expect(smokeHeard)
        #expect(heardAt(alarm).isEmpty)
    }

    @Test("two minutes of one steady tone keeps what is held small and the alarm is still heard after it")
    func steadyToneForHours() {
        let pattern = CarbonMonoxideAlarmPattern()
        let second = tone(3_100.0, 1.0)
        let before = pattern.heldCount
        for _ in 0..<120 { #expect(!pattern.add(second)) }
        #expect(pattern.heldCount == before)
        _ = pattern.add([])
        #expect(pattern.heldCount == before)
        #expect(heardAny(pattern, repeated(4, beeps(4))))
    }

    @Test("two minutes of one steady tone that stops and starts again keeps what is held small")
    func steadyToneStopsAndStarts() {
        let pattern = CarbonMonoxideAlarmPattern()
        let second = tone(3_100.0, 1.0)
        let before = pattern.heldCount
        for _ in 0..<120 { #expect(!pattern.add(second)) }
        _ = pattern.add(quiet(2.0))
        #expect(pattern.heldCount <= before + 2)
        #expect(heardAny(pattern, repeated(4, beeps(4))))
    }
}

extension CarbonMonoxideAlarmPatternTests {
    private struct ContinuationCase: Decodable {
        let name: String
        let starts: [Int]
        let offAt: Int?
        let resumeAt: Int?
        let restart: Bool?
        let lastHz: Int?
        let lastCount: Int?
        let alerts: [Int]
    }

    @Test("Only a confirmed alarm can continue at minute intervals")
    func continuingAlarm() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/co-continuation.json")
        for item in try JSONDecoder().decode([ContinuationCase].self, from: Data(contentsOf: file)) {
            let history = CarbonMonoxideAlarmPattern.History()
            var pattern = CarbonMonoxideAlarmPattern(history: history)
            var gate = SoundAlertGate()
            var policy = SoundEventPolicy()
            var alerts: [Int] = []
            let last = try #require(item.starts.last)
            // Keep listening past the 18-second sound history so the first beep
            // falling out of the buffer cannot turn a rejected round into an alert.
            for second in 0..<(last + 20) {
                if item.restart == true && second == item.resumeAt {
                    pattern = CarbonMonoxideAlarmPattern(history: history)
                    gate = SoundAlertGate()
                }
                let enabled = item.offAt.map { !($0..<(item.resumeAt ?? $0 + 1)).contains(second) } ?? true
                let count = second == last ? item.lastCount ?? 4 : 4
                let hz = second == last ? item.lastHz ?? 3100 : 3100
                let beep = tone(Double(hz), 0.1)
                for tick in 0..<10 {
                    let on = item.starts.contains(second) && tick.isMultiple(of: 2) && tick < 2 * count
                    let time = Double(second) + Double(tick + 1) / 10
                    for chunk in gate.pass(on ? beep : quiet(0.1), alertsOn: enabled) where pattern.add(chunk, endingAt: time) {
                        let reading = SoundObservation(identifier: "carbon_monoxide_alarm", confidence: 1, timestamp: time)
                        if policy.evaluate(reading) != nil { alerts.append(Int(time)) }
                    }
                }
            }
            #expect(alerts == item.alerts, "\(item.name)")
        }
    }
}
