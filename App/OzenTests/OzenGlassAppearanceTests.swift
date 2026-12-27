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

    @Test("Small status text stays readable over a black caption passing behind the light bar")
    func statusTextOverDarkCaption() {
        let floor = OzenPalette.barOpacity
        let darkestBar = (red: floor, green: floor, blue: floor)
        for hue in BannerPalette.Hue.allCases {
            let foreground = rgb(Color.systemTint(hue).readable(on: .light), in: .light)
            #expect(ContrastRatio.between(foreground, darkestBar) >= 4.5, "\(hue)")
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
