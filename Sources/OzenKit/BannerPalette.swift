import Foundation

public enum BannerPalette {
    public typealias Components = (red: Double, green: Double, blue: Double)

    public static let orange: Components = (red: 0.66, green: 0.28, blue: 0)
    public static let red: Components = (red: 0.75, green: 0, blue: 0)
    public static let yellow: Components = (red: 0.55, green: 0.38, blue: 0)
    public static let green: Components = (red: 0, green: 0.45, blue: 0.15)
    public static let purple: Components = (red: 0.45, green: 0.18, blue: 0.65)
    public static let blue: Components = (red: 0, green: 0.32, blue: 0.75)
    public static let grey: Components = (red: 0.3, green: 0.3, blue: 0.3)
    public enum Hue: CaseIterable, Sendable {
        case orange, red, yellow, green, purple, blue, grey
    }

    public static func components(of hue: Hue) -> Components {
        switch hue {
        case .orange: return orange
        case .red: return red
        case .yellow: return yellow
        case .green: return green
        case .purple: return purple
        case .blue: return blue
        case .grey: return grey
        }
    }

    public static let fillAlpha: Double = 0.92
    public static let subtitleOpacity: Double = 1.0
    public static let white: Components = (red: 1, green: 1, blue: 1)

    public static func subtitleContrast(
        tint: Components,
        subtitleOpacity: Double = BannerPalette.subtitleOpacity,
        over background: Components
    ) -> Double {
        let fill: Components = (
            red: tint.red * fillAlpha + background.red * (1 - fillAlpha),
            green: tint.green * fillAlpha + background.green * (1 - fillAlpha),
            blue: tint.blue * fillAlpha + background.blue * (1 - fillAlpha)
        )
        return ContrastRatio.ratio(foreground: white, alpha: subtitleOpacity, overBackground: fill)
    }
}
