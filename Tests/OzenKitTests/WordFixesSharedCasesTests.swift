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

    @Test func movedWords() throws {
        let file = Self.file.deletingLastPathComponent().appendingPathComponent("moved-words.tsv")
        for row in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            let fields = row.components(separatedBy: "\t")
            var shown = fields[0], fixes: [WordFix] = []
            for edit in fields[1].components(separatedBy: ",") {
                let parts = edit.components(separatedBy: ":")
                let bounds = parts[0].split(separator: "-").map { Int($0)! }
                let range = bounds.first! ... bounds.last!
                let fix = WordFix(heard: FixWordForm.pickedText(range, words: WordFixes.wordsOf(shown)), written: parts[1], picked: range, tappedLine: shown)
                fixes.append(fix)
                shown = WordFixes.applyingEdit(fix, to: shown)
            }
            #expect(WordFixes.applyingEdits(fixes, to: fields[2]) == fields[3], "\(row)")
        }
    }

    @Test func missingWordBeforeAndAfterSave() {
        let fix = WordFix(heard: "15", written: "50", picked: 1...1, tappedLine: "take 15")
        #expect(WordFixes.applyingEdit(fix, to: "take") == "take")
        #expect(WordFixes.applyingEdit(fix, to: "please take 15") == "please take 50")
    }

    @Test func longRevisedLine() {
        let words = (0..<300).map { String($0) }
        let fix = WordFix(heard: "150", written: "500", picked: 150...150, tappedLine: words.joined(separator: " "))
        let reading = "please " + words.dropLast().joined(separator: " ")
        let expected = reading.replacingOccurrences(of: " 150 ", with: " 500 ")
        let start = Date()
        for _ in 0..<20 {
            #expect(WordFixes.applyingEdit(fix, to: reading) == expected)
        }
        print("alignment ms", Date().timeIntervalSince(start) * 50)
    }
}
