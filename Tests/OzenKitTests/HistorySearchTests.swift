import Foundation
import Testing
@testable import OzenKit

struct HistorySearchTests {
    private func summary(_ speaker: String) -> TranscriptSessionSummary {
        TranscriptSessionSummary(id: UUID(), startedAt: 0, endedAt: nil, segmentCount: 1, preview: "Lunch", engine: .whisperKit, speakerNames: [speaker])
    }

    @Test func resultsWaitForTheCurrentQueryBeforeOfferingConversationsOrBulkActions() {
        let saved = [summary("Dana")]
        for search in [
            HistorySearch(query: "", speaker: nil, loadedQuery: nil),
            HistorySearch(query: "Tuesday", speaker: nil, loadedQuery: "Monday"),
            HistorySearch(query: "", speaker: nil, loadedQuery: "Monday")
        ] {
            #expect(!search.isCurrent)
            #expect(!search.showsAll)
            #expect(search.results(in: saved).isEmpty)
            #expect(search.speakers(in: saved).isEmpty)
        }
        let all = HistorySearch(query: "   ", speaker: nil, loadedQuery: "")
        #expect(all.showsAll)
        #expect(all.results(in: saved) == saved)
    }

    @Test func aTextSearchCanBeNarrowedBySpeakerAndClearedEvenAfterNoMatches() {
        let first = summary("Dana"), second = summary("רוני")
        let saved = [first, first, second]
        let text = HistorySearch(query: " Lunch ", speaker: nil, loadedQuery: "Lunch")
        #expect(text.isCurrent)
        #expect(!text.showsAll)
        #expect(text.speakers(in: saved) == ["Dana", "רוני"])
        let speaker = HistorySearch(query: "Lunch", speaker: "רוני", loadedQuery: "Lunch")
        #expect(speaker.results(in: saved) == [second])
        #expect(speaker.speakers(in: saved) == ["רוני", "Dana"])
        #expect(speaker.results(in: [first]).isEmpty)
        #expect(speaker.speakers(in: [first]) == ["רוני", "Dana"])
        #expect(speaker.speakers(in: []) == ["רוני"])
        let alone = HistorySearch(query: "", speaker: "Dana", loadedQuery: "")
        #expect(!alone.showsAll)
        #expect(alone.results(in: [first, second]) == [first])
    }
}
