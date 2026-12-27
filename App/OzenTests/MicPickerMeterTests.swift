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
