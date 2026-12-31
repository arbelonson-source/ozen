import SwiftUI
import UIKit

enum OzenPalette {
    static let teal = color(0x006D69, dark: 0x5EEAD4)
    static let sky = color(0x135FA8, dark: 0x73C7FF)
    static let amber = color(0x90540B, dark: 0xFFC369)
    static let tealFill = color(0x006D69)
    static let skyFill = color(0x135FA8)
    static let sheen = teal

    private static func color(_ light: UInt32, dark: UInt32? = nil) -> Color {
        Color(uiColor: UIColor { @Sendable traits in
            let rgb = traits.userInterfaceStyle == .dark ? (dark ?? light) : light
            return UIColor(
                red: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255,
                alpha: 1
            )
        })
    }
}

private struct MainButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = enabled && configuration.isPressed
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(minWidth: 44, minHeight: 58)
            .background(OzenPalette.tealFill, in: .rect(cornerRadius: 18, style: .continuous))
            .opacity(enabled ? (pressed ? 0.85 : 1) : 0.45)
            .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: pressed)
            .contentShape(Rectangle())
    }
}

private struct QuietButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlSize) private var controlSize
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = enabled && configuration.isPressed
        let large = controlSize == .large
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        configuration.label
            .padding(.horizontal, large ? 16 : 10)
            .padding(.vertical, large ? 12 : 6)
            .frame(minWidth: 44, minHeight: 44)
            .background(Color.primary.opacity(pressed ? 0.16 : 0.08), in: shape)
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(.primary, lineWidth: 1.5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .opacity(enabled ? 1 : 0.5)
            .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: pressed)
            .contentShape(Rectangle())
    }
}

extension View {
    @ViewBuilder
    func ozenGlassButton(prominent: Bool = false) -> some View {
        if prominent {
            buttonStyle(MainButtonStyle())
        } else {
            buttonStyle(QuietButtonStyle())
        }
    }
}
