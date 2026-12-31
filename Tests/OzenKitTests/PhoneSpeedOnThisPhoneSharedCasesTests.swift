import Foundation
import Testing
@testable import OzenKit

@Suite("Phone speed on this phone shared cases")
struct PhoneSpeedOnThisPhoneSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/phone-speed-on-this-phone.json")

    @Test("a phone check and its timing count only on the phone that measured them")
    func rows() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let rows = table["rows"] as! [[String: Any]]
        #expect(rows.count >= 6)
        for row in rows {
            let name = row["name"] as! String
            let here = row["thisPhone"] as! String
            let counts = row["counts"] as! Bool
            let timing = LivePassMeasurement(variant: "base", averageSeconds: 0.5, passes: DeviceModelAdvisor.minimumMeasuredPasses)
            let saved = DeviceModelCheck(deviceName: row["measuredOn"] as! String, supported: ["openai_whisper-base"], measurement: timing, checkedAt: 5)
            #expect((DeviceModelAdvisor.check(saved, onDevice: here) != nil) == counts, "\(name)")
            #expect((DeviceModelAdvisor.timingToKeep(from: saved, onDevice: here) != nil) == counts, "\(name)")
        }
    }
}
