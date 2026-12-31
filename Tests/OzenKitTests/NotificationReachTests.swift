import Foundation
import Testing
@testable import OzenKit

@Suite("Whether a phone notification can actually be noticed")
struct NotificationReachTests {
    private func setup(
        _ authorization: NotificationSetup.Authorization,
        banners: Bool = true, lockScreen: Bool = true, center: Bool = true, sound: Bool = true
    ) -> NotificationSetup {
        NotificationSetup(authorization: authorization, banners: banners, lockScreen: lockScreen, notificationCenter: center, sound: sound, styleVisible: true)
    }

    @Test("each combination of permission and display switches maps to one reach")
    func table() {
        let rows: [(String, NotificationSetup, NotificationReach, Bool?)] = [
            ("not asked yet", setup(.notDetermined, banners: false, lockScreen: false, center: false, sound: false), .notAsked, nil),
            ("turned off for Ozen", setup(.denied), .off, false),
            ("everything on", setup(.authorized), .full, true),
            ("allowed, but no banners and no lock screen", setup(.authorized, banners: false, lockScreen: false), .hidden, false),
            ("allowed, only Notification Center", setup(.authorized, banners: false, lockScreen: false, center: true, sound: true), .hidden, false),
            ("allowed, nothing shown at all", setup(.authorized, banners: false, lockScreen: false, center: false, sound: false), .hidden, false),
            ("banners on, lock screen off", setup(.authorized, lockScreen: false), .unlockedOnly, true),
            ("quiet banners only", setup(.authorized, lockScreen: false, sound: false), .quietUnlockedOnly, true),
            ("lock screen on, banners off", setup(.authorized, banners: false), .full, true),
            ("shown, but no sound", setup(.authorized, sound: false), .quiet, true),
            ("provisional, delivered quietly", setup(.provisional, banners: false, lockScreen: false, sound: false), .provisional, false),
            ("provisional with sound and banners reported", setup(.provisional), .provisional, false),
            ("short-lived permission, all on", setup(.ephemeral), .full, true),
            ("short-lived permission, nothing shown", setup(.ephemeral, banners: false, lockScreen: false), .hidden, false),
        ]
        for (label, input, reach, allowed) in rows {
            #expect(NotificationReach(input) == reach, "\(label)")
            #expect(NotificationReach(input).allowed == allowed, "\(label) allowed")
        }
    }

    @Test("banners still work, but they do not make alerts visible on the Lock Screen")
    func bannersWhileUnlocked() {
        Localization.$override.withValue(.english) {
            for sound in [true, false] {
                let reach = NotificationReach(setup(.authorized, lockScreen: false, sound: sound))
                #expect(reach.allowed == true)
                #expect(reach.limitedDelivery)
                #expect(OnboardingNotificationAdvice.message(reach).contains("Lock Screen"))
                #expect(AwayAlertsNotice.detail(for: reach).contains("Lock Screen"))
                #expect(NotificationReachText.summary(reach, working: true).contains("Lock Screen"))
                #expect(NotificationReachText.summary(reach, working: false).contains("Last one failed"))
                if !sound { #expect(AwayAlertsNotice.detail(for: reach).contains("quietly")) }
            }
        }
    }

    @Test("limited delivery gives specific guidance and keeps the last failure visible")
    func guidance() {
        Localization.$override.withValue(.english) {
            let provisional = NotificationReach(setup(.provisional))
            #expect(NotificationReachText.summary(provisional, working: true).contains("Notification Center"))
            #expect(OnboardingNotificationAdvice.message(provisional).contains("Notification Center"))
            #expect(OnboardingNotificationAdvice.message(.hidden).contains("lock screen"))
            #expect(AwayAlertsNotice.detail(for: .hidden).contains("lock screen"))
            #expect(AwayAlertsNotice.detail(for: provisional).contains("Notification Center"))
            for reach in [NotificationReach.quiet, provisional, .hidden] {
                let summary = NotificationReachText.summary(reach, working: false)
                #expect(summary.contains("failed to send"))
                #expect(summary.contains(NotificationReachText.summary(reach, working: true)))
            }
        }
    }

    @Test("the three warnings and the diagnostics line say different things in English")
    func words() {
        Localization.$override.withValue(.english) {
            let warnings = [NotificationReachText.off, NotificationReachText.hidden, NotificationReachText.quiet]
            #expect(Set(warnings).count == 3)
            #expect(NotificationReachText.hidden.contains("lock screen"))
            #expect(NotificationReachText.quiet.contains("quietly"))
            let lines = [NotificationReach.off, .hidden, .quiet, .notAsked, .full].map { NotificationReachText.summary($0, working: true) }
            #expect(Set(lines).count == 5)
            #expect(NotificationReachText.summary(.full, working: false) == "Last one failed to send")
            #expect(NotificationReachText.summary(nil, working: true) == "Not asked yet")
        }
    }
}
