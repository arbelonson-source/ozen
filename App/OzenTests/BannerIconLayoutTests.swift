import Testing
import SwiftUI
import UIKit
@testable import Ozen
@testable import OzenKit

@Suite("Warning banners at the largest text sizes")
@MainActor
struct BannerIconLayoutTests {
    private let bannerWidth: CGFloat = 375 - 2 * 16
    private let padding: CGFloat = 16
    private let spacing: CGFloat = 12

    private func oneLineWidth(_ word: String, font: Font, at size: DynamicTypeSize) -> CGFloat {
        let text = Text(word).font(font).fixedSize().environment(\.dynamicTypeSize, size)
        return UIHostingController(rootView: text).sizeThatFits(in: CGSize(width: CGFloat.infinity, height: .infinity)).width
    }

    private func iconWidth(at size: DynamicTypeSize, category: UIContentSizeCategory) -> CGFloat {
        let points = UIFontMetrics(forTextStyle: .headline).scaledValue(for: 26, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
        let icon = Image(systemName: "bell.slash.fill").font(.system(size: points, weight: .semibold)).environment(\.dynamicTypeSize, size)
        return UIHostingController(rootView: icon).sizeThatFits(in: CGSize(width: CGFloat.infinity, height: .infinity)).width
    }

    private func titleRoom(at size: DynamicTypeSize, category: UIContentSizeCategory) -> CGFloat {
        let inside = bannerWidth - 2 * padding
        return BannerIconLayout.iconAbove(at: size) ? inside : inside - iconWidth(at: size, category: category) - spacing
    }

    @Test("on a 375-point phone, every word of the two red warnings' titles fits on its line in every app language, at every text size")
    func titlesKeepWholeWords() {
        let sizes: [(DynamicTypeSize, UIContentSizeCategory)] = [
            (.large, .large), (.xxxLarge, .extraExtraExtraLarge),
            (.accessibility1, .accessibilityMedium), (.accessibility3, .accessibilityExtraLarge),
            (.accessibility5, .accessibilityExtraExtraExtraLarge),
        ]
        for language in UILanguage.allCases {
            Localization.$override.withValue(language) {
                for title in [AwayAlertsNotice.title, StoppedCaptionsNotice.soundAlertsNotWorkingTitle] {
                    for (size, category) in sizes {
                        let room = titleRoom(at: size, category: category)
                        let font = BannerIconLayout.titleFont(title, room: room, at: size)
                        for word in BannerIconLayout.words(of: title) {
                            let width = oneLineWidth(word, font: font, at: size)
                            #expect(width <= room, "\(language) \(size): \"\(word)\" needs \(width) points, the title has \(room)")
                        }
                    }
                }
            }
        }
    }

    @Test("on a 375-point phone, every word of every sound's name fits on its line in every app language at the largest text sizes")
    func soundNamesKeepWholeWords() {
        for language in UILanguage.allCases {
            Localization.$override.withValue(language) {
                for name in SoundEventCatalog.events.map(\.name) {
                    for size in [DynamicTypeSize.accessibility3, .accessibility5] {
                        let room = bannerWidth - 2 * padding
                        let font = BannerIconLayout.titleFont(name, room: room, at: size, style: .sound)
                        for word in BannerIconLayout.words(of: name) {
                            let width = oneLineWidth(word, font: font, at: size)
                            #expect(width <= room, "\(language) \(size): \"\(word)\" needs \(width) points, the name has \(room)")
                        }
                    }
                }
            }
        }
    }

    @Test("a title whose every word fits keeps the usual headline font")
    func fittingTitleKeepsHeadline() {
        for language in UILanguage.allCases {
            Localization.$override.withValue(language) {
                for title in [AwayAlertsNotice.title, StoppedCaptionsNotice.soundAlertsNotWorkingTitle] {
                    #expect(BannerIconLayout.titleFont(title, room: titleRoom(at: .large, category: .large), at: .large) == .headline, "\(language): \(title)")
                }
            }
        }
        Localization.$override.withValue(.hebrew) {
            let room = titleRoom(at: .accessibility5, category: .accessibilityExtraExtraExtraLarge)
            #expect(BannerIconLayout.titleFont(AwayAlertsNotice.title, room: room, at: .accessibility5) == .headline)
        }
    }

    private func height<V: View>(_ view: V, at size: DynamicTypeSize, width: CGFloat? = nil) -> CGFloat {
        let host = UIHostingController(rootView: view.environment(\.dynamicTypeSize, size))
        return host.sizeThatFits(in: CGSize(width: width ?? bannerWidth, height: .infinity)).height
    }

    private func lineHeight(_ style: UIFont.TextStyle, category: UIContentSizeCategory) -> CGFloat {
        UIFont.preferredFont(forTextStyle: style, compatibleWith: UITraitCollection(preferredContentSizeCategory: category)).lineHeight
    }

    @Test("every caption-screen banner gives text and dismissal separate rows at the three largest sizes")
    func everyBannerStacksIconAboveWords() {
        let sizes: [(DynamicTypeSize, UIContentSizeCategory)] = [
            (.accessibility3, .accessibilityExtraLarge),
            (.accessibility4, .accessibilityExtraExtraLarge),
            (.accessibility5, .accessibilityExtraExtraExtraLarge),
        ]
        for (size, category) in sizes {
            let icon = 0.8 * UIFontMetrics(forTextStyle: .headline).scaledValue(for: 26, compatibleWith: UITraitCollection(preferredContentSizeCategory: category))
            let close = max(44, lineHeight(.body, category: category) - 1)
            let title = lineHeight(.headline, category: category)
            let note = lineHeight(.subheadline, category: category)
            let card = WarningCard(systemImage: "battery.25percent", title: "Hi", detail: "Ok", tint: .red, closeIdentifier: "close", onClose: {})
            #expect(height(card, at: size) >= icon + 8 + title + 24, "warning card \(size)")
            #expect(height(card, at: size) >= close + note + title + 24, "warning card \(size)")
            let mic = MicrophoneDropBanner(title: "Hi", detail: "Ok", onChooseMicrophone: {}, onDismiss: {})
            #expect(height(mic, at: size) >= icon + 8 + title + 24, "microphone banner \(size)")
            #expect(height(mic, at: size) >= close + note + title + 24, "microphone banner \(size)")
            let cut = ListeningCutBanner(text: "Ok", onDismiss: {})
            let cutTwo = ListeningCutBanner(text: "Ok\nOk", onDismiss: {})
            #expect(height(cutTwo, at: size) >= height(cut, at: size) + note - 1)
            #expect(height(cut, at: size) >= icon + 8 + note + 64, "listening cut banner \(size)")
            #expect(height(cut, at: size) >= close + note + 16, "listening cut banner \(size)")
            let again = RepeatNotHeardBanner(text: "Ok", onDismiss: {})
            let againTwo = RepeatNotHeardBanner(text: "Ok\nOk", onDismiss: {})
            #expect(height(againTwo, at: size) >= height(again, at: size) + note - 1)
            #expect(height(again, at: size) >= icon + 8 + note + 64, "repeat not heard banner \(size)")
            #expect(height(again, at: size) >= close + note + 16, "repeat not heard banner \(size)")
            let sound = SoundAlert(event: SoundEventCatalog.events[0], confidence: 1, timestamp: 0)
            let hit = KeywordHit(segmentID: UUID(), match: KeywordMatch(alertID: UUID(), phrase: "Dana", matchedText: "Dana", wordIndex: 0), timestamp: 0)
            let banners = [
                AnyView(KeywordHitPill(hit: hit, speakerName: nil, line: "Dana", languageCode: "en", onDismiss: {})),
                AnyView(HelperMessageButton(message: URL(fileURLWithPath: "/"))),
                AnyView(MicrophoneDropBanner(title: "Wrong input", detail: "Choose microphone", onChooseMicrophone: {}, onDismiss: {})),
                AnyView(AwaySoundBanner(heard: .init(alert: sound, at: 0), onDismiss: {})),
                AnyView(AwayAlertsBlockedBanner(reach: .off, claim: { false }, dismiss: {})),
                AnyView(SoundAlertsNotWorkingBanner(microphoneSilent: false, claim: { false })),
                AnyView(SoundAlertsNotWorkingBanner(microphoneSilent: true, claim: { false })),
                AnyView(InstallExpiryBanner(expiresAt: Date().addingTimeInterval(3600), now: Date(), onDismiss: {})),
                AnyView(HomeServerUpdateBanner(claim: { _ in false }, behindSettings: false, onDismiss: {})),
                AnyView(SavingTroubleBanner(title: "Save", detail: "Retry", onDismiss: {})),
                AnyView(BatteryBanner(notice: .init(id: 1, warning: .low(percent: 20)), onDismiss: {})),
                AnyView(BatteryBanner(notice: .init(id: 2, warning: .critical(percent: 5)), onDismiss: {}))
            ]
            for (index, banner) in banners.enumerated() {
                #expect(height(banner, at: size) >= 44, "Banner \(index) at \(size)")
            }
            let doorbell = SoundAlertBanner(alert: SoundAlert(event: SoundEventCatalog.events[0], confidence: 1, timestamp: 0), onDismiss: {})
            let all = banners + [AnyView(mic), AnyView(cut), AnyView(again), AnyView(doorbell)]
            for banner in all {
                let renderer = ImageRenderer(content: banner.environment(\.dynamicTypeSize, size).frame(width: bannerWidth))
                #expect((renderer.uiImage?.size.height ?? 0) >= 44)
            }
            #expect(height(doorbell, at: size, width: 2_000) >= 30 + 8 + lineHeight(.title3, category: category) + note + 24, "sound banner \(size)")
            #expect(height(doorbell, at: size, width: 2_000) >= close + lineHeight(.title3, category: category) + note + 24, "sound banner \(size)")
        }
    }

    @Test("the install-expiry warning is announced as its title, then its detail, in every app language")
    func installExpirySpokenText() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let expiresAt = now.addingTimeInterval(86_400)
        for language in UILanguage.allCases {
            Localization.$override.withValue(language) {
                let title = InstallExpiry.warningTitle(expiresAt: expiresAt, now: now, utcOffsetSeconds: TimeZone.current.secondsFromGMT(for: expiresAt))
                #expect(InstallExpiryBanner.spoken(expiresAt: expiresAt, now: now) == "\(title). \(InstallExpiry.warningDetail)", "\(language)")
            }
        }
    }
}
