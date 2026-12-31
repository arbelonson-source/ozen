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
}
