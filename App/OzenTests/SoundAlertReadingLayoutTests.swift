import OzenKit
import SwiftUI
import Testing
import UIKit
@testable import Ozen

@Suite("Reading the sound alert at large sizes")
@MainActor
struct SoundAlertReadingLayoutTests {
    private let width: CGFloat = 320 - 2 * 16

    private func banner(_ name: String, direction: LayoutDirection) -> CGSize {
        let event = SoundEvent(identifier: "dog", name: name, importance: .medium, systemImage: "dog.fill")
        let alert = SoundAlert(event: event, confidence: 1, timestamp: 0)
        let view = SoundAlertBanner(alert: alert, onDismiss: {})
            .environment(\.dynamicTypeSize, .accessibility5)
            .environment(\.layoutDirection, direction)
        return UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: .infinity))
    }

    @Test("The sound icon and close glyph leave room for the whole name at the largest text size")
    func fullWidthForTheName() {
        for (language, direction, first, second) in [
            (UILanguage.english, LayoutDirection.leftToRight, "Dog", "bark"),
            (.hebrew, .rightToLeft, "כלב", "נובח"),
        ] {
            Localization.$override.withValue(language) {
                let short = banner(first, direction: direction)
                let whole = banner(first + " " + second, direction: direction)
                let wrapped = banner(first + "\n" + second, direction: direction)
                #expect(abs(whole.width - width) <= 0.5)
                #expect(abs(whole.height - short.height) < 3, "\(language) first word \(short), whole name \(whole)")
                #expect(wrapped.height >= whole.height + 32)
            }
        }
    }

    @Test("A past sound fits above the scroll fade even on the short side of a small phone", arguments: UILanguage.allCases)
    func pastSounds(_ language: UILanguage) {
        Localization.$override.withValue(language) {
            for event in SoundEventCatalog.events {
                let alert = SoundAlert(event: event, confidence: 1, timestamp: 0)
                let view = SoundAlertBanner(alert: alert, heardAt: "11:59 PM", onDismiss: {})
                    .environment(\.dynamicTypeSize, .accessibility5)
                let host = UIHostingController(rootView: view)
                for (available, height) in [(width, CGFloat(568)), (CGFloat(536), CGFloat(320))] {
                    let size = host.sizeThatFits(in: CGSize(width: available, height: .infinity))
                    #expect(size.width <= available + 1)
                    #expect(size.height + 8 + 28 + 44 <= height, "\(language) \(event.name) \(size)")
                }
            }
        }
    }
}

extension SoundAlertReadingLayoutTests {
    @Test("The first sound or warning stays whole above a full caption on the smallest phone", arguments: [UILanguage.hebrew, .german, .english])
    func stackedSounds(_ language: UILanguage) throws {
        try Localization.$override.withValue(language) {
            let smoke = try #require(SoundEventCatalog.event(for: "smoke_detector"))
            let gas = try #require(SoundEventCatalog.event(for: "carbon_monoxide_alarm"))
            let current = SoundAlert(event: smoke, confidence: 1, timestamp: 0)
            let past = SoundAlert(event: gas, confidence: 1, timestamp: 0)
            let second = SoundAlertBanner(alert: past, heardAt: "11:59 PM", onDismiss: {})
            for sideways in [true, false] {
                for largest in [true, false] {
                    let font: CGFloat = largest ? 64 : 30
                    let screen: CGFloat = sideways ? 375 : 647
                    let bar: CGFloat = sideways ? 106 : (largest ? 263 : 192)
                    let width: CGFloat = sideways ? 667 : 375
                    let type: DynamicTypeSize = largest ? .accessibility5 : .large
                    @MainActor func height<V: View>(_ view: V) -> CGFloat {
                        let root = view.environment(\.dynamicTypeSize, type)
                            .environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
                        return UIHostingController(rootView: root).sizeThatFits(in: CGSize(width: width, height: .infinity)).height
                    }
                    @MainActor func check<V: View>(_ first: V, pastFirst: Bool) {
                        let bottom = height(first) + 8
                        let total = height(VStack(spacing: 8) { first; second }.padding(.top, 8).padding(.bottom, 4))
                        let shown = BannerStrip.height(banners: total, screen: screen, controlBar: bar, fontSize: font,
                                                       firstPastSoundBottom: pastFirst ? bottom : nil)
                        #expect(bottom <= shown + 0.5, "\(language) \(type) \(width) first \(bottom), strip \(shown)")
                        #expect(screen - shown - bar >= 24 + font * 1.6 - 0.01)
                        if !pastFirst {
                            #expect(shown == BannerStrip.height(banners: total, screen: screen, controlBar: bar, fontSize: font))
                        }
                    }
                    check(SoundAlertBanner(alert: current, onDismiss: {}).dynamicTypeSize(...DynamicTypeSize.large), pastFirst: false)
                    check(SoundAlertsNotWorkingBanner(compact: true, microphoneSilent: false, claim: { false })
                        .padding(.horizontal, 16), pastFirst: false)
                    check(SoundAlertBanner(alert: current, heardAt: "11:58 PM", onDismiss: {}), pastFirst: true)
                }
            }
        }
    }
}
