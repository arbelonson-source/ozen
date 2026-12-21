import Testing
@testable import OzenKit

struct OnboardingNotificationTests {
    @Test("a refusal gets a way into the phone's settings; approved or never asked does not")
    func settingsButton() {
        #expect(OnboardingNotificationAdvice.showsSettingsButton(allowed: false))
        #expect(!OnboardingNotificationAdvice.showsSettingsButton(allowed: true))
        #expect(!OnboardingNotificationAdvice.showsSettingsButton(allowed: nil))
    }
}

struct OnboardingNotificationRefreshTests {
    @Test("coming back to the page shows the phone's real answer, whatever was remembered")
    func realStatusWins() {
        #expect(OnboardingNotificationAdvice.statusOnReturn(current: .off, known: nil, fixtureForcesDenial: false) == .off)
        #expect(OnboardingNotificationAdvice.statusOnReturn(current: .full, known: .off, fixtureForcesDenial: false) == .full)
        #expect(OnboardingNotificationAdvice.statusOnReturn(current: nil, known: nil, fixtureForcesDenial: false) == nil)
    }

    @Test("a check that started before she answered does not erase the answer")
    func lateUnaskedKeepsAnswer() {
        #expect(OnboardingNotificationAdvice.statusOnReturn(current: .notAsked, known: .hidden, fixtureForcesDenial: false) == .hidden)
        #expect(OnboardingNotificationAdvice.statusOnReturn(current: nil, known: .full, fixtureForcesDenial: false) == .full)
        #expect(OnboardingNotificationAdvice.statusOnReturn(current: nil, known: .off, fixtureForcesDenial: false) == .off)
    }

    @Test("a test fixture that forces a refusal is never overwritten")
    func fixtureWins() {
        #expect(OnboardingNotificationAdvice.statusOnReturn(current: .full, known: nil, fixtureForcesDenial: true) == .off)
        #expect(OnboardingNotificationAdvice.statusOnReturn(current: nil, known: .full, fixtureForcesDenial: true) == .off)
    }
}
