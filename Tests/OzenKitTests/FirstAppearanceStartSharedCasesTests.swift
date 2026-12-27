import Foundation
import Testing
@testable import OzenKit

@Suite("First appearance start shared cases")
struct FirstAppearanceStartSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/first-appearance-start.json")
    private static let now: TimeInterval = 1_800_000_000

    private static func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    @Test("a pause holds for as long as the table says")
    func pauseHolds() throws {
        let seconds = (try Self.table()["pauseHoldsSeconds"] as! NSNumber).doubleValue
        #expect(FirstAppearanceStart.pauseHoldsSeconds == seconds)
    }

    @Test("every row starts what the table says")
    func rows() throws {
        let rows = try Self.table()["rows"] as! [[String: Any]]
        #expect(rows.count >= 10)
        for row in rows {
            let ago = (row["pausedSecondsAgo"] as? NSNumber)?.doubleValue
            let start = FirstAppearanceStart.decide(
                askedForCaptions: row["askedForCaptions"] as! Bool,
                pausedAt: ago.map { Self.now - $0 },
                now: Self.now,
                soundsOnlyChosen: row["soundsOnlyChosen"] as! Bool,
                soundsOnlyListening: row["soundsOnlyListening"] as! Bool
            )
            #expect(start.rawValue == row["expected"] as! String, "\(row["name"] as! String)")
        }
    }

    @Test("every pause is read as the table says")
    func pauseAsRead() throws {
        let rows = try Self.table()["pauseAsRead"] as! [[String: Any]]
        #expect(rows.count >= 4)
        for row in rows {
            let ago = (row["pausedSecondsAgo"] as? NSNumber)?.doubleValue
            let expected = (row["readSecondsAgo"] as? NSNumber)?.doubleValue
            let read = FirstAppearanceStart.pauseAsRead(ago.map { Self.now - $0 }, now: Self.now)
            #expect(read == expected.map { Self.now - $0 }, "\(row["name"] as! String)")
        }
    }
}
