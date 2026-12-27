import Testing
import OzenKit
@testable import Ozen

@Suite("Microphone meter and switch feedback")
@MainActor
struct MicPickerMeterTests {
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
