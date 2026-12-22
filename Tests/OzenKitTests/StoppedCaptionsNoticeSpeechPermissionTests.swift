import Testing
@testable import OzenKit

@Suite("Away notice when speech recognition is denied")
struct StoppedCaptionsNoticeSpeechPermissionTests {
    private let speechDenied = PipelineFailure(
        kind: .engineUnavailable,
        detail: "",
        engineUnavailability: EngineUnavailability(kind: .permissionDenied, detail: "")
    )
    private let microphoneDenied = PipelineFailure(kind: .microphonePermissionDenied, detail: "")

    @Test("it says speech recognition, not the microphone")
    func speechWording() {
        let body = StoppedCaptionsNotice.content(for: .failed(speechDenied)).body
        #expect(body.contains("זיהוי דיבור"))
        #expect(!body.contains("מיקרופון"))
        Localization.$override.withValue(.english) {
            let english = StoppedCaptionsNotice.content(for: .failed(speechDenied)).body
            #expect(english == "Ozen doesn’t have permission for speech recognition. Open the app to fix it.")
        }
    }

    @Test("a denied microphone keeps its own wording")
    func microphoneWording() {
        let body = StoppedCaptionsNotice.content(for: .failed(microphoneDenied)).body
        #expect(body.contains("מיקרופון"))
        #expect(body != StoppedCaptionsNotice.content(for: .failed(speechDenied)).body)
    }

    @Test("each denial has its own action")
    func actions() {
        #expect(StoppedCaptionsNotice.action(for: .failed(speechDenied)) == .allowSpeechRecognition)
        #expect(StoppedCaptionsNotice.action(for: .failed(microphoneDenied)) == .allowMicrophone)
    }
}
