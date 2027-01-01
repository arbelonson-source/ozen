import SwiftUI
import OzenKit

struct SoundAlertsNotWorkingBanner: View {
    let microphoneSilent: Bool
    private var detail: String {
        microphoneSilent ? StoppedCaptionsNotice.soundAlertsMicrophoneSilentDetail : StoppedCaptionsNotice.soundAlertsNotWorkingDetail
    }
    let claim: () -> Bool
    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 26
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var iconLayout: AnyLayout {
        BannerIconLayout.layout(at: dynamicTypeSize)
    }

    private var spoken: String {
        "\(StoppedCaptionsNotice.soundAlertsNotWorkingTitle). \(detail)"
    }

    var body: some View {
        iconLayout {
            VStack(alignment: .leading, spacing: 2) {
                BannerTitle(StoppedCaptionsNotice.soundAlertsNotWorkingTitle)
                Text(detail)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .opacity(BannerPalette.subtitleOpacity)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(OzenPalette.paper)
        .foregroundStyle(OzenPalette.danger)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isHeader)
        .onAppear { if claim() { Announcement.post(spoken) } }
        .accessibilityIdentifier("soundAlertsNotWorkingBanner")
    }
}
