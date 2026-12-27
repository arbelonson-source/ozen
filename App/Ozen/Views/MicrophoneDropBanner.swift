import SwiftUI
import OzenKit

struct MicrophoneDropBanner: View {
    let title: String
    let detail: String
    let onChooseMicrophone: () -> Void
    let onDismiss: () -> Void
    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 26
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var iconLayout: AnyLayout {
        BannerIconLayout.layout(at: dynamicTypeSize)
    }

    var body: some View {
        BannerFrame {
            Button(action: onChooseMicrophone) {
                iconLayout {
                    Image(systemName: "mic.slash.fill")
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
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint(tr("הקישו כדי לבחור מיקרופון", "Tap to choose a microphone"))
            .accessibilityIdentifier("microphoneDropBanner")
        } close: {
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.headline)
                    .opacity(BannerPalette.subtitleOpacity)
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.trailing, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("סגירה", "Close"))
            .accessibilityIdentifier("microphoneDropBannerClose")
        }
        .frame(maxWidth: .infinity)
        .background(Color.orange.deepShade.opacity(BannerPalette.fillAlpha), in: RoundedRectangle(cornerRadius: 16))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
    }
}
