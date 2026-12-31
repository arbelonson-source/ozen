import Foundation
import Testing
@testable import OzenKit

@Suite("Sounds-only choice to save shared cases")
struct SoundsOnlyChoiceSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/sounds-only-choice-to-save.json")

    @Test("every row saves what the table says, or leaves the saved choice as it was")
    func rows() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let rows = table["rows"] as! [[String: Any]]
        #expect(rows.count >= 7)
        for row in rows {
            let saved = SoundsOnlyChoice.toSave(
                chosen: row["chosen"] as! Bool,
                handedOver: row["handedOver"] as! Bool,
                stoppedByItself: row["stoppedByItself"] as! Bool,
                waitingForCall: row["waitingForCall"] as! Bool
            )
            #expect(saved == row["expected"] as? Bool, "\(row["name"] as! String)")
        }
    }
}
