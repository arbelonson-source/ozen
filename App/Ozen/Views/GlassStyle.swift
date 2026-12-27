import SwiftUI

#if compiler(>=6.2)
extension View {
    @ViewBuilder
    func ozenGlass(in shape: some Shape, interactive: Bool = false, fallback: Material = .ultraThinMaterial) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            background(fallback, in: shape)
        }
    }

    @ViewBuilder
    func ozenGlassButton(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                buttonStyle(.glass)
            }
        } else if prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }
}
#else
extension View {
    func ozenGlass(in shape: some Shape, interactive: Bool = false, fallback: Material = .ultraThinMaterial) -> some View {
        background(fallback, in: shape)
    }

    @ViewBuilder
    func ozenGlassButton(prominent: Bool = false) -> some View {
        if prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }
}
#endif

extension View {
    @ViewBuilder
    func ozenGlassBar(tint: Color, solid: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        if solid {
            background(tint, in: shape)
                .overlay(shape.strokeBorder(.primary).allowsHitTesting(false))
                .padding(.horizontal, 10)
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                background(tint.opacity(0.7), in: shape)
                    .glassEffect(.regular, in: shape)
                    .padding(.horizontal, 10)
            } else {
                background(tint.opacity(0.7)).background(.ultraThinMaterial)
            }
            #else
            background(tint.opacity(0.7)).background(.ultraThinMaterial)
            #endif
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
