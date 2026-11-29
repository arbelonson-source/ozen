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

    private func oneLineWidth(_ word: String, at size: DynamicTypeSize) -> CGFloat {
        let text = Text(word).font(.headline).fixedSize().environment(\.dynamicTypeSize, size)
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

    @Test("on a 375-point phone, every word of the two red warnings' titles fits on its line in Hebrew, Arabic and English, at every text size")
    func titlesKeepWholeWords() {
        let sizes: [(DynamicTypeSize, UIContentSizeCategory)] = [
            (.large, .large), (.xxxLarge, .extraExtraExtraLarge),
            (.accessibility1, .accessibilityMedium), (.accessibility3, .accessibilityExtraLarge),
            (.accessibility5, .accessibilityExtraExtraExtraLarge),
        ]
        for language in [UILanguage.hebrew, .arabic, .english] {
            Localization.$override.withValue(language) {
                for title in [AwayAlertsNotice.title, StoppedCaptionsNotice.soundAlertsNotWorkingTitle] {
                    for (size, category) in sizes {
                        let room = titleRoom(at: size, category: category)
                        for word in title.split(separator: " ") {
                            let width = oneLineWidth(String(word), at: size)
                            #expect(width <= room, "\(language) \(size): \"\(word)\" needs \(width) points, the title has \(room)")
                        }
                    }
                }
            }
        }
    }
}
