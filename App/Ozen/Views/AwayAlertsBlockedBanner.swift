import SwiftUI
import OzenKit

struct AwayAlertsBlockedBanner: View {
    let reach: NotificationReach
    let claim: () -> Bool
    @Environment(\.openURL) private var openURL
    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 26
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var iconLayout: AnyLayout {
        BannerIconLayout.layout(at: dynamicTypeSize)
    }

    private var spoken: String {
        "\(AwayAlertsNotice.title(for: reach)). \(AwayAlertsNotice.detail(for: reach))"
    }

    var body: some View {
        Button {
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                openURL(url)
            }
        } label: {
            iconLayout {
                Image(systemName: "bell.slash.fill")
                    .font(.system(size: iconSize, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
                    BannerTitle(AwayAlertsNotice.title(for: reach))
                    Text(AwayAlertsNotice.detail(for: reach))
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                        .opacity(BannerPalette.subtitleOpacity)
                }
                .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(Color.red.deepShade.opacity(BannerPalette.fillAlpha), in: RoundedRectangle(cornerRadius: 16))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits([.isButton, .isHeader])
        .accessibilityHint(tr("פתיחת הגדרות הטלפון", "Open the phone’s settings"))
        .announcingEachChange(of: spoken)
        .onAppear { if claim() { Announcement.post(spoken) } }
        .accessibilityIdentifier("awayAlertsBlockedBanner")
    }
}
