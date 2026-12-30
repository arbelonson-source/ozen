import Foundation

public struct HistorySearch: Sendable {
    public let query: String
    public let speaker: String?
    public let isCurrent: Bool
    public var showsAll: Bool { isCurrent && query.isEmpty && speaker == nil }

    public init(query: String, speaker: String?, loadedQuery: String?) {
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.speaker = speaker
        self.isCurrent = self.query == loadedQuery
    }

    public func results(in sessions: [TranscriptSessionSummary]) -> [TranscriptSessionSummary] {
        guard isCurrent else { return [] }
        guard let speaker else { return sessions }
        return sessions.filter { $0.speakerNames.contains(speaker) }
    }

    public func speakers(in sessions: [TranscriptSessionSummary]) -> [String] {
        guard isCurrent else { return [] }
        let top = TranscriptSessionSummary.topSpeakerNames(in: sessions)
        guard let speaker else { return top }
        return [speaker] + top.filter { $0 != speaker }
    }
}
