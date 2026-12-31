import Testing
@testable import OzenKit

@Suite("Which readings show the sound classifier is running")
struct OtherSoundReadingTests {
    @Test("the beat detector's two alarms are not readings of other sounds")
    func beatAlarmsDoNotCount() {
        #expect(!SoundEventCatalog.isOtherSoundReading("smoke_detector"))
        #expect(!SoundEventCatalog.isOtherSoundReading("carbon_monoxide_alarm"))
    }

    @Test("any other label the classifier reports counts")
    func classifierLabelsCount() {
        #expect(SoundEventCatalog.isOtherSoundReading("doorbell"))
        #expect(SoundEventCatalog.isOtherSoundReading("fire_alarm"))
    }
}
