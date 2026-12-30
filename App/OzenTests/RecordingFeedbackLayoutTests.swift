import OzenKit
import SwiftUI
import Testing
import UIKit
@testable import Ozen

@MainActor
struct RecordingFeedbackLayoutTests {
    @Test func reducedMotionKeepsShortSoundsButNotThePreviousMicrophone() {
        var window = LevelMeter.PeakWindow()
        window.hear(0.95)
        #expect(window.finishSecond() == 0.95)
        window = LevelMeter.PeakWindow()
        #expect(window.latest == 0)
        #expect(window.finishSecond() == 0)
        window.hear(0.1)
        window.hear(0.65)
        window.hear(0)
        #expect(window.finishSecond() == 0.65)
        #expect(window.finishSecond() == 0)
        window.hear(0.4)
        #expect(window.finishSecond() == 0.4)
        #expect(window.finishSecond() == 0.4)
    }

    @Test func aLoudFinalReadingDoesNotSurviveTheNextSilentSecond() {
        var window = LevelMeter.PeakWindow()
        window.hear(0.8)
        #expect(window.finishSecond() == 0.8)
        window.hear(0)
        #expect(window.finishSecond() == 0)
    }

    @Test func theLiveLevelGrowsWithTheTextInANarrowForm() {
        let room = CGSize(width: 248, height: CGFloat.infinity)
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            let meter = LevelMeter(level: 0.6, isActive: true).environment(\.layoutDirection, direction)
            let standard = UIHostingController(rootView: meter.environment(\.dynamicTypeSize, .large))
            let large = UIHostingController(rootView: meter.environment(\.dynamicTypeSize, .accessibility5))
            let ordinary = standard.sizeThatFits(in: room)
            let accessible = large.sizeThatFits(in: room)
            #expect(abs(accessible.width - room.width) <= 0.5)
            #expect(accessible.height >= ordinary.height * 1.4)
        }
    }

    @Test func aSecondDigitDoesNotPushTheMeterAndStopButtonDown() {
        for language in [UILanguage.english, .hebrew] {
            Localization.$override.withValue(language) {
                func size(_ fraction: Double, width: CGFloat) -> CGSize {
                    let timer = SpeakerEnrollmentTime(fraction: fraction, targetSeconds: 30)
                        .environment(\.layoutDirection, language == .hebrew ? .rightToLeft : .leftToRight)
                        .environment(\.dynamicTypeSize, .large)
                    return UIHostingController(rootView: timer).sizeThatFits(in: CGSize(width: width, height: .infinity))
                }
                let width = size(0.3, width: .infinity).width + 1
                let nine = size(0.3, width: width)
                let twelve = size(0.4, width: width)
                #expect(abs(nine.height - twelve.height) <= 1)
                #expect(twelve.width <= width + 0.5)
            }
        }
    }
}
