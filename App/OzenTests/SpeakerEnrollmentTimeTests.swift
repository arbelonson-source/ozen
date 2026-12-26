import OzenKit
import SwiftUI
import Testing
import UIKit
@testable import Ozen

@MainActor
struct SpeakerEnrollmentTimeTests {
    @Test func voiceOverReadsWholeSecondsAndTheGoal() {
        Localization.$override.withValue(.english) {
            #expect(SpeakerEnrollmentTime(fraction: 0.05, targetSeconds: 30).spokenTime == "1 second of 30 seconds")
            #expect(SpeakerEnrollmentTime(fraction: 0.999, targetSeconds: 30).spokenTime == "29 seconds of 30 seconds")
        }
        Localization.$override.withValue(.hebrew) {
            #expect(SpeakerEnrollmentTime(fraction: 0.08, targetSeconds: 30).spokenTime == "שתי שניות מתוך 30 שניות")
        }
    }

    @Test func theTimerWrapsInANarrowFormAtTheLargestSize() {
        for language in [UILanguage.english, .hebrew] {
            Localization.$override.withValue(language) {
                let timer = SpeakerEnrollmentTime(fraction: 0.5, targetSeconds: 30)
                    .environment(\.dynamicTypeSize, .accessibility5)
                    .environment(\.layoutDirection, language == .hebrew ? .rightToLeft : .leftToRight)
                let host = UIHostingController(rootView: timer)
                let wide = host.sizeThatFits(in: CGSize(width: CGFloat.infinity, height: .infinity))
                let narrow = host.sizeThatFits(in: CGSize(width: 248, height: CGFloat.infinity))
                #expect(narrow.width <= 248.5)
                #expect(narrow.height > wide.height * 1.5)
            }
        }
    }
}
