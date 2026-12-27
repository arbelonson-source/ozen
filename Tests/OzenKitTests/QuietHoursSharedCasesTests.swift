import Foundation
import Testing
@testable import OzenKit

@Suite("Quiet hours shared cases")
struct QuietHoursSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/quiet-hours.json")
    private static let day = 20_000.0 * 86_400

    private static func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    private static func number(_ value: Any?) -> Double {
        (value as! NSNumber).doubleValue
    }

    @Test("every window answers the same quiet or not on this platform")
    func windows() throws {
        let rows = try Self.table()["windows"] as! [[String: Any]]
        #expect(rows.count > 30)
        for row in rows {
            let hours = QuietHours(isEnabled: row["enabled"] as! Bool, startHour: row["start"] as! Int, endHour: row["end"] as! Int)
            let quiet = hours.isQuiet(now: Self.day + Self.number(row["secondOfUtcDay"]), utcOffsetSeconds: row["offsetSeconds"] as! Int)
            #expect(quiet == row["quiet"] as! Bool, "\(row["note"] as! String)")
        }
    }

    @Test("hours out of range are kept the same way")
    func clamping() throws {
        let rows = try Self.table()["clamping"] as! [[String: Any]]
        for row in rows {
            let hours: QuietHours
            if let start = row["start"] as? Int, let end = row["end"] as? Int {
                hours = QuietHours(isEnabled: true, startHour: start, endHour: end)
            } else {
                hours = QuietHours()
            }
            #expect(hours.startHour == row["effectiveStart"] as! Int && hours.endHour == row["effectiveEnd"] as! Int, "\(row["note"] as! String)")
        }
    }

    @Test("a phone notification is made or held back the same way for sounds and name alerts")
    func notifications() throws {
        let rows = try Self.table()["notifications"] as! [[String: Any]]
        #expect(rows.count > 15)
        for row in rows {
            let window = row["window"] as! [String: Any]
            let hours = QuietHours(isEnabled: window["enabled"] as! Bool, startHour: window["start"] as! Int, endHour: window["end"] as! Int)
            var policy = BackgroundAlertPolicy(quietHours: hours)
            let now = Self.day + Self.number(row["secondOfUtcDay"])
            let offset = row["offsetSeconds"] as! Int
            let made: AlertNotificationContent?
            if let identifier = row["sound"] as? String {
                let alert = SoundAlert(event: SoundEventCatalog.event(for: identifier)!, confidence: 0.9, timestamp: now)
                made = policy.notification(for: alert, appIsActive: false, now: now, utcOffsetSeconds: offset)
            } else {
                let phrase = row["keyword"] as! String
                let hit = KeywordHit(segmentID: UUID(), match: KeywordMatch(alertID: UUID(), phrase: phrase, matchedText: phrase, wordIndex: 0), timestamp: now)
                made = policy.notification(for: hit, lineText: phrase, appIsActive: false, now: now, utcOffsetSeconds: offset)
            }
            #expect((made != nil) == row["notifies"] as! Bool, "\(row["note"] as! String)")
        }
    }
}
