import Foundation

public enum CaptionColors {
    public typealias RGB = (red: Double, green: Double, blue: Double)

    public struct Look: Sendable {
        public let background: RGB
        public let text: RGB
        public let pendingText: RGB
        public let pendingAlpha: Double
        public let numberText: RGB
        public let chrome: RGB
        public let isLight: Bool
        public let keyword: (field: RGB, edge: RGB)?

        public init(background: RGB, text: RGB, pendingText: RGB, pendingAlpha: Double, numberText: RGB, chrome: RGB, isLight: Bool = false,
                    keyword: (field: RGB, edge: RGB)? = nil) {
            self.background = background
            self.text = text
            self.pendingText = pendingText
            self.pendingAlpha = pendingAlpha
            self.numberText = numberText
            self.chrome = chrome
            self.isLight = isLight
            self.keyword = keyword
        }
    }

    public static let white: RGB = (red: 1, green: 1, blue: 1)
    public static let black: RGB = (red: 0, green: 0, blue: 0)
    public static let yellow: RGB = (red: 1.0, green: 0.88, blue: 0.2)
    public static let deepBlue: RGB = (red: 0, green: 0.25, blue: 0.7)

    private static func rgb(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> RGB {
        (Double(red) / 255, Double(green) / 255, Double(blue) / 255)
    }

    private static let mist = rgb(236, 250, 255)
    private static let ink = rgb(48, 39, 30)

    public static let darkLook = Look(background: black, text: white, pendingText: white, pendingAlpha: 0.78, numberText: yellow, chrome: white)
    public static let highContrastLook = Look(background: black, text: yellow, pendingText: yellow, pendingAlpha: 0.85, numberText: white, chrome: yellow)
    public static let lightLook = Look(background: white, text: black, pendingText: black, pendingAlpha: 0.7, numberText: deepBlue, chrome: black, isLight: true)
    public static let oceanLook = Look(
        background: rgb(7, 28, 44), text: mist, pendingText: mist, pendingAlpha: 0.78,
        numberText: rgb(94, 234, 212), chrome: mist,
        keyword: (rgb(9, 60, 74), rgb(255, 203, 102))
    )
    public static let paperLook = Look(
        background: rgb(255, 248, 235), text: ink, pendingText: ink, pendingAlpha: 0.80,
        numberText: rgb(137, 57, 9), chrome: ink, isLight: true,
        keyword: (rgb(255, 245, 171), rgb(153, 84, 22))
    )

    public static func look(for theme: DisplayPreferences.Theme) -> Look {
        switch theme {
        case .highContrast: return highContrastLook
        case .light: return lightLook
        case .ocean: return oceanLook
        case .paper: return paperLook
        case .dark, .matchPhone: return darkLook
        }
    }

    public static let speakerOnDark: [RGB] = [
        (red: 0.98, green: 0.75, blue: 0.18),
        (red: 0.45, green: 0.78, blue: 0.98),
        (red: 0.95, green: 0.55, blue: 0.60),
        (red: 0.55, green: 0.85, blue: 0.55),
        (red: 0.80, green: 0.65, blue: 0.98),
    ]

    public static let speakerOnLight: [RGB] = [
        (red: 0.55, green: 0.36, blue: 0.0),
        (red: 0.0, green: 0.36, blue: 0.62),
        (red: 0.70, green: 0.15, blue: 0.25),
        (red: 0.10, green: 0.45, blue: 0.15),
        (red: 0.42, green: 0.25, blue: 0.70),
    ]

    public static let unnamedSpeakerOnDark: RGB = (red: 0.64, green: 0.64, blue: 0.64)
    public static let unnamedSpeakerOnLight: RGB = (red: 0.4, green: 0.4, blue: 0.4)

    public static let keywordHighlight: RGB = (red: 1, green: 1, blue: 0)
    public static let keywordHighlightAlphaOnDark: Double = 0.22
    public static let keywordHighlightAlphaOnLight: Double = 0.35
    public static let keywordPillAlpha: Double = 0.9

    public static func highlightField(onDark: Bool) -> RGB {
        let alpha = onDark ? keywordHighlightAlphaOnDark : keywordHighlightAlphaOnLight
        let screen = onDark ? black : white
        return (
            red: keywordHighlight.red * alpha + screen.red * (1 - alpha),
            green: keywordHighlight.green * alpha + screen.green * (1 - alpha),
            blue: keywordHighlight.blue * alpha + screen.blue * (1 - alpha)
        )
    }
}
