import Foundation
import Testing
@testable import OzenKit

struct FinishedLinesTests {
    // One row per conversation, in 43 ms blocks: speech, gap, speech, soft tail.
    // Each run starts cool, with no measured speed. All previews return words.
    // Early assumes an instant stop. Reserved allows for both final retries.
    private enum Mode: CaseIterable { case current, interrupt, early, reserved, wake }
    private struct Times {
        var first = [Int]()
        var finished = [Int]()
        var passes = 0
        var hits = 0
        var conflicts = 0

        func stats(_ values: [Int]) -> String {
            let sorted = values.sorted()
            return "\((sorted[14] + sorted[15]) / 2)/\(sorted[28])"
        }
    }

    @Test func compare() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/finished-lines.txt")
        let rows = try String(contentsOf: path, encoding: .utf8).split(separator: "\n")
        for cost in [100, 300, 1000, 3000] {
            var before = Times()
            for mode in Mode.allCases {
                var t = Times()
                for row in rows {
                    let parts = row.split(separator: " ").compactMap { Int($0) } + [0, 0, 0]
                    play(parts[0], parts[1], parts[2], parts[3], cost, mode, &t)
                }
                try #require(t.first.count == 30 && t.finished.count == 30)
                if mode == .current { before = t }
                let gains = zip(before.finished, t.finished).map { $0 - $1 }.sorted()
                let gain = (gains[14] + gains[15]) / 2
                if mode == .reserved { #expect(t.conflicts == 0) }
                print("timing \(cost) \(mode) final=\(t.stats(t.finished)) first=\(t.stats(t.first)) passes=\(t.passes) hits=\(t.hits) conflicts=\(t.conflicts) gain=\(gain) worse=\(gains.filter { $0 < 0 }.count)")
            }
        }
    }

    private func play(_ a: Int, _ gap: Int, _ b: Int, _ soft: Int, _ cost: Int, _ mode: Mode, _ times: inout Times) {
        let length = a + gap + b + soft
        let starts = gap >= 17 ? [0, a + gap] : [0]
        let ends = gap >= 17 ? [a, length] : [length]
        let intake = SpeechIntake(detector: .forWhisperLines(), pauseSamples: 11200, voiceScorer: { _ in 1 })
        var line = 0
        var next = 0
        var busyUntil = 0
        var finishing = 0
        var shown = false
        var last = 0
        var cached = 0
        var ready = 0
        var attempted = 0
        for now in 0...(length * 43 + 20000) {
            let arrival = now > 0 && now % 43 == 0
            if arrival {
                let i = now / 43 - 1
                let loud = i < a || (a + gap ..< a + gap + b).contains(i)
                let level: Float = loud ? 0.2 : ((length - soft ..< length).contains(i) ? 0.0008 : 0)
                intake.append(Array(repeating: level, count: 688))
            }
            if busyUntil > now && !(arrival && mode == .interrupt && shown && finishing == 0) { continue }
            if busyUntil == 0 && now < next && !(arrival && mode == .wake) { continue }
            if busyUntil != 0 && now >= busyUntil {
                if !shown { times.first.append(now - starts[line] * 43) }
                shown = true
                busyUntil = 0
                if finishing > 0 {
                    times.finished.append(now - ends[line] * 43)
                    line += 1
                    if line == ends.count { return }
                    intake.drop(prefix: finishing)
                    finishing = 0
                    shown = false
                    last = 0
                    cached = 0
                    attempted = 0
                }
            }
            let s = intake.status()
            next = now + 80
            guard let end = s.lastSpeechEnd else {
                if s.count > 8000 { intake.drop(prefix: s.count - 8000) }
                continue
            }
            next = now + 50
            if let cut = UtteranceCut.lineEndAtPause(pauses: s.pauses, speechEnd: end, total: s.count,
                                                     pause: 11200, pad: 4800, maxSamples: 412000, mostWaiting: 2) {
                if intake.holdForQuietVoice(lineEnd: cut, pad: 4800, most: 48000) { continue }
                if busyUntil > now { times.hits += 1 }
                finishing = UtteranceCut.finishedLine(total: s.count, speechEnd: cut, pad: 4800,
                                                       maxSamples: 412000, stillTalkingAtCap: false).end
                if cached == finishing {
                    times.hits += 1
                    busyUntil = max(now + 1, ready)
                } else {
                    times.passes += 1
                    busyUntil = now + cost
                }
                continue
            }
            if busyUntil > now { continue }
            let spacing = InferenceCadence.secondsBetweenLivePasses(heat: .nominal, lowPowerMode: false,
                                                                    lastPassSeconds: last == 0 ? nil : Double(cost) / 1000)
            if InferenceCadence.livePassDue(samples: s.count, samplesAtLastPass: last, interval: spacing,
                                            firstSpeechStart: s.firstSpeechStart, lastSpeechEnd: end, sampleRate: 16000) {
                if ready > now {
                    times.conflicts += 1
                    cached = 0
                }
                last = s.count
                times.passes += 1
                busyUntil = now + cost
            } else if cost <= 300 && s.count - end >= 4800 && attempted != end && ready <= now {
                let room = spacing - Double(s.count - last) / 16000
                let fits = shown && Double(3 * cost) / 1000 <= room
                guard mode == .early || (mode == .reserved && fits) else { continue }
                attempted = end
                cached = end + 4800
                ready = now + cost
                times.passes += 1
            }
        }
        Issue.record("Unfinished conversation")
    }
}
