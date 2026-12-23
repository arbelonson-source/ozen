import Foundation

public enum FirstAppearanceStart: String, Sendable, Equatable {
    case captions
    case soundsOnly
    case stayStopped

    public static let pauseHoldsSeconds: TimeInterval = 12 * 60 * 60

    public static func decide(
        askedForCaptions: Bool,
        pausedAt: TimeInterval?,
        now: TimeInterval,
        soundsOnlyChosen: Bool,
        soundsOnlyListening: Bool
    ) -> FirstAppearanceStart {
        if askedForCaptions { return .captions }
        if soundsOnlyListening { return .stayStopped }
        if pauseHolds(pausedAt: pausedAt, now: now) { return .stayStopped }
        return soundsOnlyChosen ? .soundsOnly : .captions
    }

    public static func pauseHolds(pausedAt: TimeInterval?, now: TimeInterval) -> Bool {
        guard let pausedAt else { return false }
        return now - pausedAt < pauseHoldsSeconds
    }

    public static func pauseAsRead(_ pausedAt: TimeInterval?, now: TimeInterval) -> TimeInterval? {
        pausedAt.map { min($0, now) }
    }
}
