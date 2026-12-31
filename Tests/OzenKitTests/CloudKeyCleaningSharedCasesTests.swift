import Foundation
import Testing
@testable import OzenKit

@Suite("Cloud key cleaning shared cases")
struct CloudKeyCleaningSharedCasesTests {
    private static func rows() throws -> [[String: Any]] {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/cloud-key-cleaning.json")
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        return table["cases"] as! [[String: Any]]
    }

    @Test("a pasted key is cleaned the same way on both phones")
    func cleaning() throws {
        let rows = try Self.rows()
        #expect(rows.count > 10)
        for row in rows {
            #expect(CloudKeyCheck.cleanedKey(row["pasted"] as! String) == row["key"] as? String, "\(row["note"]!)")
        }
    }

    @Test("the check sends the cleaned key", arguments: CloudProvider.allCases)
    func check(provider: CloudProvider) async {
        let http = FakeCloudHTTP()
        _ = await CloudKeyCheck.result(for: provider, key: "Demo-\u{00A0}Ab\u{0001}9", http: http)
        #expect(http.requests == [provider.keyCheckRequest(apiKey: "Demo-Ab9")])
    }
}
