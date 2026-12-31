import Foundation
import Testing
@testable import OzenKit

@Suite("Localization phrases shared cases")
struct LocalizationPhrasesSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/localization-phrases.json")

    private static func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    private static func languages() throws -> [UILanguage] {
        try (table()["languages"] as! [String]).map { UILanguage(rawValue: $0)! }
    }

    private static func answer(_ row: [String: Any], _ key: String, _ language: UILanguage) -> String {
        #if canImport(Darwin)
        if let own = (row["apple"] as? [String: Any])?[key] as? [String: String], let value = own[language.rawValue] { return value }
        #endif
        if let own = (row["ios"] as? [String: Any])?[key] as? [String: String], let value = own[language.rawValue] { return value }
        return (row[key] as! [String: String])[language.rawValue]!
    }

    @Test("the fixture lists every app language exactly once")
    func everyLanguageListed() throws {
        let listed = try Self.table()["languages"] as! [String]
        #expect(listed.sorted() == UILanguage.allCases.map(\.rawValue).sorted())
    }

    @Test("every count falls in the same plural category in every language on this platform")
    func plurals() throws {
        let rows = try Self.table()["plurals"] as! [[String: Any]]
        #expect(rows.count > 30)
        for row in rows {
            let count = row["count"] as! Int
            for language in try Self.languages() {
                #expect(String(describing: pluralCategory(for: count, in: language)) == Self.answer(row, "categories", language), "\(count) in \(language.rawValue)")
            }
        }
    }

    @Test("a time ago reads the same in every language on this platform")
    func ago() throws {
        let rows = try Self.table()["ago"] as! [[String: Any]]
        #expect(rows.count > 20)
        for row in rows {
            for language in try Self.languages() {
                let text = Localization.$override.withValue(language) {
                    Localization.$localeOverride.withValue(Locale(identifier: "en_US")) { HebrewTime.minutesAgo(row["minutes"] as! Int) }
                }
                #expect(text == Self.answer(row, "expected", language), "\(row["minutes"]!) minutes in \(language.rawValue)")
            }
        }
    }

    @Test("the phone's language tags pick the same app language on this platform")
    func resolution() throws {
        let rows = try Self.table()["resolve"] as! [[String: Any]]
        #expect(rows.count > 30)
        for row in rows {
            let app = AppLanguage(rawValue: row["app"] as! String)!
            let expected = (row["ios"] as? [String: Any])?["expected"] as? String ?? row["expected"] as! String
            #expect(app.resolved(preferredLanguages: row["preferred"] as! [String]).rawValue == expected, "\(row["note"]!)")
        }
    }

    @Test("a phrase gives the same text in every language, with its values put in, on this platform")
    func phrases() throws {
        let rows = try Self.table()["tr"] as! [[String: Any]]
        #expect(rows.count > 20)
        for row in rows {
            let hebrew = row["hebrew"] as! String
            let english = row["english"] as! String
            for language in try Self.languages() {
                let text: String
                if let args = row["args"] as? [String] {
                    text = tr(hebrew, english, args: args, in: language)
                } else {
                    text = tr(hebrew, english, in: language)
                }
                #expect(text == Self.answer(row, "expected", language), "\(english) in \(language.rawValue)")
            }
        }
    }
}
