import Foundation
import Testing
@testable import Ozen
import OzenKit

@Suite("Starred lines")
struct StarredLinesContentTests {
    private func line(_ text: String, in session: UUID, speaker: String? = nil) -> StarredLine {
        let segment = SavedSegment(id: UUID(), text: text, speakerName: speaker, speakerClusterID: 1, startTimestamp: 60, isCommitted: true, isStarred: true)
        return StarredLine(sessionID: session, sessionStartedAt: 0, segment: segment, utcOffsetSeconds: 0)
    }

    @Test("Removing a star updates the share text and drops only the final line's heading")
    func shareFollowsVisibleLines() {
        let visit = UUID()
        let first = line("At the clinic", in: visit)
        let second = line("After lunch", in: visit)
        let older = line("On Tuesday", in: UUID())
        var list = StarredLinesContent([first, second, older])
        list.remove(first)
        #expect(list.sections.map(\.id) == [visit, older.sessionID])
        #expect(list.exportedText(marksUncertain: false) == TranscriptHistoryStore.exportStarredText([second, older]))
        list.remove(second)
        #expect(list.sections.map(\.id) == [older.sessionID])
        #expect(list.exportedText(marksUncertain: false) == TranscriptHistoryStore.exportStarredText([older]))
        list.remove(older)
        #expect(list.sections.isEmpty)
    }

    @Test("A starred line says its time and real speaker without repeating the star or a hidden speaker number")
    func spokenLineMatchesVisibleLine() {
        let unnamed = line("After lunch", in: UUID(), speaker: "Speaker 2")
        let named = line("After lunch", in: UUID(), speaker: "Reception")
        #expect(SavedLineSpeech.label(for: StarredLinesContent.caption(unnamed), time: "12:30", uncertain: false) == "12:30. After lunch")
        #expect(SavedLineSpeech.label(for: StarredLinesContent.caption(named), time: "12:30", uncertain: false) == "12:30. Reception: After lunch")
        #expect(unnamed.segment.isStarred)
        #expect(unnamed.segment.speakerName == "Speaker 2")
    }
}
