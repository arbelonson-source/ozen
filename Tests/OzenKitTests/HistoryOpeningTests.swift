import Foundation
import Testing
@testable import OzenKit

struct HistoryOpeningTests {
    static let sentences = [
        "הרופא אמר לקחת את התרופה בבוקר", "The appointment is at 10:30 on Tuesday", "טוב", "call me on 054-123-4567",
        "ואת התרופה השנייה בערב", "That costs 45 dollars", "Aspirin after lunch", "שלום לכולם",
    ]

    static func conversation(lines: Int, starEvery: Int = 0) -> TranscriptSessionRecord {
        var segments: [SavedSegment] = []
        for index in 0..<lines {
            let text: String = sentences[index % sentences.count] + " " + String(index)
            let name: String = index % 3 == 0 ? "דני" : "Sara"
            let starred: Bool = starEvery > 0 && index % starEvery == 0
            segments.append(SavedSegment(
                id: UUID(), text: text, speakerName: name, speakerClusterID: index % 3,
                startTimestamp: Double(index) * 7, isCommitted: true, isStarred: starred
            ))
        }
        return TranscriptSessionRecord(id: UUID(), startedAt: 0, endedAt: nil, engine: .whisperKit, modelVariant: nil, inputName: nil, segments: segments)
    }

    static let queries = ["תרופה", "תרופה בבוקר", "aspirin lunch", "appointment תרופה", "zzz nothing", "dollars", "Sara", "  ", "", "תרופה zzz"]

    @Test("the first match is the first of all the matches, for every kind of search", arguments: queries)
    func firstMatchIsFirstOfAll(query: String) {
        let record = Self.conversation(lines: 300)
        let all = TranscriptHistoryStore.matchingSegmentIDs(in: record, query: query)
        #expect(TranscriptHistoryStore.firstMatchingSegmentID(in: record, query: query) == all.first)
        #expect(HistoryOpening.firstScreen(of: record, query: query).firstMatch == all.first)
    }

    @Test("a search with no line holding every word falls back to the first line holding any")
    func fallsBackToAny() {
        let record = Self.conversation(lines: 20)
        let all = TranscriptHistoryStore.matchingSegmentIDs(in: record, query: "aspirin אבגד")
        #expect(!all.isEmpty)
        #expect(TranscriptHistoryStore.firstMatchingSegmentID(in: record, query: "aspirin אבגד") == all.first)
    }

    @Test("the lines and time marks of the first screen are the whole conversation's, with no match for no search")
    func firstScreenHasEveryLine() {
        let record = Self.conversation(lines: 500)
        let screen = HistoryOpening.firstScreen(of: record, query: "")
        #expect(screen.record == record)
        #expect(screen.timeMarks == CaptionLayout.timeMarkedLineIDs(in: record.segments))
        #expect(screen.firstMatch == nil)
    }

    @Test("what arrives afterwards is the same summary, matches and numbers as the all-at-once path", arguments: queries)
    func extrasEqualAllAtOnce(query: String) throws {
        let record = Self.conversation(lines: 400, starEvery: 37)
        let extras = try #require(HistoryOpening.extras(of: record, query: query, languageCode: "he", isCancelled: { false }))
        #expect(extras.stats == ConversationStats.compute(from: record))
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let expected = searching ? TranscriptHistoryStore.matchingSegmentIDs(in: record, query: query) : record.segments.filter(\.isStarred).map(\.id)
        #expect(extras.matches == expected)
        let numbers = record.segments.filter { NumberEmphasis.hasListableNumber($0.text, languageCode: record.languageCode(of: $0, orCurrent: "he")) }.map(\.id)
        #expect(extras.numberLineIDs == numbers)
        #expect(!numbers.isEmpty)
    }

    @Test("a scan told to stop returns nothing at all, never part of the result", arguments: [0, 1, 2, 5, 20])
    func cancelledReturnsNothing(afterChecks: Int) {
        let record = Self.conversation(lines: 1000, starEvery: 10)
        for query in ["תרופה", ""] {
            var checks = 0
            let extras = HistoryOpening.extras(of: record, query: query, languageCode: "he") {
                checks += 1
                return checks > afterChecks
            }
            #expect(extras == nil)
        }
        var checks = 0
        let matches = TranscriptHistoryStore.matchingSegmentIDs(in: record, query: "תרופה") { checks += 1; return checks > min(afterChecks, 10) }
        #expect(matches == nil)
    }

    @Test("a scan that is never told to stop checks as it goes, so a stop is seen within 64 lines")
    func checksAsItGoes() {
        let record = Self.conversation(lines: 640)
        var checks = 0
        _ = HistoryOpening.extras(of: record, query: "תרופה", languageCode: "he") { checks += 1; return false }
        #expect(checks >= 30)
    }
}
