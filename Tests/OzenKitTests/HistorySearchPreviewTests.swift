import Foundation
import Testing
@testable import OzenKit

struct HistorySearchPreviewTests {
    private func line(_ text: String, speaker: String? = nil, language: String? = nil) -> SavedSegment {
        SavedSegment(id: UUID(), text: text, speakerName: speaker, speakerClusterID: nil, startTimestamp: 100, isCommitted: true, languageCode: language)
    }

    private func record(_ lines: [SavedSegment]) -> TranscriptSessionRecord {
        TranscriptSessionRecord(startedAt: 100, engine: .homeServer, modelVariant: nil, inputName: nil, segments: lines)
    }

    @Test func cachedPreviewsReuseOneQueryAndKeepTheMatchingLanguage() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("history-preview-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = TranscriptHistoryStore(directoryURL: directory)
        let lecture = try LongLecture.fromFixtures()
        var long = lecture.record()
        long.title = "Boarding"
        let last = long.segments.count - 1
        long.segments[last].text = "Boarding, 12:34!"
        long.segments[last].speakerName = nil
        long.segments[last].languageCode = "en"
        let short = record([line("", speaker: "Boarding desk", language: "fr"), line("Time 12:34")])
        try store.save(long)
        try store.save(short, updateSearchCaches: false)
        let rebuilt = try #require(store.search("1234").first { $0.id == short.id })
        #expect(rebuilt.preview == "Time 12:34")
        #expect(rebuilt.languageCode == nil)

        let count = TranscriptHistoryStore.SplitCount()
        let matches = TranscriptHistoryStore.$normalizations.withValue(count) { store.search("1234 BOARDING") }
        #expect(matches.map(\.id) == [long.id, short.id])
        #expect(matches.map(\.preview) == ["Boarding, 12:34!", "Boarding desk"])
        #expect(matches.map(\.languageCode) == ["en", "fr"])
        #expect(count.value == 1)
        let title = try #require(store.search("\(lecture.nearEndWord) boarding").first)
        #expect(title.preview == "Boarding")
        #expect(title.languageCode == "he")
    }

    @Test func lateMatchesReplacePartialLinesAndKeepTheirSpokenOrder() {
        let lines = [line("Boarding"), line("12:34"), line("12:34", speaker: "Boarding"), line("Boarding, 12:34!"), line("Boarding")]
        let saved = record(lines)
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: saved, query: "boarding 1234") == [lines[2].id, lines[3].id])
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: saved, query: "boarding gate") == [lines[0].id, lines[2].id, lines[3].id, lines[4].id])
    }
}
