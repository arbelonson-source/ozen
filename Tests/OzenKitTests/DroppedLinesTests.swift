import Testing
@testable import OzenKit

@Suite("Dropped lines, counted by reason")
struct DroppedLinesTests {
    private let filter = WhisperResultFilter()
    private let names = PromptEchoDetector(terms: ["אבי", "רותי", "דני"])

    private func reasons(_ text: String, logprob: Float = -0.2, noSpeech: Float = 0, ratio: Float = 1, voiced: Int? = 1) -> [DropReason] {
        filter.passText(from: [WhisperSegmentSummary(text: text, noSpeechProb: noSpeech, avgLogprob: logprob, compressionRatio: ratio)], voicedChunks: voiced, echo: names).dropped
    }

    @Test("each way a line is dropped has its own count, and a shown or blank line has none")
    func reasonPerRule() {
        #expect(reasons("אבי, רותי, דני.") == [.namesList])
        #expect(reasons("תודה שצפיתם") == [.stockPhrase])
        #expect(reasons("תודה", voiced: 1) == [.unsurePhrase])
        #expect(reasons("תודה", logprob: -1, voiced: 5) == [.unsurePhrase])
        #expect(reasons("מה שלומך", logprob: -1.2, noSpeech: 0.7) == [.unsureLine])
        #expect(reasons("התקדם בנושא הזה התקדם בנושא הזה התקדם בנושא הזה התקדם בנושא הזה", ratio: 2.9) == [.loop])
        #expect(reasons("מה שלומך") == [])
        #expect(reasons("...") == [])
    }

    @Test("a first repeated phrase without enough speech is unsure, not a return")
    func firstRepeat() {
        let dropped = DroppedLines()
        var guardian = SilencePhraseGuard(dropped: dropped)
        let token = TranscriptToken(utteranceID: .init(), text: "תודה, תודה", isFinal: true, timestamp: 0)
        let shown = guardian.admits(token, at: 0)
        #expect(!shown)
        #expect(dropped.count(.cameBack) == 0)
        #expect(dropped.count(.unsurePhrase) == 1)
        let before = dropped.summary
        _ = guardian.admits(token, at: 1, hasPreview: true)
        #expect(dropped.summary == before)
    }

    @Test("the quiet room guard counts finished lines only")
    func quietRoom() {
        let dropped = DroppedLines()
        var guardian = SilencePhraseGuard(dropped: dropped)
        for (time, final) in [(0.0, true), (4, false), (5, true)] {
            _ = guardian.admits(TranscriptToken(utteranceID: .init(), text: "תודה", isFinal: final, timestamp: time), at: time)
        }
        #expect(dropped.count(.cameBack) == 1)
    }

    @Test("the report names every reason with its number and no words")
    func summary() {
        let dropped = DroppedLines()
        dropped.add([.loop, .namesList, .loop])
        #expect(dropped.summary == "names list 1, stock phrase 0, unsure thanks 0, unsure line 0, loop 2, came back 0")
    }
}
