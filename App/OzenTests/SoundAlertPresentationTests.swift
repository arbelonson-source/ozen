import OzenKit
import SwiftUI
import Testing
import UIKit
@testable import Ozen

@MainActor
struct SoundAlertPresentationTests {
    @Test("Only groups below the chosen level carry its explanation, and switching alerts off takes precedence")
    func silencedGroupsFollowTheCurrentSettings() {
        Localization.$override.withValue(.english) {
            var preferences = SoundAlertPreferences(minimumImportance: .high)
            #expect(SoundAlertsView.silencedGroupNote(for: .high, preferences: preferences) == nil)
            #expect(SoundAlertsView.silencedGroupNote(for: .critical, preferences: preferences) == nil)
            let below = SoundAlertsView.silencedGroupNote(for: .medium, preferences: preferences)
            #expect(below?.contains("Important and above") == true)

            preferences.isEnabled = false
            for group in SoundEvent.Importance.allCases {
                let off = SoundAlertsView.silencedGroupNote(for: group, preferences: preferences)
                #expect(off?.contains("Sound alerts are off") == true)
            }
        }
    }

    @Test("Focus advice follows the night alerts link when sound alerts are turned off and back on")
    func focusAdviceRequiresSoundAlerts() throws {
        var preferences = SoundAlertPreferences(isEnabled: true)
        let advice = try #require(SoundAlertsView.focusAdvice(for: preferences, canNotify: true))
        preferences.isEnabled = false
        #expect(SoundAlertsView.focusAdvice(for: preferences, canNotify: true) == nil)
        preferences.isEnabled = true
        #expect(SoundAlertsView.focusAdvice(for: preferences, canNotify: true) == advice)
    }

    @Test("A silent group hides both the sensitivity offer and the saved undo action")
    func silencedGroupHidesSensitivityControls() throws {
        let event = try #require(SoundEventCatalog.event(for: "door_bell"))
        var misses = SoundNearMisses()
        misses.record(SoundObservation(identifier: event.identifier, confidence: 0.45, timestamp: 1), alertConfidence: 0.6)
        let miss = try #require(misses.entry(for: event))

        func height(disabled: Bool, sensitive: Bool, nearMiss: SoundNearMisses.Entry? = nil) -> CGFloat {
            let row = SoundEventRow(
                event: event, isSupported: true, isOn: .constant(true),
                nearMiss: nearMiss, isSensitive: .constant(sensitive)
            )
            .disabled(disabled)
            .environment(\.dynamicTypeSize, .accessibility5)
            return UIHostingController(rootView: row).sizeThatFits(in: CGSize(width: 280, height: CGFloat.infinity)).height
        }

        let plain = height(disabled: true, sensitive: false)
        #expect(plain > 0)
        #expect(abs(height(disabled: true, sensitive: true) - plain) <= 1)
        #expect(abs(height(disabled: true, sensitive: false, nearMiss: miss) - plain) <= 1)
        #expect(height(disabled: false, sensitive: true) >= plain + 44)
        #expect(height(disabled: false, sensitive: false, nearMiss: miss) >= plain + 44)
    }

    @Test("At the largest size, a sound name that fits by itself still fits beside its switch")
    func symbolLeavesTheFullLabelWidthForTheName() throws {
        for language in [UILanguage.english, .hebrew] {
            try Localization.$override.withValue(language) {
                let event = try #require(SoundEventCatalog.event(for: "door_bell"))
                let name = Text(event.name).environment(\.dynamicTypeSize, .accessibility5)
                let room = CGSize(width: CGFloat.infinity, height: .infinity)
                let width = UIHostingController(rootView: name).sizeThatFits(in: room).width + 2
                let label = SoundEventLabel(event: event, isSupported: true)
                    .environment(\.dynamicTypeSize, .accessibility5)
                    .environment(\.layoutDirection, language == .hebrew ? .rightToLeft : .leftToRight)
                let host = UIHostingController(rootView: label)
                let wide = host.sizeThatFits(in: room)
                let narrow = host.sizeThatFits(in: CGSize(width: width, height: .infinity))
                #expect(narrow.width <= width + 1)
                #expect(abs(narrow.height - wide.height) <= 1)
            }
        }
    }
}

extension SoundAlertPresentationTests {
    @Test func shortWindowKeepsAlarm() {
        let shown = BannerStrip.height(banners: 400, screen: 240, controlBar: 116, fontSize: 64, currentAlarmBottom: 92, minimumAlarm: 92)
        #expect(shown >= 92)
        let both = BannerStrip.height(banners: 400, screen: 340, controlBar: 116, fontSize: 64,
                                      firstPastSoundBottom: 180, minimumAlarm: 92)
        #expect(both >= 92 && 340 - both - 116 >= 126.39)
        #expect(BannerStrip.height(banners: 400, screen: 240, controlBar: 116, fontSize: 64, currentAlarmBottom: 92) == 0)
    }

    @Test func partialMuteKeepsFocusAdvice() {
        var sounds = SoundAlertPreferences(isEnabled: true)
        sounds.setMuted("glass_breaking", true)
        let smoke = SoundEventCatalog.event(for: "smoke_detector")!
        #expect(SoundAlertsView.focusAdvice(for: sounds, canNotify: true)?.contains(smoke.name) == true)
        sounds.setMuted(smoke.identifier, true)
        #expect(SoundAlertsView.focusAdvice(for: sounds, canNotify: true)?.contains(smoke.name) == false)
        for sound in SoundEventCatalog.listed where sound.importance == .critical {
            sounds.setMuted(sound.identifier, true)
        }
        #expect(SoundAlertsView.focusAdvice(for: sounds, canNotify: true) == nil)
    }

    @Test func focusNeedsNotificationAccess() {
        for state in [NightAlertsChecklist.Notifications.offInOzen, .notAsked, .off, .hidden, .provisional] {
            #expect(SoundAlertsView.focusAdvice(for: .init(), canNotify: state.canNotify) == nil)
        }
        for state in [NightAlertsChecklist.Notifications.allowed, .quiet, .hiddenWhenLocked, .quietUnlockedOnly] {
            #expect(SoundAlertsView.focusAdvice(for: .init(), canNotify: state.canNotify) != nil)
        }
    }

    @Test func shortPastKeepsItsDetailSize() throws {
        let fire = try #require(SoundEventCatalog.event(for: "fire"))
        let past = SoundAlertBanner(alert: SoundAlert(event: fire, confidence: 1, timestamp: 0), heardAt: "11:59") {}
        func height<V: View>(_ view: V) -> CGFloat {
            UIHostingController(rootView: view.dynamicTypeSize(.accessibility5))
                .sizeThatFits(in: CGSize(width: 650, height: CGFloat.infinity)).height
        }
        let expected = past.fitted(SoundScale(title: .accessibility2, detail: .accessibility5))
        #expect(height(past.environment(\.currentAlarmSize, .accessibility2)) == height(expected))
    }
}
