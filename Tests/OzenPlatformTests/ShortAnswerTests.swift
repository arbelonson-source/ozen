import Testing
@testable import OzenPlatform

struct ShortAnswerTests {
    @Test func aFinishedLineAlwaysReachesTheEncoder() {
        let clipTime = WhisperKitEngine().finalWindowClipTime(languageCode: "en")
        let skippedSamples = Int(clipTime * 16_000)
        for count in [4_800, 9_600, 16_000, 16_001, 19_200] {
            #expect(count > skippedSamples)
        }
    }
}
