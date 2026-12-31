import SwiftUI
import UIKit
import OzenKit

enum OzenPalette {
    static let ink = Color.primary
    static let paper = Color(uiColor: .systemBackground)
    static let grey = Color(uiColor: .secondarySystemBackground)
    static let secondary = Color(uiColor: UIColor { @Sendable traits in
        UIColor(white: traits.userInterfaceStyle == .dark ? 0.74 : 0.32, alpha: 1)
    })
    static let danger = Color(uiColor: UIColor { @Sendable traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.66, blue: 0.66, alpha: 1)
            : UIColor(red: 0.58, green: 0, blue: 0, alpha: 1)
    })
    static let amber = Color(uiColor: UIColor { @Sendable traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1, green: 0.8, blue: 0.45, alpha: 1)
            : UIColor(red: 0.48, green: 0.27, blue: 0, alpha: 1)
    })
    static let teal = ink
    static let sky = ink
    static let tealFill = Color.black
    static let skyFill = Color.black
    static let oceanSky = Color.white
    static let barOpacity = 1.0
    static let sheen = LinearGradient(colors: [ink, ink], startPoint: .top, endPoint: .bottom)
}

extension EnvironmentValues {
    @Entry var ozenDisplay = DisplayPreferences.default
}

struct OzenButtonStyle: ButtonStyle {
    enum Kind { case word, main, grey, primaryAction }
    var kind: Kind = .word
    var wide = false
    var height: CGFloat = 44
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.ozenDisplay) private var preference

    func makeBody(configuration: Configuration) -> some View {
        let strong = preference.usesHighContrastButtons(system: contrast == .increased)
        let word = kind == .word
        let filled = kind == .main || (kind == .primaryAction && strong)
        let ink = configuration.role == .destructive ? OzenPalette.danger : OzenPalette.ink
        let shape = RoundedRectangle(cornerRadius: 12)
        return configuration.label
            .labelStyle(.titleOnly)
            .font(word ? .body : .title3)
            .fontWeight(strong ? .bold : (word ? .regular : .semibold))
            .foregroundStyle(filled ? OzenPalette.paper : ink)
            .padding(.horizontal, word ? 2 : 10)
            .frame(minWidth: 44, maxWidth: wide ? .infinity : nil, minHeight: height)
            .background(filled ? ink : (word || strong ? Color.clear : OzenPalette.grey), in: shape)
            .overlay {
                if strong && !filled {
                    shape.strokeBorder(ink, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.42)
    }
}

extension View {
    func ozenGlassButton(prominent: Bool = false) -> some View {
        buttonStyle(OzenButtonStyle(kind: prominent ? .main : .grey, height: 56))
    }

    func ozenGlass(in shape: some Shape, interactive: Bool = false, fallback: Material = .ultraThinMaterial, sheen: LinearGradient? = nil) -> some View {
        background(OzenPalette.paper)
    }

    func ozenGlassFlows(_ id: String, in namespace: Namespace.ID) -> some View { self }

    func ozenGlassBar(tint: Color, solid: Bool, sheen: LinearGradient) -> some View {
        background(tint)
    }
}

struct OzenGlassGroup<Content: View>: View {
    var spacing: CGFloat? = nil
    @ViewBuilder let content: Content
    var body: some View { content }
}
