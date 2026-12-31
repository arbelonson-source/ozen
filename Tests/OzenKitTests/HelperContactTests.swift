import Foundation
import Testing
@testable import OzenKit

@Suite("HelperContact")
struct HelperContactTests {
    private struct Table: Decodable {
        struct Number: Decodable { let typed: String; let number: String? }
        struct Problem: Decodable { let kind: String; let detail: String; let says: String? }
        let numbers: [Number]
        let problems: [Problem]
    }

    private static func table() throws -> Table {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/helper-contact.json")
        return try JSONDecoder().decode(Table.self, from: Data(contentsOf: file))
    }

    @Test("a phone number is taken however it is typed, and anything else is not one")
    func numbers() throws {
        for row in try Self.table().numbers {
            #expect(HelperContact.dialable(row.typed) == row.number, "\(row.typed)")
        }
    }

    @Test("only the problems that call for help offer to write the message")
    func problems() throws {
        try Localization.$override.withValue(.english) {
            for row in try Self.table().problems {
                let kind = try #require(EngineUnavailability.Kind(rawValue: row.kind))
                #expect(HelperContact.problem(EngineUnavailability(kind: kind, detail: row.detail)) == row.says, "\(row.kind)")
            }
            #expect(HelperContact.problem(nil) == nil)
            let noAddress = EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.noAddress)
            #expect(HelperContact.problem(noAddress) == "The address or code is missing")
        }
    }

    @Test("the button opens a message to that number with the problem in it, and there is none without a number")
    func link() throws {
        let url = try Localization.$override.withValue(.english) {
            try #require(HelperContact.messageURL(to: "050-123 4567", problem: "50% & more?"))
        }
        #expect(url.absoluteString == "sms:0501234567&body=Can%20you%20help%20me%20with%20Ozen%20on%20my%20phone%3F%20It%20says%3A%2050%25%20%26%20more%3F")
        let hebrew = Localization.$override.withValue(.hebrew) { HelperContact.messageURL(to: "0501234567", problem: "נגמר הקרדיט") }
        #expect(hebrew?.absoluteString.contains("body=%D7%90") == true)
        #expect(HelperContact.messageURL(to: "", problem: "x") == nil)
    }

    @Test("the number is kept with the settings, and a file from before it has none")
    func saved() throws {
        var settings = AppSettings.default
        settings.helperPhone = "050-123-4567"
        #expect(!String(describing: settings).contains(settings.helperPhone))
        #expect(!String(reflecting: settings).contains(settings.helperPhone))
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(back.helperPhone == "050-123-4567")
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).helperPhone.isEmpty)
    }
}
