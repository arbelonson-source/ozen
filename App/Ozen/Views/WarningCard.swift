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
    @Environment(\.colorSchemeContrast) private var contrast

    private var iconLayout: AnyLayout {
        BannerIconLayout.layout(at: dynamicTypeSize)
    }

    private var closeTitle: String { tr("סגירה", "Close") }

    var body: some View {
        BannerFrame {
            iconLayout {
                Image(systemName: systemImage)
                    .font(.system(size: iconSize, weight: .semibold))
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
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.headline)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .frame(width: 32, height: 32)
                    .background(.black.opacity(0.14), in: Circle())
                    .overlay {
                        Circle().strokeBorder(.white.opacity(contrast == .increased ? 1 : 0.55))
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.trailing, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(closeTitle)
            .accessibilityIdentifier(closeIdentifier)
        }
        .frame(maxWidth: .infinity)
        .background { warningBackground }
        .foregroundStyle(.white)
    }

    private var warningBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return shape.fill(Color(uiColor: .systemBackground))
            .overlay(shape.fill(tint))
            .overlay {
                if contrast == .increased {
                    shape.fill(.black.opacity(0.2))
                        .overlay(shape.strokeBorder(Color.primary, lineWidth: 2))
                }
            }
            .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
    }
}
