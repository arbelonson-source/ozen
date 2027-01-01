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
            .background(OzenPalette.paper)
        .foregroundStyle(OzenPalette.danger)
        }
        .buttonStyle(OzenButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits([.isButton, .isHeader])
        .accessibilityHint(tr("פתיחת הגדרות הטלפון", "Open the phone’s settings"))
        .announcingEachChange(of: spoken)
        .onAppear { if claim() { Announcement.post(spoken) } }
        .accessibilityIdentifier("awayAlertsBlockedBanner")
    }
}
