import OzenKit
import SwiftUI

struct RepeatNotHeardBanner: View {
    let text: String
    let onDismiss: () -> Void
    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 26
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var iconLayout: AnyLayout {
        BannerIconLayout.layout(at: dynamicTypeSize)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            iconLayout {
                Text(text)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("repeatNotHeardText")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Text(tr("אישור", "OK"))
                    .font(.body.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(OzenButtonStyle())
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityIdentifier("repeatNotHeardDismiss")
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, BannerIconLayout.iconAbove(at: dynamicTypeSize) ? 16 : 4)
        .padding(.vertical, BannerIconLayout.iconAbove(at: dynamicTypeSize) ? iconSize * 0.4 : 0)
        .frame(maxWidth: .infinity)
        .background(OzenPalette.paper)
        .foregroundStyle(OzenPalette.amber)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("repeatNotHeardBanner")
    }
}
