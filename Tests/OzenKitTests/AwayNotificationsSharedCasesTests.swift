import Foundation
import Testing
@testable import OzenKit

@Suite("Away notifications shared cases")
struct AwayNotificationsSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/away-notifications.json")
    private static let start = 1_800_000_000.0

    @Test("one sound event heard while away notifies once, and a different sound still does")
    func sequences() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let sequences = table["sequences"] as! [[String: Any]]
        #expect(sequences.count >= 8)
        for sequence in sequences {
            var policy = BackgroundAlertPolicy()
            let note = sequence["note"] as! String
            for step in sequence["steps"] as! [[String: Any]] {
                let identifier = step["sound"] as! String
                let now = Self.start + (step["second"] as! NSNumber).doubleValue
                let alert = SoundAlert(event: SoundEventCatalog.event(for: identifier)!, confidence: 0.9, timestamp: now)
                let made = policy.notification(for: alert, appIsActive: false, now: now)
                #expect(made?.identifier == step["notification"] as? String, "\(note): \(identifier) at \(step["second"]!)")
            }
        }
    }
}
