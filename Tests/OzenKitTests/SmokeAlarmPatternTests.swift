import Testing
@testable import OzenKit
import Foundation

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

@Suite("SmokeAlarmPattern", .serialized)
struct SmokeAlarmPatternTests {
    private let rate = 16_000

    private func tone(_ hertz: Double, _ seconds: Double, level: Double = 0.1, fading: Double = 0) -> [Float] {
        let count = Int(Double(rate) * seconds)
        let sampleRate = Double(rate)
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let time = Double(i) / sampleRate
            let wave: Double = sin(2 * Double.pi * hertz * time)
            let decay: Double = exp(-fading * time)
            out[i] = Float(level * wave * decay)
        }
        return out
    }

    private func sliding(_ from: Double, _ to: Double, _ seconds: Double) -> [Float] {
        let count = Int(Double(rate) * seconds)
        var phase = 0.0
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let hertz: Double = from + (to - from) * Double(i) / Double(count)
            phase += 2 * Double.pi * hertz / Double(rate)
            out[i] = Float(0.1 * sin(phase))
        }
        return out
    }

    private func joined(_ parts: [Float]...) -> [Float] {
        parts.flatMap { $0 }
    }

    private func quiet(_ seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(Double(rate) * seconds))
    }

    private func beeps(_ count: Int, hertz: Double = 3_100.0, on: Double = 0.5, off: Double = 0.5, pause: Double = 1.5) -> [Float] {
        var sound: [Float] = []
        for _ in 0..<count { sound += tone(hertz, on) + quiet(off) }
        return sound + quiet(pause - off)
    }

    private func threeBeepsThen(_ other: [Float], _ rest: Double) -> [Float] {
        repeated(6, joined(tone(3_100.0, 0.5), quiet(0.5), tone(3_100.0, 0.5), quiet(0.5), tone(3_100.0, 0.5), quiet(0.5), other, quiet(rest)))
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
        let pattern = SmokeAlarmPattern()
        var heard: [Double] = []
        for (index, part) in chunks(sound, chunk).enumerated() where pattern.add(part) {
            heard.append(Double(index + 1) * Double(chunk) / Double(rate))
        }
        return heard
    }

    private func heardAny(_ pattern: SmokeAlarmPattern, _ sound: [Float]) -> Bool {
        var any = false
        for part in chunks(sound, 1_600) where pattern.add(part) { any = true }
        return any
    }

    @Test("a smoke alarm's three beeps and pause are heard by their second round")
    func heardBySecondRound() {
        let heard = heardAt(repeated(3, beeps(3)))
        #expect(!heard.isEmpty, "never heard")
        #expect((6.0...8.5).contains(heard.first ?? 0), "heard at \(heard.first ?? 0) s")
    }

    @Test("the beeps are still heard under noise as loud as the alarm")
    func heardUnderNoise() {
        let alarm = repeated(3, beeps(3))
        #expect(!heardAt(withNoise(alarm, 0.12)).isEmpty)
    }

    @Test("chunks of any size hear the same thing at the same moment")
    func chunkSizes() {
        let alarm = repeated(6, beeps(3))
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

    @Test("one round of three beeps, like a microwave finishing, is not a smoke alarm")
    func oneRound() {
        #expect(heardAt(beeps(3) + quiet(10.0)).isEmpty)
    }

    @Test("beeps evenly a second apart, like a truck reversing or an alarm clock, are not a smoke alarm")
    func evenBeeps() {
        #expect(heardAt(repeated(14, tone(3_100.0, 0.5) + quiet(0.5))).isEmpty)
    }

    @Test("four beeps a round is not the three-beep fire pattern")
    func fourBeeps() {
        #expect(heardAt(repeated(3, beeps(4))).isEmpty)
    }

    @Test("a steady tone, silence and plain noise are not a smoke alarm")
    func steadyAndSilent() {
        #expect(heardAt(tone(3_100.0, 12.0)).isEmpty)
        #expect(heardAt(quiet(12.0)).isEmpty)
        #expect(heardAt(withNoise(quiet(12.0), 0.3)).isEmpty)
    }

    @Test("the pattern just under or over the beeper's pitch is not taken for one")
    func pitchEdges() {
        #expect(heardAt(repeated(4, beeps(3, hertz: 440.0))).isEmpty)
        #expect(heardAt(repeated(4, beeps(3, hertz: 1_900.0))).isEmpty)
        #expect(heardAt(repeated(4, beeps(3, hertz: 1_950.0))).isEmpty)
        #expect(heardAt(repeated(4, beeps(3, hertz: 4_700.0))).isEmpty)
        #expect(!heardAt(repeated(4, beeps(3, hertz: 2_100.0))).isEmpty)
        #expect(!heardAt(repeated(4, beeps(3, hertz: 4_400.0))).isEmpty)
    }

    @Test("three beeps and then a long tone, like a ringtone, are not a smoke alarm")
    func ringtone() {
        #expect(heardAt(threeBeepsThen(tone(3_100.0, 1.5), 0.5)).isEmpty)
        #expect(heardAt(threeBeepsThen(tone(2_200.0, 1.5), 0.5)).isEmpty)
    }

    @Test("three dings and a low dong, like a door chime, are not a smoke alarm")
    func doorChime() {
        let ding = tone(3_000.0, 0.5, level: 0.2, fading: 4.0)
        let chime = joined(ding, quiet(0.5), ding, quiet(0.5), ding, quiet(0.5), tone(1_200.0, 0.8, level: 0.2, fading: 3.0), quiet(0.7))
        #expect(heardAt(repeated(6, chime)).isEmpty)
        #expect(heardAt(threeBeepsThen(tone(1_200.0, 0.8), 0.7)).isEmpty)
    }

    @Test("three beeps and a short blip are not three beeps and a pause")
    func shortBlip() {
        #expect(heardAt(threeBeepsThen(tone(3_100.0, 0.15), 0.85)).isEmpty)
    }

    @Test("a short blip between the two rounds is not a smoke alarm")
    func blipBetweenRounds() {
        #expect(heardAt(threeBeepsThen(joined(quiet(0.7), tone(3_100.0, 0.15)), 0.15)).isEmpty)
    }

    @Test("an even beeper with every fourth beep drowned by a clatter is not a smoke alarm")
    func clatter() {
        var beeper = repeated(30, tone(2_800.0, 0.5) + quiet(0.5))
        var clatter = SeededNoise(state: 9)
        var at = 3.0
        while at < 29 {
            let first = Int(at * Double(rate))
            for i in first..<(first + 5_600) {
                let unit: Double = Double.random(in: 0..<1, using: &clatter)
                beeper[i] += Float(0.9 * (unit * 2 - 1))
            }
            at += 4.0
        }
        #expect(heardAt(beeper).isEmpty)
    }

    @Test("rounds of three beeps much more than four seconds apart are not the fire signal")
    func slowRounds() {
        for cycle in [4.8, 5.2, 5.6, 6.0] {
            #expect(heardAt(repeated(6, beeps(3, pause: cycle - 2.5))).isEmpty, "rounds \(cycle) s apart")
        }
    }

    @Test("short quick beeps, like a kitchen timer, are not a smoke alarm")
    func kitchenTimer() {
        #expect(heardAt(repeated(6, beeps(3, hertz: 2_700.0, on: 0.3, off: 0.6, pause: 2.0))).isEmpty)
    }

    @Test("whistles that slide in pitch are not beeps")
    func slidingWhistles() {
        let chirp = sliding(2_500.0, 3_500.0, 0.4)
        #expect(heardAt(repeated(6, joined(chirp, quiet(0.6), chirp, quiet(0.6), chirp, quiet(2.0)))).isEmpty)
    }

    @Test("short bird-like whistles in threes are not a smoke alarm")
    func birdWhistles() {
        let call = joined(tone(3_000.0, 0.3), quiet(0.8), tone(3_100.0, 0.3), quiet(0.8), tone(3_050.0, 0.3), quiet(2.5))
        #expect(heardAt(repeated(6, call)).isEmpty)
    }

    @Test("three notes of a tune in the fire rhythm are not a smoke alarm")
    func tune() {
        let notes = joined(tone(2_500.0, 0.5), quiet(0.5), tone(3_100.0, 0.5), quiet(0.5), tone(3_900.0, 0.5), quiet(1.5))
        #expect(heardAt(repeated(6, notes)).isEmpty)
    }

    @Test("long beeps with short gaps are not the fire signal's half-second beeps")
    func longBeeps() {
        #expect(heardAt(repeated(6, beeps(3, on: 0.9, off: 0.1, pause: 1.1))).isEmpty)
    }

    @Test("beeps three quarters of a second long with quarter-second gaps are not the fire signal")
    func threeQuarterBeeps() {
        #expect(heardAt(repeated(6, beeps(3, on: 0.75, off: 0.25, pause: 1.25))).isEmpty)
    }

    @Test("short beeps with long gaps are not the fire signal's half-second beeps")
    func shortBeepsLongGaps() {
        #expect(heardAt(repeated(6, beeps(3, on: 0.38, off: 0.7, pause: 1.7))).isEmpty)
    }

    @Test("a low chime in the pause or between the beeps is not a smoke alarm")
    func lowChime() {
        let low = tone(500.0, 0.5)
        #expect(heardAt(threeBeepsThen(low, 0.5)).isEmpty, "after the beeps")
        let chime = tone(500.0, 0.4)
        let beepAndChime = joined(tone(3_100.0, 0.5), quiet(0.05), chime, quiet(0.05))
        let between = joined(beepAndChime, beepAndChime, beepAndChime, quiet(1.0))
        #expect(heardAt(repeated(6, between)).isEmpty, "between the beeps")
        var round = beeps(3)
        for (i, value) in low.enumerated() { round[Int(3.0 * Double(rate)) + i] += value }
        #expect(heardAt(repeated(6, round)).isEmpty, "through the pause")
    }

    @Test("a low tone that is still sounding when a later tone closes still breaks the pause")
    func stillSoundingLowTone() {
        let beep = joined(tone(3_125.0, 0.5), quiet(0.5))
        let before = joined(beep, beep, beep, quiet(1.0), beep, beep, beep)
        var sound = [Float](repeating: 0, count: Int(10.0 * Double(rate)))
        for i in 0..<min(before.count, sound.count) { sound[i] = before[i] }
        for (hertz, from, to) in [(500.0, 6.8, 10.0), (6_000.0, 7.8, 8.0)] {
            let extra = tone(hertz, to - from)
            let offset = Int(from * Double(rate))
            for i in extra.indices { sound[offset + i] += extra[i] }
        }
        #expect(heardAt(sound).isEmpty)
    }

    @Test("an alarm at the quick and slow ends of the standard's timing is heard")
    func timingEnds() {
        #expect(!heardAt(repeated(6, beeps(3, on: 0.45, off: 0.45, pause: 1.35))).isEmpty, "quick")
        #expect(!heardAt(repeated(6, beeps(3, on: 0.55, off: 0.55, pause: 1.65))).isEmpty, "slow")
    }

    @Test("an alarm that runs about 15 percent fast, like a recorded smoke alarm, is heard")
    func fastAlarm() {
        let heard = heardAt(repeated(6, beeps(3, on: 0.43, off: 0.418, pause: 1.266)))
        #expect(!heard.isEmpty, "never heard")
        #expect((5.5...8.5).contains(heard.first ?? 0), "heard at \(heard.first ?? 0) s")
        #expect(!heardAt(repeated(6, beeps(3, on: 0.42, off: 0.4, pause: 1.22))).isEmpty, "0.82 s apart")
    }

    @Test("beeps much faster than the fire signal are still not a smoke alarm")
    func muchFasterBeeps() {
        #expect(heardAt(repeated(8, beeps(3, on: 0.4, off: 0.3, pause: 1.0))).isEmpty, "0.7 s apart")
        #expect(heardAt(repeated(8, beeps(3, on: 0.38, off: 0.22, pause: 0.8))).isEmpty, "0.6 s apart")
    }

    @Test("beeps that drop out for a moment in the middle are still whole beeps")
    func droppedOut() {
        let beep = joined(tone(3_100.0, 0.25), quiet(0.04), tone(3_100.0, 0.21))
        let alarm = repeated(4, joined(beep, quiet(0.5), beep, quiet(0.5), beep, quiet(1.5)))
        #expect(!heardAt(alarm).isEmpty)
    }

    @Test("an alarm whose echo rings on quietly between the beeps is still heard")
    func echo() {
        let dry = repeated(4, beeps(3))
        let ring = tone(3_100.0, Double(dry.count) / Double(rate), level: 0.1 * 0.18)
        var wet = dry
        for i in wet.indices where dry[i] == 0 { wet[i] += ring[i] }
        let heard = heardAt(wet)
        #expect(!heard.isEmpty, "never heard")
        #expect((6.0...8.5).contains(heard.first ?? 0), "heard at \(heard.first ?? 0) s")
    }

    @Test("a break in the sound starts the count again")
    func breakInSound() {
        let pattern = SmokeAlarmPattern()
        #expect(!heardAny(pattern, beeps(3)))
        _ = pattern.add([])
        #expect(!heardAny(pattern, beeps(3) + quiet(2.0)))
    }

    @Test("an alarm that keeps sounding is heard again after it was heard")
    func heardAgain() {
        #expect(heardAt(repeated(6, beeps(3))).count >= 2)
    }

    private func square(_ hertz: Double, _ seconds: Double) -> [Float] {
        let harmonics = Array(stride(from: 1.0, to: 7_800 / hertz, by: 2.0))
        var out = [Float](repeating: 0, count: Int(Double(rate) * seconds))
        for i in out.indices {
            let time = Double(i) / Double(rate)
            var sum = 0.0
            for k in harmonics { sum += sin(2 * Double.pi * k * hertz * time) / k }
            out[i] = Float(0.1 * sum)
        }
        return out
    }

    private func wobbling(_ hertz: Double, _ seconds: Double, _ perSecond: Double, from: Double) -> [Float] {
        var phase = 0.0
        var out = [Float](repeating: 0, count: Int(Double(rate) * seconds))
        for i in out.indices {
            let time = from + Double(i) / Double(rate)
            let swing: Double = 1 + 0.05 * sin(2 * Double.pi * perSecond * time)
            phase += 2 * Double.pi * hertz * swing / Double(rate)
            out[i] = Float(0.1 * sin(phase))
        }
        return out
    }

    private func wobblingAlarm(_ hertz: Double, _ perSecond: Double) -> [Float] {
        var sound: [Float] = []
        for round in 0..<4 {
            for beep in 0..<3 {
                sound += wobbling(hertz, 0.5, perSecond, from: Double(round * 4 + beep)) + quiet(0.5)
            }
            sound += quiet(1.0)
        }
        return sound
    }

    private func squareAlarm(_ hertz: Double) -> [Float] {
        let beep = square(hertz, 0.5)
        return repeated(4, joined(beep, quiet(0.5), beep, quiet(0.5), beep, quiet(1.5)))
    }

    private func buzzer(_ loudest: [Int]) -> [Float] {
        var sound: [Float] = []
        for beep in 0..<12 {
            var part = [Float](repeating: 0, count: rate / 2)
            for i in part.indices {
                let strong = loudest[(beep + i / 1_600) % loudest.count]
                var sum = 0.0
                for k in 10...12 {
                    let level = k == strong ? 0.1 : 0.07
                    sum += level * sin(2 * Double.pi * 218.75 * Double(k) * Double(i) / Double(rate))
                }
                part[i] = Float(sum)
            }
            sound += part + quiet(beep % 3 == 2 ? 1.5 : 0.5)
        }
        return sound
    }

    @Test("a low 520 Hz square-wave alarm, made for people who sleep through high beeps, is heard")
    func lowAlarm() {
        for hertz in [470.0, 520.0, 570.0] {
            let heard = heardAt(squareAlarm(hertz))
            #expect(!heard.isEmpty, "\(hertz) Hz never heard")
            #expect((6.0...8.5).contains(heard.first ?? 0), "\(hertz) Hz heard at \(heard.first ?? 0) s")
        }
    }

    @Test("a low alarm is still heard under noise that drowns its upper harmonics")
    func lowAlarmUnderNoise() {
        #expect(!heardAt(withNoise(squareAlarm(520.0), 0.12)).isEmpty)
    }

    @Test("a low hum, one long low beep, one round or even low beeps are not a smoke alarm")
    func lowSoundsThatAreNotAlarms() {
        let beep = square(520.0, 0.5)
        #expect(heardAt(square(520.0, 14.0)).isEmpty, "hum")
        #expect(heardAt(joined(quiet(1.0), square(520.0, 2.0), quiet(10.0))).isEmpty, "one long beep")
        #expect(heardAt(joined(beep, quiet(0.5), beep, quiet(0.5), beep, quiet(10.0))).isEmpty, "one round")
        #expect(heardAt(repeated(14, joined(beep, quiet(0.5)))).isEmpty, "even beeps")
    }

    @Test("a pure low tone in the fire rhythm, without a square wave's overtones, is not taken for the low alarm")
    func pureLowTone() {
        #expect(heardAt(repeated(4, beeps(3, hertz: 520.0))).isEmpty)
    }

    @Test("three beeps spread further apart in pitch than a wobble leaves them are not a smoke alarm")
    func spreadNotes() {
        let notes = joined(tone(3_100.0, 0.5), quiet(0.5), tone(2_900.0, 0.5), quiet(0.5), tone(3_300.0, 0.5), quiet(1.5))
        #expect(heardAt(repeated(6, notes)).isEmpty)
    }

    @Test("two rounds whose six beeps drift more than 11 percent apart in pitch are not a smoke alarm")
    func driftingRounds() {
        func round(_ a: Double, _ b: Double, _ c: Double) -> [Float] {
            joined(tone(a, 0.5), quiet(0.5), tone(b, 0.5), quiet(0.5), tone(c, 0.5), quiet(1.5))
        }
        let drifting = joined(round(3_000.0, 3_150.0, 3_300.0), round(3_000.0, 2_850.0, 2_750.0))
        #expect(heardAt(repeated(3, drifting)).isEmpty)
    }

    @Test("pulsed low beeps beside a steady tone at three times their pitch are not taken for a square wave")
    func steadyThirdHarmonic() {
        let pulsed = repeated(4, beeps(3, hertz: 520.0))
        let steady = tone(1_560.0, Double(pulsed.count) / Double(rate), level: 0.03)
        var both = pulsed
        for i in 0..<min(both.count, steady.count) { both[i] += steady[i] }
        #expect(heardAt(both).isEmpty)
    }

    @Test("gliding low beeps between two steady tones near three times their pitch are not taken for a square wave")
    func steadyTonesBesideGlides() {
        var sound = tone(1_500.0, 10.0, level: 0.04)
        let second = tone(1_650.0, 10.0, level: 0.015)
        for i in sound.indices { sound[i] += second[i] }
        let glide = sliding(500.0, 550.0, 0.5)
        for start in [0, 1, 2, 4, 5, 6] {
            for (i, value) in glide.enumerated() { sound[start * rate + i] += value }
        }
        #expect(heardAt(sound).isEmpty)
    }

    @Test("pulsed low beeps beside two steady tones that beat near three times their pitch are not a square wave")
    func beatingTones() {
        let pulsed = repeated(3, beeps(3, hertz: 520.0))
        let seconds = Double(pulsed.count) / Double(rate)
        for (low, high, level) in [(1_560.0, 1_580.0, 0.02), (1_545.0, 1_576.25, -0.02)] {
            let first = tone(low, seconds, level: 0.02)
            let second = tone(high, seconds, level: level)
            var sound = pulsed
            for i in 0..<min(sound.count, first.count, second.count) { sound[i] += first[i] + second[i] }
            #expect(heardAt(sound).isEmpty, "\(low) and \(high) Hz")
        }
    }

    @Test("three notes 15 percent apart that take turns in the fire rhythm are not a smoke alarm")
    func notesTakingTurns() {
        func round(_ a: Double, _ b: Double, _ c: Double) -> [Float] {
            joined(tone(a, 0.5), quiet(0.5), tone(b, 0.5), quiet(0.5), tone(c, 0.5), quiet(1.5))
        }
        let turns = joined(round(2_236.0, 2_398.0, 2_571.0), round(2_398.0, 2_571.0, 2_236.0), round(2_571.0, 2_236.0, 2_398.0))
        #expect(heardAt(repeated(2, turns)).isEmpty)
    }

    @Test("a horn near 2 kHz whose pitch wavers is heard")
    func waveringHorn() {
        for (hertz, perSecond) in [(2_050.0, 3.0), (2_100.0, 0.5), (2_200.0, 0.37)] {
            #expect(!heardAt(wobblingAlarm(hertz, perSecond)).isEmpty, "\(hertz) Hz wavering \(perSecond) times a second")
        }
    }

    @Test("beeps that start at 2 kHz and glide down to 1900 Hz are heard")
    func glidingDown() {
        let glide = sliding(2_000.0, 1_900.0, 0.5)
        let alarm = repeated(4, joined(glide, quiet(0.5), glide, quiet(0.5), glide, quiet(1.5)))
        #expect(!heardAt(alarm).isEmpty)
    }

    @Test("a buzzing horn whose loudest overtone moves within a beep is heard")
    func movingOvertone() {
        #expect(!heardAt(buzzer([11, 10, 12, 10, 12])).isEmpty)
    }

    @Test("two minutes of one steady tone keeps what is held small and the alarm is still heard after it")
    func steadyToneForHours() {
        let pattern = SmokeAlarmPattern()
        let second = tone(3_100.0, 1.0)
        let before = pattern.heldCount
        for _ in 0..<120 { #expect(!pattern.add(second)) }
        #expect(pattern.heldCount == before)
        _ = pattern.add([])
        #expect(pattern.heldCount == before)
        #expect(heardAny(pattern, repeated(6, beeps(3))))
    }

    @Test("two minutes of one steady tone that stops and starts again keeps what is held small")
    func steadyToneStopsAndStarts() {
        let pattern = SmokeAlarmPattern()
        let second = tone(3_100.0, 1.0)
        let before = pattern.heldCount
        for _ in 0..<120 { #expect(!pattern.add(second)) }
        _ = pattern.add(quiet(2.0))
        #expect(pattern.heldCount <= before + 2)
        #expect(heardAny(pattern, repeated(6, beeps(3))))
    }
}
