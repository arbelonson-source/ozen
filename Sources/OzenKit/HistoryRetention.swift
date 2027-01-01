import Foundation

public enum HistoryRetention: String, Sendable, Codable, CaseIterable, Equatable {
    case forever
    case year
    case threeMonths
    case month
    case week

    public var days: Int? {
        switch self {
        case .forever: return nil
        case .year: return 365
        case .threeMonths: return 90
        case .month: return 30
        case .week: return 7
        }
    }

    public func cutoff(now: TimeInterval) -> TimeInterval? {
        days.map { now - TimeInterval($0) * 86_400 }
    }

    public func expiringCount(in conversations: [TranscriptSessionSummary]?, damagedDates: [TimeInterval] = [], now: TimeInterval) -> Int? {
        guard let cutoff = cutoff(now: now) else { return 0 }
        guard let conversations else { return nil }
        return conversations.filter { $0.lastActiveAt < cutoff && !$0.isKeptByChoice }.count
            + damagedDates.filter { $0 < cutoff }.count
    }

    public init(from decoder: any Decoder) throws {
        let raw = try String(from: decoder)
        self = HistoryRetention(rawValue: raw) ?? .forever
    }
}

extension TranscriptSessionSummary {
    public var lastActiveAt: TimeInterval {
        max(startedAt, endedAt ?? startedAt, lastLineAt ?? startedAt)
    }

    public var isKeptByChoice: Bool { starredCount > 0 || (title != nil && !titleIsAutomatic) }
}

extension TranscriptHistoryStore {
    @discardableResult
    public func deleteConversations(
        inactiveBefore cutoff: TimeInterval,
        protecting protected: Set<UUID> = [],
        journal: SessionJournal? = nil,
        log: (String) -> Void = { _ in }
    ) -> Int {
        deleteExpiredFiles(before: cutoff, protecting: protected, onlyDamaged: false, journal: journal, log: log).count
    }

    public func deleteConversationIDs(
        inactiveBefore cutoff: TimeInterval,
        protecting protected: Set<UUID> = [],
        journal: SessionJournal? = nil,
        clips: ProblemAudioStore? = nil,
        log: (String) -> Void = { _ in }
    ) -> Set<UUID> {
        deleteExpiredFiles(before: cutoff, protecting: protected, onlyDamaged: false, journal: journal, clips: clips, log: log).ids
    }
}
