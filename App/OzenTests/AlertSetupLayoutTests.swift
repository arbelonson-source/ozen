import OzenKit
import SwiftUI
import Testing
import UIKit
@testable import Ozen

@MainActor
struct AlertSetupLayoutTests {
    private func measure<V: View>(
        _ view: V, width: CGFloat, size: DynamicTypeSize, direction: LayoutDirection = .leftToRight
    ) -> CGSize {
        let content = view
            .environment(\.dynamicTypeSize, size)
            .environment(\.layoutDirection, direction)
        let host = UIHostingController(rootView: content)
        return host.sizeThatFits(in: CGSize(width: width, height: .infinity))
    }

    @Test func promptAndActionsFitAtLargestTextSize() {
        for (title, action, direction) in [
            ("A word or name, e.g., grandma", "Turn on", LayoutDirection.leftToRight),
            ("מילה או שם, למשל: סבתא", "הוספה", .rightToLeft),
        ] {
            let prompt = Text(title).font(.subheadline.weight(.semibold))
            let promptHeight = measure(prompt, width: 248, size: .accessibility5, direction: direction).height
            let entry = AlertPhraseEntry(
                title: title, text: .constant("Sam"), actionTitle: action, canAdd: true, add: {}
            )
            let size = measure(entry, width: 248, size: .accessibility5, direction: direction)
            #expect(size.width <= 248.5)
            #expect(size.height >= promptHeight + 2 * 44)
        }
    }

    @Test func recentMatchMovesTimeToItsOwnLineBeforeTheWordsAreSqueezed() {
        let phrase = "morning medicine"
        let row = RecentKeywordRow(phrase: phrase, speaker: "Sam", time: "10:42 AM")
        let wide = measure(row, width: 480, size: .large)
        let width = measure(Text(phrase).fontWeight(.medium).fixedSize(), width: .infinity, size: .large).width + 16
        let narrow = measure(row, width: width, size: .large)
        #expect(narrow.width <= width + 0.5)
        #expect(narrow.height >= wide.height + 16)
    }

    @Test func bothNotificationStatesReserveSpaceForAVisibleStatus() {
        let step = NightAlertStep(title: "Notifications", text: "Lock screen", image: "bell.badge")
        let plain = measure(step, width: 248, size: .accessibility5)
        for done in [true, false] {
            var checked = step
            checked.done = done
            let status = measure(checked, width: 248, size: .accessibility5)
            #expect(status.width <= 248.5)
            #expect(status.height >= plain.height + 24)
        }
    }

    @Test func fiveMutedSoundsFitAtLargestSize() throws {
        let sounds = SoundAlertPreferences(mutedIdentifiers: ["smoke_detector", "carbon_monoxide_alarm", "fire", "ambulance_siren", "fire_engine_siren"])
        for language in [UILanguage.german, .russian] {
            try Localization.$override.withValue(language) {
                let warning = try #require(NightAlertsChecklist.warning(sounds))
                #expect(warning.split(separator: ",").count == 5)
                let full = measure(Text(warning).fixedSize(horizontal: false, vertical: true), width: 248, size: .accessibility5)
                let row = NightAlertsRow(ozenAlerts: .constant(true), sounds: .constant(sounds))
                let size = measure(row.lineLimit(1), width: 248, size: .accessibility5)
                #expect(size.width <= 248.5)
                #expect(size.height > full.height)
            }
        }
    }
}
