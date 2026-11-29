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
}
