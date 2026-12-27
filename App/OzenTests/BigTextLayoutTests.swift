import SwiftUI
import Testing
import UIKit
@testable import Ozen
@testable import OzenKit

@Suite("Big letters")
@MainActor
struct BigTextLayoutTests {
    @Test("The editor and actions fit above a landscape keyboard at the largest text size")
    func landscapeKeyboardRoom() {
        let room = CGSize(width: 667, height: 160)
        for language in [UILanguage.english, .hebrew] {
            Localization.$override.withValue(language) {
                let view = BigTextView(text: .constant("Hi"), display: DisplayPreferences(fontSize: 64), canSpeak: true, onSpeak: { _ in })
                    .environment(\.dynamicTypeSize, .accessibility5)
                    .environment(\.horizontalSizeClass, .compact)
                    .environment(\.verticalSizeClass, .compact)
                    .environment(\.layoutDirection, language == .hebrew ? .rightToLeft : .leftToRight)
                let size = UIHostingController(rootView: view).sizeThatFits(in: room)
                #expect(size.width <= room.width + 0.5, "\(language): needed \(size.width) points of width")
                #expect(size.height <= room.height + 0.5, "\(language): needed \(size.height) points above the keyboard")
            }
        }
    }
}
