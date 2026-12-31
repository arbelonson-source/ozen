import SwiftUI
import OzenKit

struct WarningCard: View {
    let systemImage: String
    let title: String
    let detail: String
    let tint: Color
    var spoken: String?
    let closeIdentifier: String
    let onClose: () -> Void
    private var closeTitle: String { tr("סגירה", "Close") }

    var body: some View {
        BannerFrame {
            Group {
                VStack(alignment: .leading, spacing: 4) {
                    BannerTitle(title)
                    Text(detail)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(BannerPalette.subtitleOpacity)
                }
                .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken ?? "\(title). \(detail)")
            .accessibilityAddTraits(.isHeader)
            .accessibilityAction(named: closeTitle) { onClose() }
            .accessibilityIdentifier("\(closeIdentifier)Text")
        } close: {
            Button(closeTitle, action: onClose)
                .buttonStyle(OzenButtonStyle())
            .accessibilityLabel(closeTitle)
            .accessibilityIdentifier(closeIdentifier)
        }
        .frame(maxWidth: .infinity)
        .background(OzenPalette.paper)
        .foregroundStyle(OzenPalette.amber)
    }
}
