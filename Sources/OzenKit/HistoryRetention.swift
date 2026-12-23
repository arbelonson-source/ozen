import Foundation

/// How long saved conversations are kept before they delete themselves.
///
/// Off ("forever") by default: nothing she said is ever thrown away unless
/// someone chose that. Conversations she marked (a starred line) or gave a
/// name are kept whatever this says; those are the ones she meant to keep.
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

    /// Conversations last active before this moment have expired; nil when
    /// nothing ever does.
    public func cutoff(now: TimeInterval) -> TimeInterval? {
        days.map { now - TimeInterval($0) * 86_400 }
    }

    /// How many of `conversations` (every saved one) this choice would
    /// delete right away; nil while that list isn't known yet, as when
    /// History has only just opened, so the choice asks first instead of
    /// counting nothing and deleting without a word.
    public func expiringCount(in conversations: [TranscriptSessionSummary]?, damagedDates: [TimeInterval] = [], now: TimeInterval) -> Int? {
        guard let cutoff = cutoff(now: now) else { return 0 }
        guard let conversations else { return nil }
        return conversations.filter { $0.lastActiveAt < cutoff && !$0.isKeptByChoice }.count
            + damagedDates.filter { $0 < cutoff }.count
    }

    /// A settings file from a newer build may name a choice this one
    /// doesn't know; keeping everything is the safe reading of that.
    public init(from decoder: any Decoder) throws {
        let raw = try String(from: decoder)
        self = HistoryRetention(rawValue: raw) ?? .forever
    }
}

extension TranscriptSessionSummary {
    /// When the conversation was last going: when it ended, or, for one
    /// the app never got to close (a crash, iOS ending it in the
    /// background), when its newest line began.
    public var lastActiveAt: TimeInterval { endedAt ?? lastLineAt ?? startedAt }

    /// Starred lines or a name she gave mean she wanted this one kept; a
    /// title the app made (a recording's file name) does not.
    public var isKeptByChoice: Bool { starredCount > 0 || (title != nil && !titleIsAutomatic) }
}

extension TranscriptHistoryStore {
    /// Deletes conversations last active before `cutoff`, except ones kept
    /// by choice (see `isKeptByChoice`) and the ones in `protected` (the
    /// conversation still on screen), and the files too damaged to be listed
    /// that were last written before it. Returns how many were deleted. A
    /// delete the phone refuses is told to `log`, by name only.
    @discardableResult
    public func deleteConversations(
        inactiveBefore cutoff: TimeInterval,
        protecting protected: Set<UUID> = [],
        journal: SessionJournal? = nil,
        log: (String) -> Void = { _ in }
    ) -> Int {
        deleteExpiredFiles(before: cutoff, protecting: protected, onlyDamaged: false, journal: journal, log: log).count
    }

    /// The same as `deleteConversations`, returning which conversations went.
    public func deleteConversationIDs(
        inactiveBefore cutoff: TimeInterval,
        protecting protected: Set<UUID> = [],
        journal: SessionJournal? = nil,
        log: (String) -> Void = { _ in }
    ) -> Set<UUID> {
        deleteExpiredFiles(before: cutoff, protecting: protected, onlyDamaged: false, journal: journal, log: log).ids
    }
}
