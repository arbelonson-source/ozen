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
    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 26
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var iconLayout: AnyLayout {
        BannerIconLayout.layout(at: dynamicTypeSize)
    }

    var body: some View {
        BannerFrame {
            iconLayout {
                Image(systemName: systemImage)
                    .font(.system(size: iconSize, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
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
            .accessibilityIdentifier("\(closeIdentifier)Text")
        } close: {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.headline)
                    .opacity(BannerPalette.subtitleOpacity)
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.trailing, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("סגירה", "Close"))
            .accessibilityIdentifier(closeIdentifier)
        }
        .frame(maxWidth: .infinity)
        .background(tint, in: RoundedRectangle(cornerRadius: 16))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
    }
}
