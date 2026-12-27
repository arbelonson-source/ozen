import Foundation

public struct AlertFlash: Sendable, Equatable {
    public let litSeconds: Double
    public let darkSeconds: Double
    public let count: Int

    public static let maximumFlashesPerSecond: Double = 3

    public var flashesPerSecond: Double {
        1 / (litSeconds + darkSeconds)
    }

    public static func pattern(for importance: SoundEvent.Importance, reduceMotion: Bool) -> AlertFlash? {
        switch importance {
        case .critical:
            return reduceMotion
                ? AlertFlash(litSeconds: 4, darkSeconds: 0, count: 1)
                : AlertFlash(litSeconds: 0.4, darkSeconds: 0.4, count: 6)
        case .high:
            return reduceMotion
                ? AlertFlash(litSeconds: 1.5, darkSeconds: 0, count: 1)
                : AlertFlash(litSeconds: 0.4, darkSeconds: 0.4, count: 2)
        case .medium, .low:
            return nil
        }
    }

    public static func insteadOfBuzz(for vibration: AlertVibration, reduceMotion: Bool) -> AlertFlash? {
        if vibration == .keyword { return pattern(for: .high, reduceMotion: reduceMotion) }
        if vibration == .speechResumed { return AlertFlash(litSeconds: 0.8, darkSeconds: 0, count: 1) }
        return nil
    }

    public static func takesOver(from flashing: SoundEvent.Importance?, with arriving: SoundEvent.Importance, reduceMotion: Bool) -> Bool {
        guard pattern(for: arriving, reduceMotion: reduceMotion) != nil else { return false }
        guard let flashing else { return true }
        return arriving >= flashing
    }
}

extension AlertFlash {
    public static func hue(for importance: SoundEvent.Importance) -> BannerPalette.Hue {
        switch importance {
        case .critical: return .red
        case .high: return .orange
        case .medium: return .blue
        case .low: return .grey
        }
    }

    public static let standInHue: BannerPalette.Hue = .yellow

    public static func lightScreenTint(for importance: SoundEvent.Importance) -> BannerPalette.Components {
        BannerPalette.components(of: hue(for: importance))
    }

    public static let standInLightScreenTint: BannerPalette.Components = BannerPalette.components(of: standInHue)
}
