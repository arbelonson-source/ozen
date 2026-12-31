import OzenKit
import SwiftUI
import Testing
import UIKit
@testable import Ozen

@MainActor
struct OzenGlassAppearanceTests {
    private func rgb(_ color: Color, in scheme: ColorScheme) -> BannerPalette.Components {
        var values = EnvironmentValues()
        values.colorScheme = scheme
        let resolved = color.resolve(in: values)
        return (Double(resolved.red), Double(resolved.green), Double(resolved.blue))
    }

    @Test("Accents adapt to the screen while white symbols stay readable on the badge")
    func accentAndBadgeContrast() {
        for scheme in [ColorScheme.light, .dark] {
            let background = rgb(scheme == .light ? .white : .black, in: scheme)
            for accent in [OzenPalette.teal, OzenPalette.sky, OzenPalette.amber] {
                #expect(ContrastRatio.between(rgb(accent, in: scheme), background) >= 5)
            }
            for fill in [OzenPalette.tealFill, OzenPalette.skyFill] {
                #expect(ContrastRatio.between(rgb(fill, in: scheme), BannerPalette.white) >= 5)
            }
        }
    }

    @Test("SwiftUI can work out Ozen's colors on its own drawing thread", arguments: [ColorScheme.light, .dark])
    func colorsAwayFromTheMainThread(scheme: ColorScheme) async {
        let palette = [OzenPalette.teal, OzenPalette.sky, OzenPalette.amber, OzenPalette.tealFill]
        let drawn = await Task.detached {
            var values = EnvironmentValues()
            values.colorScheme = scheme
            return palette.map { $0.resolve(in: values) }
        }.value
        for (color, resolved) in zip(palette, drawn) {
            #expect(rgb(color, in: scheme) == (Double(resolved.red), Double(resolved.green), Double(resolved.blue)))
        }
    }

    @Test("The bar's words, marks and round button stay readable on it in every caption look")
    func barKeepsContrast() {
        for choice in DisplayPreferences.Theme.allCases {
            let look = CaptionColors.look(for: choice)
            let bar = CaptionBarColors(choice)
            for surface in [bar.surface, bar.raised] {
                #expect(ContrastRatio.between(look.chrome, surface) >= 7, "\(choice)")
                #expect(ContrastRatio.ratio(foreground: look.pendingText, alpha: look.pendingAlpha, overBackground: surface) >= 4.5, "\(choice)")
            }
            for mark in [bar.accent, bar.warning, bar.fault] {
                #expect(ContrastRatio.between(mark, bar.surface) >= 4.5, "\(choice)")
            }
            for tone in PhasePresentation.RoundTone.allCases {
                let disc = bar.disc(tone)
                let active = (tone == .accent || tone == .plain) && choice != .light
                #expect(ContrastRatio.between(disc.sign, disc.fill) >= (active ? 7 : 4.5), "\(choice) \(tone)")
                if tone != .quiet { #expect(ContrastRatio.between(disc.fill, bar.surface) >= 4.5, "\(choice) \(tone)") }
            }
        }
    }

    @Test("The bar takes its colors from the caption look, and pausing changes the round button's color as well as its sign")
    func barFollowsTheLook() {
        for choice in DisplayPreferences.Theme.allCases {
            let look = CaptionColors.look(for: choice)
            let bar = CaptionTheme(choice, system: .dark).bar
            let listening = bar.disc(.accent), paused = bar.disc(.plain)
            #expect(listening.fill != paused.fill, "\(choice)")
            if choice == .ocean || choice == .paper {
                #expect(listening.fill == look.numberText)
                #expect(paused.fill == look.text)
            }
            if choice == .highContrast { #expect(listening.fill == look.text && bar.surface == look.background) }
        }
        #expect(CaptionTheme(.matchPhone, system: .light).bar.surface == CaptionBarColors(.light).surface)
        #expect(CaptionTheme(.matchPhone, system: .dark).bar.surface == CaptionBarColors(.dark).surface)
    }

    @Test("The line and the marks of an important caption stand out from every background, as symbols must")
    func importantLineIsSeen() {
        for choice in DisplayPreferences.Theme.allCases {
            let look = CaptionColors.look(for: choice)
            #expect(ContrastRatio.between(CaptionBarColors(choice).important, look.background) >= 3, "\(choice)")
        }
    }

    @Test("Even a single small symbol keeps a full tap target")
    func secondaryButtonTapTarget() {
        let button = Button {} label: {
            Image(systemName: "gearshape").font(.caption2)
        }
        .ozenGlassButton()
        .environment(\.dynamicTypeSize, .small)
        let host = UIHostingController(rootView: button)
        let size = host.sizeThatFits(in: CGSize(width: 80, height: 80))
        #expect(size.width >= 44)
        #expect(size.height >= 44)
    }
}
