import Testing
@testable import OzenKit

@Suite("Start captions from outside brings the captions to the front")
struct CaptionCoverTests {
    private func closing(_ open: Set<CaptionCover>, keeps: Bool = false, written: Bool = false) -> Set<CaptionCover> {
        CaptionCover.closingForCaptions(open, recordingKeepsItsScreen: keeps, bigLettersWritten: written)
    }

    @Test("every screen left open closes, except the question after pairing, which waits for its answer")
    func everyScreen() {
        for cover in CaptionCover.allCases {
            #expect(closing([cover]) == (cover == .backupQuestion ? [] : [cover]), "\(cover)")
        }
        #expect(closing([]) == [])
        #expect(closing([.confirmation, .backupQuestion]) == [.confirmation])
        #expect(closing([.confirmation, .recording], keeps: true) == [])
    }

    @Test("a recording being transcribed, or whose text is saved nowhere, keeps its screen and the one under it")
    func recordingUnderWay() {
        #expect(closing([.recording], keeps: true) == [])
        #expect(closing([.settings, .recording], keeps: true) == [])
        #expect(closing([.settings, .recording]) == [.settings, .recording])
    }

    @Test("a big-letters pad with writing on it stays; an empty one closes")
    func bigLetters() {
        #expect(closing([.bigLetters], written: true) == [])
        #expect(closing([.bigLetters], written: false) == [.bigLetters])
        #expect(closing([.settings], written: true) == [.settings])
    }

    @Test("the big-letters pad closes what is open, but over a recording whose text would be lost, or an unanswered question, it closes nothing and stays shut")
    func openingBigLetters() {
        func closing(_ open: Set<CaptionCover>, keeps: Bool) -> Set<CaptionCover>? {
            CaptionCover.closingForBigLetters(open, recordingKeepsItsScreen: keeps)
        }
        #expect(closing([.settings, .recording], keeps: true) == nil)
        #expect(closing([.recording], keeps: true) == nil)
        #expect(closing([.backupQuestion], keeps: false) == nil)
        #expect(closing([.settings, .recording], keeps: false) == [.settings, .recording])
        #expect(closing([.settings], keeps: false) == [.settings])
        #expect(closing([], keeps: false) == [])
    }
}
