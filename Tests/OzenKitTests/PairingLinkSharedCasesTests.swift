import Foundation
import Testing
@testable import OzenKit

@Suite("Pairing link shared cases")
struct PairingLinkSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/pairing-links.json")

    private static func cases() throws -> [[String: String]] {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        return table["cases"] as! [[String: String]]
    }

    @Test("a link pairs only with an encrypted address, pinned on the home network, the same on this platform")
    func links() throws {
        let cases = try Self.cases()
        #expect(cases.count == 20)
        for item in cases {
            let link = try #require(URL(string: item["link"]!))
            let pairing = HomeServerPairing(url: link)
            let refused = HomeServerPairing.isRefusedLink(link)
            #expect(HomeServerPairing.isPairingLink(link), "\(link)")
            switch item["result"] {
            case "pairs":
                #expect(pairing?.address == item["address"], "\(link)")
                #expect(pairing?.pin == item["pin"], "\(link)")
                #expect(!refused, "\(link)")
                if let confirmation = item["confirmation"] {
                    #expect(pairing?.confirmationText(in: .english) == confirmation, "\(link)")
                }
            case "refused":
                #expect(pairing == nil, "\(link)")
                #expect(refused, "\(link)")
            default:
                #expect(pairing == nil, "\(link)")
                #expect(!refused, "\(link)")
            }
        }
    }

    @Test("a link the phone turns down says why in every language it shows")
    func refusalText() {
        for language in [UILanguage.english, .hebrew] {
            #expect(!HomeServerPairing.refusedLinkTitle(in: language).isEmpty)
            #expect(HomeServerPairing.refusedLinkText(in: language) != HomeServerPairing.refusedLinkTitle(in: language))
        }
        #expect(HomeServerPairing.refusedLinkTitle(in: .english) == "Ozen didn’t use this link")
    }
}
