import OzenKit
import SwiftUI
import UIKit

struct CallEndedCard: View {
    let ended: CallsModel.Ended
    let newLink: CallsModel.NewLink
    let link: URL?
    /// Now that nobody is on the line, the way to let the next caller hear.
    var offersMicrophone = false
    let onNewLink: () -> Void
    let onClose: () -> Void
    /// One line, where somebody is typing and there is no height for more.
    var isSlim = false
    @Environment(\.screenIsLow) private var screenIsLow
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var iconSize: CGFloat = 24

    private static var announced: String?
    private var missed: Bool { ended.ending == .missed }

    private var title: String {
        guard let seconds = ended.seconds else { return ended.ending.title }
        return "\(ended.ending.title) · \u{2066}\(CallPresentation.duration(seconds))\u{2069}"
    }

    private var detail: String {
        ended.ending.detail ?? "\(CallPresentation.who(ended.call)) · \(CallsModel.clock(ended.at))"
    }

    private var tint: Color {
        switch ended.ending {
        case .missed, .lineLost, .phoneCall, .captionsStopped: Color.orange.deepShade
        case .callerLeft, .hungUp, .declined, .answeredElsewhere: Color.secondary.deepShade
        }
    }

    var body: some View {
        Group { if isSlim { slim } else { card } }
            .onAppear {
                // Also over another screen, under which the captions show it too.
                guard Self.announced != ended.id else { return }
                Self.announced = ended.id
                Announcement.post("\(title). \(detail)")
            }
    }

    private var slim: some View {
        HStack(spacing: 10) {
            // All of it, or only that the call is over: never in tiny letters.
            ViewThatFits(in: .horizontal) {
                Text("\(ended.ending.title). \(detail)")
                Text(ended.ending.title)
            }
            .font(.headline)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(ended.ending.title). \(detail)")
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("callEndedText")
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.headline)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tr("סגירה", "Close"))
            .accessibilityIdentifier("callEndedClose")
        }
        .padding(.leading, 16)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .foregroundStyle(.white)
        .background(tint, in: Capsule())
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("callEndedCard")
    }

    private var card: some View {
        let layout = BannerIconLayout.layout(at: dynamicTypeSize)
        return VStack(alignment: .leading, spacing: 0) {
            BannerFrame {
                layout {
                    Image(systemName: missed ? "phone.arrow.down.left" : "phone.down.fill")
                        .font(.system(size: min(iconSize, 40), weight: .semibold))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        BannerTitle(title)
                        Text(detail)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(title). \(detail)")
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("callEndedText")
            } close: {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.headline)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        .frame(minWidth: 44, minHeight: 44)
                        .padding(.trailing, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("סגירה", "Close"))
                .accessibilityIdentifier("callEndedClose")
            }
            if offersMicrophone {
                VStack(alignment: .leading, spacing: 10) {
                    Text(CallText.microphoneRefused)
                        .font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    } label: {
                        CallButtonLabel(title: tr("פתיחת הגדרות הטלפון", "Open the phone’s settings"), systemImage: "mic.fill", wraps: true)
                    }
                    .buttonStyle(CallButtonStyle(fill: .white, words: tint, edge: .clear))
                    .accessibilityIdentifier("callEndedOpensSettings")
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
            if ended.ending == .declined, ended.call.source == .link {
                newLinkOffer
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .dynamicTypeSize(...(screenIsLow ? DynamicTypeSize.xxxLarge : .accessibility3))
        .frame(maxWidth: 720)
        .foregroundStyle(.white)
        .background(tint, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("callEndedCard")
    }

    @ViewBuilder
    private var newLinkOffer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(offerText)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .announcingEachChange(of: newLink == .idle ? nil : offerText)
            if newLink == .ready, let link {
                ShareLink(item: CallText.shareMessage(link.absoluteString)) {
                    CallButtonLabel(title: CallText.shareLink, systemImage: "square.and.arrow.up", wraps: true)
                }
                .buttonStyle(CallButtonStyle(fill: .white, words: tint, edge: .clear))
                .accessibilityIdentifier("callEndedShareLink")
            } else {
                Button(action: onNewLink) {
                    CallButtonLabel(title: CallText.newLink, systemImage: "arrow.triangle.2.circlepath", wraps: true)
                }
                .buttonStyle(CallButtonStyle(fill: .white, words: tint, edge: .clear))
                .disabled(newLink == .making)
                .opacity(newLink == .making ? 0.6 : 1)
                .accessibilityIdentifier("callEndedNewLink")
            }
        }
    }

    private var offerText: String {
        switch newLink {
        case .idle: CallText.newLinkOffer
        case .making: CallText.makingNewLink
        case .ready: CallText.newLinkReady
        case .unconfirmed: CallText.newLinkUnconfirmed
        }
    }
}
