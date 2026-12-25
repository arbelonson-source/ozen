import Foundation
import Testing
@testable import OzenKit

@Suite("BackgroundAlertPolicy")
struct BackgroundAlertPolicyTests {
    private func sound(_ identifier: String) -> SoundAlert {
        let event = SoundEventCatalog.event(for: identifier)!
        return SoundAlert(event: event, confidence: 0.9, timestamp: 0)
    }

    private func hit(_ phrase: String, alertID: UUID = UUID()) -> KeywordHit {
        KeywordHit(segmentID: UUID(), match: KeywordMatch(alertID: alertID, phrase: phrase, matchedText: phrase, wordIndex: 0), timestamp: 0)
    }

    @Test("only sound and word alerts are picked out of the delivered notifications")
    func alertIdentifiersOnly() {
        var policy = BackgroundAlertPolicy()
        let bell = policy.notification(for: sound("door_bell"), appIsActive: false, now: 0)!
        let word = policy.notification(for: hit("Dana"), lineText: "Dana come", appIsActive: false, now: 0)!
        #expect(AlertNotificationContent.isAlertIdentifier(bell.identifier))
        #expect(AlertNotificationContent.isAlertIdentifier(word.identifier))
        #expect(!AlertNotificationContent.isAlertIdentifier("test-alert"))
        #expect(!AlertNotificationContent.isAlertIdentifier("captions-ended"))
        #expect(!AlertNotificationContent.isAlertIdentifier(""))
    }

    @Test("nothing is posted while the app is on screen: the banner is already there")
    func foregroundSilent() {
        var policy = BackgroundAlertPolicy()
        #expect(policy.notification(for: sound("door_bell"), appIsActive: true, now: 0) == nil)
        #expect(policy.notification(for: hit("סבתא"), lineText: "סבתא בואי", appIsActive: true, now: 0) == nil)
    }

    @Test("in the background a sound becomes a notification, and a siren is marked urgent")
    func backgroundSound() {
        var policy = BackgroundAlertPolicy()
        let bell = policy.notification(for: sound("door_bell"), appIsActive: false, now: 0)
        #expect(bell?.title == SoundEventCatalog.event(for: "door_bell")?.name)
        #expect(bell?.isUrgent == false)
        let siren = policy.notification(for: sound("civil_defense_siren"), appIsActive: false, now: 0)
        #expect(siren?.isUrgent == true)
        #expect(siren?.threadIdentifier == "sounds")
        let sample = BackgroundAlertPolicy.testNotification
        #expect(sample.isUrgent == false && sample.threadIdentifier == bell?.threadIdentifier)
    }

    @Test("the same sound or word notifies once per cooldown, different ones independently")
    func cooldown() {
        var policy = BackgroundAlertPolicy(cooldownSeconds: 30)
        let alertID = UUID()
        #expect(policy.notification(for: hit("סבתא", alertID: alertID), lineText: "סבתא", appIsActive: false, now: 100) != nil)
        #expect(policy.notification(for: hit("סבתא", alertID: alertID), lineText: "סבתא שוב", appIsActive: false, now: 110) == nil)
        #expect(policy.notification(for: hit("אקמול"), lineText: "אקמול", appIsActive: false, now: 111) != nil)
        #expect(policy.notification(for: hit("סבתא", alertID: alertID), lineText: "סבתא", appIsActive: false, now: 131) != nil)
    }

    @Test("a siren that keeps sounding notifies on the same 20 s beat as on screen")
    func continuingCriticalRepeats() {
        var policy = BackgroundAlertPolicy()
        #expect(policy.notification(for: sound("smoke_detector"), appIsActive: false, now: 0) != nil)
        #expect(policy.notification(for: sound("smoke_detector"), appIsActive: false, now: 20) != nil)
        var jitter = BackgroundAlertPolicy()
        #expect(jitter.notification(for: sound("smoke_detector"), appIsActive: false, now: 0) != nil)
        #expect(jitter.notification(for: sound("smoke_detector"), appIsActive: false, now: 19.5) != nil)
        var third = BackgroundAlertPolicy()
        #expect(third.notification(for: sound("smoke_detector"), appIsActive: false, now: 0) != nil)
        #expect(third.notification(for: sound("smoke_detector"), appIsActive: false, now: 20) != nil)
        #expect(third.notification(for: sound("smoke_detector"), appIsActive: false, now: 30) == nil)
    }

    @Test("an ordinary sound and a keyword keep the full cooldown")
    func nonCriticalKeepsCooldown() {
        var policy = BackgroundAlertPolicy()
        #expect(policy.notification(for: sound("door_bell"), appIsActive: false, now: 0) != nil)
        #expect(policy.notification(for: sound("door_bell"), appIsActive: false, now: 20) == nil)
        let alertID = UUID()
        #expect(policy.notification(for: hit("סבתא", alertID: alertID), lineText: "סבתא", appIsActive: false, now: 0) != nil)
        #expect(policy.notification(for: hit("סבתא", alertID: alertID), lineText: "סבתא", appIsActive: false, now: 20) == nil)
    }

    @Test("two sounds the catalog shows as the same sound share one cooldown, not two")
    func synonymSoundsShareCooldown() {
        var policy = BackgroundAlertPolicy(cooldownSeconds: 30)
        #expect(policy.notification(for: sound("telephone_bell_ringing"), appIsActive: false, now: 0) != nil)
        #expect(policy.notification(for: sound("ringtone"), appIsActive: false, now: 5) == nil)
    }

    @Test("a clock set backward doesn't extend the cooldown or suppress a genuinely new alert")
    func clockSetBackward() {
        var policy = BackgroundAlertPolicy(cooldownSeconds: 30)
        #expect(policy.notification(for: sound("door_bell"), appIsActive: false, now: 100_000) != nil)
        // The system clock jumps back ten minutes.
        #expect(policy.notification(for: sound("door_bell"), appIsActive: false, now: 99_400) != nil)
    }

    @Test("quiet hours mute a keyword or ordinary sound but never a critical one")
    func quietHoursMuteNonCritical() {
        let quiet = QuietHours(isEnabled: true, startHour: 22, endHour: 7)
        var policy = BackgroundAlertPolicy(quietHours: quiet)
        // 23:00 UTC, inside the window.
        let insideWindow: TimeInterval = 23 * 3_600
        #expect(policy.notification(for: sound("door_bell"), appIsActive: false, now: insideWindow, utcOffsetSeconds: 0) == nil)
        #expect(policy.notification(for: hit("סבתא"), lineText: "סבתא", appIsActive: false, now: insideWindow, utcOffsetSeconds: 0) == nil)
        #expect(policy.notification(for: sound("civil_defense_siren"), appIsActive: false, now: insideWindow, utcOffsetSeconds: 0) != nil)

        // Outside the window, the same sound and word notify normally.
        let outsideWindow: TimeInterval = 12 * 3_600
        #expect(policy.notification(for: sound("door_bell"), appIsActive: false, now: outsideWindow, utcOffsetSeconds: 0) != nil)
        #expect(policy.notification(for: hit("אקמול"), lineText: "אקמול", appIsActive: false, now: outsideWindow, utcOffsetSeconds: 0) != nil)
    }

    @Test("turned off, nothing is ever posted")
    func disabled() {
        var policy = BackgroundAlertPolicy(isEnabled: false)
        #expect(policy.notification(for: sound("door_bell"), appIsActive: false, now: 0) == nil)
    }

    @Test("a keyword notification quotes the line, cut at a whole word")
    func excerpt() {
        var policy = BackgroundAlertPolicy()
        let content = policy.notification(for: hit("סבתא"), lineText: "  סבתא, בואי לאכול ", appIsActive: false, now: 0)
        #expect(content?.title == "נאמר: סבתא")
        #expect(content?.body == "סבתא, בואי לאכול")
        // One opening with an English word is marked to read right to left.
        let english = policy.notification(for: hit("סבתא"), lineText: "OK סבתא, בואי", appIsActive: false, now: 100)
        #expect(english?.body == "\u{200F}OK סבתא, בואי")

        let long = String(repeating: "מילה ", count: 60)
        let cut = BackgroundAlertPolicy.excerpt(long)
        #expect(cut.hasSuffix("…"))
        #expect(cut.count <= 121)
        #expect(cut.dropLast().hasSuffix("מילה"))
    }

    private struct ExcerptTable: Decodable {
        struct Case: Decodable {
            let name: String
            let names: [String]
            let text: String
            let mention: Int
            let shown: String
        }

        let cases: [Case]
    }

    @Test("a long line is quoted where the name was said, the same on both phones")
    func quotesThePartWithTheName() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/alert-excerpt.json")
        let table = try JSONDecoder().decode(ExcerptTable.self, from: Data(contentsOf: file))
        #expect(table.cases.count >= 9)
        for item in table.cases {
            let matches = KeywordAlertMatcher(alerts: item.names.map { KeywordAlert(phrase: $0) }).matches(in: item.text)
            let match = try #require(matches[safe: item.mention], "\(item.name)")
            var policy = BackgroundAlertPolicy()
            let hit = KeywordHit(segmentID: UUID(), match: match, timestamp: 0)
            let body = try #require(policy.notification(for: hit, lineText: item.text, appIsActive: false, now: 0)?.body)
            #expect(HebrewText.removingDirectionMarks(body) == item.shown, "\(item.name)")
        }
    }

    @Test("a phone number quoted in a keyword notification reads left to right on the lock screen, as on the caption screen")
    func numbersIsolatedInBody() {
        var policy = BackgroundAlertPolicy()
        let content = policy.notification(for: hit("סבתא"), lineText: "סבתא תתקשרי 050 123 4567 מחר", appIsActive: false, now: 0)
        #expect(content?.body == "סבתא תתקשרי \u{2066}050 123 4567\u{2069} מחר")
    }

    @Test("the same sound shares one cooldown in English too, where its two labels read differently")
    func synonymSoundsShareCooldownInEnglish() {
        Localization.$override.withValue(.english) {
            var policy = BackgroundAlertPolicy(cooldownSeconds: 30)
            #expect(policy.notification(for: sound("telephone_bell_ringing"), appIsActive: false, now: 0) != nil)
            #expect(policy.notification(for: sound("ringtone"), appIsActive: false, now: 5) == nil)
            #expect(policy.notification(for: sound("boiling"), appIsActive: false, now: 5) != nil)
            #expect(policy.notification(for: sound("whistling"), appIsActive: false, now: 10) == nil)
        }
    }

    @Test("notification bodies are in English when the app is")
    func englishWording() {
        Localization.$override.withValue(.english) {
            var policy = BackgroundAlertPolicy()
            let bell = policy.notification(for: sound("door_bell"), appIsActive: false, now: 0)
            #expect(bell?.title == "Doorbell")
            #expect(bell?.body == "Heard just now near the phone.")
            let siren = policy.notification(for: sound("civil_defense_siren"), appIsActive: false, now: 0)
            #expect(siren?.body == "Attention! Heard just now near the phone.")

            let hitContent = policy.notification(for: hit("grandma"), lineText: "grandma", appIsActive: false, now: 100)
            #expect(hitContent?.title == "Said: grandma")
            let suggested = policy.notification(for: hit("סבתא"), lineText: "סבתא", appIsActive: false, now: 200)
            #expect(suggested?.title == "Said: Grandma")

            #expect(BackgroundAlertPolicy.testNotification.title == "Test: doorbell")
        }
    }

    @Test("permission is asked only while alerts are on and nobody has answered; a no is never asked again")
    func askPermissionOnlyWhenUndecided() {
        #expect(BackgroundAlertPolicy.shouldAskPermission(alertsWhenScreenOff: true, allowed: nil))
        #expect(!BackgroundAlertPolicy.shouldAskPermission(alertsWhenScreenOff: true, allowed: false))
        #expect(!BackgroundAlertPolicy.shouldAskPermission(alertsWhenScreenOff: true, allowed: true))
        #expect(!BackgroundAlertPolicy.shouldAskPermission(alertsWhenScreenOff: false, allowed: nil))
    }
}

@Suite("Return sweep")
struct ReturnSweepTests {
    @Test("a sweep started on return leaves an alert delivered after it started")
    func newAlertSurvivesSweep() {
        let start = Date(timeIntervalSince1970: 1_000)
        let delivered: [(identifier: String, date: Date)] = [
            ("sound-door_bell", start.addingTimeInterval(-60)),
            ("keyword-1", start),
            ("sound-door_bell", start.addingTimeInterval(0.5)),
            ("captions-ended", start.addingTimeInterval(-60)),
        ]
        let ids = AlertNotificationContent.identifiersToWithdraw(delivered, startedAt: start)
        #expect(ids == ["sound-door_bell", "keyword-1"])
        let newer: [(identifier: String, date: Date)] = [("sound-door_bell", start.addingTimeInterval(0.5))]
        #expect(AlertNotificationContent.identifiersToWithdraw(newer, startedAt: start).isEmpty)
    }
}

@Suite("Lock-screen test")
struct LockScreenTestTests {
    @Test("the test goes out a few seconds after the phone locks, however long the tap was before, within two minutes")
    func sentAfterTheLockNotTheTap() {
        var test = LockScreenTest()
        test.arm(at: 1_000)
        #expect(test.delayOnLeaving(at: 1_045) == LockScreenTest.delayAfterLock)
        #expect(LockScreenTest.delayAfterLock <= 10)
    }

    @Test("it goes once, never without a tap, and not when the phone is locked long after")
    func onceOnlyAndOnlyAfterATap() {
        var test = LockScreenTest()
        #expect(test.delayOnLeaving(at: 1_000) == nil)
        test.arm(at: 1_000)
        #expect(test.delayOnLeaving(at: 1_005) != nil)
        #expect(test.delayOnLeaving(at: 1_010) == nil)
        test.arm(at: 2_000)
        #expect(test.delayOnLeaving(at: 2_000 + LockScreenTest.lockWindow + 1) == nil)
        #expect(test.armedAt == nil)
    }
}
