import Foundation
import Testing
@testable import OzenKit

@Suite("Away sounds shared cases")
struct AwaySoundsSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/away-sounds.json")
    private static let start = 1_800_000_000.0

    @Test("each different sound heard while away shows on return, with its own time")
    func cases() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        #expect(table["keptAtMost"] as? Int == AwaySound.keptAtMost)
        let cases = table["cases"] as! [[String: Any]]
        #expect(cases.count >= 10)
        for item in cases {
            let note = item["note"] as! String
            var away = AwaySound()
            var last = Self.start
            for step in item["heard"] as! [[String: Any]] {
                let at = Self.start + (step["second"] as! NSNumber).doubleValue
                let event = SoundEventCatalog.event(for: step["sound"] as! String)!
                away.heard(SoundAlert(event: event, confidence: 0.9, timestamp: at), at: at, appIsActive: false)
                last = at
            }
            if item["restart"] as? Bool == true {
                var restarted = AwaySound()
                restarted.restore(away.waitingRecord, now: last + 60)
                away = restarted
            }
            let bannerUp = item["bannerStillUp"] as? String
            away.screenReturned { $0.event.identifier == bannerUp }
            let shown = away.shownSounds.map { "\($0.alert.event.identifier)@\(Int($0.at - Self.start))" }
            let expected = (item["shown"] as! [[String: Any]]).map { "\($0["sound"] as! String)@\(($0["second"] as! NSNumber).intValue)" }
            #expect(shown == expected, "\(note)")
        }
    }
}
