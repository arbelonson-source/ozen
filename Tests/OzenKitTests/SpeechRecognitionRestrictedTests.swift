import Testing
@testable import OzenKit

@Suite("Speech recognition blocked by Screen Time or by whoever manages the phone")
struct SpeechRecognitionRestrictedTests {
    private let blocked = PipelineFailure(
        kind: .engineUnavailable,
        detail: "",
        engineUnavailability: .speechRecognitionRestricted
    )
    private let denied = PipelineFailure(
        kind: .engineUnavailable,
        detail: "",
        engineUnavailability: EngineUnavailability(kind: .permissionDenied, detail: "Speech recognition authorization status: 1")
    )

    @Test("the away notice says it is blocked on this phone and who can allow it")
    func noticeWording() {
        let body = StoppedCaptionsNotice.content(for: .failed(blocked)).body
        #expect(body == "זיהוי הדיבור חסום בטלפון הזה. אשרו אותו ב״זמן מסך״, או בקשו ממי שמנהל את הטלפון.")
        Localization.$override.withValue(.english) {
            let english = StoppedCaptionsNotice.content(for: .failed(blocked)).body
            #expect(english == "Speech recognition is blocked on this phone. Allow it in Screen Time, or ask whoever manages the phone.")
        }
    }

    @Test("the away notice does not promise that opening the app fixes it")
    func noticeDoesNotSendToTheApp() {
        Localization.$override.withValue(.english) {
            let english = StoppedCaptionsNotice.content(for: .failed(blocked)).body
            #expect(!english.contains("Open the app to fix it"))
            #expect(!english.contains("permission"))
        }
    }

    @Test("blocked has its own action, apart from a permission the person turned down")
    func noticeAction() {
        #expect(StoppedCaptionsNotice.action(for: .failed(blocked)) == .askToUnblockSpeechRecognition)
        #expect(StoppedCaptionsNotice.action(for: .failed(denied)) == .allowSpeechRecognition)
    }

    @Test("the status wording names the block and who can lift it")
    func statusWording() {
        #expect(CaptionProblemText.speechRecognitionBlocked == "זיהוי הדיבור חסום בטלפון הזה")
        #expect(CaptionProblemText.whoCanAllowSpeechRecognition == "אשרו אותו ב״זמן מסך״, או בקשו ממי שמנהל את הטלפון")
        Localization.$override.withValue(.english) {
            #expect(CaptionProblemText.speechRecognitionBlocked == "Speech recognition is blocked on this phone")
            #expect(CaptionProblemText.whoCanAllowSpeechRecognition == "Allow it in Screen Time, or ask whoever manages the phone")
        }
    }

    @Test("Settings has no switch for it, so the failure does not point there; trying again is what is left")
    func notSentToSettings() {
        #expect(!blocked.needsSystemSettings)
        #expect(blocked.isRetryableInApp)
        #expect(!blocked.suggestsOtherEngine)
        #expect(AutoRecoveryPolicy.schedule(for: blocked) == .never)
    }

    @Test("a permission the person turned down stays as it was")
    func deniedUnchanged() {
        #expect(denied.engineUnavailability?.kind == .permissionDenied)
        #expect(denied.needsSystemSettings)
        #expect(!denied.isRetryableInApp)
        #expect(AutoRecoveryPolicy.schedule(for: denied) == .never)
        Localization.$override.withValue(.english) {
            let english = StoppedCaptionsNotice.content(for: .failed(denied)).body
            #expect(english == "Ozen doesn’t have permission for speech recognition. Open the app to fix it.")
        }
    }

    @Test("every other language has its own wording")
    func everyLanguage() {
        let english = Localization.$override.withValue(.english) { StoppedCaptionsNotice.content(for: .failed(blocked)).body }
        for language in UILanguage.allCases where language != .english {
            Localization.$override.withValue(language) {
                #expect(StoppedCaptionsNotice.content(for: .failed(blocked)).body != english, "\(language)")
                #expect(CaptionProblemText.speechRecognitionBlocked != "Speech recognition is blocked on this phone", "\(language)")
                #expect(CaptionProblemText.whoCanAllowSpeechRecognition != "Allow it in Screen Time, or ask whoever manages the phone", "\(language)")
            }
        }
    }
}
