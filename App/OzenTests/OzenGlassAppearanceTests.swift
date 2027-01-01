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

    @Test("Small status text stays readable over a black caption passing behind the light bar")
    func statusTextOverDarkCaption() {
        let floor = OzenPalette.barOpacity
        let darkestBar = (red: floor, green: floor, blue: floor)
        for hue in BannerPalette.Hue.allCases {
            let foreground = rgb(Color.systemTint(hue).readable(on: .light), in: .light)
            #expect(ContrastRatio.between(foreground, darkestBar) >= 4.5, "\(hue)")
        }
    }

    @Test("Ordinary caption controls match Ocean and Paper while alerts and solid controls keep their own colors")
    func themedControls() throws {
        for choice in DisplayPreferences.Theme.allCases {
            let theme = CaptionTheme(choice)
            for mode in [CaptionWelcome.listening, .paused, .idle, .preparing, .other] {
                #expect(theme.controlColors(for: mode, solid: true) == nil)
                let palette = theme.controlColors(for: mode, solid: false)
                guard choice == .ocean || choice == .paper, mode != .preparing, mode != .other else {
                    #expect(palette == nil)
                    continue
                }
                let colors = try #require(palette)
                #expect(colors.accent == theme.numberText)
                let pause = choice == .paper ? theme.chrome : OzenPalette.oceanSky
                #expect(colors.fill == (mode == .listening ? pause : theme.numberText))
                #expect(colors.label == (choice == .paper ? Color.white : theme.background))
                let fill = rgb(colors.fill, in: theme.colorScheme)
                #expect(ContrastRatio.between(rgb(colors.label, in: theme.colorScheme), fill) >= 7)
                for color in [colors.badgeTop, colors.badgeBottom] {
                    #expect(ContrastRatio.between(rgb(color, in: theme.colorScheme), BannerPalette.white) >= 5)
                }
                let background = CaptionColors.look(for: choice).background
                let accent = rgb(colors.accent, in: theme.colorScheme)
                for behind in [CaptionColors.black, CaptionColors.white] {
                    let a = OzenPalette.barOpacity
                    let bar = (background.red * a + behind.red * (1 - a),
                               background.green * a + behind.green * (1 - a),
                               background.blue * a + behind.blue * (1 - a))
                    #expect(ContrastRatio.between(accent, bar) >= 4.5)
                    #expect(ContrastRatio.between(fill, bar) >= 3)
                }
            }
        }
    }

    @Test func plainButtonsAcrossThemes() {
        for scheme in [ColorScheme.light, .dark] {
            let ink = rgb(OzenPalette.ink, in: scheme)
            let paper = rgb(OzenPalette.paper, in: scheme)
            #expect(ContrastRatio.between(ink, paper) >= 7)
            #expect(ContrastRatio.between(ink, rgb(OzenPalette.grey, in: scheme)) >= 4.5)
            for choice in DisplayPreferences.Theme.allCases {
                let theme = CaptionTheme(choice, system: scheme)
                let background = rgb(theme.background, in: theme.colorScheme)
                let edge = rgb(OzenPalette.ink, in: theme.colorScheme)
                #expect(ContrastRatio.between(edge, background) >= 7)
                #expect(ContrastRatio.between(rgb(OzenPalette.secondary, in: theme.colorScheme), background) >= 4.5)
            }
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

    @Test func strongWordsHaveRoomInsideTheStroke() {
        var display = DisplayPreferences.default
        display.highContrastButtons = true
        for size in [DynamicTypeSize.large, .accessibility5] {
            for word in ["Skip", "Share", "Unclear"] {
                let label = Text(word).font(.body.bold()).fixedSize()
                let button = Button {} label: { label }
                    .buttonStyle(OzenButtonStyle())
                    .environment(\.ozenDisplay, display)
                let room = CGSize(width: 1000, height: 1000)
                let text = UIHostingController(rootView: label.dynamicTypeSize(size)).sizeThatFits(in: room)
                let frame = UIHostingController(rootView: button.dynamicTypeSize(size)).sizeThatFits(in: room)
                #expect(frame.width >= text.width + 24)
                #expect(frame.height >= text.height + 16)
            }
        }
    }
}
