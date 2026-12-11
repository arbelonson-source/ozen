import Foundation
import Testing
@testable import OzenKit

@Suite("Number words stand out in every spoken language")
struct NumberEmphasisEveryLanguageTests {
    static let sentences: [(language: UILanguage, code: String, text: String)] = [
        (.hebrew, "he", "קח שלושה כדורים בעשר וחצי"),
        (.english, "en", "Take three pills at ten thirty"),
        (.spanish, "es", "Tome tres pastillas a las diez y media"),
        (.russian, "ru", "Принимайте три таблетки в десять тридцать"),
        (.french, "fr", "Prenez trois comprimés à dix heures trente"),
        (.german, "de", "Nehmen Sie drei Tabletten um zehn Uhr dreißig"),
        (.portuguese, "pt", "Tome três comprimidos às dez e meia"),
        (.ukrainian, "uk", "Приймайте три таблетки о десятій тридцять"),
        (.arabic, "ar", "خذ ثلاثة أقراص الساعة العاشرة والنصف"),
        (.hindi, "hi", "दस बजे तीन गोलियाँ लीजिए"),
        (.chineseSimplified, "zh", "十点半吃三片药"),
        (.amharic, "am", "ሦስት ኪኒን በአሥር ሰዓት ተኩል ውሰድ"),
    ]

    @Test("every language the app has is in the table")
    func tableCoversEveryLanguage() {
        #expect(Set(Self.sentences.map(\.language)) == Set(UILanguage.allCases))
    }

    @Test("a sentence with three pills and a time has number words highlighted in each language")
    func pillsAtATime() {
        var missing: [String] = []
        for item in Self.sentences {
            let found = NumberEmphasis.ranges(in: item.text, languageCode: item.code).map { String(item.text[$0]) }
            if found.isEmpty { missing.append("\(item.code): \(item.text)") }
        }
        #expect(missing.isEmpty, "no number highlighted: \(missing)")
    }
}
