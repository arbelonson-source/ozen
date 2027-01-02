import SwiftUI
import UIKit
import OzenKit

func spokenButton(_ text: String, _ description: String) -> String {
    description.localizedCaseInsensitiveContains(text) ? description : text + ", " + description
}

enum OzenPalette {
    static let alarm = Color(red: 0.66, green: 0, blue: 0)
    static let ink = Color.primary
    static let paper = Color(uiColor: .systemBackground)
    static let grey = Color(uiColor: UIColor { @Sendable traits in
        UIColor(white: traits.userInterfaceStyle == .dark ? 0.24 : 0.86, alpha: 1)
    })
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
    static let barOpacity = 1.0
}

extension EnvironmentValues {
    @Entry var ozenDisplay = DisplayPreferences.default
}

struct BarFit: Equatable {
    let index: Int
    let center: CGFloat
    let step: DynamicTypeSize

    static func limits(_ fits: [Self]) -> [Int: DynamicTypeSize] {
        var result: [Int: DynamicTypeSize] = [:]
        for fit in fits {
            let row = fits.filter { abs($0.center - fit.center) < 20 }
            let common = row.map(\.step).sorted().dropFirst().first ?? fit.step
            result[fit.index] = min(fit.step, common)
        }
        return result
    }
}

struct BarFitKey: PreferenceKey {
    static let defaultValue: [BarFit] = []
    static func reduce(value: inout [BarFit], nextValue: () -> [BarFit]) {
        value += nextValue()
    }
}

extension EnvironmentValues {
    @Entry var barIndex = 0
    @Entry var barLimits: [Int: DynamicTypeSize] = [:]
}

struct CaptionBarWords<Label: View>: View {
    let label: Label
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.barIndex) private var index
    @Environment(\.barLimits) private var limits

    private func measured(_ step: DynamicTypeSize) -> some View {
        GeometryReader { proxy in
            Color.clear.preference(key: BarFitKey.self, value: [
                BarFit(index: index, center: proxy.frame(in: .named("captionBar")).midY, step: step)
            ])
        }
    }

    var body: some View {
        // Measure independently so the row can grow again when the window widens.
        ViewThatFits {
            ForEach(DynamicTypeSize.allCases.reversed().filter { $0 <= size && $0 >= min(size, .large) }, id: \.self) { step in
                label.font(.body).dynamicTypeSize(step).fixedSize().hidden()
                    .background { measured(step) }
                    .overlay {
                        label.font(.body).dynamicTypeSize(min(step, limits[index] ?? step)).fixedSize()
                    }
            }
            // Count a word that needed the compact fallback as the row's exception.
            label.font(.system(size: 15)).fixedSize().background { measured(.small) }
            label.font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                .background { measured(.xSmall) }
        }
    }
}

struct OzenButtonStyle: ButtonStyle {
    enum Kind { case word, row, bar, main, grey, primaryAction, toolbar, uncertainty }
    var barGuide: DynamicTypeSize?
    var kind: Kind = .word
    var labelColor: Color?
    var wide = false
    var height: CGFloat = 44
    var frameInset: CGFloat = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.ozenDisplay) private var preference

    func normalBackground(in scheme: ColorScheme) -> Color {
        switch kind {
        case .primaryAction: scheme == .light ? Color(uiColor: .secondarySystemBackground) : OzenPalette.grey
        case .grey: OzenPalette.grey
        case .main: OzenPalette.ink
        case .bar, .row, .word, .toolbar, .uncertainty: .clear
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let strong = preference.usesHighContrastButtons(system: contrast == .increased)
        let row = kind == .row
        let word = row || kind == .word || kind == .toolbar || kind == .uncertainty
        let filled = kind == .main || (kind == .primaryAction && strong)
        let ink = labelColor ?? (configuration.role == .destructive ? OzenPalette.danger : (kind == .uncertainty && !strong ? OzenPalette.secondary : OzenPalette.ink))
        let shape = RoundedRectangle(cornerRadius: 12)
        return Group {
            if kind == .bar {
                let words = ViewThatFits(in: .horizontal) {
                    configuration.label.font(.body).fixedSize()
                    configuration.label.font(.system(size: 15)).fixedSize()
                    configuration.label.font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                }
                if let barGuide {
                    // Keep the original column measurements and touch areas.
                    words.dynamicTypeSize(...barGuide).hidden()
                        .frame(maxWidth: .infinity, minHeight: height - (strong ? 16 : 0))
                        .overlay { CaptionBarWords(label: configuration.label) }
                } else {
                    words
                }
            } else {
                configuration.label
            }
        }
            .labelStyle(.titleOnly)
            .font(kind == .toolbar ? .subheadline : (word ? .body : .title3))
            .fontWeight(strong ? .bold : (word ? nil : .semibold))
            .foregroundStyle(filled ? OzenPalette.paper : ink)
            .padding(.horizontal, row ? 0 : strong ? 12 : (word ? 2 : 10))
            .padding(.vertical, strong && !row ? 8 : 0)
            .frame(minWidth: 44, maxWidth: wide || row ? .infinity : nil, minHeight: height, alignment: row ? .leading : .center)
            .background(filled ? ink : (strong ? .clear : normalBackground(in: scheme)), in: shape)
            .overlay {
                if strong && !row && !filled {
                    shape.strokeBorder(ink, lineWidth: 2).padding(.vertical, frameInset).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.42)
    }
}

// List separators and accessories already show the row's bounds.
private struct OzenRowLabel: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.ozenDisplay) private var display

    func body(content: Content) -> some View {
        content.fontWeight(display.usesHighContrastButtons(system: contrast == .increased) ? .bold : nil)
    }
}

extension View {
    func ozenRows() -> some View {
        buttonStyle(OzenButtonStyle(kind: .row))
    }

    func ozenRowLabel() -> some View {
        modifier(OzenRowLabel())
    }

    func ozenGlassButton(prominent: Bool = false) -> some View {
        buttonStyle(OzenButtonStyle(kind: prominent ? .main : .grey, height: 56))
    }
}
