import SwiftUI
import OzenKit

/// The caption looks, resolved to concrete colours. Kept separate
/// from `DisplayPreferences` (OzenKit, platform-free) because SwiftUI's
/// `Color` doesn't exist there.
struct CaptionTheme {
    let background: Color
    let text: Color
    let pendingText: Color
    /// Numbers in a finished line (see `NumberEmphasis`): a second colour
    /// as easy to read on the background as the text itself.
    let numberText: Color
    let boxesNumbers: Bool
    let keyword: (field: Color, edge: Color)?
    let chrome: Color
    private let choice: DisplayPreferences.Theme
    let colorScheme: ColorScheme
    /// What the screen asks the system for. Nil for "match the phone": the
    /// look is worked out from the phone's own scheme, and forcing that
    /// scheme back would pin it there, so it never followed the phone again.
    let preferredScheme: ColorScheme?
    /// Behind cards on the caption screen. Doubled with the system's
    /// Increase Contrast on, where a 10% tint barely shows an edge.
    let cardFill: Double

    /// `system` is the phone's own light/dark scheme and `contrast` its
    /// Increase Contrast setting, both from the SwiftUI environment. With
    /// Increase Contrast on, words still being heard are drawn as strongly
    /// as finished ones instead of dimmed.
    init(_ theme: DisplayPreferences.Theme, system: ColorScheme = .dark, contrast: ColorSchemeContrast = .standard) {
        let resolved: DisplayPreferences.Theme = theme == .matchPhone ? (system == .light ? .light : .dark) : theme
        let increased = contrast == .increased
        cardFill = increased ? 0.2 : 0.1
        boxesNumbers = resolved == .highContrast
        let look = CaptionColors.look(for: resolved)
        background = Color(rgb: look.background)
        text = Color(rgb: look.text)
        pendingText = increased ? text : Color(rgb: look.pendingText).opacity(look.pendingAlpha)
        numberText = Color(rgb: look.numberText)
        keyword = look.keyword.map { (Color(rgb: $0.field), Color(rgb: $0.edge)) }
        chrome = Color(rgb: look.chrome)
        choice = resolved
        colorScheme = look.isLight ? .light : .dark
        preferredScheme = theme == .matchPhone ? nil : colorScheme
    }

    struct ControlColors {
        let accent: Color
        let fill: Color
        let label: Color
        let badgeTop: Color
        let badgeBottom: Color
    }

    var controlSheen: LinearGradient {
        guard choice == .ocean || choice == .paper else { return OzenPalette.sheen }
        return LinearGradient(colors: [numberText, chrome], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    func controlColors(for mode: CaptionWelcome, solid: Bool) -> ControlColors? {
        guard !solid, mode == .idle || mode == .listening || mode == .paused else { return nil }
        switch choice {
        case .ocean:
            return ControlColors(accent: numberText, fill: mode == .listening ? OzenPalette.oceanSky : numberText,
                                 label: background, badgeTop: OzenPalette.tealFill, badgeBottom: background)
        case .paper:
            return ControlColors(accent: numberText, fill: mode == .listening ? chrome : numberText,
                                 label: .white, badgeTop: numberText, badgeBottom: chrome)
        default: return nil
        }
    }

    static func name(for theme: DisplayPreferences.Theme) -> String {
        switch theme {
        case .dark: return tr("לבן על שחור", "White on black")
        case .highContrast: return tr("צהוב על שחור", "Yellow on black")
        case .light: return tr("שחור על לבן", "Black on white")
        case .matchPhone: return tr("כמו בטלפון (בהיר או כהה)", "Match the phone (light or dark)")
        case .ocean: return tr("אוקיינוס", "Ocean")
        case .paper: return tr("נייר", "Paper")
        }
    }
}

extension Color {
    /// The system yellow, orange, green and red read well on black but
    /// fade out on white: yellow on white is about 1.5:1, green about 2:1.
    /// These deeper shades of the same hues (and purple's and blue's) stay at least 5:1
    /// against white, which also holds for white words drawn on them.
    /// Any other colour comes back unchanged.
    nonisolated var deepShade: Color {
        switch self {
        case .yellow: return Color(rgb: BannerPalette.yellow)
        case .orange: return Color(rgb: BannerPalette.orange)
        case .green: return Color(rgb: BannerPalette.green)
        case .red: return Color(rgb: BannerPalette.red)
        case .purple: return Color(rgb: BannerPalette.purple)
        case .blue: return Color(rgb: BannerPalette.blue)
        // The system's secondary grey is see-through: under white text it
        // showed whatever was behind the banner.
        case .secondary: return Color(rgb: BannerPalette.grey)
        default: return self
        }
    }

    /// This colour as text or an icon on a `scheme` background: unchanged on
    /// dark backgrounds, the deeper shade on light ones.
    nonisolated func readable(on scheme: ColorScheme) -> Color {
        scheme == .light ? deepShade : self
    }
}

extension Color {
    nonisolated static func systemTint(_ hue: BannerPalette.Hue) -> Color {
        switch hue {
        case .orange: return .orange
        case .red: return .red
        case .yellow: return .yellow
        case .green: return .green
        case .purple: return .purple
        case .blue: return .blue
        case .grey: return .secondary
        }
    }

    nonisolated init(rgb: CaptionColors.RGB) {
        switch (rgb.red, rgb.green, rgb.blue) {
        case (1, 1, 1): self = .white
        case (0, 0, 0): self = .black
        default: self.init(red: rgb.red, green: rgb.green, blue: rgb.blue)
        }
    }
}
