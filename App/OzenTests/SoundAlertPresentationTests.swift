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
        let advice = try #require(SoundAlertsView.focusAdvice(for: preferences))
        preferences.isEnabled = false
        #expect(SoundAlertsView.focusAdvice(for: preferences) == nil)
        preferences.isEnabled = true
        #expect(SoundAlertsView.focusAdvice(for: preferences) == advice)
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
