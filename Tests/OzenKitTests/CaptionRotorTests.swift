import Foundation
import Testing
@testable import OzenKit

@Suite("CaptionRotor")
struct CaptionRotorTests {
    private func line(_ text: String, speaker: Int?, at time: TimeInterval = 0) -> TranscriptSegment {
        TranscriptSegment(id: UUID(), text: text, isCommitted: true, speakerClusterID: speaker, startTimestamp: time, lastUpdateTimestamp: time)
    }

    @Test("the starred lines, in the order they were said")
    func starred() {
        let lines = [line("Good morning", speaker: 0), line("Two pills after dinner", speaker: 0), line("Thank you", speaker: 1), line("Come back on Sunday", speaker: 0)]
        let entries = CaptionRotor.starredLines(lines, starred: [lines[3].id, lines[1].id, UUID()])
        #expect(entries.map(\.label) == ["Two pills after dinner", "Come back on Sunday"])
        #expect(entries.map(\.id) == [lines[1].id, lines[3].id])
        #expect(CaptionRotor.starredLines(lines, starred: []).isEmpty)
    }

    @Test("one stop for each turn, with the speaker's name, and none for a line with no speaker")
    func turns() {
        let names = [0: "Doctor", 1: "Dana", 2: "Dana"]
        let lines = [
            line("Good morning", speaker: 0), line("How do you feel?", speaker: 0),
            line("Better", speaker: 1), line("Much better", speaker: 2),
            line("Traffic outside", speaker: nil),
            line("Good", speaker: 0), line("Back again", speaker: 0, at: CaptionLayout.quietGapSeconds + 1),
        ]
        let entries = CaptionRotor.speakerTurns(lines) { $0.speakerClusterID.flatMap { names[$0] } ?? "" }
        #expect(entries.map(\.label) == ["Doctor: Good morning", "Dana: Better", "Doctor: Good", "Doctor: Back again"])
        #expect(entries.map(\.id) == [0, 2, 5, 6].map { lines[$0].id })
    }

    @Test("the first drawn line is a stop only if the speaker changed")
    func firstDrawnTurn() {
        let visible = (0..<CaptionLayout.onScreenLineLimit).map { line("Line \($0)", speaker: 1) }
        for speaker in [1, 2] {
            let lines = [line("Earlier", speaker: speaker)] + visible
            let first = CaptionLayout.firstOnScreenIndex(lineCount: lines.count)
            let entries = CaptionRotor.speakerTurns(lines[first...], after: lines[first - 1]) { $0.speakerClusterID == 1 ? "Dana" : "Lee" }
            #expect(entries.map(\.id) == (speaker == 1 ? [] : [visible[0].id]))
        }
    }
}
