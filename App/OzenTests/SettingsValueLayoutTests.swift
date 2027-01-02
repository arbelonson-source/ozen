import SwiftUI
import Testing
import UIKit
import OzenKit
@testable import Ozen

@MainActor
struct SettingsValueLayoutTests {
    private func measure<V: View>(_ view: V, width: CGFloat, size: DynamicTypeSize, direction: LayoutDirection) -> CGSize {
        let content = view.environment(\.dynamicTypeSize, size).environment(\.layoutDirection, direction)
        return UIHostingController(rootView: content).sizeThatFits(in: CGSize(width: width, height: .infinity))
    }

    @Test func disabledWordNamesItsActualButton() {
        for language in UILanguage.allCases {
            Localization.$override.withValue(language) {
                let hint = KeywordAlertsView.disabledHint(for: "Dana")
                #expect(hint.contains("Dana"))
                #expect(hint.contains(KeywordAlertsView.turnOn))
                #expect(!hint.contains("%2"))
            }
        }
    }

    @Test func rowUsesFullWidthWithoutTheStandaloneFrameInsets() {
        var display = DisplayPreferences.default
        display.highContrastButtons = true
        for size in [DynamicTypeSize.large, .accessibility5] {
            for direction in [LayoutDirection.leftToRight, .rightToLeft] {
                func dimensions(_ kind: OzenButtonStyle.Kind) -> CGSize {
                    let button = Button {} label: { Color.clear.frame(height: 60) }
                        .buttonStyle(OzenButtonStyle(kind: kind))
                        .environment(\.ozenDisplay, display)
                    return measure(button, width: 320, size: size, direction: direction)
                }
                #expect(dimensions(.row) == CGSize(width: 320, height: 60))
                #expect(dimensions(.word).height >= 72)
            }
        }
    }

    @Test func longSettingsValuesWrapUnderTheWholeTitle() {
        for (title, value, direction) in [
            ("Speaker separation sensitivity", "0.75", LayoutDirection.leftToRight),
            ("רגישות הפרדת דוברים", "0.75", .rightToLeft),
        ] {
            let row = SettingsValueLabel(title: title, value: value)
            for size in [DynamicTypeSize.xxxLarge, .accessibility5] {
                let narrow = measure(row, width: 186, size: size, direction: direction)
                let heading = measure(Text(title), width: 186, size: size, direction: direction)
                let number = measure(Text(value), width: 186, size: size, direction: direction)
                #expect(narrow.width <= 186.5)
                #expect(narrow.height >= heading.height + number.height - 1)
            }
            let wide = measure(row, width: 600, size: .large, direction: direction)
            let singleLine = measure(Text(title), width: 600, size: .large, direction: direction)
            #expect(abs(wide.height - singleLine.height) < 2)
        }
    }

    @Test func changingSpeedDoesNotMoveTheSliderUnderTheFinger() {
        for language in [UILanguage.english, .hebrew] {
            Localization.$override.withValue(language) {
                let direction: LayoutDirection = language == .hebrew ? .rightToLeft : .leftToRight
                for (width, size) in [(CGFloat(248), DynamicTypeSize.large), (248, .accessibility3), (600, .large)] {
                    let heights = AppSettings.homeServerBeamRange.map { beam in
                        measure(SettingsView.homeServerBeamLabel(beam), width: width, size: size, direction: direction).height
                    }
                    #expect((heights.max() ?? 0) - (heights.min() ?? 0) <= 1)
                }
            }
        }
    }

    @Test func currentThemeTakesOneRowOnPhoneAndTablet() {
        for language in [UILanguage.english, .hebrew] {
            Localization.$override.withValue(language) {
                let direction: LayoutDirection = language == .hebrew ? .rightToLeft : .leftToRight
                let heights = DisplayPreferences.Theme.allCases.map { theme in
                    let picker = SettingsThemePicker(selection: .constant(theme))
                        .environment(\.verticalSizeClass, .regular)
                    let phone = measure(picker.environment(\.horizontalSizeClass, .compact), width: 248, size: .large, direction: direction)
                    let tablet = measure(picker.environment(\.horizontalSizeClass, .regular), width: 600, size: .large, direction: direction)
                    let shortWindow = SettingsThemePicker(selection: .constant(theme))
                        .environment(\.verticalSizeClass, .compact)
                    let short = measure(shortWindow, width: 248, size: .large, direction: direction)
                    #expect(phone.width <= 248.5)
                    #expect(short.width <= 248.5)
                    #expect(abs(short.height - phone.height) <= 1)
                    #expect(tablet.width <= 600.5)
                    #expect((44...62).contains(phone.height))
                    #expect((44...62).contains(tablet.height))
                    return phone.height
                }
                #expect((heights.max() ?? 0) - (heights.min() ?? 0) <= 1)
            }
        }
    }
}
