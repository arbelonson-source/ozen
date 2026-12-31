import Foundation
import Testing
@testable import OzenKit

@Suite("ControlBarAutoHide")
struct ControlBarAutoHideTests {
    private func hides(
        enabled: Bool = true,
        isListening: Bool = true,
        followingLatest: Bool = true,
        hasLines: Bool = true,
        voiceOverRunning: Bool = false,
        switchControlRunning: Bool = false,
        hardwareKeyboardConnected: Bool = false,
        pausedForCall: Bool = false,
        covered: Bool = false,
        idle: TimeInterval = 10
    ) -> Bool {
        ControlBarAutoHide.hides(
            enabled: enabled,
            isListening: isListening,
            followingLatest: followingLatest,
            hasLines: hasLines,
            voiceOverRunning: voiceOverRunning,
            switchControlRunning: switchControlRunning,
            hardwareKeyboardConnected: hardwareKeyboardConnected,
            pausedForCall: pausedForCall,
            covered: covered,
            lastTouchAt: 1_000,
            now: 1_000 + idle
        )
    }

    @Test("captions running on their own, untouched for a few seconds: the buttons go")
    func hidesWhenIdle() {
        #expect(hides())
        #expect(hides(idle: ControlBarAutoHide.idleSeconds))
    }

    @Test("a recent touch keeps them")
    func recentTouch() {
        #expect(!hides(idle: ControlBarAutoHide.idleSeconds - 0.5))
        #expect(!hides(idle: 0))
    }

    @Test("captions paused for a call keep the bar, which is where it says so and where the tap to try again is")
    func keptWhilePausedForCall() {
        #expect(!hides(pausedForCall: true))
    }

    @Test("a hardware keyboard keeps the bar: Tab walks its buttons, and a bar that left mid-walk takes the focus with it")
    func keptWhileAKeyboardIsConnected() {
        #expect(!hides(hardwareKeyboardConnected: true))
        #expect(!hides(hardwareKeyboardConnected: true, idle: 600))
        #expect(hides(hardwareKeyboardConnected: false, idle: 600))
    }

    @Test("anything that needs the buttons keeps them: not listening, reading back, no lines yet, VoiceOver, switched off")
    func keptWhenNeeded() {
        let kept = [
            hides(isListening: false),
            hides(followingLatest: false),
            hides(hasLines: false),
            hides(voiceOverRunning: true),
            hides(enabled: false),
        ]
        #expect(kept == [false, false, false, false, false])
    }

    @Test("Switch Control keeps the bar: scanning to Stop or Clear takes longer than the idle window")
    func keptForSwitchControl() {
        #expect(!hides(switchControlRunning: true))
        #expect(!hides(switchControlRunning: true, idle: 60))
        #expect(hides(switchControlRunning: false, idle: 60))
    }

    @Test("a sheet over the captions keeps the bar, so it is there when the sheet closes")
    func keptWhileCovered() {
        #expect(!hides(covered: true, idle: 60))
        #expect(hides(covered: false, idle: 60))
        #expect(!hides(covered: true, idle: 0))
    }
}
