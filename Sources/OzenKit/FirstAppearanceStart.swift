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
        if let pausedAt, now - pausedAt < pauseHoldsSeconds { return .stayStopped }
        return soundsOnlyChosen ? .soundsOnly : .captions
    }
}
