import Testing
@testable import OzenKit

@Suite("When to ask for notification permission")
struct BackgroundAlertsPermissionAskTests {
    private func asks(
        enabled: Bool = true, allowed: Bool? = nil, listening: Bool = false, soundsOnly: Bool = false
    ) -> Bool {
        BackgroundAlertPolicy.shouldAskPermission(
            alertsWhenScreenOff: enabled, allowed: allowed, isListening: listening, isListeningForSoundsOnly: soundsOnly
        )
    }

    @Test("captions running and nobody answered: ask")
    func captionsAsk() {
        #expect(asks(listening: true))
    }

    @Test("sounds only running and nobody answered: ask, since locked-phone alerts depend on it")
    func soundsOnlyAsks() {
        #expect(asks(soundsOnly: true))
    }

    @Test("nothing running: never ask")
    func idleNeverAsks() {
        #expect(!asks())
    }

    @Test("an answer, yes or no, is never asked again, for captions or sounds only")
    func answeredNeverAsks() {
        for allowed in [true, false] {
            #expect(!asks(allowed: allowed, listening: true))
            #expect(!asks(allowed: allowed, soundsOnly: true))
        }
    }

    @Test("alerts with the screen off switched off: never ask")
    func switchedOffNeverAsks() {
        #expect(!asks(enabled: false, listening: true))
        #expect(!asks(enabled: false, soundsOnly: true))
    }
}
