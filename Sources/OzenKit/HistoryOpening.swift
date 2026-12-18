import Foundation

public struct HistoryExtras: Sendable, Equatable {
    public let stats: ConversationStats
    public let matches: [UUID]
    public let numberLineIDs: [UUID]
}

public enum HistoryOpening {
    public struct FirstScreen: Sendable {
        public let record: TranscriptSessionRecord
        public let timeMarks: Set<UUID>
        public let firstMatch: UUID?
        public let matches: [UUID]
    }

    public static func firstScreen(of record: TranscriptSessionRecord, query: String) -> FirstScreen {
        let first = isSearch(query) ? TranscriptHistoryStore.firstMatchingSegmentID(in: record, query: query) : nil
        return FirstScreen(
            record: record,
            timeMarks: CaptionLayout.timeMarkedLineIDs(in: record.segments),
            firstMatch: first,
            matches: isSearch(query) ? first.map { [$0] } ?? [] : record.segments.filter(\.isStarred).map(\.id)
        )
    }

    public static func extras(
        of record: TranscriptSessionRecord,
        query: String,
        languageCode: String,
        isCancelled: () -> Bool
    ) -> HistoryExtras? {
        guard let stats = ConversationStats.compute(
            segments: record.segments, startedAt: record.startedAt, endedAt: record.endedAt, isCancelled: isCancelled
        ) else { return nil }
        let matches: [UUID]
        if isSearch(query) {
            guard let found = TranscriptHistoryStore.matchingSegmentIDs(in: record, query: query, isCancelled: isCancelled) else { return nil }
            matches = found
        } else {
            matches = record.segments.filter(\.isStarred).map(\.id)
        }
        var numbers: [UUID] = []
        for (index, segment) in record.segments.enumerated() {
            if index % 64 == 0, isCancelled() { return nil }
            if NumberEmphasis.hasListableNumber(segment.text, languageCode: record.languageCode(of: segment, orCurrent: languageCode)) {
                numbers.append(segment.id)
            }
        }
        return HistoryExtras(stats: stats, matches: matches, numberLineIDs: numbers)
    }

    public static func lineToFocusOnArrival(in record: TranscriptSessionRecord, focusWasOnTheWait: Bool, opensAtALine: Bool) -> UUID? {
        focusWasOnTheWait && !opensAtALine ? record.segments.first?.id : nil
    }

    public static func focusLeftTheWaitByThePerson(stillLoading: Bool, wasOnTheWait: Bool, isOnTheWait: Bool) -> Bool {
        stillLoading && wasOnTheWait && !isOnTheWait
    }

    public static func personMovesWhileLoading(after count: Int, stillLoading: Bool, wasOnTheWait: Bool, isOnTheWait: Bool) -> Int {
        guard stillLoading else { return count }
        if isOnTheWait { return 0 }
        return focusLeftTheWaitByThePerson(stillLoading: stillLoading, wasOnTheWait: wasOnTheWait, isOnTheWait: isOnTheWait) ? count + 1 : count
    }

    public static func arrivalFocusStillApplies(focusWhenScheduled: UUID?, focusNow: UUID?, personMovesWhileLoading: Int = 0) -> Bool {
        personMovesWhileLoading == 0 && focusWhenScheduled == focusNow
    }

    public static func opensAtALine(query: String, firstMatch: UUID?, initialLineID: UUID?) -> Bool {
        isSearch(query) ? firstMatch != nil : initialLineID != nil
    }

    private static func isSearch(_ query: String) -> Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
