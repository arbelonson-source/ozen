import Testing
@testable import OzenKit

@Suite("AlertBuzzGuard")
struct AlertBuzzGuardTests {
    private let critical = SoundEvent.Importance.critical
    private let high = SoundEvent.Importance.high
    private let low = SoundEvent.Importance.low

    @Test("with nothing buzzing every alert buzzes")
    func nothingBuzzing() {
        let guardian = AlertBuzzGuard()
        #expect(guardian.mayBuzz(low, at: 100))
        #expect(guardian.mayBuzz(critical, at: 100))
    }

    @Test("a doorbell heard during a smoke alarm does not cut its buzz short")
    func doorbellDuringSmokeAlarm() {
        var guardian = AlertBuzzGuard()
        guardian.started(critical, vibration: .pattern(for: critical), at: 100)
        #expect(!guardian.mayBuzz(low, at: 101))
        #expect(!guardian.mayBuzz(high, at: 102))
    }

    @Test("an alert as important as the running buzz does not replace it")
    func equalDoesNotReplace() {
        var guardian = AlertBuzzGuard()
        guardian.started(high, vibration: .pattern(for: high), at: 100)
        #expect(!guardian.mayBuzz(high, at: 100.5))
    }

    @Test("a more important alert replaces a running buzz")
    func higherReplaces() {
        var guardian = AlertBuzzGuard()
        guardian.started(low, vibration: .pattern(for: low), at: 100)
        #expect(guardian.mayBuzz(critical, at: 100.1))
    }

    @Test("once the pattern has finished the next alert buzzes")
    func afterThePattern() {
        var guardian = AlertBuzzGuard()
        let pattern = AlertVibration.pattern(for: critical)
        guardian.started(critical, vibration: pattern, at: 100)
        #expect(!guardian.mayBuzz(low, at: 100 + pattern.totalSeconds - 0.01))
        #expect(guardian.mayBuzz(low, at: 100 + pattern.totalSeconds))
    }

    @Test("a clock set back does not keep a buzz running")
    func clockSetBack() {
        var guardian = AlertBuzzGuard()
        guardian.started(critical, vibration: .pattern(for: critical), at: 100)
        #expect(guardian.mayBuzz(low, at: 100 - 3_600))
    }

    @Test("the replacing buzz is the one that now runs")
    func replacingBuzzRuns() {
        var guardian = AlertBuzzGuard()
        guardian.started(low, vibration: .pattern(for: low), at: 100)
        guardian.started(critical, vibration: .pattern(for: critical), at: 100.1)
        #expect(!guardian.mayBuzz(high, at: 101))
    }

    @Test("the importance ranks match Android's: low, medium, high, critical")
    func rankOrder() {
        #expect(SoundEvent.Importance.allCases == [.low, .medium, .high, .critical])
        #expect(SoundEvent.Importance.allCases.map(\.rawValue) == [0, 1, 2, 3])
    }

    @Test("the camera light follows the buzz, and also continues for an alert of the same rank")
    func lightFollowsBuzz() {
        var guardian = AlertBuzzGuard()
        #expect(guardian.mayLight(low, at: 100))
        guardian.started(high, vibration: .pattern(for: high), at: 100)
        #expect(guardian.mayLight(high, at: 100.5))
        #expect(guardian.mayLight(critical, at: 100.5))
        #expect(!guardian.mayLight(low, at: 100.5))
        #expect(!guardian.mayBuzz(high, at: 100.5))
    }

    @Test("the camera light stays off for a lower alert during a running buzz, and after it ends")
    func lightNotForLowerOrAfter() {
        var guardian = AlertBuzzGuard()
        guardian.started(critical, vibration: .pattern(for: critical), at: 100)
        #expect(!guardian.mayLight(high, at: 101))
        #expect(guardian.mayLight(high, at: 100 + AlertVibration.pattern(for: critical).totalSeconds + 1))
    }
}

@Suite("OwnCueBuzz take-over")
struct OwnCueBuzzTakeOverTests {
    private func alert(_ identifier: String) -> SoundAlert {
        SoundAlert(event: SoundEventCatalog.event(for: identifier)!, confidence: 0.9, timestamp: 0)
    }

    @Test("a smoke alarm heard during a doorbell's buzz takes it over")
    func ownCueBuzzTakeOver() {
        var guardian = AlertBuzzGuard()
        let bell = alert("door_bell")
        guardian.started(bell.event.importance, vibration: .pattern(for: bell.event.importance), at: 100)
        let smoke = alert("smoke_detector")
        #expect(smoke.event.importance > bell.event.importance)
        let picked = OwnCueBuzz.pick(from: [smoke], mayBuzz: { guardian.mayBuzz($0, at: 101) })
        #expect(picked?.event.identifier == "smoke_detector")
    }

    @Test("a sound of the same or lower rank does not buzz while one is running")
    func ownCueBuzzEqualOrLowerStaysQuiet() {
        var guardian = AlertBuzzGuard()
        let smoke = alert("smoke_detector")
        guardian.started(smoke.event.importance, vibration: .pattern(for: smoke.event.importance), at: 100)
        #expect(OwnCueBuzz.pick(from: [alert("door_bell")], mayBuzz: { guardian.mayBuzz($0, at: 101) }) == nil)
        #expect(OwnCueBuzz.pick(from: [smoke], mayBuzz: { guardian.mayBuzz($0, at: 101) }) == nil)
    }

    @Test("with nothing buzzing the most important one is picked")
    func ownCueBuzzIdlePicksTop() {
        let guardian = AlertBuzzGuard()
        let picked = OwnCueBuzz.pick(from: [alert("door_bell"), alert("smoke_detector")], mayBuzz: { guardian.mayBuzz($0, at: 100) })
        #expect(picked?.event.identifier == "smoke_detector")
        #expect(OwnCueBuzz.pick(from: [], mayBuzz: { guardian.mayBuzz($0, at: 100) }) == nil)
    }
}
