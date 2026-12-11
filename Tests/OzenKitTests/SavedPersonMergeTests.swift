import Testing
@testable import OzenKit

@Suite("Renaming a saved person onto another saved name is a merge")
struct SavedPersonMergeTests {
    @Test("a name another saved person has is a merge into that person")
    func sameName() {
        #expect(SavedPersonMerge.target(renaming: "Dana", to: "Yossi", savedNames: ["Dana", "Yossi"]) == "Yossi")
    }

    @Test("case and spaces around the name do not hide it, and the saved spelling is the one to keep")
    func caseAndSpaces() {
        #expect(SavedPersonMerge.target(renaming: "Dana", to: "  yossi ", savedNames: ["Dana", "Yossi"]) == "Yossi")
    }

    @Test("an unused name, the person's own name, or a case-only change of it is no merge")
    func noMerge() {
        #expect(SavedPersonMerge.target(renaming: "Dana", to: "Dani", savedNames: ["Dana", "Yossi"]) == nil)
        #expect(SavedPersonMerge.target(renaming: "Dana", to: "Dana", savedNames: ["Dana", "Yossi"]) == nil)
        #expect(SavedPersonMerge.target(renaming: "Dana", to: "dana", savedNames: ["Dana", "Yossi"]) == nil)
        #expect(SavedPersonMerge.target(renaming: "Dana", to: "   ", savedNames: ["Dana", "Yossi"]) == nil)
    }

    @Test("a person saved with several voice prints is no other person")
    func severalPrints() {
        #expect(SavedPersonMerge.target(renaming: "Dana", to: "Daniela", savedNames: ["Dana", "Dana", "Yossi"]) == nil)
    }

    @Test("a merge lands on the saved name exactly as stored, even with spaces around it, so no person is left apart")
    func paddedSavedName() {
        let saved = ["Dana", "Yossi "]
        #expect(SavedPersonMerge.target(renaming: "Dana", to: "yossi", savedNames: saved) == "Yossi ")
        #expect(SavedPersonMerge.destination(renaming: "Dana", to: "yossi", savedNames: saved) == "Yossi ")
        #expect(SavedPersonMerge.destination(renaming: "Dana", to: "  Dani ", savedNames: saved) == "Dani")
    }

    @Test("a voice with no name yet, named after a saved person, lands on that person as saved")
    func noOldName() {
        let saved = ["Dana", "Yossi "]
        #expect(SavedPersonMerge.destination(renaming: nil, to: "yossi", savedNames: saved) == "Yossi ")
        #expect(SavedPersonMerge.destination(renaming: nil, to: " Dani ", savedNames: saved) == "Dani")
    }

    @Test("the merge question names the saved person without the spaces around the saved name")
    func questionTrimsTheName() {
        Localization.$override.withValue(.english) {
            let question = SavedPersonMerge.question(mergingInto: "Yossi ")
            #expect(question.title == "Merge with Yossi?")
            #expect(question.message == "Yossi is already saved. Both voices will then be shown under that one name, including in past conversations.")
        }
    }

    @Test("with two people saved as Yossi, one with a space after the name, the exact saved name is the one meant, whichever was saved first")
    func exactSavedNameFirst() {
        #expect(SavedPersonMerge.target(renaming: "Dana", to: "Yossi", savedNames: ["Dana", "Yossi ", "Yossi"]) == "Yossi")
        #expect(SavedPersonMerge.destination(renaming: nil, to: "Yossi", savedNames: ["Yossi ", "Yossi"]) == "Yossi")
        #expect(SavedPersonMerge.target(renaming: "Dana", to: "Yossi ", savedNames: ["Dana", "Yossi", "Yossi "]) == "Yossi ")
    }

    @Test("a saved person's button counts as chosen when the typed name differs only by case or spaces")
    func chosenIgnoresCaseAndSpaces() {
        #expect(SavedPersonMerge.isSamePerson("Yossi ", "Yossi"))
        #expect(SavedPersonMerge.isSamePerson("Yossi", "  yossi"))
        #expect(!SavedPersonMerge.isSamePerson("Yossi", "Yossi K"))
        #expect(!SavedPersonMerge.isSamePerson("", "  "))
    }

    @Test("a typed name that is only the saved name with other case or spaces asks nothing about renaming everywhere")
    func noQuestionForSameName() {
        #expect(!SavedPersonMerge.asksBeforeRenaming(from: "Yossi ", to: "Yossi"))
        #expect(!SavedPersonMerge.asksBeforeRenaming(from: "Yossi", to: " YOSSI"))
        #expect(SavedPersonMerge.asksBeforeRenaming(from: "Noa", to: "Noam"))
    }

    @Test("a chip tapped on a padded saved name saves that exact name, not the other person it trims to")
    func chipSavesItsOwnName() {
        let both = ["Yossi", "Yossi "]
        #expect(SavedPersonMerge.submitted("Yossi ", savedNames: both) == "Yossi ")
        #expect(SavedPersonMerge.destination(renaming: nil, to: SavedPersonMerge.submitted("Yossi ", savedNames: both), savedNames: both) == "Yossi ")
        #expect(SavedPersonMerge.destination(renaming: nil, to: SavedPersonMerge.submitted("Yossi", savedNames: both), savedNames: both) == "Yossi")
        #expect(SavedPersonMerge.submitted("  Dani ", savedNames: ["Yossi ", "Dana"]) == "Dani")
    }

    @Test("only one chip is chosen, the exact saved name first and else the first that matches")
    func oneChipChosen() {
        let both = ["Yossi", "Yossi "]
        #expect(both.map { SavedPersonMerge.isChosen($0, typed: "Yossi ", savedNames: both) } == [false, true])
        #expect(both.map { SavedPersonMerge.isChosen($0, typed: "Yossi", savedNames: both) } == [true, false])
        let cases = ["YOSSI", "Yossi"]
        #expect(cases.map { SavedPersonMerge.isChosen($0, typed: "Yossi", savedNames: cases) } == [false, true])
        #expect(cases.map { SavedPersonMerge.isChosen($0, typed: "yossi", savedNames: cases) } == [true, false])
        #expect(cases.map { SavedPersonMerge.isChosen($0, typed: "  ", savedNames: cases) } == [false, false])
    }

    @Test("the chip shown chosen is always the name Save lands on, whoever the line is named now")
    func chosenChipIsTheDestination() {
        let lists = [
            ["Yossi", "Yossi "],
            ["Yossi ", "Yossi"],
            ["YOSSI", "Yossi", "yossi "],
            ["Dana", "Yossi ", "Yossi"],
        ]
        let typedNames = ["Yossi", "Yossi ", "yossi", "YOSSI", " yossi ", "Dani", "Dana", "  "]
        for names in lists {
            for current in [nil] + names.map(Optional.some) {
                for typed in typedNames {
                    let lands = SavedPersonMerge.destination(renaming: current, to: SavedPersonMerge.submitted(typed, savedNames: names), savedNames: names)
                    let chosen = names.filter { SavedPersonMerge.isChosen($0, typed: typed, savedNames: names, renaming: current) }
                    let inList = names.contains(lands) && !typed.trimmingCharacters(in: .whitespaces).isEmpty ? [lands] : []
                    #expect(chosen == inList, "typed=[\(typed)] current=[\(current ?? "nil")] names=\(names)")
                }
            }
        }
    }
}
