import Foundation
import Testing
@testable import OzenKit

@Suite("A smoke detector reading that the classifier scores almost as high as a beep or a microwave")
struct SmokeAlarmRivalTests {
    private func smoke(_ confidence: Double, rival: Double?, at time: TimeInterval = 100) -> SoundObservation {
        SoundObservation(identifier: "smoke_detector", confidence: confidence, timestamp: time, rivalConfidence: rival)
    }

    @Test("a reading with a rival within the margin raises no alert")
    func closeRivalIsNoAlert() {
        var policy = SoundEventPolicy()
        #expect(policy.evaluate(smoke(0.8, rival: 0.7)) == nil)
        #expect(policy.evaluate(smoke(0.8, rival: 0.55, at: 200)) == nil)
        #expect(policy.evaluate(smoke(0.99, rival: 0.75, at: 300)) == nil)
    }

    @Test("a rival well below the reading, or no rival, still alerts")
    func farRivalStillAlerts() {
        var policy = SoundEventPolicy()
        #expect(policy.evaluate(smoke(0.8, rival: 0.45))?.event.identifier == "smoke_detector")
        policy.resetCooldowns()
        #expect(policy.evaluate(smoke(0.8, rival: nil))?.event.identifier == "smoke_detector")
        policy.resetCooldowns()
        #expect(policy.evaluate(smoke(0.65, rival: 0.3))?.event.identifier == "smoke_detector")
    }

    @Test("the margin is the same for every reading")
    func marginIsFixed() {
        #expect(SoundEventPolicy.smokeAlarmRivalMargin == 0.3)
        #expect(SoundEventCatalog.smokeAlarmRivals == ["beep", "microwave_oven"])
    }

    @Test("the person's sensitive setting for the smoke detector turns the check off")
    func sensitiveSkipsTheCheck() {
        var preferences = SoundAlertPreferences.default
        preferences.setSensitive("smoke_detector", true)
        var policy = SoundEventPolicy(preferences: preferences)
        #expect(policy.evaluate(smoke(0.5, rival: 0.45))?.event.identifier == "smoke_detector")
        policy.resetCooldowns()
        #expect(policy.evaluate(smoke(0.8, rival: 0.8))?.event.identifier == "smoke_detector")
    }

    @Test("a close beep score cannot suppress a carbon monoxide alarm")
    func carbonMonoxideIgnoresRivals() {
        var policy = SoundEventPolicy()
        let alarm = SoundObservation(identifier: "carbon_monoxide_alarm", confidence: 0.9, timestamp: 100, rivalConfidence: 0.9)
        #expect(policy.evaluate(alarm)?.event.identifier == "carbon_monoxide_alarm")
    }

    @Test("only the smoke detector is checked against rivals")
    func otherSoundsIgnoreRivals() {
        var policy = SoundEventPolicy()
        let siren = SoundObservation(identifier: "door_bell", confidence: 0.8, timestamp: 100, rivalConfidence: 0.8)
        #expect(policy.evaluate(siren)?.event.identifier == "door_bell")
    }

    @Test("a vetoed reading does not start the cooldown, so the next real one alerts")
    func vetoDoesNotUseTheCooldown() {
        var policy = SoundEventPolicy()
        #expect(policy.evaluate(smoke(0.9, rival: 0.8, at: 100)) == nil)
        #expect(policy.evaluate(smoke(0.9, rival: nil, at: 101))?.event.identifier == "smoke_detector")
    }

    @Test("the beat detector's reading carries no rival and always alerts")
    func beatAlerts() {
        var policy = SoundEventPolicy()
        let beat = SoundObservation(identifier: "smoke_detector", confidence: 0.9, timestamp: 100)
        #expect(policy.evaluate(beat)?.event.identifier == "smoke_detector")
    }
}
