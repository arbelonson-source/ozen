import SwiftUI
import OzenKit

struct CaptionBarColors {
    typealias RGB = CaptionColors.RGB

    let surface: RGB
    let raised: RGB
    let quiet: RGB
    let accent: RGB
    let onAccent: RGB
    let plain: RGB
    let onPlain: RGB
    let important: RGB
    let warning: RGB
    let fault: RGB
    let onWarning: RGB

    init(_ choice: DisplayPreferences.Theme) {
        let look = CaptionColors.look(for: choice)
        let onDark = !look.isLight
        warning = onDark ? Self.rgb(0xFFC369) : Self.rgb(0x90540B)
        fault = onDark ? Self.rgb(0xFF7A70) : Self.rgb(0xB3261E)
        onWarning = onDark ? Self.rgb(0x1B1003) : CaptionColors.white
        switch choice {
        case .highContrast:
            (surface, raised, quiet) = (look.background, look.background, Self.rgb(0x26220C))
            (accent, onAccent) = (look.text, look.background)
            (plain, onPlain) = (look.numberText, look.background)
            important = look.text
        case .light:
            (surface, raised, quiet) = (Self.rgb(0xF0F2F4), Self.rgb(0xE6E8EB), Self.rgb(0xDDE1E5))
            (accent, onAccent) = (Self.rgb(0x006D69), CaptionColors.white)
            (plain, onPlain) = (Self.rgb(0x0D1117), CaptionColors.white)
            important = Self.rgb(0xC28400)
        case .ocean:
            (surface, raised, quiet) = (Self.rgb(0x0E2A3E), Self.rgb(0x173A52), Self.rgb(0x1D4560))
            (accent, onAccent) = (look.numberText, look.background)
            (plain, onPlain) = (look.text, look.background)
            important = look.keyword?.edge ?? look.numberText
        case .paper:
            (surface, raised, quiet) = (Self.rgb(0xF6ECD9), Self.rgb(0xEEE0C8), Self.rgb(0xE8D8BC))
            (accent, onAccent) = (look.numberText, CaptionColors.white)
            (plain, onPlain) = (look.text, look.background)
            important = Self.rgb(0xB87A00)
        case .dark, .matchPhone:
            (surface, raised, quiet) = (Self.rgb(0x0F1114), Self.rgb(0x1E2228), Self.rgb(0x22262D))
            (accent, onAccent) = (Self.rgb(0x5EEAD4), Self.rgb(0x06201D))
            (plain, onPlain) = (look.text, look.background)
            important = Self.rgb(0xFFD84D)
        }
    }

    private static func rgb(_ value: UInt32) -> RGB {
        (Double(value >> 16 & 255) / 255, Double(value >> 8 & 255) / 255, Double(value & 255) / 255)
    }

    func disc(_ tone: PhasePresentation.RoundTone) -> (fill: RGB, sign: RGB) {
        switch tone {
        case .accent: (accent, onAccent)
        case .plain: (plain, onPlain)
        case .quiet: (quiet, accent)
        case .warning: (warning, onWarning)
        case .fault: (fault, onWarning)
        }
    }
}
