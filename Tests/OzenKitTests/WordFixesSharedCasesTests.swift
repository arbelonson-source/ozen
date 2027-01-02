import Foundation
import Testing
@testable import OzenKit

@Suite("Word fixes shared cases")
struct WordFixesSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/word-fixes.json")

    @Test("every saved list of word fixes changes each line the same way on this platform")
    func sharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let cases = table["cases"] as! [[String: Any]]
        for item in cases {
            let fixes = WordFixes.normalized((item["fixes"] as! [[String]]).map { WordFix(heard: $0[0], written: $0[1]) })
            let text = item["text"] as! String
            #expect(WordFixes.apply(fixes, to: text) == item["expected"] as! String, "\(item["fixes"]!) on \(text)")
        }
        #expect(cases.count > 100)
        #expect(cases.filter { $0["expected"] as! String != $0["text"] as! String }.count > 50)
    }

    @Test func reusableRuleHasNoPosition() {
        let rule = WordFixes.adding(WordFix(heard: "see", written: "sea", picked: 1...1), to: [])
        #expect(rule.first?.picked == nil)
        #expect(WordFixes.apply(rule, to: "see, see!") == "sea, sea!")
    }

    @Test func tappedWords() throws {
        let file = Self.file.deletingLastPathComponent().appendingPathComponent("tapped-words.tsv")
        for row in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            let fields = row.components(separatedBy: "\t")
            let range = Int(fields[1])!...Int(fields[2])!
            let heard = FixWordForm.pickedText(range, words: WordFixes.wordsOf(fields[0]))
            let fix = WordFix(heard: heard, written: fields[3], picked: range)
            #expect(WordFixes.applyingEdit(fix, to: fields[0]) == fields[4])
        }
    }
}
