import Foundation
import Testing
@testable import OzenKit

struct AwayAlertsNoticeTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/away-alerts-blocked.json")

    private static func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    @Test("the caption screen warns only when away alerts are on and notifications are off, as on the other phone")
    func sharedCases() throws {
        let cases = try Self.table()["cases"] as! [[String: Bool]]
        for item in cases {
            let actual = AwayAlertsNotice.blocked(awayAlertsOn: item["awayAlertsOn"]!, notificationsAllowed: item["notificationsAllowed"]!)
            #expect(actual == item["blocked"]!, "\(item)")
        }
        #expect(cases.count == 4)
    }

    @Test("iPhone display style, caption warning and report agree")
    func iPhoneCases() throws {
        struct Row: Decodable {
            let authorization, reach, report: String
            let alerts, styleVisible, lockScreen, sound, blocked: Bool
        }
        struct Table: Decodable { let iphone: [Row] }
        let rows = try JSONDecoder().decode(Table.self, from: Data(contentsOf: Self.file)).iphone
        #expect(rows.count >= 6)
        for row in rows {
            let authorization = try #require(NotificationSetup.Authorization(rawValue: row.authorization))
            let setup = NotificationSetup(authorization: authorization, banners: row.alerts,
                lockScreen: row.lockScreen, notificationCenter: true, sound: row.sound, styleVisible: row.styleVisible)
            let reach = NotificationReach(setup)
            #expect(reach.rawValue == row.reach, "\(row)")
            #expect(AwayAlertsNotice.blocked(awayAlertsOn: true, notificationsAllowed: reach.allowed == true) == row.blocked)
            #expect(reach.report == row.report)
        }
    }

    @Test("the warning says in the same English words on both phones that alerts will not arrive")
    func sharedWords() throws {
        let table = try Self.table()
        Localization.$override.withValue(.english) {
            #expect(AwayAlertsNotice.title == table["title"] as? String)
            #expect(AwayAlertsNotice.detail == table["detail"] as? String)
        }
    }
}
