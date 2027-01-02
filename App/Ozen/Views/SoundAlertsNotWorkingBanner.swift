import SwiftUI
import OzenKit

struct SoundAlertsNotWorkingBanner: View {
    @Environment(\.soundBannerRoom) private var room
    let microphoneSilent: Bool
    private var detail: String {
        microphoneSilent ? StoppedCaptionsNotice.soundAlertsMicrophoneSilentDetail : StoppedCaptionsNotice.soundAlertsNotWorkingDetail
    }
    let claim: () -> Bool
    @Environment(\.dynamicTypeSize) private var size

    private var spoken: String {
        "\(StoppedCaptionsNotice.soundAlertsNotWorkingTitle). \(detail)"
    }

    var heading: some View { Text(StoppedCaptionsNotice.soundAlertsNotWorkingTitle).font(.headline.bold()) }
    var explanation: some View { Text(detail).font(.subheadline) }

    var message: some View {
        VStack(alignment: .leading, spacing: 2) {
            heading.alarmHeader(topInset: 6)
            explanation
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(6)
    }

    var body: some View {
        HeightProposal(room: room) {
            ViewThatFits(in: .vertical) {
                ForEach(SoundScale.choices(at: size, minimum: .large, together: true), id: \.self) { scale in
                    message.dynamicTypeSize(scale.title)
                }
            }
        }
            .background(OzenPalette.paper)
            .foregroundStyle(OzenPalette.danger)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isHeader)
            .onAppear { if claim() { Announcement.post(spoken) } }
            .accessibilityIdentifier("soundAlertsNotWorkingBanner")
    }
}
