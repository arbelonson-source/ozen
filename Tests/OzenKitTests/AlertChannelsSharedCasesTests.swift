import Foundation
import Testing
@testable import OzenKit

@Suite("Alert channels shared cases")
struct AlertChannelsSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/alert-channels.json")
    private static let day = 20_000.0 * 86_400

    private static func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    private static func number(_ value: Any?) -> Double {
        (value as! NSNumber).doubleValue
    }

    private static func importance(_ name: String) -> SoundEvent.Importance {
        switch name {
        case "critical": return .critical
        case "high": return .high
        case "medium": return .medium
        default: return .low
        }
    }

    private static func name(_ importance: SoundEvent.Importance) -> String {
        switch importance {
        case .critical: return "critical"
        case .high: return "high"
        case .medium: return "medium"
        case .low: return "low"
        }
    }

    private static func rows(_ channel: String) throws -> [(alert: SoundEvent, label: String, expected: Any)] {
        let rows = (try table()["rows"] as! [[String: Any]]).filter { $0["channel"] as! String == channel }
        #expect(rows.count >= 4, "\(channel)")
        return rows.map {
            let id = $0["alert"] as! String
            return (SoundEventCatalog.event(for: id)!, "\(id) \(channel)", $0["expected"] as Any)
        }
    }

    private static func same(_ actual: Double, _ expected: Any?) -> Bool {
        abs(actual - number(expected)) < 1e-9
    }

    @Test("every alert has the importance the table says")
    func importanceLevel() throws {
        for row in try Self.rows("importance") {
            #expect(Self.name(row.alert.importance) == row.expected as! String, "\(row.label)")
        }
    }

    @Test("the screen reader is given the same words, urgent or not")
    func announcement() throws {
        try Localization.$override.withValue(.english) {
            for row in try Self.rows("announcement") {
                let expected = row.expected as! [String: Any]
                #expect(SoundAlertSpeech.spoken(row.alert) == expected["text"] as! String, "\(row.label)")
                #expect(SoundAlertSpeech.isUrgent(row.alert) == expected["urgent"] as! Bool, "\(row.label)")
            }
        }
    }

    @Test("the buzz is the same pattern")
    func vibration() throws {
        for row in try Self.rows("vibration") {
            let expected = row.expected as! [String: Any]
            let pattern = AlertVibration.pattern(for: row.alert.importance)
            #expect(pattern.pulses.count == expected["pulses"] as! Int, "\(row.label)")
            #expect(Self.same(pattern.totalSeconds, expected["seconds"]), "\(row.label)")
            #expect(pattern.pulses.first?.sharpness == Float(Self.number(expected["sharpness"])), "\(row.label)")
        }
    }

    @Test("the screen flash is the same pattern, with and without reduce motion")
    func screenFlash() throws {
        for row in try Self.rows("screenFlash") {
            for (key, reduce) in [("normal", false), ("reduceMotion", true)] {
                let flash = AlertFlash.pattern(for: row.alert.importance, reduceMotion: reduce)
                guard let expected = (row.expected as? [String: Any])?[key] as? [String: Any] else {
                    #expect(flash == nil, "\(row.label) \(key)")
                    continue
                }
                #expect(Self.same(flash?.litSeconds ?? -1, expected["lit"]), "\(row.label) \(key)")
                #expect(Self.same(flash?.darkSeconds ?? -1, expected["dark"]), "\(row.label) \(key)")
                #expect(flash?.count == expected["count"] as? Int, "\(row.label) \(key)")
            }
        }
    }

    @Test("the camera light runs the same pattern and under the same conditions")
    func cameraLight() throws {
        for row in try Self.rows("cameraLight") {
            let expected = row.expected as! [String: Any]
            for (key, reduce) in [("normal", false), ("reduceMotion", true)] {
                let steps = TorchFlash.pattern(for: row.alert.importance, reduceMotion: reduce)
                guard let want = expected[key] as? [String: Any] else {
                    #expect(steps == nil, "\(row.label) \(key)")
                    continue
                }
                #expect(steps?.count == want["steps"] as? Int, "\(row.label) \(key)")
                #expect(Self.same(steps?.first?.onSeconds ?? -1, want["firstOn"]), "\(row.label) \(key)")
                #expect(Self.same(steps?.reduce(0) { $0 + $1.onSeconds + $1.offSeconds } ?? -1, want["seconds"]), "\(row.label) \(key)")
            }
            let inFront = TorchFlash.mayFlash(isOn: true, appIsActive: true) && TorchFlash.shouldFlash(isOn: true, importance: row.alert.importance)
            #expect(inFront == expected["iphoneInFront"] as! Bool, "\(row.label)")
            let away = TorchFlash.mayFlash(isOn: true, appIsActive: false) && TorchFlash.shouldFlash(isOn: true, importance: row.alert.importance)
            #expect(away == expected["iphoneAway"] as? Bool, "\(row.label) away")
            #expect(TorchFlash.shouldFlash(isOn: true, importance: row.alert.importance) == expected["iphoneSound"] as? Bool, "\(row.label) sound")
        }
    }

    @Test("every camera light difference between the phones is marked with a kind and a reason, and no other is")
    func cameraLightDifferencesAreMarked() throws {
        let situations = [("inFront", "iphoneInFront", "androidInFront"), ("away", "iphoneAway", "androidAway"), ("awayInQuietHours", "iphoneAway", "androidAwayQuietHours"), ("sound", "iphoneSound", "androidAway")]
        for row in try Self.rows("cameraLight") {
            let expected = row.expected as! [String: Any]
            let marks = expected["differences"] as? [String: [String: String]] ?? [:]
            let differing = Set(situations.filter { expected[$0.1] as? Bool != expected[$0.2] as? Bool }.map(\.0))
            #expect(Set(marks.keys) == differing, "\(row.label) marked \(marks.keys.sorted()), differing \(differing.sorted())")
            for (situation, mark) in marks {
                #expect(["platform", "owner"].contains(mark["kind"] ?? ""), "\(row.label) \(situation) kind")
                #expect(!(mark["reason"] ?? "").isEmpty, "\(row.label) \(situation) reason")
            }
        }
    }

    @Test("the notification with the phone locked or Ozen away, and in quiet hours, is the same")
    func notification() throws {
        let table = try Self.table()
        let window = table["quietHours"] as! [String: Any]
        let hours = QuietHours(isEnabled: true, startHour: window["start"] as! Int, endHour: window["end"] as! Int)
        try Localization.$override.withValue(.english) {
            for row in try Self.rows("notification") {
                let expected = row.expected as! [String: Any]
                let cases: [(String, Bool, Double)] = [
                    ("inFront", true, Self.number(window["awayMiddaySecond"])),
                    ("away", false, Self.number(window["awayMiddaySecond"])),
                    ("awayInQuietHours", false, Self.number(window["awayQuietSecond"])),
                ]
                for (key, active, second) in cases {
                    var policy = BackgroundAlertPolicy(quietHours: hours)
                    let now = Self.day + second
                    let made = policy.notification(for: SoundAlert(event: row.alert, confidence: 0.9, timestamp: now), appIsActive: active, now: now, utcOffsetSeconds: 0)
                    guard let want = expected[key] as? [String: Any] else {
                        #expect(made == nil, "\(row.label) \(key)")
                        continue
                    }
                    #expect(made?.title == want["title"] as? String, "\(row.label) \(key)")
                    #expect(made?.body == want["body"] as? String, "\(row.label) \(key)")
                    #expect(made?.isUrgent == want["urgent"] as? Bool, "\(row.label) \(key)")
                    #expect(made?.threadIdentifier == want["thread"] as? String, "\(row.label) \(key)")
                }
            }
        }
    }

    @Test("the table gives a carbon monoxide alarm every channel exactly as a smoke alarm has it")
    func carbonMonoxideMatchesSmoke() throws {
        let rows = try Self.table()["rows"] as! [[String: Any]]
        func expected(_ id: String, _ channel: String) -> NSObject {
            rows.first { $0["alert"] as! String == id && $0["channel"] as! String == channel }!["expected"] as! NSObject
        }
        for channel in ["importance", "vibration", "screenFlash", "cameraLight"] {
            #expect(expected("smoke_detector", channel).isEqual(expected("carbon_monoxide_alarm", channel)), "\(channel)")
        }
        let speech = { (id: String) in (expected(id, "announcement") as! [String: Any])["urgent"] as! Bool }
        #expect(speech("smoke_detector") && speech("carbon_monoxide_alarm"))
        let notice = { (id: String) in expected(id, "notification") as! [String: Any] }
        for key in ["inFront", "away", "awayInQuietHours"] {
            let smoke = notice("smoke_detector")[key] as? [String: Any]
            let monoxide = notice("carbon_monoxide_alarm")[key] as? [String: Any]
            #expect((smoke == nil) == (monoxide == nil), "\(key)")
            #expect(smoke?["urgent"] as? Bool == monoxide?["urgent"] as? Bool && smoke?["thread"] as? String == monoxide?["thread"] as? String, "\(key)")
        }
    }
}
