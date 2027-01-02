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
            try checkEdits(fields[0], fields[1], fields[2], fields[3])
        }
    }

    @Test func nestedEditsSeed20270102() throws {
        let file = Self.file.deletingLastPathComponent().appendingPathComponent("nested-20270102.tsv")
        let rows = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        #expect(rows.count == 160)
        for row in rows {
            let fields = row.components(separatedBy: "\t")
            try checkEdits(fields[0], fields[1], fields[0], fields[2])
            try checkEdits(fields[0], fields[1], fields[3], fields[4])
        }
    }

    private func checkEdits(_ line: String, _ edits: String, _ reading: String, _ expected: String) throws {
        var shown = line, fixes = WordFixes.HandEdits(line)
        for edit in edits.components(separatedBy: ",") {
            let parts = edit.components(separatedBy: ":")
            let bounds = parts[0].split(separator: "-").map { Int($0)! }
            let range = bounds.first! ... bounds.last!
            let fix = WordFix(heard: FixWordForm.pickedText(range, words: WordFixes.wordsOf(shown)), written: parts[1], picked: range, tappedLine: shown)
            let next = WordFixes.applyingEdit(fix, to: shown)
            shown = fixes.apply(fix, to: shown)
            #expect(shown == next)
            #expect(fixes.replay(on: line).utf8.elementsEqual(shown.utf8))
        }
        #expect(fixes.replay(on: reading).utf8.elementsEqual(expected.utf8), "\(line) / \(edits) / \(reading)")
    }

    @Test func restoredAccentOffsets() throws {
        try checkEdits("métro 2", "1:50,0:bus,0:métro,1:70", "métro 2", "métro 70")
    }

    @Test func earlierDose() throws {
        try checkEdits("take 2 now", "1:5 mg,1:7", "take 5 mg now", "take 7 mg now")
    }

    @Test func unrelatedTime() throws {
        try checkEdits("take 2 now", "1:5 mg,1:7", "take 5 mg at 2 now", "take 5 mg at 2 now")
    }

    @Test func overlappingContextsAndFreshStart() {
        var edits = WordFixes.HandEdits("a b c 2 d e f")
        let first = WordFix(heard: "2", written: "5", picked: 3...3)
        let before = edits.reading
        #expect(edits.apply(first, to: before) == "a b c 5 d e f")
        edits.reading = before + " " + before
        let repeated = edits.reading
        #expect(edits.apply(first, to: repeated) == "a b c 5 d e f " + before)
        #expect(edits.replay(on: "a b c 3 d e f") == "a b c 3 d e f")
        #expect(edits.replay(on: "a b c 2 d e f g") == "a b c 2 d e f g")
        #expect(edits.apply(first, to: "x y z 2") == "x y z 5")
        #expect(edits.replay(on: before) == before)
    }

    @Test func nestedAfterReadingChangedBeforeSave() {
        var edits = WordFixes.HandEdits("take 2 now")
        let first = WordFix(heard: "2", written: "5 mg", picked: 1...1)
        let shown = edits.apply(first, to: edits.reading)
        let second = WordFix(heard: "5", written: "7", picked: 1...1, tappedLine: shown)
        edits.reading = "please take 2 now"
        let current = edits.replay(on: edits.reading)
        #expect(edits.apply(second, to: current) == "please take 7 mg now")
        #expect(edits.replay(on: "please take 2 at 5 now") == "please take 2 at 5 now")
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
        print("context ms", Date().timeIntervalSince(start) * 50)
    }
}
