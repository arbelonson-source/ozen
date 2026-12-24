import Foundation
import Testing
@testable import OzenKit

@Suite("How hard a phone notification interrupts")
struct NotificationInterruptionTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/alert-channels.json")
    private static let day = 20_000.0 * 86_400

    private func content(urgent: Bool, quiet: Bool = false) -> AlertNotificationContent {
        let made = AlertNotificationContent(identifier: "x", title: "t", body: "b", threadIdentifier: "sounds", isUrgent: urgent)
        return quiet ? made.quietly() : made
    }

    @Test("an urgent sound requests time-sensitive delivery")
    func urgentIsTimeSensitive() {
        #expect(content(urgent: true).interruption == .timeSensitive)
    }

    @Test("only urgent sounds request time-sensitive delivery")
    func interruptionsByThread() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let rows = try #require(table["interruptions"] as? [[String: Any]])
        #expect(rows.count >= 8)
        for row in rows {
            let notice = row["notice"] as! String
            let made: AlertNotificationContent
            switch notice {
            case "critical battery": made = BatteryWarning.critical(percent: 10).notificationContent
            case "captions stopped": made = StoppedCaptionsNotice.content(for: .callEnded)
            case "install expiry": made = InstallExpiry.reminderContent(expiresAt: Date(timeIntervalSince1970: Self.day + 86_400), remindAt: Date(timeIntervalSince1970: Self.day), utcOffsetSeconds: 0)
            case "name", "keyword":
                var policy = BackgroundAlertPolicy()
                let word = notice == "name" ? "Dana" : "Doctor"
                let match = KeywordMatch(alertID: UUID(), phrase: word, matchedText: word, wordIndex: 0)
                let hit = KeywordHit(segmentID: UUID(), match: match, timestamp: 0)
                let notification = policy.notification(for: hit, lineText: word, appIsActive: false, now: 0)
                made = try #require(notification)
            default:
                made = AlertNotificationContent(identifier: notice, title: "t", body: "b",
                    threadIdentifier: row["thread"] as! String, isUrgent: row["urgent"] as! Bool)
            }
            #expect(made.threadIdentifier == (row["thread"] as! String))
            #expect(made.isUrgent == (row["urgent"] as! Bool))
            #expect(made.interruption.rawValue == (row["level"] as! String), "\(notice)")
        }
    }

    @Test("an ordinary alert interrupts normally")
    func ordinaryIsActive() {
        #expect(content(urgent: false).interruption == .active)
    }

    @Test("a quiet update of a notice already up is passive, even for an urgent one")
    func quietIsPassive() {
        #expect(content(urgent: false, quiet: true).interruption == .passive)
        #expect(content(urgent: true, quiet: true).interruption == .passive)
    }

    @Test("every sound alert the shared table calls urgent is time sensitive, and no other is")
    func matchesTheSharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let window = table["quietHours"] as! [String: Any]
        let second = (window["awayMiddaySecond"] as! NSNumber).doubleValue
        let rows = (table["rows"] as! [[String: Any]]).filter { $0["channel"] as! String == "notification" }
        #expect(rows.count >= 4)
        for row in rows {
            let id = row["alert"] as! String
            let want = ((row["expected"] as! [String: Any])["away"] as! [String: Any])["urgent"] as! Bool
            var policy = BackgroundAlertPolicy()
            let now = Self.day + second
            let alert = SoundAlert(event: SoundEventCatalog.event(for: id)!, confidence: 0.9, timestamp: now)
            let made = policy.notification(for: alert, appIsActive: false, now: now, utcOffsetSeconds: 0)
            #expect(made?.interruption == (want ? .timeSensitive : .active), "\(id)")
        }
    }

    @Test("every critical sound in the catalog is time sensitive when it notifies")
    func everyCriticalSoundIsTimeSensitive() {
        let critical = SoundEventCatalog.events.filter { $0.importance == .critical }
        #expect(critical.count >= 8)
        for event in critical {
            var policy = BackgroundAlertPolicy()
            let now = Self.day + 43_200
            let made = policy.notification(for: SoundAlert(event: event, confidence: 0.9, timestamp: now), appIsActive: false, now: now, utcOffsetSeconds: 0)
            #expect(made?.interruption == .timeSensitive, "\(event.identifier)")
        }
    }
}
