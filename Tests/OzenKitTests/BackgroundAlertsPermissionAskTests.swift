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

    @MainActor
    @Test("Switching to sounds only retries a captions lookup interrupted by locking the phone")
    func handoverAfterBackgroundLookup() async {
        let captions = BackgroundAlertPolicy.listeningMode(isListening: true, isListeningForSoundsOnly: false)
        let sounds = BackgroundAlertPolicy.listeningMode(isListening: false, isListeningForSoundsOnly: true)
        let stopped = BackgroundAlertPolicy.listeningMode(isListening: false, isListeningForSoundsOnly: false)
        #expect(stopped != captions)
        #expect(stopped != sounds)

        let firstAsk = await BackgroundAlertPolicy.shouldAskPermission(
            readPermission: { nil }, currentState: { (true, true, false, false) }
        )
        #expect(!firstAsk)
        var retry = false
        if captions != sounds {
            retry = await BackgroundAlertPolicy.shouldAskPermission(
                readPermission: { nil }, currentState: { (true, false, true, true) }
            )
        }
        #expect(retry)
    }

    @MainActor
    @Test("Use the listening, alert and foreground state when notification settings arrive")
    func stateChangesDuringLookup() async {
        for change in ["stop", "disable", "background", "none"] {
            var running = true
            var enabled = true
            var active = true
            let ask = await BackgroundAlertPolicy.shouldAskPermission(
                readPermission: {
                    if change == "stop" { running = false }
                    if change == "disable" { enabled = false }
                    if change == "background" { active = false }
                    return nil
                },
                currentState: { (enabled, false, running, active) }
            )
            #expect(ask == (change == "none"), "Change during lookup: \(change)")
        }
    }
}
