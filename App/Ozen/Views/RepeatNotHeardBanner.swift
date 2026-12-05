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
                Image(systemName: "speaker.slash.fill")
                    .font(.system(size: iconSize, weight: .semibold))
                    .accessibilityHidden(true)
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
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityIdentifier("repeatNotHeardDismiss")
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .background(Color.orange.deepShade.opacity(BannerPalette.fillAlpha), in: RoundedRectangle(cornerRadius: 16))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("repeatNotHeardBanner")
    }
}
