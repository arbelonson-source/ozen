import SwiftUI
import OzenKit

struct AwayAlertsBlockedBanner: View {
    let reach: NotificationReach
    let claim: () -> Bool
    let dismiss: () -> Void
    @Environment(\.openURL) private var openURL

    static func title(_ reach: NotificationReach) -> String {
        switch reach {
        case .off, .notAsked: AwayAlertsNotice.title
        default: tr("בדקו את ההתראות", "Check notifications")
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    openURL(url)
                }
            } label: {
                Text(Self.title(reach))
                    .font(.subheadline)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityHint(tr("פתיחת הגדרות הטלפון", "Open the phone’s settings"))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("awayAlertsBlockedBanner")
            Button(action: dismiss) {
                Text(tr("סגירה", "Close"))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(tr("סגירה", "Close"))
        }
        .buttonStyle(OzenButtonStyle(kind: .grey, labelColor: OzenPalette.amber))
        .onAppear { if claim() { Announcement.post(AwayAlertsNotice.detail(for: reach)) } }
    }
}
