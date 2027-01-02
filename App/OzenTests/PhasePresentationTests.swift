import Foundation
import Testing
@testable import Ozen
@testable import OzenKit

/// The status line is the only thing that tells her what the app is doing,
/// so what it says for each state is pinned down here.
@Suite("Status line")
@MainActor
struct PhasePresentationTests {
    @Test func waitingApprovalInk() {
        let phase = failure(EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.waitingApproval))
        let status = PhasePresentation(phase: phase, engine: .homeServer, interruptedBySystem: false)
        #expect(status.warningInk == OzenPalette.amber)
    }
    @Test("The Wi-Fi action names the first choice", arguments: UILanguage.allCases)
    func waitingAction(_ language: UILanguage) {
        Localization.$override.withValue(language) {
            let waiting = failure(EngineUnavailability(kind: .waitingForWiFi, detail: ""))
            for builtIn in [true, false] {
                let status = PhasePresentation(phase: waiting, engine: .whisperKit, interruptedBySystem: false, builtInOffered: builtIn)
                #expect(status.action == .confirmCellularDownload)
                #expect(status.landscapeAction == (builtIn ? tr("כתוביות עכשיו", "Captions now") : tr("להוריד עכשיו", "Download now")))
            }
        }
    }

    @Test func statusNamesAndWarningColors() {
        for language in UILanguage.allCases {
            Localization.$override.withValue(language) {
                let fault = PipelinePhase.failed(PipelineFailure(kind: .audioSessionFailed, detail: ""))
                let waiting = failure(EngineUnavailability(kind: .waitingForWiFi, detail: ""))
                for phase in [PipelinePhase.paused, .listening, .idle, fault, waiting] {
                    let status = PhasePresentation(phase: phase, engine: .whisperKit, interruptedBySystem: false)
                    #expect(status.spokenAction.localizedCaseInsensitiveContains(status.actionWord))
                    #expect(status.spokenAction.contains(status.actionLabel ?? status.title))
                }
                let retry = PhasePresentation(phase: fault, engine: .whisperKit, interruptedBySystem: false, scheduledRetry: ScheduledRetry(at: 0, attempt: 1))
                #expect(retry.warningInk == OzenPalette.amber)
                #expect(PhasePresentation(phase: waiting, engine: .whisperKit, interruptedBySystem: false).warningInk == OzenPalette.amber)
                #expect(PhasePresentation(phase: fault, engine: .whisperKit, interruptedBySystem: false).warningInk == OzenPalette.danger)
            }
        }
    }

    @Test func homeConnectionStatus() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Tests/Fixtures/logic/home-question.json")
        let cases = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: file))
        for row in cases {
            let kind: EngineUnavailability.Kind = row[0] == HomeServer.waitingApproval ? .homeServerUnreachable : .homeServerRejected
            Localization.$override.withValue(.english) {
                let stopped = PhasePresentation(
                    phase: failure(EngineUnavailability(kind: kind, detail: row[0])), engine: .homeServer,
                    interruptedBySystem: false, offerBackup: true
                )
                #expect(stopped.title == row[1])
                let listening = PhasePresentation(
                    phase: .listening, engine: .whisperKit, interruptedBySystem: false, coveringForCloud: true,
                    coveredEngine: .homeServer, coverReason: kind, coverDetail: row[0]
                )
                #expect(listening.detail?.contains(row[1]) == true)
            }
        }
    }

    private func failure(_ why: EngineUnavailability) -> PipelinePhase {
        .failed(PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: why))
    }

    @Test("A busy microphone gives an action in every language")
    func translatedCallAdvice() {
        for language in UILanguage.allCases {
            Localization.$override.withValue(language) {
                let busy = PhasePresentation(phase: .listening, engine: nil, interruptedBySystem: true, microphoneReply: .busy)
                #expect(busy.action == .resume)
                #expect(busy.detail?.isEmpty == false)
                #expect((busy.title == "Another app still has the microphone") == (language == .english))
                #expect((busy.detail == "End the call or close that app, then tap again.") == (language == .english))
            }
        }
    }

    @Test("A microphone that answers nothing asks to open Ozen again", arguments: [true, false])
    func stuckMicrophone(interrupted: Bool) {
        for language in UILanguage.allCases {
            Localization.$override.withValue(language) {
                let stuck = PhasePresentation(phase: .listening, engine: nil, interruptedBySystem: interrupted, microphoneReply: .stuck)
                #expect(stuck.action == (interrupted ? .resume : .retry))
                #expect(stuck.detail?.contains(language == .hebrew ? "אוזן" : "Ozen") == true)
                #expect((stuck.title == "The microphone isn’t responding") == (language == .english))
            }
        }
    }

    @Test("After a tap the next tap always does something, also while the phone speaks or records", arguments: [true, false])
    func replyKeepsAWorkingTap(speaking: Bool) {
        for reply in [LiveCaptionViewModel.MicrophoneReply.trying, .busy, .stuck] {
            let held = PhasePresentation(
                phase: .paused, engine: nil, interruptedBySystem: true, microphoneReply: reply,
                pausedForSpeech: speaking, soundsOnlyRequested: true, pausedForRecording: !speaking
            )
            #expect(held.action == .resume)
        }
    }

    @Test("A missing microphone permission is still named after a tap")
    func replyKeepsThePermissionAdvice() {
        let denied = PipelinePhase.failed(PipelineFailure(kind: .microphonePermissionDenied, detail: ""))
        let plain = PhasePresentation(phase: denied, engine: nil, interruptedBySystem: true)
        let tapped = PhasePresentation(phase: denied, engine: nil, interruptedBySystem: true, microphoneReply: .busy)
        #expect(tapped.title == plain.title)
        #expect(tapped.action == plain.action)
    }

    @Test("Every interrupted screen offers a way back")
    func sharedCallCases() throws {
        struct Row: Decodable {
            let phase: String
            let speech: Bool
            let sounds: Bool
            let callStatus: Bool
        }
        struct Table: Decodable { let cases: [Row] }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let rows = try JSONDecoder().decode(Table.self, from: Data(contentsOf: root.appendingPathComponent("Tests/Fixtures/logic/call-retry.json")))
        let phases: [String: PipelinePhase] = ["idle": .idle, "paused": .paused, "starting": .startingAudio, "listening": .listening]
        for row in rows.cases {
            let phase = try #require(phases[row.phase])
            let status = PhasePresentation(phase: phase, engine: nil, interruptedBySystem: true, pausedForSpeech: row.speech, soundsOnlyRequested: row.sounds)
            #expect((status.systemImage == "phone.fill") == row.callStatus)
            #expect(status.action != .none)
        }
    }

    @Test("a call only promises captions back when it interrupted them, not ones she paused or stopped")
    func callWordingOnlyForInterruptedCaptions() {
        let call = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: true)
        #expect(call.systemImage == "phone.fill")
        #expect(PhasePresentation(phase: .paused, engine: .whisperKit, interruptedBySystem: true, pausedForSpeech: true).title == call.title)
        #expect(PhasePresentation(phase: .startingAudio, engine: .whisperKit, interruptedBySystem: true).title == call.title)

        let paused = PhasePresentation(phase: .paused, engine: .whisperKit, interruptedBySystem: true)
        #expect(paused.title == PhasePresentation(phase: .paused, engine: .whisperKit, interruptedBySystem: false).title)
        #expect(paused.title != call.title)
        let off = PhasePresentation(phase: .idle, engine: .whisperKit, interruptedBySystem: true)
        #expect(off.title == PhasePresentation(phase: .idle, engine: .whisperKit, interruptedBySystem: false).title)
    }

    @Test("a call doesn't cover a failure nothing will retry: those captions don't come back when it ends")
    func callOverFailure() {
        let call = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: true)
        let keyNeeded = failure(EngineUnavailability(kind: .cloudKeyNeeded, detail: ""))
        let duringCall = PhasePresentation(phase: keyNeeded, engine: .cloud, interruptedBySystem: true)
        #expect(duringCall.title != call.title)
        #expect(duringCall.title == PhasePresentation(phase: keyNeeded, engine: .cloud, interruptedBySystem: false).title)
        #expect(duringCall.action == .openEngineSettings)

        let noMicrophone = PipelinePhase.failed(PipelineFailure(kind: .microphonePermissionDenied, detail: ""))
        #expect(PhasePresentation(phase: noMicrophone, engine: nil, interruptedBySystem: true).action == .openSystemSettings)

        let retrying = PhasePresentation(
            phase: .failed(PipelineFailure(kind: .audioSessionFailed, detail: "")),
            engine: .whisperKit,
            interruptedBySystem: true,
            scheduledRetry: ScheduledRetry(at: 0, attempt: 1)
        )
        #expect(retrying.title == call.title)
    }

    @Test("a picked microphone that stopped sending sound is named; any other stays the microphone")
    func namedMicrophoneFailure() {
        let named = PhasePresentation(phase: .failed(PipelineFailure(kind: .audioSessionFailed, detail: "", inputName: "Lapel Pro")), engine: .whisperKit, interruptedBySystem: false)
        let unnamed = PhasePresentation(phase: .failed(PipelineFailure(kind: .audioSessionFailed, detail: "")), engine: .whisperKit, interruptedBySystem: false)
        #expect(named.title == tr("המיקרופון \u{2068}%1\u{2069} לא מגיב", "%1 isn’t responding", args: ["Lapel Pro"]))
        #expect(named.title.contains("Lapel Pro"))
        #expect(unnamed.title == tr("המיקרופון לא מגיב", "The microphone isn’t responding"))
        #expect(named.action == .retry)
    }

    @Test("waiting for Wi-Fi says the size, and a tap asks before using cellular data")
    func waitingForWiFi() {
        let presentation = PhasePresentation(
            phase: failure(EngineUnavailability(kind: .waitingForWiFi, detail: "", downloadMegabytes: 626)),
            engine: .whisperKit,
            interruptedBySystem: false
        )
        #expect(presentation.action == .confirmCellularDownload)
        #expect(presentation.detail?.contains("626\u{00A0}MB") == true)
        #expect(presentation.isBusy == false)
    }

    @Test("an unknown model size is left out rather than shown as 0 MB")
    func waitingForWiFiUnknownSize() {
        let presentation = PhasePresentation(
            phase: failure(EngineUnavailability(kind: .waitingForWiFi, detail: "", downloadMegabytes: 0)),
            engine: .whisperKit,
            interruptedBySystem: false
        )
        #expect(presentation.detail?.contains("MB") == false)
    }

    @Test("waiting for Wi-Fi with the phone's built-in recognition on offer says a tap gives captions right now, and keeps the size")
    func waitingForWiFiOffersBuiltIn() {
        let phase = failure(EngineUnavailability(kind: .waitingForWiFi, detail: "", downloadMegabytes: 626))
        let offered = PhasePresentation(phase: phase, engine: .whisperKit, interruptedBySystem: false, builtInOffered: true)
        let plain = PhasePresentation(phase: phase, engine: .whisperKit, interruptedBySystem: false)
        #expect(offered.title == plain.title)
        #expect(offered.action == .confirmCellularDownload)
        #expect(offered.detail?.contains("626\u{00A0}MB") == true)
        #expect(offered.detail?.contains("לכתוביות כבר עכשיו") == true)
        #expect(plain.detail?.contains("לכתוביות כבר עכשיו") == false)
    }

    @Test("captions from the starter model while the chosen model downloads say so, not that the built-in recognition writes them")
    func coveringWithTheStarter() {
        func covering(gettingReady: Bool) -> PhasePresentation {
            PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false, coveringForCloud: true, coveredEngine: .whisperKit, coverReason: .waitingForWiFi, modelGettingReady: gettingReady, starterCover: true)
        }
        for status in [covering(gettingReady: false), covering(gettingReady: true)] {
            #expect(status.tint == .green && status.action == .pause)
            #expect(status.detail?.contains("מודל התחלה קטן") == true)
            #expect(status.detail?.contains("המובנה בטלפון") == false)
        }
        #expect(covering(gettingReady: false).detail?.contains("Wi\u{2011}Fi") == true)
        #expect(covering(gettingReady: true).detail?.contains("בהכנה") == true)
    }

    @Test("captions from the built-in recognition while the model waits say so, not that the cloud is down")
    func coveringForTheWaitingModel() {
        func covering(gettingReady: Bool) -> PhasePresentation {
            PhasePresentation(phase: .listening, engine: .appleSpeech, interruptedBySystem: false, coveringForCloud: true, coveredEngine: .whisperKit, coverReason: .waitingForWiFi, modelGettingReady: gettingReady)
        }
        let plain = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false)
        let waiting = covering(gettingReady: false)
        let gettingReady = covering(gettingReady: true)
        for status in [waiting, gettingReady] {
            #expect(status.title == plain.title)
            #expect(status.tint == .green && status.action == .pause)
            #expect(status.detail?.contains("המובנה בטלפון") == true)
            #expect(status.detail?.contains("בענן") == false)
        }
        #expect(waiting.detail?.contains("Wi\u{2011}Fi") == true)
        #expect(gettingReady.detail?.contains("בהכנה") == true)
    }

    @Test("for a few seconds after the downloaded model takes over, the status line says it is ready")
    func modelJustReady() {
        let ready = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false, modelJustReady: true)
        let plain = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false)
        #expect(ready.title == plain.title && ready.action == .pause && ready.tint == .green)
        #expect(ready.detail?.contains("המודל מוכן") == true)
        #expect(plain.detail?.contains("המודל מוכן") == false)
    }

    @Test("a full phone says how much room to free, and a tap opens the model choice")
    func notEnoughStorage() {
        let presentation = PhasePresentation(
            phase: failure(EngineUnavailability(kind: .notEnoughStorage, detail: "", downloadMegabytes: 626, missingMegabytes: 1_300)),
            engine: .whisperKit,
            interruptedBySystem: false
        )
        #expect(presentation.action == .openEngineSettings)
        #expect(presentation.detail?.contains("1.3\u{00A0}GB") == true)
        #expect(presentation.tint == .red)
    }

    @Test("cloud captions without a usable key or credit send the person to Settings; no internet offers a retry")
    func cloudFailures() {
        let key = PhasePresentation(phase: failure(EngineUnavailability(kind: .cloudKeyNeeded, detail: "")), engine: .cloud, interruptedBySystem: false)
        let credit = PhasePresentation(phase: failure(EngineUnavailability(kind: .cloudOutOfCredit, detail: "")), engine: .cloud, interruptedBySystem: false)
        let offline = PhasePresentation(phase: failure(EngineUnavailability(kind: .noInternet, detail: "")), engine: .cloud, interruptedBySystem: false)
        #expect(key.action == .openEngineSettings)
        #expect(!key.title.contains("OpenRouter") && key.title.contains("בענן"))
        #expect(credit.action == .openEngineSettings)
        #expect(offline.action == .retry)
        #expect(key.isBusy == false)
    }

    @Test("what only the person who set up the phone can fix tells her to ask them, and no engine name reaches her in English")
    func familyOnlyFailures() {
        for kind in [EngineUnavailability.Kind.cloudKeyNeeded, .cloudOutOfCredit, .homeServerRejected] {
            let shown = PhasePresentation(phase: failure(EngineUnavailability(kind: kind, detail: "")), engine: .cloud, interruptedBySystem: false)
            #expect(shown.detail?.contains("ממי שהגדיר את הטלפון") == true, "\(kind)")
            #expect(shown.action == .openEngineSettings)
        }
        let phone = PhasePresentation(phase: failure(EngineUnavailability(kind: .other, detail: "")), engine: .whisperKit, interruptedBySystem: false)
        #expect(!phone.title.contains("Whisper"))
    }

    @Test("the phone's own model covering for the cloud still reads as listening, and says why")
    func coveringForCloud() {
        let covering = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false, coveringForCloud: true)
        let plain = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false)
        #expect(covering.title == plain.title)
        #expect(covering.action == .pause)
        #expect(covering.tint == .green)
        #expect(covering.detail != plain.detail)
        #expect(covering.detail?.contains("בענן") == true)
    }

    @Test("covering for the home computer says whether it couldn't be reached or refused the pairing code")
    func coveringForHomeServer() {
        func covering(_ reason: EngineUnavailability.Kind) -> PhasePresentation {
            PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false, coveringForCloud: true, coveredEngine: .homeServer, coverReason: reason)
        }
        let unreachable = covering(.homeServerUnreachable)
        let refused = covering(.homeServerRejected)
        #expect(unreachable.detail?.contains("אין חיבור למחשב בבית") == true)
        #expect(refused.detail?.contains("קוד הצימוד") == true)
        #expect(refused.action == .pause && refused.tint == .green)
        #expect(refused.detail?.contains("ממי שהגדיר את הטלפון") == true)
        #expect(refused.detail?.hasSuffix("הקישו כדי להשהות") == true)
        #expect(!refused.detailFitsInStatus && !unreachable.detailFitsInStatus)
    }

    @Test("a home computer that turned the phone away is named by why: pairing changed, no code, or code refused")
    func rejectedHomeServerNamesTheProblem() {
        func shown(_ detail: String) -> PhasePresentation {
            PhasePresentation(phase: failure(EngineUnavailability(kind: .homeServerRejected, detail: detail)), engine: .homeServer, interruptedBySystem: false)
        }
        #expect(shown(HomeServer.pairingChanged).title == HomeServer.pairingChangedText())
        #expect(shown(HomeServer.noCode).title == HomeServer.rejectionTitle(detail: HomeServer.noCode))
        #expect(shown("pairing code refused").title == HomeServer.rejectionTitle(detail: "pairing code refused"))
        #expect(shown(HomeServer.pairingChanged).title != shown("pairing code refused").title)
        func covering(_ detail: String) -> PhasePresentation {
            PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false, coveringForCloud: true, coveredEngine: .homeServer, coverReason: .homeServerRejected, coverDetail: detail)
        }
        #expect(covering(HomeServer.pairingChanged).detail == HomeServer.rejectedCoverDetail(detail: HomeServer.pairingChanged))
        #expect(covering(HomeServer.pairingChanged).detail != covering("pairing code refused").detail)
    }

    @Test("no saved address, a refused key and a slow cloud each say what is wrong, on the screen and in the cover line")
    func causesAreNamedNotGuessed() {
        func shown(_ why: EngineUnavailability, _ engine: TranscriptionEngineKind) -> PhasePresentation {
            PhasePresentation(phase: failure(why), engine: engine, interruptedBySystem: false)
        }
        func covering(_ reason: EngineUnavailability.Kind, _ detail: String, _ covered: TranscriptionEngineKind) -> PhasePresentation {
            PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false, coveringForCloud: true, coveredEngine: covered, coverReason: reason, coverDetail: detail)
        }
        let noAddress = EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.noAddress)
        #expect(shown(noAddress, .homeServer).title == HomeServer.rejectionTitle(detail: HomeServer.noAddress))
        #expect(shown(noAddress, .homeServer).action == .openEngineSettings)
        #expect(covering(.homeServerUnreachable, HomeServer.noAddress, .homeServer).detail == HomeServer.addressCoverDetail(detail: HomeServer.noAddress))
        #expect(covering(.homeServerUnreachable, HomeServer.needsEncryption, .homeServer).detail == HomeServer.addressCoverDetail(detail: HomeServer.needsEncryption))
        #expect(covering(.homeServerUnreachable, "no answer", .homeServer).detail != HomeServer.addressCoverDetail(detail: HomeServer.noAddress))
        let rejected = CloudSpeechError.keyRejected.unavailability
        let missing = CloudSpeechError.keyMissing.unavailability
        #expect(shown(rejected, .cloud).title == CloudKeyCheck.rejected.message)
        #expect(shown(missing, .cloud).title != CloudKeyCheck.rejected.message)
        #expect(covering(.cloudKeyNeeded, rejected.detail, .cloud).detail?.hasPrefix(CloudKeyCheck.rejected.message) == true)
        #expect(covering(.cloudKeyNeeded, missing.detail, .cloud).detail?.hasPrefix(CloudKeyCheck.rejected.message) == false)
        let slow = shown(CloudSpeechError.timedOut.unavailability, .cloud)
        let offline = shown(CloudSpeechError.offline.unavailability, .cloud)
        #expect(slow.title == shown(CloudSpeechError.rateLimited.unavailability, .cloud).title)
        #expect(slow.title != offline.title)
        #expect(slow.action == .retry)
    }

    @Test("a short hint stays in the status button; a long one gets its own line rather than being cut off")
    func longDetailsLeaveTheButton() {
        let listening = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false)
        let paused = PhasePresentation(phase: .paused, engine: .whisperKit, interruptedBySystem: false)
        let setUp = PhasePresentation(phase: failure(EngineUnavailability(kind: .homeServerRejected, detail: "")), engine: .homeServer, interruptedBySystem: false)
        #expect(listening.detailFitsInStatus && paused.detailFitsInStatus)
        #expect(!setUp.detailFitsInStatus)
        let nothing = PhasePresentation(phase: .startingAudio, engine: .whisperKit, interruptedBySystem: false)
        #expect(nothing.detail == nil && nothing.detailFitsInStatus)
    }

    @Test("the home computer covering for the cloud says so, not that the phone carries on")
    func homeComputerCoveringForCloud() {
        let shown = PhasePresentation(phase: .listening, engine: .homeServer, interruptedBySystem: false, coveringForCloud: true, coveredEngine: .cloud, coverReason: .noInternet)
        #expect(shown.detail == "אין חיבור לענן, ממשיכים עם המחשב בבית · הקישו כדי להשהות")
        #expect(shown.action == .pause && shown.tint == .green)
    }

    @Test("covering for the cloud says what only the family can fix, and the button still pauses, as it does for no internet")
    func coveringForCloudActionableReasons() {
        func covering(_ reason: EngineUnavailability.Kind) -> PhasePresentation {
            PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false, coveringForCloud: true, coveredEngine: .cloud, coverReason: reason)
        }
        let noKey = covering(.cloudKeyNeeded)
        let noCredit = covering(.cloudOutOfCredit)
        let offline = covering(.noInternet)
        #expect(noKey.detail?.contains("OpenRouter") == false && noKey.detail?.contains("ממי שהגדיר את הטלפון") == true)
        #expect(noKey.action == .pause && noKey.tint == .green)
        #expect(noCredit.detail?.contains("הקרדיט") == true)
        #expect(noCredit.action == .pause && noCredit.tint == .green)
        let wrongLanguage = covering(.cloudLanguageNotCovered)
        #expect(wrongLanguage.detail?.contains("שירות אחר") == true)
        #expect(wrongLanguage.action == .pause && wrongLanguage.tint == .green)
        for shown in [noKey, noCredit, wrongLanguage] {
            #expect(shown.detail?.hasSuffix("הקישו כדי להשהות") == true)
        }
        // No internet still just says so and lets her keep going: nothing
        // in Settings would fix a dropped connection.
        #expect(offline.action == .pause)
        #expect(offline.detail?.contains("בענן") == true)
    }

    @Test("paused while the phone talks says so, and that captions come back by themselves")
    func pausedForSpeech() {
        let speaking = PhasePresentation(phase: .paused, engine: .whisperKit, interruptedBySystem: false, pausedForSpeech: true)
        #expect(speaking.title == "הטלפון מדבר")
        #expect(speaking.action == .stopSpeaking)
        #expect(speaking.actionLabel == "עצירת הדיבור")
        #expect(speaking.actionWord == "עצירת הדיבור")
        #expect(speaking.stateDetail == "הכתוביות ימשיכו לבד כשהטלפון יסיים לדבר")
        #expect(speaking.detail?.contains("הקישו כדי לעצור אותו") == true)
        let byHand = PhasePresentation(phase: .paused, engine: .whisperKit, interruptedBySystem: false)
        #expect(byHand.title == "מושהה")
        #expect(byHand.detail == "הקישו כדי להמשיך")
        #expect(PhasePresentation(phase: .idle, engine: .whisperKit, interruptedBySystem: false).title == "הכתוביות כבויות")
    }

    @Test("sizes read as MB below a gigabyte and as GB with one decimal above")
    func sizeText() {
        #expect(PhasePresentation.sizeText(megabytes: 450) == "450\u{00A0}MB")
        #expect(PhasePresentation.sizeText(megabytes: 999) == "999\u{00A0}MB")
        #expect(PhasePresentation.sizeText(megabytes: 1_000) == "1.0\u{00A0}GB")
        #expect(PhasePresentation.sizeText(megabytes: 1_300) == "1.3\u{00A0}GB")
        // Rounded up: freeing 1.3 GB would leave it a megabyte short.
        #expect(PhasePresentation.sizeText(megabytes: 1_301) == "1.4\u{00A0}GB")
    }

    @Test("a phone call outranks every other state, and a tap tries to take the microphone back right now")
    func phoneCall() {
        let presentation = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: true)
        #expect(presentation.action == .resume)
        #expect(presentation.systemImage == "phone.fill")
        #expect(presentation.detail?.contains("לנסות עכשיו") == true)
    }

    @Test("the microphone taken away says a call or another app may have it, since either one pauses captions this way")
    func callOrAnotherApp() {
        Localization.$override.withValue(.english) {
            let presentation = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: true)
            #expect(presentation.title == "Captions paused for a call or another app")
            #expect(presentation.detail == "They’ll continue on their own once the microphone is free · Tap to try now")
        }
        Localization.$override.withValue(.hebrew) {
            let presentation = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: true)
            #expect(presentation.title == "הכתוביות מושהות בגלל שיחת טלפון או אפליקציה אחרת")
            #expect(presentation.detail == "הכתוביות ימשיכו לבד כשהמיקרופון יתפנה · הקישו כדי לנסות עכשיו")
        }
    }

    @Test("a failure with a retry on the way says so and still lets her retry now")
    func scheduledRetry() {
        let presentation = PhasePresentation(
            phase: .failed(PipelineFailure(kind: .audioSessionFailed, detail: "")),
            engine: .whisperKit,
            interruptedBySystem: false,
            scheduledRetry: ScheduledRetry(at: 0, attempt: 1)
        )
        #expect(presentation.action == .retry)
        #expect(presentation.isBusy)
        #expect(presentation.detail?.contains("מנסים שוב אוטומטית") == true)
    }

    @Test("a denied microphone sends her to the system settings, not to a retry that can't work")
    func permissionDenied() {
        let presentation = PhasePresentation(
            phase: .failed(PipelineFailure(kind: .microphonePermissionDenied, detail: "")),
            engine: nil,
            interruptedBySystem: false
        )
        #expect(presentation.action == .openSystemSettings)
    }

    @Test("speech recognition blocked by Screen Time or whoever manages the phone says so, and is not sent to Settings where it can't be allowed")
    func speechRecognitionBlocked() {
        let blocked = PhasePresentation(phase: failure(EngineUnavailability.speechRecognitionRestricted), engine: .appleSpeech, interruptedBySystem: false)
        #expect(blocked.action == .retry)
        #expect(blocked.title == "זיהוי הדיבור חסום בטלפון הזה")
        #expect(blocked.detail == "אשרו אותו ב״זמן מסך״, או בקשו ממי שמנהל את הטלפון · הקישו כדי לנסות שוב")
        #expect(!blocked.isBusy)

        let turnedDown = EngineUnavailability(kind: .permissionDenied, detail: "Speech recognition authorization status: 1")
        let denied = PhasePresentation(phase: failure(turnedDown), engine: .appleSpeech, interruptedBySystem: false)
        #expect(denied.action == .openSystemSettings)
        #expect(denied.title == "אין אישור לזיהוי דיבור")
        #expect(denied.detail == "הקישו כדי לפתוח את הגדרות המכשיר ולאשר גישה")
    }

    @Test("listening pauses on tap, a download shows its progress")
    func everydayStates() {
        #expect(PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false).action == .pause)
        let downloading = PhasePresentation(
            phase: .preparingEngine(EnginePreparationProgress(stage: .downloadingModel, fraction: 0.42, detail: "small")),
            engine: .whisperKit,
            interruptedBySystem: false
        )
        #expect(downloading.progress == 0.42)
        #expect(downloading.title.contains("42%"))

        let timed = PhasePresentation(
            phase: .preparingEngine(EnginePreparationProgress(stage: .downloadingModel, fraction: 0.42, detail: "small")),
            engine: .whisperKit,
            interruptedBySystem: false,
            downloadSecondsRemaining: 200
        )
        #expect(timed.detail?.hasPrefix("עוד כ־3 דקות · ") == true)
    }

    @Test("the status button says what a tap does, the written and spoken words differ for each action")
    func buttonSaysWhatATapDoes() {
        let listening = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false)
        let paused = PhasePresentation(phase: .paused, engine: .whisperKit, interruptedBySystem: false)
        let off = PhasePresentation(phase: .idle, engine: .whisperKit, interruptedBySystem: false)
        #expect(listening.actionLabel == "השהיית כתוביות" && listening.actionWord == "השהיה")
        #expect(paused.actionLabel == "המשך כתוביות" && paused.actionWord == "המשך")
        #expect(off.actionLabel == "התחלת כתוביות" && off.actionWord == "התחלה")
        #expect(listening.actionLabel != paused.actionLabel && listening.actionWord != paused.actionWord)
        #expect(Set([listening.actionWord, paused.actionWord, off.actionWord]).count == 3)
        #expect(listening.detail == "הקישו כדי להשהות")
        #expect(listening.title == "מאזינה" && paused.title == "מושהה")
        #expect(listening.stateDetail == nil && paused.stateDetail == nil && off.stateDetail == nil)

        let covering = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false, coveringForCloud: true, coveredEngine: .homeServer, coverReason: .homeServerUnreachable)
        #expect(covering.actionLabel == listening.actionLabel)
        #expect(covering.stateDetail == "אין חיבור למחשב בבית, ממשיכים בזיהוי שבטלפון")

        let soundsOnly = PhasePresentation(phase: .paused, engine: nil, interruptedBySystem: false, soundsOnly: true)
        #expect(soundsOnly.actionLabel == paused.actionLabel && soundsOnly.stateDetail == nil)

        let setUp = PhasePresentation(phase: failure(EngineUnavailability(kind: .homeServerRejected, detail: "")), engine: .homeServer, interruptedBySystem: false)
        #expect(setUp.actionLabel == nil)
        #expect(setUp.actionWord == setUp.title && setUp.stateDetail == setUp.detail)
    }

    @Test("after the last byte the screen says the file is being checked, with no bar")
    func checkingTheFile() {
        let checking = PhasePresentation(
            phase: .preparingEngine(EnginePreparationProgress(stage: .checkingModel, detail: "small")),
            engine: .whisperKit,
            interruptedBySystem: false
        )
        #expect(checking.title == "בודקים את הקובץ…")
        #expect(checking.progress == nil)
        #expect(checking.isBusy)
    }

    @Test("the first load of a model says it is a wait of minutes, without promising it is the only one; later loads don't")
    func firstLoad() {
        let first = PhasePresentation(
            phase: .preparingEngine(EnginePreparationProgress(stage: .loadingModel, detail: "small", isFirstTime: true)),
            engine: .whisperKit,
            interruptedBySystem: false
        )
        let later = PhasePresentation(
            phase: .preparingEngine(EnginePreparationProgress(stage: .loadingModel, detail: "small")),
            engine: .whisperKit,
            interruptedBySystem: false
        )
        #expect(first.detail?.contains("כמה דקות") == true)
        #expect(first.detail?.contains("פעם אחת בלבד") == false)
        #expect(later.detail?.contains("כמה דקות") == false)
        #expect(first.title != later.title)
    }

    @Test("a load that has run long says it can take minutes, without promising it is the only time")
    func longLoad() {
        let long = PhasePresentation(
            phase: .preparingEngine(EnginePreparationProgress(stage: .loadingModel, detail: "small", isTakingLong: true)),
            engine: .whisperKit,
            interruptedBySystem: false
        )
        let quick = PhasePresentation(
            phase: .preparingEngine(EnginePreparationProgress(stage: .loadingModel, detail: "small")),
            engine: .whisperKit,
            interruptedBySystem: false
        )
        #expect(long.title != quick.title)
        #expect(long.detail?.contains("כמה דקות") == true)
        #expect(long.detail?.contains("רק רגע") == false)
        #expect(long.detail?.contains("פעם אחת בלבד") == false)
    }

    @Test("time left reads as words, never falsely precise")
    func remainingText() {
        #expect(PhasePresentation.remainingText(seconds: 20) == "עוד פחות מדקה")
        #expect(PhasePresentation.remainingText(seconds: 75) == "עוד כדקה")
        #expect(PhasePresentation.remainingText(seconds: 125) == "עוד כשתי דקות")
        #expect(PhasePresentation.remainingText(seconds: 1_500) == "עוד כ־25 דקות")
        #expect(PhasePresentation.remainingText(seconds: 3_600) == "עוד יותר משעה")
    }

    @Test("a home computer that can't be reached says to scan its QR code again and to allow Local Network, and keeps the retry")
    func homeServerUnreachableNamesQRAndLocalNetwork() {
        Localization.$override.withValue(.english) {
            let phase = failure(EngineUnavailability(kind: .homeServerUnreachable, detail: ""))
            let shown = PhasePresentation(phase: phase, engine: .homeServer, interruptedBySystem: false)
            #expect(shown.action == .retry)
            #expect(shown.detail == HomeServer.unreachableDetail(localNetworkHint: true))
            #expect(shown.detail?.contains("scan its QR code again") == true)
            #expect(shown.detail?.contains("Settings › Privacy & Security › Local Network") == true)
            #expect(shown.detail?.hasSuffix("Tap to try again") == true)
            let offered = PhasePresentation(phase: phase, engine: .homeServer, interruptedBySystem: false, offerBackup: true)
            #expect(offered.detail == HomeServer.unreachableBackupDetail(localNetworkHint: true))
        }
    }

    @Test("no saved address keeps its advice and Settings button with a backup offered or a retry scheduled")
    func missingAddressKeepsItsAdvice() {
        let phase = failure(EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.noAddress))
        let bare = PhasePresentation(phase: phase, engine: .homeServer, interruptedBySystem: false)
        #expect(bare.action == .openEngineSettings)
        for (backup, retry) in [(true, false), (false, true), (true, true)] {
            let shown = PhasePresentation(
                phase: phase, engine: .homeServer, interruptedBySystem: false,
                scheduledRetry: retry ? ScheduledRetry(at: 0, attempt: 1) : nil, offerBackup: backup
            )
            #expect(shown.detail == bare.detail, "backup \(backup) retry \(retry)")
            #expect(shown.action == .openEngineSettings, "backup \(backup) retry \(retry)")
            #expect(!shown.isBusy)
        }
    }

    @Test("a home computer that can't be reached, with no backup on the phone, points to the backup instead of only retrying")
    func homeServerUnreachableOffersBackup() {
        let phase = failure(EngineUnavailability(kind: .homeServerUnreachable, detail: ""))
        let plain = PhasePresentation(phase: phase, engine: .homeServer, interruptedBySystem: false)
        #expect(plain.action == .retry)
        let offered = PhasePresentation(phase: phase, engine: .homeServer, interruptedBySystem: false, offerBackup: true)
        #expect(offered.action == .openBackupSettings)
        #expect(offered.detail != plain.detail)
        let retrying = PhasePresentation(
            phase: phase, engine: .homeServer, interruptedBySystem: false,
            scheduledRetry: ScheduledRetry(at: 0, attempt: 1), offerBackup: true
        )
        #expect(retrying.action == .openBackupSettings)
        #expect(retrying.isBusy)
        let rejected = PhasePresentation(
            phase: failure(EngineUnavailability(kind: .homeServerRejected, detail: "")),
            engine: .homeServer, interruptedBySystem: false, offerBackup: true
        )
        #expect(rejected.action == .openEngineSettings)
        #expect(rejected.detail?.contains("QR") == true)
    }

    @Test("a plain ws:// address out on the internet sends her to Settings for the wss:// one, not to check a computer that may well be on")
    func plainAddressPointsToSettings() {
        let phase = failure(EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.needsEncryption))
        for offerBackup in [false, true] {
            let shown = PhasePresentation(phase: phase, engine: .homeServer, interruptedBySystem: false, offerBackup: offerBackup)
            #expect(shown.detail?.contains("wss://") == true)
            #expect(shown.action == .openEngineSettings)
        }
    }

    @Test("a computer that answered wrongly is named on the screen and in the cover line, and still retried")
    func answeredWronglyOnScreen() {
        let why = EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.answeredWronglyPrefix + "server said bad_request hello expected")
        let shown = PhasePresentation(phase: failure(why), engine: .homeServer, interruptedBySystem: false)
        #expect(shown.title == HomeServer.answeredWronglyText())
        #expect(shown.action == .retry)
        let busy = EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.busyPrefix + " ")
        let busyShown = PhasePresentation(phase: failure(busy), engine: .homeServer, interruptedBySystem: false)
        #expect(busyShown.title == HomeServer.busyText())
        #expect(busyShown.action == .retry)
        let covering = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false, coveringForCloud: true, coveredEngine: .homeServer, coverReason: .homeServerUnreachable, coverDetail: why.detail)
        #expect(covering.detail == HomeServer.addressCoverDetail(detail: why.detail))
        let backup = PhasePresentation(phase: failure(why), engine: .homeServer, interruptedBySystem: false, offerBackup: true)
        #expect(backup.action == .openBackupSettings)
        #expect(backup.detail?.contains("check") != true)
    }

    @Test("a computer that cannot caption the language names it on the screen and in the cover line, and sends her to the engine settings")
    func languageNotCoveredOnScreen() {
        let why = EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.unsupportedLanguage)
        let shown = PhasePresentation(phase: failure(why), engine: .homeServer, interruptedBySystem: false, spokenLanguage: .spanish)
        #expect(shown.title == HomeServer.languageNotCoveredTitle(language: .spanish))
        #expect(shown.action == .openEngineSettings)
        let covering = PhasePresentation(phase: .listening, engine: .whisperKit, interruptedBySystem: false, coveringForCloud: true, coveredEngine: .homeServer, coverReason: .homeServerUnreachable, coverDetail: why.detail, spokenLanguage: .spanish)
        #expect(covering.detail == HomeServer.languageCoverDetail(detail: why.detail, language: .spanish))
        let backup = PhasePresentation(phase: failure(why), engine: .homeServer, interruptedBySystem: false, offerBackup: true, spokenLanguage: .spanish)
        #expect(backup.action == .openBackupSettings)
    }

    @Test("the engine error names the language being captioned, never Hebrew for someone captioning in Spanish")
    func engineErrorNamesTheSpokenLanguage() {
        let why = failure(EngineUnavailability(kind: .languageNotSupportedOnDevice, detail: ""))
        let spanish = PhasePresentation(phase: why, engine: .appleSpeech, interruptedBySystem: false, spokenLanguage: .spanish)
        #expect(spanish.title.contains(UILanguage.spanish.spokenName))
        #expect(!spanish.title.contains("Hebrew") && !spanish.title.contains("עברית"))
        let hebrew = PhasePresentation(phase: why, engine: .appleSpeech, interruptedBySystem: false)
        #expect(hebrew.title.contains(UILanguage.hebrew.spokenName))
        #expect(hebrew.action == .openEngineSettings)
    }

    @Test("only Hebrew captions carry the cloud accuracy warning")
    func cloudAccuracyBySpokenLanguage() {
        Localization.$override.withValue(.english) {
            for language in UILanguage.allCases {
                let cloud = SettingsView.engineSummary(.cloud, spokenLanguage: language)
                let accuracy = language == .hebrew ? "Hebrew captions may be less accurate" : "Accuracy varies by language and service"
                #expect(cloud.contains(accuracy), "\(language)")
                #expect(cloud.contains("With your permission") && cloud.contains("service key"), "\(language)")
                if language != .hebrew {
                    let phone = SettingsView.engineSummary(.whisperKit, spokenLanguage: language)
                    #expect(phone.contains("Accuracy varies by model and language"), "\(language)")
                }
            }
        }
    }

    @Test("the engine descriptions only claim Hebrew for Hebrew")
    func engineSummariesFollowTheLanguage() {
        for kind in TranscriptionEngineKind.allCases {
            #expect(!SettingsView.engineSummary(kind, spokenLanguage: .spanish).contains("Hebrew"), "\(kind)")
            #expect(!SettingsView.engineSummary(kind, spokenLanguage: .spanish).contains("עברית"), "\(kind)")
        }
        #expect(SettingsView.engineSummary(.appleSpeech, spokenLanguage: .hebrew).contains("עברית"))
    }
}

/// Small pieces of wording she reads on the screen.
@Suite("Screen wording")
@MainActor
struct ScreenWordingTests {
    @Test("minutes ago reads naturally in Hebrew for one, two and more")
    func minutesAgo() {
        #expect(LiveCaptionView.minutesAgoText(0) == "לפני דקה")
        #expect(LiveCaptionView.minutesAgoText(1) == "לפני דקה")
        #expect(LiveCaptionView.minutesAgoText(2) == "לפני שתי דקות")
        #expect(LiveCaptionView.minutesAgoText(7) == "לפני 7 דקות")
    }

    @Test("the auto-delete warning counts one and two conversations in words")
    func expiryWarning() {
        #expect(HistoryView.expiryWarning(count: 1) == "שיחה ישנה אחת תימחק עכשיו")
        #expect(HistoryView.expiryWarning(count: 2) == "שתי שיחות ישנות יימחקו עכשיו")
        #expect(HistoryView.expiryWarning(count: 12) == "12 שיחות ישנות יימחקו עכשיו")
    }

    @Test("the home-computer guide walks through four distinct steps and names the graphics card it needs")
    func homeServerGuide() {
        let steps = HomeServerGuideView.steps
        #expect(steps.map(\.id) == [1, 2, 3, 4])
        #expect(Set(steps.map(\.title)).count == 4)
        #expect(steps.allSatisfy { !$0.text.isEmpty })
        #expect(steps[0].text.contains("NVIDIA") && steps[0].text.contains("6 ג׳יגה"))
        // Latin glued to Hebrew came out in the wrong order on screen
        // ("6GB" read as "6 עםGB"); the English menu name is kept whole,
        // and on one line: wrapped inside the Hebrew sentence, its last
        // word landed alone at the start of the next line.
        #expect(!steps[0].text.contains("GB"))
        #expect(steps[3].text.contains("\u{2068}Ozen\u{00A0}-\u{00A0}pair\u{00A0}a\u{00A0}phone\u{2069}"))
    }

    @Test("with saving switched off, the note under the switch does not say conversations are saved")
    func savingFooterFollowsTheSwitch() {
        let on = HistoryView.savingFooter(saving: true, size: "2 MB", retention: .forever)
        let off = HistoryView.savingFooter(saving: false, size: "2 MB", retention: .forever)
        #expect(on.hasPrefix("השיחות נשמרות"))
        #expect(off.hasPrefix("שיחות חדשות לא נשמרות"))
        #expect(on.contains("2 MB") && off.contains("2 MB"))
        #expect(HistoryView.savingFooter(saving: false, size: "2 MB", retention: .month).hasSuffix("נשמרות תמיד. קטעי קול שנשמרו בסימון בעיה נמחקים אחרי הזמן הזה, גם בשיחות האלה."))
    }

    @Test("delete all warns that starred and named conversations and the current one go too, for good")
    func deleteAllMessage() {
        #expect(HistoryView.separateClipsNote().contains("הגדרות ← אבחון"))
        let message = HistoryView.deleteAllMessage()
        #expect(message.contains("קטעי קול ושורות כתוביות"))
        #expect(message.contains("שורה מסומנת או עם שם"))
        #expect(message.contains("השיחה הנוכחית"))
        #expect(message.contains("אי אפשר לבטל"))
    }

    @Test("a silenced sound group says why: the level chosen above, or sound alerts switched off")
    func silencedSoundGroupNote() {
        #expect(SoundAlertsView.silencedGroupNote(alertsOn: true, floor: .critical).contains("נבחר ״\(SoundAlertsView.floorName(.critical))״"))
        #expect(SoundAlertsView.silencedGroupNote(alertsOn: false, floor: .critical).hasPrefix("ההתראות על צלילים כבויות"))
    }

    @Test("an empty History with saving off says saving is off, not that conversations are coming")
    func emptyHistoryWithSavingOff() {
        #expect(HistoryView.emptyConversationsMessage(query: "", speakerFilter: nil, saving: true) == "עדיין אין שיחות שמורות.")
        #expect(HistoryView.emptyConversationsMessage(query: "", speakerFilter: nil, saving: false) == "שמירת שיחות כבויה.")
        #expect(HistoryView.emptyConversationsMessage(query: "רופא", speakerFilter: nil, saving: false).contains("רופא"))
    }

    @Test("after a star is taken away, next-starred stays on its line or starts over, never reading 3 of 2")
    func starredStepAfterReload() {
        let first = UUID(), second = UUID(), third = UUID()
        #expect(HistoryDetailView.position(of: 2, from: [first, second, third], in: [first, third]) == 1)
        #expect(HistoryDetailView.position(of: 1, from: [first, second, third], in: [first, third]) == nil)
        #expect(HistoryDetailView.position(of: 0, from: [], in: [first]) == nil)
    }

    @Test("every auto-delete choice has its own name")
    func retentionNames() {
        let names = HistoryRetention.allCases.map(HistoryView.name(for:))
        #expect(Set(names).count == HistoryRetention.allCases.count)
        #expect(HistoryView.name(for: .forever) == "אף פעם")
    }
}
