import SwiftUI
import Testing
import UIKit
@testable import Ozen
@testable import OzenKit

@Suite("Reviewing a caption correction")
@MainActor
struct WordCorrectionPresentationTests {
    @Test func movedDoseAfterPreview() {
        let fix = WordFix(heard: "15", written: "50", picked: 1...1)
        let preview = WordFixFeedback(line: "take 15 at 8", fix: fix, fixes: [])
        #expect(WordFixes.applyingEdit(preview.fix, to: "please take 15 at 8") == "please take 50 at 8")
    }

    @Test func secondDosePreview() {
        let line = "Take 2 in the morning and 2 at night"
        let range = 6...6
        let heard = FixWordForm.pickedText(range, words: WordFixes.wordsOf(line))
        let fix = WordFix(heard: heard, written: "1", picked: range)
        let feedback = WordFixFeedback(line: line, fix: fix, fixes: [])
        #expect(feedback.preview == "Take 2 in the morning and 1 at night")
    }

    @Test("VoiceOver describes the next tap on a word before and after selection")
    func wordSelectionHint() {
        #expect(FixWordSheet.wordHint(index: 0, picked: nil, in: .english) == "Marks the word to fix")
        #expect(FixWordSheet.wordHint(index: 0, picked: 0...0, in: .english) == "Remove mark")
        #expect(FixWordSheet.wordHint(index: 0, picked: nil, in: .hebrew) == "סימון המילה לתיקון")
        #expect(FixWordSheet.wordHint(index: 0, picked: 0...0, in: .hebrew) == "ביטול הסימון")
        for index in [0, 5] {
            #expect(FixWordSheet.wordHint(index: index, picked: 1...4, in: .english) == "Marks the word to fix")
            #expect(FixWordSheet.wordHint(index: index, picked: 1...4, in: .hebrew) == "סימון המילה לתיקון")
        }
        for index in [1, 4] {
            #expect(FixWordSheet.wordHint(index: index, picked: 1...4, in: .english) == "Remove mark")
            #expect(FixWordSheet.wordHint(index: index, picked: 1...4, in: .hebrew) == "ביטול הסימון")
        }
    }

    @Test("VoiceOver says that a middle word also takes the marks off the words after it")
    func middleWordSelectionHint() {
        for index in [2, 3] {
            #expect(FixWordSheet.wordHint(index: index, picked: 1...4, in: .english) == "Remove marks from this word onward")
            #expect(FixWordSheet.wordHint(index: index, picked: 1...4, in: .hebrew) == "ביטול הסימון מהמילה הזו ואילך")
        }
        for language in UILanguage.allCases where language != .english {
            #expect(!FixWordSheet.wordHint(index: 1, picked: 0...2, in: language).contains("Remove marks from this word onward"))
        }
    }

    @Test("The preview shows every replacement in context, even when there is no room for a permanent fix")
    func previewWithFullList() {
        let full = (0..<WordFixes.maximumFixes).map { WordFix(heard: "word\($0)", written: "other") }
        let fix = WordFix(heard: "דנה אברמי", written: "  דנה אברהמי  ")
        let draft = WordFixFeedback(line: "דנה אברמי, דנה אברמי!", fix: fix, fixes: full)
        #expect(draft.canSave)
        #expect(draft.preview == "דנה אברהמי, דנה אברהמי!")
        #expect(draft.problem == nil)
        #expect(draft.keepNote == WordFixes.refusalNote(.full))
    }

    @Test("An unchanged or oversized replacement explains the disabled action without previewing a clipped line")
    func invalidReplacement() {
        let line = "Avi arrived."
        let same = WordFixFeedback(line: line, fix: WordFix(heard: "Avi", written: "AVI"), fixes: [])
        #expect(!same.canSave)
        #expect(same.problem != nil)
        #expect(same.problem == WordFixes.refusalNote(.sameWord))
        #expect(same.preview == nil)
        let long = WordFix(heard: "Avi", written: String(repeating: "a", count: WordFixes.maximumLength + 1))
        let clipped = WordFixFeedback(line: line, fix: long, fixes: [])
        #expect(!clipped.canSave)
        #expect(clipped.problem == WordFixes.refusalNote(.tooLong))
        #expect(clipped.preview == nil)
    }

    @Test("A phrase in the caption that exceeds the word limit gets a length explanation")
    func tooManyWords() {
        let line = "one two three four five"
        for written in ["", "   ", "five"] {
            let draft = WordFixFeedback(line: line, fix: WordFix(heard: line, written: written), fixes: [])
            #expect(!draft.canSave)
            #expect(draft.problem == WordFixes.refusalNote(.heardWords))
            #expect(draft.prompt == nil)
            #expect(draft.preview == nil)
        }
        let valid = WordFixFeedback(line: line, fix: WordFix(heard: "one two three four", written: ""), fixes: [])
        #expect(valid.problem == nil)
        #expect(valid.prompt != nil)
        #expect(!valid.canSave)
    }

    @Test("A pasted number uses the same hyphen for preview, saving and replacing a saved fix")
    func pastedNumber() {
        let line = "050-123"
        let pasted = WordFix(heard: "050\u{2011}123", written: "050-124")
        var full = (1..<WordFixes.maximumFixes).map { WordFix(heard: "word\($0)", written: "other") }
        full.append(WordFix(heard: line, written: "050-125"))
        let draft = WordFixFeedback(line: line, fix: pasted, fixes: full)
        #expect(draft.canSave)
        #expect(draft.preview == "050-124")
        #expect(draft.keepNote == nil)
        #expect(draft.fix == WordFix(heard: line, written: "050-124"))
        #expect(WordFixes.apply([draft.fix], to: line) == "050-124")
    }

    @Test("The vocabulary count moves below a long title instead of squeezing it")
    func countWraps() {
        let header = VocabularySectionHeader(title: "Word fixes", count: 100, limit: 100)
            .environment(\.dynamicTypeSize, .accessibility5)
        let host = UIHostingController(rootView: header)
        let wide = host.sizeThatFits(in: CGSize(width: 700, height: CGFloat.infinity))
        let narrow = host.sizeThatFits(in: CGSize(width: 248, height: CGFloat.infinity))
        #expect(narrow.width <= 248.5)
        #expect(narrow.height >= wide.height + 24)
    }

    @Test("A narrow phone gives a long correction its own lines at the largest text size")
    func previewWraps() {
        let room = CGSize(width: 248, height: CGFloat.infinity)
        for (language, word, direction) in [("en", "Appointment", LayoutDirection.leftToRight), ("he", "פגישה", LayoutDirection.rightToLeft)] {
            func size(_ text: String) -> CGSize {
                let view = WordFixPreview(text: text, languageCode: language)
                    .environment(\.dynamicTypeSize, .accessibility5)
                    .environment(\.layoutDirection, direction)
                return UIHostingController(rootView: view).sizeThatFits(in: room)
            }
            let short = size(word)
            let long = size(Array(repeating: word, count: 6).joined(separator: " "))
            #expect(long.width <= room.width + 0.5)
            #expect(long.height >= short.height + 100)
        }
    }
}
