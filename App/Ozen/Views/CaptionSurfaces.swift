import OzenKit
import SwiftUI

struct CaptionToolSurface: ViewModifier {
    let theme: CaptionTheme
    let solid: Bool

    func body(content: Content) -> some View {
        content
            .background(Color(rgb: theme.bar.raised), in: Capsule())
            .overlay {
                if solid {
                    Capsule().strokeBorder(theme.chrome, lineWidth: 1.5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }
}

extension View {
    func captionCard(_ theme: CaptionTheme) -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(theme.chrome.opacity(theme.cardFill), in: .rect(cornerRadius: 22, style: .continuous))
    }
}

struct HistorySheet: View {
    let viewModel: LiveCaptionViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HistoryView(viewModel: viewModel)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("סגירה", "Close")) { dismiss() }
                            .keyboardShortcut(.cancelAction)
                    }
                }
        }
    }
}
