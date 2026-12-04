import Testing
@testable import OzenKit

@Suite("InferenceCadence")
struct InferenceCadenceTests {
    @Test("a cool phone refreshes the live text at the base rate")
    func cool() {
        #expect(InferenceCadence.secondsBetweenLivePasses(heat: .nominal, lowPowerMode: false, lastPassSeconds: 0.2) == InferenceCadence.baseSeconds)
        #expect(InferenceCadence.secondsBetweenLivePasses(heat: .fair, lowPowerMode: false, lastPassSeconds: nil) == InferenceCadence.baseSeconds)
    }

    @Test("the hotter the phone, the slower the live preview")
    func heatSlowsDown() {
        let intervals = DeviceHeat.allCases.map {
            InferenceCadence.secondsBetweenLivePasses(heat: $0, lowPowerMode: false, lastPassSeconds: nil)
        }
        #expect(intervals == intervals.sorted())
        #expect(intervals[DeviceHeat.serious.rawValue] > InferenceCadence.baseSeconds)
        #expect(intervals[DeviceHeat.critical.rawValue] > intervals[DeviceHeat.serious.rawValue])
    }

    @Test("Low Power Mode slows a cool phone but never speeds up a hot one")
    func lowPower() {
        let coolSaver = InferenceCadence.secondsBetweenLivePasses(heat: .nominal, lowPowerMode: true, lastPassSeconds: nil)
        #expect(coolSaver > InferenceCadence.baseSeconds)
        let critical = InferenceCadence.secondsBetweenLivePasses(heat: .critical, lowPowerMode: false, lastPassSeconds: nil)
        let criticalSaver = InferenceCadence.secondsBetweenLivePasses(heat: .critical, lowPowerMode: true, lastPassSeconds: nil)
        #expect(criticalSaver == critical)
    }

    @Test("the same heat table as Android: pause between live passes per heat, battery saver and last pass")
    func heatTable() {
        let rows: [(DeviceHeat, Bool, Double?, Double)] = [
            (.nominal, false, nil, 0.6),
            (.fair, false, nil, 0.6),
            (.serious, false, nil, 1.5),
            (.critical, false, nil, 4.0),
            (.nominal, true, nil, 1.2),
            (.fair, true, nil, 1.2),
            (.serious, true, nil, 1.5),
            (.critical, true, nil, 4.0),
            (.nominal, false, 0.5, 1.0),
            (.nominal, false, 1.7, 3.2),
            (.nominal, false, 2.5, 4.0),
            (.nominal, false, 12.0, 13.5),
            (.serious, false, 12.0, 13.5),
            (.critical, false, 12.0, 16.0),
            (.nominal, true, 12.0, 13.5),
        ]
        for (heat, saver, last, expected) in rows {
            let got = InferenceCadence.secondsBetweenLivePasses(heat: heat, lowPowerMode: saver, lastPassSeconds: last)
            #expect(got == expected, "heat \(heat) saver \(saver) last pass \(String(describing: last)): expected \(expected), got \(got)")
        }
    }

    @Test("a slow pass never makes the next live pass wait more than the rest cap after it ended, so the captions keep coming")
    func restCap() {
        #expect(InferenceCadence.maxRestSeconds == 1.5)
        for last in [1.7, 3.0, 12.0] {
            let interval = InferenceCadence.secondsBetweenLivePasses(heat: .nominal, lowPowerMode: false, lastPassSeconds: last)
            #expect(interval - last <= InferenceCadence.maxRestSeconds + 1e-9)
        }
    }

    @Test("a pass of 2 to 3 s at nominal heat is followed by a real rest of 1.5 s, counted from when it ended")
    func slowPassAtNominalHeat() {
        for last in [2.0, 2.5, 3.0] {
            let interval = InferenceCadence.secondsBetweenLivePasses(heat: .nominal, lowPowerMode: false, lastPassSeconds: last)
            #expect(abs(interval - last - InferenceCadence.maxRestSeconds) < 1e-9, "last pass \(last): interval \(interval)")
        }
    }

    @Test("a hot phone rests at least its heat step after a slow pass")
    func slowPassWhenHot() {
        let interval = InferenceCadence.secondsBetweenLivePasses(heat: .critical, lowPowerMode: false, lastPassSeconds: 12.0)
        #expect(interval - 12.0 >= 4.0 - 1e-9)
    }

    @Test("a pass that took longer than the interval is followed by as long a rest, so an actual rest follows a slow pass")
    func slowPass() {
        #expect(abs(InferenceCadence.secondsBetweenLivePasses(heat: .nominal, lowPowerMode: false, lastPassSeconds: 0.9) - 1.8) < 1e-9)
        #expect(abs(InferenceCadence.secondsBetweenLivePasses(heat: .nominal, lowPowerMode: false, lastPassSeconds: 0.7) - 1.4) < 1e-9)
    }

    @Test("a pass of half a second, shorter than a second but over half the base, still gets as long again to rest")
    func shortPass() {
        #expect(InferenceCadence.secondsBetweenLivePasses(heat: .nominal, lowPowerMode: false, lastPassSeconds: 0.5) == 1.0)
    }

    @Test("a nonsense pass duration is ignored")
    func badDuration() {
        #expect(InferenceCadence.secondsBetweenLivePasses(heat: .nominal, lowPowerMode: false, lastPassSeconds: .infinity) == InferenceCadence.baseSeconds)
        #expect(InferenceCadence.secondsBetweenLivePasses(heat: .nominal, lowPowerMode: false, lastPassSeconds: -3) == InferenceCadence.baseSeconds)
    }

    @Test("the first live pass of a line waits for a second of speech, however much lead-in came before it")
    func firstPassWaitsForSpeech() {
        let rate = 16_000.0
        func due(samples: Int, start: Int?, end: Int, lastPass: Int = 0) -> Bool {
            InferenceCadence.livePassDue(samples: samples, samplesAtLastPass: lastPass, interval: InferenceCadence.baseSeconds, firstSpeechStart: start, lastSpeechEnd: end, sampleRate: rate)
        }
        #expect(!due(samples: 24_000, start: 8_000, end: 23_000))
        #expect(due(samples: 25_000, start: 8_000, end: 24_000))
        #expect(!due(samples: 40_000, start: nil, end: 40_000))
        #expect(!due(samples: 40_000, start: 8_000, end: 30_000, lastPass: 35_000))
        #expect(due(samples: 45_000, start: 8_000, end: 44_600, lastPass: 35_000))
    }
}
