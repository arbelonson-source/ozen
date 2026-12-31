import SwiftUI
import UIKit

enum OzenPalette {
    static let teal = color(0x006D69, dark: 0x5EEAD4)
    private static let skyRGB: UInt32 = 0x73C7FF
    static let sky = color(0x135FA8, dark: skyRGB)
    static let oceanSky = color(skyRGB)
    static let amber = color(0x90540B, dark: 0xFFC369)
    static let tealFill = color(0x006D69)
    static let skyFill = color(0x135FA8)
    static let barOpacity = 0.95

    static let sheen = LinearGradient(colors: [teal, sky], startPoint: .topLeading, endPoint: .bottomTrailing)

    // SwiftUI asks for these on its own drawing thread. Without @Sendable the
    // closure belongs to the main thread, and that stopped the app.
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

private extension EnvironmentValues {
    @Entry var ozenSolidBar = false
    @Entry var ozenBarSheen: LinearGradient? = nil
}

private struct GlassPreference: DynamicProperty {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.ozenSolidBar) private var solidBar

    var needsSolidBackground: Bool {
        solidBar || reduceTransparency || contrast == .increased
    }
}

private struct OzenGlassSurface<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let fallback: Material
    let sheen: LinearGradient?
    var preference = GlassPreference()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if preference.needsSolidBackground {
            content
                .background(Color(uiColor: .systemBackground), in: shape)
                .overlay {
                    shape.stroke(.primary, lineWidth: 1.5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        } else {
            material(content)
                .overlay {
                    if interactive {
                        shape.stroke(sheen ?? OzenPalette.sheen, lineWidth: 1)
                            .opacity(0.45)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        }
    }

    @ViewBuilder
    private func material(_ content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(interactive && !reduceMotion ? .regular.interactive() : .regular, in: shape)
        } else {
            content.background(fallback, in: shape)
        }
        #else
        content.background(fallback, in: shape)
        #endif
    }
}

private struct SecondaryGlassButtonStyle: ButtonStyle {
    let solid: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var enabled
    @Environment(\.ozenBarSheen) private var barSheen

    func makeBody(configuration: Configuration) -> some View {
        let pressed = enabled && configuration.isPressed
        let sheen = barSheen ?? OzenPalette.sheen
        let large = controlSize == .large
        let shape = RoundedRectangle(cornerRadius: large ? 22 : 18, style: .continuous)
        return configuration.label
            .padding(.horizontal, large ? 16 : 10)
            .padding(.vertical, large ? 12 : 6)
            .frame(minWidth: 44, minHeight: 44)
            .background {
                if solid {
                    shape.fill(Color.primary.opacity(pressed ? 0.16 : 0))
                } else {
                    shape.fill(sheen).opacity(pressed ? 0.2 : 0.06)
                }
            }
            .ozenGlass(in: shape, fallback: .thinMaterial)
            .overlay {
                shape.strokeBorder(sheen, lineWidth: 1)
                    .opacity(solid ? 0 : (pressed ? 0.9 : 0.24))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: pressed)
            .opacity(enabled ? 1 : 0.5)
            .contentShape(Rectangle())
    }
}

private struct OzenGlassButton: ViewModifier {
    let prominent: Bool
    var preference = GlassPreference()

    func body(content: Content) -> some View {
        if prominent {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *), !preference.needsSolidBackground {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.borderedProminent)
            }
            #else
            content.buttonStyle(.borderedProminent)
            #endif
        } else {
            content.buttonStyle(SecondaryGlassButtonStyle(solid: preference.needsSolidBackground))
        }
    }
}

private struct OzenGlassFlow: ViewModifier {
    let id: String
    let namespace: Namespace.ID
    var preference = GlassPreference()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !reduceMotion, !preference.needsSolidBackground {
            content.glassEffectID(id, in: namespace)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

extension View {
    func ozenGlass(in shape: some Shape, interactive: Bool = false, fallback: Material = .ultraThinMaterial, sheen: LinearGradient? = nil) -> some View {
        modifier(OzenGlassSurface(shape: shape, interactive: interactive, fallback: fallback, sheen: sheen))
    }

    func ozenGlassButton(prominent: Bool = false) -> some View {
        modifier(OzenGlassButton(prominent: prominent))
    }

    /// On iOS 26, glass that comes and goes inside an `OzenGlassGroup` flows
    /// out of the glass around it and back into it, rather than popping.
    func ozenGlassFlows(_ id: String, in namespace: Namespace.ID) -> some View {
        modifier(OzenGlassFlow(id: id, namespace: namespace))
    }

    @ViewBuilder
    func ozenGlassBar(tint: Color, solid: Bool, sheen: LinearGradient) -> some View {
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        if solid {
            background(tint, in: shape)
                .environment(\.ozenSolidBar, true)
                .overlay(shape.strokeBorder(.primary, lineWidth: 1.5).allowsHitTesting(false))
                .padding(.horizontal, 10)
        } else {
            background {
                shape.fill(tint.opacity(OzenPalette.barOpacity))
                    .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
            }
            .ozenGlass(in: shape, fallback: .thinMaterial)
            .overlay {
                shape.strokeBorder(sheen, lineWidth: 1)
                    .opacity(0.4)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .environment(\.ozenBarSheen, sheen)
            .padding(.horizontal, 10)
        }
    }
}

struct OzenGlassGroup<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder let content: Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}
