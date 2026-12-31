import SwiftUI
import Testing
@testable import Ozen
@testable import OzenKit

@MainActor
struct CaptionThemeResolutionTests {
    @Test("match the phone follows its light or dark setting and leaves the scheme to the system")
    func matchPhone() {
        let light = CaptionTheme(.matchPhone, system: .light)
        #expect(light.background == .white)
        #expect(light.text == .black)
        #expect(light.colorScheme == .light)
        #expect(light.preferredScheme == nil)

        let dark = CaptionTheme(.matchPhone, system: .dark)
        #expect(dark.background == .black)
        #expect(dark.text == .white)
        #expect(dark.preferredScheme == nil)
    }

    @Test("a fixed look ignores the phone's scheme and asks for its own")
    func fixedLooks() {
        #expect(CaptionTheme(.dark, system: .light).background == .black)
        #expect(CaptionTheme(.dark, system: .light).preferredScheme == .dark)
        #expect(CaptionTheme(.light, system: .dark).background == .white)
        #expect(CaptionTheme(.light, system: .dark).preferredScheme == .light)
        #expect(CaptionTheme(.highContrast, system: .light).preferredScheme == .dark)
    }

    @Test("Ocean and Paper keep their own backgrounds, number colours and system appearance")
    func fixedTintedLooks() {
        let presets: [(DisplayPreferences.Theme, ColorScheme)] = [(.ocean, .dark), (.paper, .light)]
        for (choice, scheme) in presets {
            let palette = CaptionColors.look(for: choice)
            for phone in [ColorScheme.light, .dark] {
                let theme = CaptionTheme(choice, system: phone)
                #expect(theme.colorScheme == scheme)
                #expect(theme.preferredScheme == scheme)
                #expect(theme.background == Color(rgb: palette.background))
                #expect(theme.numberText == Color(rgb: palette.numberText))
            }
        }
    }

    @Test("Increase Contrast draws words still being heard as strongly as finished ones, and thickens cards")
    func increasedContrast() {
        for look in DisplayPreferences.Theme.allCases {
            for scheme in [ColorScheme.light, .dark] {
                let standard = CaptionTheme(look, system: scheme, contrast: .standard)
                let increased = CaptionTheme(look, system: scheme, contrast: .increased)
                #expect(standard.pendingText != standard.text)
                #expect(increased.pendingText == increased.text)
                #expect(increased.cardFill > standard.cardFill)
            }
        }
    }

    @Test("a warning or status colour deepens on a light screen, where the bright shade is about 2:1, and stays bright on a dark one")
    func readableStatusColours() {
        var light = EnvironmentValues()
        light.colorScheme = .light
        var dark = EnvironmentValues()
        dark.colorScheme = .dark
        for color in [Color.green, .orange, .red] {
            #expect(ReadableColor(color: color).resolve(in: light) == color.deepShade)
            #expect(ReadableColor(color: color).resolve(in: light) != color)
            #expect(ReadableColor(color: color).resolve(in: dark) == color)
        }
    }

    @Test("the flash, the sound list and the banners take each sound level's colour from one place")
    func flashTintHasOneSource() {
        for importance in SoundEvent.Importance.allCases {
            let hue = AlertFlash.hue(for: importance)
            #expect(SoundAlertsView.tint(importance) == Color.systemTint(hue))
            #expect(SoundAlertsView.tint(importance).deepShade == Color(rgb: AlertFlash.lightScreenTint(for: importance)))
        }
        #expect(Color.systemTint(AlertFlash.standInHue).deepShade == Color(rgb: AlertFlash.standInLightScreenTint))
    }
}
