import SwiftUI
import OzenKit

struct HomeServerUpdateBanner: View {
    let claim: (Bool) -> Bool
    let behindSettings: Bool
    let onDismiss: () -> Void
    @Environment(\.openURL) private var openURL
    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 26
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var iconLayout: AnyLayout {
        BannerIconLayout.layout(at: dynamicTypeSize)
    }

    var body: some View {
        BannerFrame {
            Button {
                openURL(HomeServerUpdateNotice.helpURL)
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    iconLayout {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: iconSize, weight: .semibold))
                        BannerTitle(HomeServerUpdateNotice.title())
                    }
                    Text(HomeServerUpdateNotice.detail())
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(BannerPalette.subtitleOpacity)
                    Text(HomeServerUpdateNotice.helpButton())
                        .font(.subheadline.weight(.semibold))
                        .underline()
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(HomeServerUpdateNotice.spoken())
            .accessibilityAddTraits([.isButton, .isHeader])
            .accessibilityHint(HomeServerUpdateNotice.helpButton())
            .accessibilityIdentifier("homeServerUpdateBanner")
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
            .accessibilityIdentifier("homeServerUpdateBannerClose")
        }
        .frame(maxWidth: .infinity)
        .background(Color.orange.deepShade.opacity(BannerPalette.fillAlpha), in: RoundedRectangle(cornerRadius: 16))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
        .onChange(of: behindSettings, initial: true) { _, behind in
            if claim(behind) { Announcement.post(HomeServerUpdateNotice.spoken()) }
        }
    }
}
