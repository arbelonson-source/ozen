import Foundation
import Testing
@testable import OzenKit

@Suite("Searching a conversation works out each spelling of a speaker's name")
struct SpeakerNameSearchCacheTests {
    private func line(_ speaker: String, _ text: String) -> SavedSegment {
        SavedSegment(id: UUID(), text: text, speakerName: speaker, speakerClusterID: nil, startTimestamp: 100, isCommitted: true)
    }

    @Test("a name written as one presentation-form letter and the same name written as letter plus dot are each worked out, and both lines are found")
    func equivalentSpellingsAreNormalizedSeparately() {
        let precomposed = "\u{FB2A}רה"
        let decomposed = "\u{05E9}\u{05C1}רה"
        #expect(precomposed == decomposed)
        #expect(Array(precomposed.utf8) != Array(decomposed.utf8))
        let first = line(precomposed, "hello there")
        let second = line(decomposed, "good morning")
        let samePair = [first, line(precomposed, "good morning")]
        func record(_ segments: [SavedSegment]) -> TranscriptSessionRecord {
            TranscriptSessionRecord(id: UUID(), startedAt: 100, endedAt: 200, engine: .whisperKit, modelVariant: nil, inputName: nil, segments: segments)
        }
        func search(_ segments: [SavedSegment]) -> (ids: [UUID], normalizations: Int) {
            let count = TranscriptHistoryStore.SplitCount()
            let ids = TranscriptHistoryStore.$normalizations.withValue(count) {
                TranscriptHistoryStore.matchingSegmentIDs(in: record(segments), query: "שרה")
            }
            return (ids, count.value)
        }
        let same = search(samePair)
        let different = search([first, second])
        #expect(same.ids == samePair.map(\.id))
        #expect(different.ids == [first.id, second.id])
        #expect(different.normalizations == same.normalizations + 1, "two spellings took \(different.normalizations) passes, one spelling twice took \(same.normalizations)")
        #expect(TranscriptHistoryStore.firstMatchingSegmentID(in: record([first, second]), query: "שרה") == first.id)
    }
}
