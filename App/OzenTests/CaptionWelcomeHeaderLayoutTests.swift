import OzenKit
import SwiftUI
import Testing
import UIKit
@testable import Ozen

@Suite("Welcome message above the caption controls")
@MainActor
struct CaptionWelcomeHeaderLayoutTests {
    private func measure(_ mode: CaptionWelcome, width: CGFloat, vertical: UserInterfaceSizeClass,
                         type: DynamicTypeSize = .large, captionSize: Double = DisplayPreferences.usualFontSize,
                         direction: LayoutDirection) -> CGSize {
        let header = CaptionWelcomeHeader(mode: mode, statusSymbol: "mic", theme: CaptionTheme(.highContrast), captionSize: captionSize)
            .environment(\.layoutDirection, direction)
            .environment(\.verticalSizeClass, vertical)
            .environment(\.dynamicTypeSize, type)
        return UIHostingController(rootView: header).sizeThatFits(in: CGSize(width: width, height: .infinity))
    }

    @Test("On a short landscape screen the whole message fits above the controls, including Tips")
    func shortScreenKeepsTheHeadingAndTips() {
        for language in [UILanguage.hebrew, .english] {
            Localization.$override.withValue(language) {
                let direction: LayoutDirection = language == .hebrew ? .rightToLeft : .leftToRight
                let width: CGFloat = 540
                for mode in [CaptionWelcome.listening, .paused, .idle, .preparing] {
                    let portrait = measure(mode, width: width, vertical: .regular, direction: direction)
                    let landscape = measure(mode, width: width, vertical: .compact, direction: direction)
                    #expect(landscape.height <= 180, "\(language) \(mode): \(landscape)")
                    #expect(portrait.height - landscape.height >= 56, "\(language) \(mode): \(portrait), \(landscape)")
                }
                let listening = measure(.listening, width: width, vertical: .compact, direction: direction)
                let paused = measure(.paused, width: width, vertical: .compact, direction: direction)
                #expect(listening.height >= paused.height + 44)
            }
        }
    }

    @Test("The largest welcome text uses the narrow column and grows down the page")
    func narrowColumnWrapsRatherThanShrinking() {
        let width: CGFloat = 320 - 2 * 20
        for language in [UILanguage.hebrew, .english, .german] {
            Localization.$override.withValue(language) {
                let direction: LayoutDirection = language == .hebrew ? .rightToLeft : .leftToRight
                let normal = measure(.idle, width: width, vertical: .compact, direction: direction)
                let large = measure(.idle, width: width, vertical: .compact, type: .accessibility5,
                                    captionSize: DisplayPreferences.maximumFontSize, direction: direction)
                #expect(large.width <= width + 0.5)
                #expect(large.height > normal.height + 64)
            }
        }
    }

    @Test("The waveform distinguishes listening from quiet states without color or motion")
    func quietDotsAndListeningBarsDifferByShape() {
        let bounds = CGRect(x: 0, y: 0, width: 260, height: 112)
        let live = CaptionWelcomeWaves(mode: .listening).path(in: bounds).boundingRect
        #expect(live.height >= 44)
        for mode in [CaptionWelcome.idle, .paused, .preparing, .other] {
            let quiet = CaptionWelcomeWaves(mode: mode).path(in: bounds).boundingRect
            #expect(quiet.height >= 4 && quiet.height <= 16)
            #expect(quiet.minX == live.minX && quiet.maxX == live.maxX)
        }
    }
}
