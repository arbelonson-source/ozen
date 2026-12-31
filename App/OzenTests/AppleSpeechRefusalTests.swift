import Speech
import Testing
import OzenKit
import OzenPlatform

@Suite("What the built-in recognizer reports for each speech recognition permission answer")
struct AppleSpeechRefusalTests {
    @Test("blocked by Screen Time or whoever manages the phone is its own reason, not a permission the person turned down")
    func restricted() {
        #expect(AppleSpeechEngine.refusal(for: .restricted)?.kind == .speechRecognitionRestricted)
    }

    @Test("turned down or never asked stays a permission the person can give in Settings; allowed is no refusal")
    func others() {
        #expect(AppleSpeechEngine.refusal(for: .denied)?.kind == .permissionDenied)
        #expect(AppleSpeechEngine.refusal(for: .notDetermined)?.kind == .permissionDenied)
        #expect(AppleSpeechEngine.refusal(for: .authorized) == nil)
    }
}
