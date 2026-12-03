import Testing
@testable import OzenKit

@Suite("WordFixes folding")
struct WordFixesFoldingTests {
    private func fix(_ heard: String, _ written: String) -> WordFix { WordFix(heard: heard, written: written) }

    @Test("a hamza on waw or ya makes no second fix, as for alert words")
    func hamzaOnWawAndYa() {
        #expect(WordFixes.normalized([fix("مؤمن", "A"), fix("مومن", "B")]) == [fix("مؤمن", "A")])
        #expect(WordFixes.normalized([fix("سائل", "A"), fix("سءيل", "B"), fix("سايل", "C")]).count == 2)
        #expect(WordFixes.normalized([fix("سائل", "A"), fix("سايل", "B")]) == [fix("سائل", "A")])
        #expect(WordFixes.apply([fix("مؤمن", "Momen")], to: "قال مومن اليوم") == "قال Momen اليوم")
        #expect(WordFixes.apply([fix("سايل", "Sail")], to: "قال سائل اليوم") == "قال Sail اليوم")
    }

    @Test("a fix that only adds a hamza on waw is kept and applied once")
    func hamzaOnWawOnlyFix() {
        let hamza = fix("مومن", "مؤمن")
        #expect(WordFixes.normalized([hamza]) == [hamza])
        let once = WordFixes.apply([hamza], to: "قال مومن اليوم")
        #expect(once == "قال مؤمن اليوم")
        #expect(WordFixes.apply([hamza], to: once) == once)
    }

    @Test("a dotless i and a dotted i are one word, as for alert words")
    func dotlessI() {
        #expect(WordFixes.normalized([fix("ısık", "A"), fix("isik", "B")]) == [fix("ısık", "A")])
        #expect(WordFixes.apply([fix("isik", "Light")], to: "the ısık lamp") == "the Light lamp")
        #expect(WordFixes.apply([fix("ısık", "Light")], to: "the isik lamp") == "the Light lamp")
        #expect(HebrewText.normalize("ışık") == HebrewText.normalize("isik"))
    }

    @Test("the alef maqsura and ta marbuta stay apart in a fix but fold for an alert")
    func endingsStayApart() {
        #expect(WordFixes.normalized([fix("علي", "A"), fix("على", "B")]).count == 2)
        #expect(HebrewText.normalize("على") == HebrewText.normalize("علي"))
        #expect(WordFixes.normalized([fix("مدرسة", "A"), fix("مدرسه", "B")]).count == 2)
        #expect(HebrewText.normalize("مدرسة") == HebrewText.normalize("مدرسه"))
    }

    @Test("a fix and an alert word fold hamza and dotless i the same way")
    func sharedFolding() {
        for word in ["مؤمن", "سائل", "أحمد", "ısık"] {
            #expect(WordFixes.key(word) == HebrewText.foldingLetters(word, mergingEndings: false))
        }
    }
}
