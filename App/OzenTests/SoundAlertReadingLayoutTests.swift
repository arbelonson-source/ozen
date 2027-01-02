import os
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
                for (available, height) in [(width, CGFloat(568)), (CGFloat(536), CGFloat(320))] {
                    let host = UIHostingController(rootView: view.environment(\.soundBannerRoom, height - 80))
                    let size = host.sizeThatFits(in: CGSize(width: available, height: .infinity))
                    #expect(size.width <= available + 1)
                    #expect(size.height + 8 + 28 + 44 <= height, "\(language) \(event.name) \(size)")
                }
            }
        }
    }
}

extension SoundAlertReadingLayoutTests {
    @Test("The first sound or warning stays whole above a full caption on the smallest phone", arguments: UILanguage.allCases)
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
                            .environment(\.soundBannerRoom, screen - bar - 24 - font * 1.6 - 16)
                            .environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
                        return UIHostingController(rootView: root).sizeThatFits(in: CGSize(width: width, height: .infinity)).height
                    }
                    @MainActor func check<V: View>(_ first: V, pastFirst: Bool, danger: Bool = false) {
                        let bottom = height(first) + 8
                        let total = height(VStack(spacing: 8) { first; second }.padding(.top, 8).padding(.bottom, 4))
                        let shown = BannerStrip.height(banners: total, screen: screen, controlBar: bar, fontSize: font,
                                                       firstPastSoundBottom: pastFirst ? bottom : nil,
                                                       currentAlarmBottom: pastFirst ? nil : bottom)
                        #expect(bottom <= shown + 0.5, "\(language) \(type) \(width) first \(bottom), strip \(shown)")
                        #expect(screen - shown - bar >= 24 + font * 1.6 - 0.01)
                        if !pastFirst && !danger {
                            #expect(shown >= BannerStrip.height(banners: total, screen: screen, controlBar: bar, fontSize: font))
                        }
                    }
                    let live = SoundAlertBanner(alert: current, onDismiss: {})
                    let liveHeight = height(live.stackedName.padding(.horizontal, 16))
                    let below = SoundAlertBanner(alert: current, heardAt: "11:59 PM", onDismiss: {})
                    let pastHeight = height(below.stackedName.padding(.horizontal, 16))
                    #expect(liveHeight >= pastHeight, "\(language) \(type) live \(liveHeight), past \(pastHeight)")
                    if largest {
                        #expect(liveHeight == pastHeight)
                        let minimum = height(Text(smoke.name).font(.title2.bold()).dynamicTypeSize(.accessibility2).padding(.horizontal, 16))
                        #expect(liveHeight >= minimum)
                    }
                    check(live, pastFirst: false, danger: true)
                    check(SoundAlertBanner(alert: past, onDismiss: {}), pastFirst: false, danger: true)
                    check(SoundAlertsNotWorkingBanner(microphoneSilent: false, claim: { false })
                        .padding(.horizontal, 16), pastFirst: false)
                    check(SoundAlertBanner(alert: current, heardAt: "11:58 PM", onDismiss: {}), pastFirst: true)
                }
            }
        }
    }
}

extension SoundAlertReadingLayoutTests {
    @Test(arguments: [UILanguage.english, .hebrew, .german, .russian])
    func scalableAlerts(_ language: UILanguage) throws {
        try Localization.$override.withValue(language) {
            let event = try #require(SoundEventCatalog.event(for: "smoke_detector"))
            let alert = SoundAlert(event: event, confidence: 1, timestamp: 0)
            let bang = try #require(SoundEventCatalog.event(for: "gunshot_gunfire"))
            let uncertain = SoundAlert(event: bang, confidence: 0.75, timestamp: 0)
            let past = SoundAlertBanner(alert: alert, heardAt: "11:59", onDismiss: {})
            let live = SoundAlertBanner(alert: alert, onDismiss: {})
            let warning = SoundAlertsNotWorkingBanner(microphoneSilent: false, claim: { false })
            for (w, h) in [(375, 647), (430, 875), (1024, 1320)] {
                for side in [false, true] {
                    let width = CGFloat(side ? h : w)
                    let screen = CGFloat(side ? w : h)
                    @MainActor func height<V: View>(_ v: V, _ size: DynamicTypeSize, room: CGFloat = .infinity) -> CGFloat {
                        let root = v.environment(\.dynamicTypeSize, size).environment(\.soundBannerRoom, room)
                            .environment(\.layoutDirection, language.isRightToLeft ? .rightToLeft : .leftToRight)
                        return UIHostingController(rootView: root).sizeThatFits(in: CGSize(width: width, height: .infinity)).height
                    }
                    for view in [AnyView(warning), AnyView(past), AnyView(live)] {
                        #expect(height(view, .accessibility5) > height(view, .large))
                    }
                    for type in [DynamicTypeSize.large, .accessibility5] {
                        let bar: CGFloat = side ? 106 : (type == .large ? 192 : 263)
                        let font: CGFloat = type == .large ? 30 : 64
                        let room = BannerStrip.maximum(screen: screen, controlBar: bar, fontSize: font) - 16
                        @MainActor func stack<V: View>(_ first: V, pastFirst: Bool) {
                            let firstHeight = height(first, type, room: room)
                            for count in 0...2 {
                                let banners = VStack(spacing: 8) {
                                    first
                                    ForEach(0..<count, id: \.self) { _ in past }
                                }.padding(.top, 8).padding(.bottom, 4)
                                let total = height(banners, type, room: room)
                                let shown = BannerStrip.height(banners: total, screen: screen, controlBar: bar, fontSize: font,
                                    firstPastSoundBottom: pastFirst ? firstHeight + 8 : nil,
                                    currentAlarmBottom: pastFirst ? nil : firstHeight + 8)
                                #expect(shown >= firstHeight + 8 - 0.5)
                                #expect(screen - bar - shown >= 24 + font * 1.6 - 0.01)
                                if total > room + 17 { #expect(BannerStrip.isCutOff(banners: total, shown: shown)) }
                            }
                        }
                        @MainActor func checkText<V: View>(_ v: V, chosen: DynamicTypeSize, constrained: Bool) {
                            let measured = height(v, chosen)
                            if !constrained { #expect(measured == height(v, type)) }
                            if type == .accessibility5 && chosen > .large { #expect(measured > height(v, .large)) }
                        }
                        @MainActor func sound(_ banner: SoundAlertBanner) -> SoundScale {
                            let current = banner.heardAt == nil
                            let choices = SoundScale.choices(at: type, minimum: current ? .accessibility2 : .large)
                            let fit = choices.first { height(banner.fitted($0), type) <= room } ?? choices.last!
                            let constrained = height(banner.fitted(choices[0]), type) > room
                            #expect(abs(height(banner, type, room: room) - height(banner.fitted(fit), type)) <= 1)
                            checkText(banner.stackedName, chosen: fit.title, constrained: constrained)
                            checkText(banner.explanation, chosen: fit.detail, constrained: constrained)
                            if let time = banner.heardWhileAway {
                                checkText(banner.timeText(time), chosen: fit.detail, constrained: constrained)
                            } else { #expect(fit.title >= min(type, .accessibility2)) }
                            return fit
                        }
                        let now = sound(live)
                        _ = sound(past)
                        let below = past.environment(\.currentAlarmSize, now.title)
                        let candidates = SoundScale.choices(at: type, minimum: .large).map {
                            SoundScale(title: min($0.title, now.title), detail: $0.detail)
                        }
                        let chosen = candidates.first { height(past.fitted($0), type) <= room } ?? candidates.last!
                        let expected = height(past.fitted(chosen), type)
                        #expect(height(below, type, room: room) == expected)
                        #expect(height(live.stackedName, now.title) >= height(past.stackedName, now.title))
                        _ = sound(SoundAlertBanner(alert: uncertain, onDismiss: {}))
                        _ = sound(SoundAlertBanner(alert: uncertain, heardAt: "11:59", onDismiss: {}))
                        let sizes = SoundScale.choices(at: type, minimum: .large, together: true)
                        let selected = sizes.first { height(warning.message, $0.title) <= room }?.title ?? .large
                        let constrained = height(warning.message, type) > room
                        #expect(abs(height(warning, type, room: room) - height(warning.message, selected)) <= 1)
                        checkText(warning.heading, chosen: selected, constrained: constrained)
                        checkText(warning.explanation, chosen: selected, constrained: constrained)
                        stack(live, pastFirst: false)
                        stack(past, pastFirst: true)
                        stack(warning, pastFirst: false)
                    }
                }
            }
        }
    }
}

extension SoundAlertReadingLayoutTests {
    @Test func zeroCaptionBudgetStillMeasuresDangerHeaders() async throws {
        let event = try #require(SoundEventCatalog.event(for: "carbon_monoxide_alarm"))
        let alert = SoundAlert(event: event, confidence: 1, timestamp: 0)
        let live = SoundAlertBanner(alert: alert, onDismiss: {})
        let past = SoundAlertBanner(alert: alert, heardAt: "11:59", onDismiss: {})
        let warning = SoundAlertsNotWorkingBanner(microphoneSilent: false, claim: { false })
        for card in [AnyView(live), AnyView(past), AnyView(warning)] {
            let measured = OSAllocatedUnfairLock(initialState: CGFloat.zero)
            let view = ScrollView {
                card.environment(\.soundBannerRoom, 0)
                    .dynamicTypeSize(.accessibility5)
                    .onPreferenceChange(AlarmHeaderHeight.self) { height in
                        measured.withLock { $0 = height }
                    }
            }
            let host = UIHostingController(rootView: view)
            let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 640, height: 240))
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            host.view.layoutIfNeeded()
            for _ in 0..<20 where measured.withLock({ $0 }) == 0 {
                try await Task.sleep(for: .milliseconds(10))
            }
            let header = measured.withLock { Double($0) }
            #expect(header >= 8 + 5 + 20)
            #expect(header < 124)
            let strip = BannerStrip.height(banners: 500, screen: 240, controlBar: 116, fontSize: 64,
                                           minimumAlarm: header)
            #expect(strip == header)
        }
    }
}

extension SoundAlertReadingLayoutTests {
    @Test(arguments: [UILanguage.german, .hebrew])
    func pastWordsGetFullWidth(_ language: UILanguage) throws {
        try Localization.$override.withValue(language) {
            let event = try #require(SoundEventCatalog.event(for: "fire"))
            let past = SoundAlertBanner(alert: SoundAlert(event: event, confidence: 1, timestamp: 0), heardAt: "11:59") {}
            for width in [CGFloat(320), 375] {
                @MainActor func height<V: View>(_ v: V) -> CGFloat {
                    UIHostingController(rootView: v.dynamicTypeSize(.accessibility5))
                        .sizeThatFits(in: CGSize(width: width, height: CGFloat.infinity)).height
                }
                let stacked = VStack(spacing: 2) {
                    past.timeText(past.heardWhileAway!)
                    past.stackedName
                    Text(tr("סגירה", "Close")).font(.headline.bold())
                }.bold().padding(.horizontal, 16).padding(.vertical, 5)
                #expect(height(past) <= height(stacked) + 1)
                let word = language == .german ? "Schließen" : "כשהאפליקציה"
                let style: UIFont.TextStyle = language == .german ? .headline : .subheadline
                let fit = past.wholeWords(word, style: style, size: .accessibility5).bold()
                let line = Text(word).font(style == .headline ? .headline : .subheadline).bold().fixedSize()
                for inset in [CGFloat(16), 24] {
                    let content = fit.frame(width: width - 2 * inset)
                    #expect(height(content) <= height(line) + 1)
                    #expect(height(content) >= height(line.dynamicTypeSize(.large)) - 1)
                }
            }
        }
    }
}
