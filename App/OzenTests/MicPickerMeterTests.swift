import Foundation
import Testing
import OzenKit
@testable import Ozen

@Suite("Microphone meter and switch feedback")
@MainActor
struct MicPickerMeterTests {
    @Test func soundsOnlyKeepsTheMeterAndSwitchFeedbackLiveUntilACall() async {
        let audio = FakeAudioCapturer()
        let pipeline = CaptionPipeline(
            audio: audio,
            engineFactory: { FakeEngine(kind: $0.engine) },
            embedder: FakeEmbedder(),
            soundDetector: FakeSoundDetector()
        )
        defer { pipeline.stop() }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-mic-\(UUID()).json")
        let model = LiveCaptionViewModel(settingsStore: SettingsStore(fileURL: file), pipeline: pipeline)
        let picker = MicPickerView(viewModel: model)
        #expect(!picker.microphoneActive)

        await pipeline.start(settings: model.settings)
        #expect(picker.microphoneActive)
        await pipeline.listenForSoundsOnly()
        #expect(model.phase == .paused)
        #expect(audio.isCapturing)
        #expect(picker.microphoneActive)

        model.systemInterruptionChanged(began: true)
        #expect(!audio.isCapturing)
        #expect(!picker.microphoneActive)
    }

    @Test func aRefusalOnlyNamesARecordingSourceWhileListeningWithOneSelected() {
        let lapel = AudioInputDescriptor(uid: "lapel", portName: "Lapel", portType: .usb)
        let phone = AudioInputDescriptor(uid: "phone", portName: "Phone", portType: .builtInMic)
        Localization.$override.withValue(.english) {
            let idle = "The phone did not switch to “Lapel”. Try reconnecting it."
            #expect(MicPickerView.warning(tapped: lapel, selected: phone, listening: false) == idle)
            #expect(MicPickerView.warning(tapped: lapel, selected: nil, listening: true) == idle)
            #expect(MicPickerView.warning(tapped: lapel, selected: phone, listening: true)?.contains("“Phone” is still recording") == true)
            #expect(MicPickerView.warning(tapped: lapel, selected: lapel, listening: false) == nil)
            #expect(MicPickerView.warning(tapped: nil, selected: phone, listening: false) == nil)
        }
    }

    @Test func aRepeatTapMustSettleAgainEvenWhenTheRefusalIsIdentical() {
        let previous = MicPickerView.SwitchCheck(tapNumber: 1, selectedUID: "phone", message: "Try again")
        let repeated = MicPickerView.SwitchCheck(tapNumber: 2, selectedUID: "phone", message: "Try again")
        #expect(previous.warning(ifCurrent: repeated) == nil)
        #expect(repeated.warning(ifCurrent: repeated) == "Try again")
    }

    @Test func aRouteChangeCancelsTheWarningEvenWhenTheInputNamesMatch() {
        let previous = MicPickerView.SwitchCheck(tapNumber: 1, selectedUID: "first", message: "Try again")
        let changed = MicPickerView.SwitchCheck(tapNumber: 1, selectedUID: "other", message: "Try again")
        #expect(previous.warning(ifCurrent: changed) == nil)
        #expect(previous.warning(ifCurrent: nil) == nil)
    }

    private let headset = AudioInputDescriptor(uid: "headset", portName: "Headset", portType: .bluetooth)
    private let phone = AudioInputDescriptor(uid: "phone", portName: "Phone", portType: .builtInMic)

    private func check(_ attempt: MicPickerView.SwitchAttempt, _ selected: AudioInputDescriptor) -> MicPickerView.SwitchCheck? {
        attempt.check(selected: selected, selectedUID: selected.uid, listening: true)
    }

    @Test func anImmediateMatchStillGetsCheckedAndThenForgetsTheTap() throws {
        let start = ContinuousClock.now
        var attempt = MicPickerView.SwitchAttempt()
        attempt.tap(headset, now: start)
        let match = try #require(check(attempt, headset))
        #expect(match.message == nil)
        #expect(attempt.settleAt == start + .seconds(2))
        let early = attempt.settle(match, now: start + .seconds(1))
        #expect(early == nil)
        #expect(check(attempt, headset) == match)
        let confirmed = attempt.settle(match, now: start + .seconds(2))
        #expect(confirmed == nil)
        #expect(check(attempt, phone) == nil)
    }

    @Test func tappingAgainWhileConnectingGivesTheNewAttemptTwoSeconds() throws {
        let start = ContinuousClock.now
        var attempt = MicPickerView.SwitchAttempt()
        attempt.tap(headset, now: start)
        let first = try #require(check(attempt, phone))
        attempt.tap(headset, now: start + .seconds(1))
        let second = try #require(check(attempt, phone))
        #expect(first != second)
        #expect(attempt.settleAt == start + .seconds(3))
        let premature = attempt.settle(second, now: start + .seconds(2))
        #expect(premature == nil)
        let stale = attempt.settle(first, now: start + .seconds(3))
        #expect(stale == nil)
        let match = try #require(check(attempt, headset))
        let confirmed = attempt.settle(match, now: start + .seconds(3))
        #expect(confirmed == nil)
        #expect(check(attempt, phone) == nil)
    }

    @Test func aReversedSwitchWarnsAtTimeoutAndALateSuccessNeedsANewTapToWarnAgain() throws {
        let start = ContinuousClock.now
        var attempt = MicPickerView.SwitchAttempt()
        attempt.tap(headset, now: start)
        let offered = try #require(check(attempt, headset))
        let refused = try #require(check(attempt, phone))
        #expect(offered != refused)
        let warning = attempt.settle(refused, now: start + .seconds(2))
        #expect(warning != nil)
        #expect(warning == refused.message)
        let late = try #require(check(attempt, headset))
        let recovered = attempt.settle(late, now: start + .seconds(3))
        #expect(recovered == nil)
        #expect(check(attempt, phone) == nil)

        attempt.tap(headset, now: start + .seconds(4))
        let retry = try #require(check(attempt, phone))
        #expect(refused.warning(ifCurrent: retry) == nil)
        let retried = attempt.settle(retry, now: start + .seconds(6))
        #expect(retried == warning)
    }

    @Test func aQuietSignalKeepsTheWholeTickInsideTheLeadingEdge() {
        for rtl in [false, true] {
            #expect(LevelMeter.peakTickOffset(width: 200, peak: 0.001, rightToLeft: rtl) == 0)
        }
    }

    @Test func fullVolumeKeepsTheWholeTickInsideTheTrailingEdge() {
        #expect(LevelMeter.peakTickOffset(width: 200, peak: 1, rightToLeft: false) == 198)
        #expect(LevelMeter.peakTickOffset(width: 200, peak: 1, rightToLeft: true) == -198)
    }
}
