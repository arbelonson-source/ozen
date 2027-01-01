import Testing
@testable import OzenKit
import Foundation

@Suite("SoundEventCatalog and SoundEventPolicy")
struct SoundEventsTests {
    @Test func aClearerDoorOrMotorOutweighsOnlyUncertainBangs() {
        for rival in ["door", "door_slam", "air_conditioner", "mechanical_fan", "engine", "engine_starting", "engine_idling"] {
            for bang in ["gunshot_gunfire", "artillery_fire"] {
                func keeps(_ score: Double, _ other: Double) -> Bool {
                    SoundEventCatalog.matchingObservations(
                        from: [(bang, score), (rival, other)], minimumConfidence: 0.3, timestamp: 0
                    ).contains { $0.identifier == bang }
                }
                #expect(!keeps(0.626, 0.718))
                #expect(keeps(0.7, 0.7))
                #expect(keeps(0.85, 0.95))
            }
        }
    }

    @Test("what a buzzing phone can be taken for is never a safety sound or the doorbell, and every name is a real sound")
    func vibrationLookalikesAreSafeToIgnore() {
        for identifier in SoundEventCatalog.vibrationLookalikes {
            let event = SoundEventCatalog.event(for: identifier)
            #expect(event != nil, "\(identifier) is not in the catalog")
            #expect(event?.importance != .critical)
            #expect(identifier != "door_bell")
        }
    }

    @Test("catalog identifiers are unique, snake_case, and speech is deliberately absent")
    func catalogSanity() {
        let identifiers = SoundEventCatalog.events.map(\.identifier)
        #expect(Set(identifiers).count == identifiers.count)
        for identifier in identifiers {
            #expect(identifier == identifier.lowercased(), Comment(rawValue: identifier))
            #expect(!identifier.contains(" "), Comment(rawValue: identifier))
        }
        #expect(SoundEventCatalog.event(for: "speech") == nil)
        #expect(SoundEventCatalog.event(for: "whispering") == nil)
        #expect(SoundEventCatalog.event(for: "civil_defense_siren")?.importance == .critical)
        #expect(SoundEventCatalog.event(for: "door_bell")?.name == "צלצול בדלת")
    }

    @Test("a classifier window's candidates are kept by catalog membership, not by rank, so a doorbell buried under speech and chatter still gets through")
    func matchingObservationsIgnoresRank() {
        let candidates: [(identifier: String, confidence: Double)] = [
            ("speech", 0.95),
            ("chatter", 0.85),
            ("singing", 0.7),
            ("whispering", 0.65),
            ("door_bell", 0.62),
        ]
        let observations = SoundEventCatalog.matchingObservations(from: candidates, minimumConfidence: 0.6, timestamp: 42)
        #expect(observations.map(\.identifier) == ["door_bell"])
        #expect(observations.first?.confidence == 0.62)
        #expect(observations.first?.timestamp == 42)
    }

    @Test("several catalog sounds in the same window are all kept, and a candidate below the floor is dropped even if it's a catalog sound")
    func matchingObservationsRespectsConfidenceFloor() {
        let candidates: [(identifier: String, confidence: Double)] = [
            ("door_bell", 0.7),
            ("smoke_detector", 0.61),
            ("cat", 0.2),
        ]
        let observations = SoundEventCatalog.matchingObservations(from: candidates, minimumConfidence: 0.6, timestamp: 1)
        #expect(Set(observations.map(\.identifier)) == ["door_bell", "smoke_detector"])
    }

    @Test("in one reading the most important sound comes first, so a smoke alarm also heard as a louder alarm clock sends one notification")
    func matchingObservationsPutTheMostImportantFirst() {
        let candidates: [(identifier: String, confidence: Double)] = [
            ("alarm_clock", 0.9),
            ("door_bell", 0.8),
            ("smoke_detector", 0.7),
            ("fire", 0.75),
        ]
        let observations = SoundEventCatalog.matchingObservations(from: candidates, minimumConfidence: 0.6, timestamp: 1)
        #expect(observations.map(\.identifier) == ["fire", "smoke_detector", "alarm_clock", "door_bell"])
    }

    @Test("importance orders critical above high above medium above low")
    func importanceOrdering() {
        #expect(SoundEvent.Importance.critical > .high)
        #expect(SoundEvent.Importance.high > .medium)
        #expect(SoundEvent.Importance.medium > .low)
        #expect(SoundEvent.Importance.allCases.sorted().first == .low)
    }

    private func reading(_ id: String, confidence: Double = 0.9, at time: TimeInterval = 100) -> SoundObservation {
        SoundObservation(identifier: id, confidence: confidence, timestamp: time)
    }

    @Test("turning off 'Phone ringing' silences it under both of its labels, and a faint-sounds choice covers both too")
    func twinLabelsFollowOneSwitch() {
        var preferences = SoundAlertPreferences()
        preferences.setMuted("telephone_bell_ringing", true)
        #expect(preferences.isMuted("ringtone"))
        var policy = SoundEventPolicy()
        policy.preferences = preferences
        #expect(policy.evaluate(reading("ringtone")) == nil)
        #expect(policy.evaluate(reading("telephone_bell_ringing", at: 200)) == nil)
        #expect(policy.evaluate(reading("door_bell", at: 300)) != nil)

        preferences.setMuted("ringtone", false)
        #expect(!preferences.isMuted("telephone_bell_ringing"))
        #expect(SoundAlertPreferences(mutedIdentifiers: ["whistling"]).isMuted("boiling"))

        var faint = SoundAlertPreferences()
        faint.setSensitive("telephone_bell_ringing", true)
        #expect(faint.isSensitive("ringtone"))
        var faintPolicy = SoundEventPolicy()
        faintPolicy.preferences = faint
        #expect(faintPolicy.evaluate(reading("ringtone", confidence: 0.45)) != nil)
    }

    @Test("a siren heard for a minute keeps its banner up the whole time; an ordinary sound's banner is short")
    func sirenBannerNeverLapses() throws {
        var policy = SoundEventPolicy()
        var alerts: [SoundAlert] = []
        for second in 0..<60 {
            for half in [0.0, 0.5] {
                if let alert = policy.evaluate(reading("civil_defense_siren", at: 100 + Double(second) + half)) {
                    alerts.append(alert)
                }
            }
        }
        #expect(alerts.count >= 3)
        for (shown, next) in zip(alerts, alerts.dropFirst()) {
            #expect(next.timestamp - shown.timestamp < shown.bannerSeconds - 2)
        }
        var fresh = SoundEventPolicy()
        let heard = fresh.evaluate(reading("door_bell"))
        let bell = try #require(heard)
        #expect(bell.bannerSeconds == 8)
    }

    @Test("Settings lists each sound once, so no section shows the same name twice in any language")
    func listedOncePerSound() {
        let listed = SoundEventCatalog.listed
        #expect(Set(listed.map(\.cooldownKey)).count == listed.count)
        #expect(Set(listed.map(\.cooldownKey)) == Set(SoundEventCatalog.events.map(\.cooldownKey)))
        for language in UILanguage.allCases {
            Localization.$override.withValue(language) {
                for importance in SoundEvent.Importance.allCases {
                    let names = SoundEventCatalog.listed.filter { $0.importance == importance }.map(\.name)
                    #expect(Set(names).count == names.count, "\(language) \(importance): \(names)")
                }
            }
        }
    }

    @Test("two labels for one sound share a cooldown in English too, where their names differ")
    func sameSoundInEnglish() {
        Localization.$override.withValue(.english) {
            for (first, second) in [("telephone_bell_ringing", "ringtone"), ("boiling", "whistling"), ("shout", "yell")] {
                var policy = SoundEventPolicy(persistenceWindowSeconds: 0)
                #expect(policy.evaluate(reading(first, at: 100)) != nil)
                #expect(policy.evaluate(reading(second, at: 105)) == nil)
                #expect(policy.evaluate(reading(second, at: 125)) != nil)
            }
        }
    }

    @Test("a kettle heard as boiling, then whistling, confirms itself")
    func kettleConfirmsAcrossLabels() {
        var policy = SoundEventPolicy()
        #expect(policy.evaluate(reading("boiling", confidence: 0.7, at: 100)) == nil)
        #expect(policy.evaluate(reading("whistling", confidence: 0.7, at: 101)) != nil)
    }

    @Test("one window that names the kettle twice is still one window")
    func kettleLabelsInOneReadingDoNotConfirm() {
        var policy = SoundEventPolicy()
        #expect(policy.evaluate(reading("boiling", confidence: 0.7, at: 100)) == nil)
        #expect(policy.evaluate(reading("whistling", confidence: 0.7, at: 100)) == nil)
        #expect(policy.evaluate(reading("boiling", confidence: 0.7, at: 101)) != nil)
    }

    @Test("a confident, listed, important sound becomes an alert")
    func basicAlert() {
        var policy = SoundEventPolicy()
        let alert = policy.evaluate(reading("door_bell"))
        #expect(alert?.event.identifier == "door_bell")
        #expect(alert?.confidence == 0.9)
        #expect(alert?.timestamp == 100)
    }

    @Test("low confidence, unknown labels and disabled preferences produce nothing")
    func filters() {
        var policy = SoundEventPolicy()
        let lowConfidence = policy.evaluate(reading("door_bell", confidence: 0.3))
        let unknown = policy.evaluate(reading("speech"))
        #expect(lowConfidence == nil)
        #expect(unknown == nil)

        var disabled = SoundEventPolicy(preferences: SoundAlertPreferences(isEnabled: false))
        let none = disabled.evaluate(reading("smoke_detector"))
        #expect(none == nil)
    }

    @Test("the importance floor and the mute list are respected")
    func importanceAndMute() {
        var policy = SoundEventPolicy(preferences: SoundAlertPreferences(minimumImportance: .high, mutedIdentifiers: ["door_bell"]))
        let lowImportance = policy.evaluate(reading("cough"))
        let muted = policy.evaluate(reading("door_bell"))
        let knock = policy.evaluate(reading("knock"))
        #expect(lowImportance == nil)
        #expect(muted == nil)
        #expect(knock?.event.identifier == "knock")
    }

    @Test("a continuous sound needs a second confirming window before alerting, but an impulsive one alerts on the first")
    func sustainedSoundsNeedPersistence() {
        var policy = SoundEventPolicy()
        let firstWindow = policy.evaluate(reading("civil_defense_siren", confidence: 0.65, at: 100))
        let confirmingWindow = policy.evaluate(reading("civil_defense_siren", confidence: 0.65, at: 100.75))
        #expect(firstWindow == nil)
        #expect(confirmingWindow?.event.identifier == "civil_defense_siren")

        let doorbell = policy.evaluate(reading("door_bell", confidence: 0.65, at: 200))
        #expect(doorbell?.event.identifier == "door_bell")
    }

    @Test("a single window that's confident enough alerts immediately even for a continuous sound")
    func sustainedSoundSkipsPersistenceAboveEmergencyConfidence() {
        var policy = SoundEventPolicy()
        let alert = policy.evaluate(reading("civil_defense_siren", confidence: 0.9, at: 100))
        #expect(alert?.event.identifier == "civil_defense_siren")
    }

    @Test("a carbon monoxide alarm is a critical sound with its own name and cooldown, alerting on its first reading")
    func carbonMonoxideAlarm() throws {
        let event = try #require(SoundEventCatalog.event(for: "carbon_monoxide_alarm"))
        #expect(event.importance == .critical)
        #expect(event.cooldownKey == "carbon_monoxide_alarm")
        #expect(SoundEventCatalog.listed.contains(event))
        var policy = SoundEventPolicy(preferences: SoundAlertPreferences(minimumImportance: .critical))
        #expect(policy.evaluate(reading("carbon_monoxide_alarm", confidence: 0.9, at: 100))?.event.identifier == "carbon_monoxide_alarm")
        #expect(policy.evaluate(reading("smoke_detector", confidence: 0.9, at: 101))?.event.identifier == "smoke_detector")
    }

    @Test("a sound only a beat listener hears is supported on a device whose classifier lacks it")
    func beatOnlySoundsAreSupported() {
        #expect(SoundEventCatalog.isSupported("carbon_monoxide_alarm", byClassifierLabels: ["door_bell"]))
        #expect(SoundEventCatalog.isSupported("door_bell", byClassifierLabels: ["door_bell"]))
        #expect(!SoundEventCatalog.isSupported("knock", byClassifierLabels: ["door_bell"]))
        #expect(SoundEventCatalog.isSupported("knock", byClassifierLabels: nil))
    }

    @Test("a smoke or fire alarm's own beep, with silent gaps too long for a persistence window, is never held back")
    func smokeDetectorNeverWaitsForPersistence() {
        var policy = SoundEventPolicy()
        let alert = policy.evaluate(reading("smoke_detector", confidence: 0.65, at: 100))
        #expect(alert?.event.identifier == "smoke_detector")
    }

    @Test("a lone spike from the TV or kitchen clatter that's never confirmed never alerts")
    func sustainedSoundSpikeWithoutConfirmationNeverAlerts() {
        var policy = SoundEventPolicy()
        let spike = policy.evaluate(reading("boiling", confidence: 0.65, at: 100))
        let unrelatedLater = policy.evaluate(reading("boiling", confidence: 0.65, at: 105))
        #expect(spike == nil)
        // Arrived after the persistence window, so it starts a fresh,
        // unconfirmed pending window rather than confirming the first.
        #expect(unrelatedLater == nil)
    }

    @Test("A notification leaves other sounds active and does not spend the phone cooldown")
    func notificationRingWindow() {
        var policy = SoundEventPolicy()
        policy.ignoreNotificationRing(at: 100, for: 1.5)
        for id in ["telephone_bell_ringing", "ringtone", "telephone"] {
            #expect(policy.evaluate(reading(id, at: 100)) == nil)
        }
        for id in ["door_bell", "knock", "alarm_clock", "smoke_detector", "carbon_monoxide_alarm", "siren"] {
            #expect(policy.evaluate(reading(id, at: 100.5)) != nil)
        }
        #expect(policy.evaluate(reading("ringtone", at: 101.49)) == nil)
        #expect(policy.evaluate(reading("telephone_bell_ringing", at: 101.5)) != nil)
        #expect(policy.evaluate(reading("ringtone", at: 101.6)) == nil)
        #expect(policy.evaluate(reading("telephone", at: 101.6)) != nil)
    }

    @Test("Overlapping notifications cover late reports of both buzzes and leave an earlier ring alone")
    func overlappingNotificationRings() {
        var policy = SoundEventPolicy()
        policy.ignoreNotificationRing(at: 100, for: 1.5)
        policy.ignoreNotificationRing(at: 101, for: 1.5)
        #expect(policy.evaluate(reading("telephone", at: 99.9)) != nil)
        #expect(policy.evaluate(reading("telephone_bell_ringing", at: 100.2)) == nil)
        #expect(policy.evaluate(reading("ringtone", at: 102.4)) == nil)
        #expect(policy.evaluate(reading("ringtone", at: 102.5)) != nil)
    }

    @Test("A queued ring from the first of two separate notifications stays filtered and the gap stays audible")
    func separateNotificationRings() {
        var policy = SoundEventPolicy()
        policy.ignoreNotificationRing(at: 100, for: 1.5)
        let queued = reading("telephone_bell_ringing", at: 101.49)
        policy.ignoreNotificationRing(at: 101.75, for: 1.5)
        #expect(policy.evaluate(queued) == nil)
        #expect(policy.evaluate(reading("telephone", at: 101.5)) != nil)
        #expect(policy.evaluate(reading("ringtone", at: 101.75)) == nil)
        #expect(policy.evaluate(reading("door_bell", at: 102)) != nil)
        #expect(policy.evaluate(reading("telephone_bell_ringing", at: 103.25)) != nil)
    }

    @Test("the same sound is not re-alerted within the cooldown, but a different sound is")
    func cooldown() {
        var policy = SoundEventPolicy(cooldownSeconds: 20)
        let first = policy.evaluate(reading("dog_bark", at: 100))
        let repeatSoon = policy.evaluate(reading("dog_bark", at: 110))
        let other = policy.evaluate(reading("door_bell", at: 111))
        let afterCooldown = policy.evaluate(reading("dog_bark", at: 121))
        #expect(first != nil)
        #expect(repeatSoon == nil)
        #expect(other != nil)
        #expect(afterCooldown != nil)

        policy.resetCooldowns()
        let afterReset = policy.evaluate(reading("dog_bark", at: 122))
        #expect(afterReset != nil)
    }

    @Test("a clock set back an hour doesn't hold back a new siren")
    func clockSetBack() {
        var policy = SoundEventPolicy(cooldownSeconds: 20)
        let before = policy.evaluate(reading("civil_defense_siren", at: 10_000))
        let afterTheClockWentBack = policy.evaluate(reading("civil_defense_siren", at: 10_000 - 3_600 + 30))
        #expect(before != nil)
        #expect(afterTheClockWentBack != nil)
    }

    @Test("two catalog entries shown as the same sound share one cooldown, not two")
    func synonymIdentifiersShareCooldown() {
        var policy = SoundEventPolicy(cooldownSeconds: 20)
        let ringing = policy.evaluate(reading("telephone_bell_ringing", at: 100))
        let ringtone = policy.evaluate(reading("ringtone", at: 100))
        #expect(ringing != nil)
        #expect(ringtone == nil)

        let shout = policy.evaluate(reading("shout", at: 200))
        let yell = policy.evaluate(reading("yell", at: 205))
        #expect(shout != nil)
        #expect(yell == nil)

        let boiling = policy.evaluate(reading("boiling", at: 300))
        let whistling = policy.evaluate(reading("whistling", at: 305))
        #expect(boiling != nil)
        #expect(whistling == nil)
    }

    @Test("a whistling kettle is a real classifier label, distinct from boiling, and both are important enough not to be silenced by default")
    func whistlingKettle() {
        #expect(SoundEventCatalog.event(for: "whistling")?.importance == .high)
        #expect(SoundEventCatalog.event(for: "boiling")?.importance == .high)

        var policy = SoundEventPolicy(preferences: SoundAlertPreferences(minimumImportance: .high))
        #expect(policy.evaluate(reading("whistling", at: 1))?.event.identifier == "whistling")
        #expect(policy.evaluate(reading("boiling", at: 100))?.event.identifier == "boiling")
    }

    @Test("a banner gives way only to an alert at least as important")
    func bannerTakeOver() throws {
        func alert(_ identifier: String) throws -> SoundAlert {
            SoundAlert(event: try #require(SoundEventCatalog.event(for: identifier)), confidence: 0.9, timestamp: 1)
        }
        let smoke = try alert("smoke_detector")
        let horn = try alert("car_horn")
        #expect(smoke.takesBanner(from: nil))
        #expect(!horn.takesBanner(from: smoke))
        #expect(smoke.takesBanner(from: horn))
        #expect(try alert("siren").takesBanner(from: smoke))
    }

    @Test("catalog names are in English when the app is")
    func englishNames() {
        Localization.$override.withValue(.english) {
            #expect(SoundEventCatalog.event(for: "door_bell")?.name == "Doorbell")
            #expect(SoundEventCatalog.event(for: "civil_defense_siren")?.name == "Air raid siren")
            let identifiers = SoundEventCatalog.events.map(\.identifier)
            #expect(Set(identifiers).count == identifiers.count)
        }
    }

    @Test("preferences decode tolerantly and round-trip")
    func preferencesCodable() throws {
        let decoded = try JSONDecoder().decode(SoundAlertPreferences.self, from: Data("{}".utf8))
        #expect(decoded == .default)

        let custom = SoundAlertPreferences(isEnabled: false, minimumImportance: .critical, mutedIdentifiers: ["cat", "music"], sensitiveIdentifiers: ["door_bell"])
        let data = try JSONEncoder().encode(custom)
        #expect(try JSONDecoder().decode(SoundAlertPreferences.self, from: data) == custom)
    }

    @Test("a settings file saved before sensitivity existed decodes to no sensitive sounds")
    func sensitiveIdentifiersDefaultsEmptyOnOldSettings() throws {
        let decoded = try JSONDecoder().decode(
            SoundAlertPreferences.self,
            from: Data(#"{"isEnabled":true,"minimumImportance":1,"mutedIdentifiers":["cat"]}"#.utf8)
        )
        #expect(decoded.sensitiveIdentifiers.isEmpty)
        #expect(decoded.mutedIdentifiers == ["cat"])
    }

    @Test("a sensitive sound alerts at the lower floor; an ordinary one still needs the usual confidence")
    func sensitivityLowersTheFloorOnlyForThatSound() {
        var policy = SoundEventPolicy(preferences: SoundAlertPreferences(sensitiveIdentifiers: ["door_bell"]))
        #expect(policy.requiredConfidence(for: "door_bell") == policy.sensitiveConfidence)
        #expect(policy.requiredConfidence(for: "knock") == policy.minimumConfidence)

        let faintDoorbell = policy.evaluate(reading("door_bell", confidence: 0.45))
        let faintKnock = policy.evaluate(reading("knock", confidence: 0.45))
        #expect(faintDoorbell?.event.identifier == "door_bell")
        #expect(faintKnock == nil)
    }

    @Test("sensitivity never raises the floor above the ordinary minimum")
    func sensitivityNeverStricterThanMinimum() {
        let policy = SoundEventPolicy(
            preferences: SoundAlertPreferences(sensitiveIdentifiers: ["door_bell"]),
            minimumConfidence: 0.3,
            sensitiveConfidence: 0.4
        )
        #expect(policy.requiredConfidence(for: "door_bell") == 0.3)
    }
}

@Suite("SoundAlertGate")
struct SoundAlertGateTests {
    @Test("with alerts on every chunk goes through as it is, with nothing added")
    func onPassesEverything() {
        var gate = SoundAlertGate()
        #expect(gate.pass([0.1, 0.2], alertsOn: true) == [[0.1, 0.2]])
        #expect(gate.pass([0.3], alertsOn: true) == [[0.3]])
    }

    @Test("with alerts off nothing goes through, and the first chunk after they come back on follows an empty one")
    func gapMarkedAfterAGap() {
        var gate = SoundAlertGate()
        #expect(gate.pass([0.1], alertsOn: true) == [[0.1]])
        #expect(gate.pass([0.2], alertsOn: false).isEmpty)
        #expect(gate.pass([0.2], alertsOn: false).isEmpty)
        #expect(gate.pass([0.3], alertsOn: true) == [[], [0.3]])
        #expect(gate.pass([0.4], alertsOn: true) == [[0.4]])
    }

    @Test("alerts that start off mark the gap before the first sound too")
    func startsOff() {
        var gate = SoundAlertGate()
        #expect(gate.pass([0.2], alertsOn: false).isEmpty)
        #expect(gate.pass([0.3], alertsOn: true) == [[], [0.3]])
    }
}
