import Foundation
import Testing
@testable import OzenKit

@Suite("StoppedCaptionsNotice")
struct StoppedCaptionsNoticeTests {
    private let glitch = PipelineFailure(kind: .transcriptionStopped, detail: "stream ended")

    private func engineFailure(_ kind: EngineUnavailability.Kind) -> PipelineFailure {
        PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: EngineUnavailability(kind: kind, detail: ""))
    }

    private func cause(
        _ phase: PipelinePhase,
        retryScheduled: Bool = false,
        interrupted: Bool = false,
        byCall: Bool = false,
        callEnded: Bool = false,
        soundsOnly: Bool = false,
        soundAlertsNotWorking: Bool = false
    ) -> StoppedCaptionsNotice.Cause? {
        StoppedCaptionsNotice.cause(
            phase: phase,
            retryScheduled: retryScheduled,
            systemInterrupted: interrupted,
            interruptedByCall: byCall,
            callEndedDuringInterruption: callEnded,
            soundsOnlyChosen: soundsOnly,
            soundAlertsNotWorking: soundAlertsNotWorking
        )
    }

    @Test("a retry with the microphone off leaves a notice with the system until listening resumes")
    func microphoneRetryWhileAway() throws {
        for kind in [PipelineFailure.Kind.audioSessionFailed, .noAudioInputs] {
            let failure = PipelineFailure(kind: kind, detail: "no input")
            let stopped = try #require(cause(.failed(failure), retryScheduled: true))
            var notice = StoppedCaptionsNotice()
            let update = notice.update(for: stopped, appIsActive: false, isEnabled: true)
            guard case .schedule(let content, let delay) = update else {
                Issue.record("no delayed microphone warning")
                return
            }
            #expect(content == StoppedCaptionsNotice.content(for: .failed(failure)))
            #expect(delay == StoppedCaptionsNotice.otherAppDelay)
            #expect(notice.update(for: stopped, appIsActive: false, isEnabled: true) == nil)
            let resumed = notice.update(for: cause(.listening), appIsActive: false, isEnabled: true)
            #expect(resumed == .cancelScheduled(identifier: content.identifier))
        }
    }

    @Test("another attempt keeps the original timer and opting out cancels it")
    func retryTimerSurvivesStarting() throws {
        let failed = PipelineFailure(kind: .noAudioInputs, detail: "missing")
        let busy = PipelineFailure(kind: .audioSessionFailed, detail: "busy")
        let first = try #require(cause(.failed(failed), retryScheduled: true))
        let second = try #require(cause(.failed(busy), retryScheduled: true))
        var notice = StoppedCaptionsNotice()
        _ = notice.update(for: first, appIsActive: false, isEnabled: true)
        #expect(notice.update(for: nil, appIsActive: false, isEnabled: true, starting: true) == nil)
        #expect(notice.update(for: second, appIsActive: false, isEnabled: true) == nil)
        let optedOut = notice.update(for: second, appIsActive: false, isEnabled: false)
        #expect(optedOut == .cancelScheduled(identifier: StoppedCaptionsNotice.identifier))
    }

    @Test("a final microphone failure replaces a scheduled retry notice immediately")
    func microphoneRetriesEnded() throws {
        let failure = PipelineFailure(kind: .audioSessionFailed, detail: "no input")
        let retry = try #require(cause(.failed(failure), retryScheduled: true))
        var notice = StoppedCaptionsNotice()
        #expect(notice.update(for: retry, appIsActive: true, isEnabled: true) == nil)
        #expect(notice.update(for: retry, appIsActive: false, isEnabled: false) == nil)
        _ = notice.update(for: retry, appIsActive: false, isEnabled: true)
        let final = notice.update(for: cause(.failed(failure)), appIsActive: false, isEnabled: true)
        let content = StoppedCaptionsNotice.content(for: .failed(failure))
        #expect(final == .replace(old: .cancelScheduled(identifier: content.identifier), new: .post(content)))
    }

    @Test("a failure nothing will retry is a stop; one with a retry lined up is not")
    func failureWithoutRetry() {
        #expect(cause(.failed(glitch)) == .failed(glitch))
        #expect(cause(.failed(glitch), retryScheduled: true) == nil)
    }

    @Test("running, starting, paused or stopped on purpose is not a stop")
    func notStopped() {
        #expect(cause(.listening) == nil)
        #expect(cause(.startingAudio) == nil)
        #expect(cause(.paused) == nil)
        #expect(cause(.idle) == nil)
    }

    @Test("waiting for Wi-Fi starts by itself, so it is not a stop")
    func waitingForWiFi() {
        #expect(cause(.failed(engineFailure(.waitingForWiFi))) == nil)
        #expect(cause(.failed(engineFailure(.notEnoughStorage))) == .failed(engineFailure(.notEnoughStorage)))
    }

    @Test("during a call nothing is a stop; after it, a microphone that never came back is")
    func calls() {
        #expect(cause(.listening, interrupted: true, byCall: true) == nil)
        #expect(cause(.failed(glitch), interrupted: true, byCall: true) == nil)
        #expect(cause(.listening, interrupted: true, byCall: true, callEnded: true) == .callEnded)
        #expect(cause(.failed(glitch), interrupted: true, byCall: true, callEnded: true) == .callEnded)
        // Paused before the call: nothing was running to stop.
        #expect(cause(.paused, interrupted: true, byCall: true, callEnded: true) == nil)
    }

    @Test("another app keeping the microphone is a stop to tell about, unless a call is why or captions were paused")
    func otherAppHasMicrophone() {
        #expect(cause(.listening, interrupted: true) == .otherAppHasMicrophone)
        #expect(cause(.failed(glitch), interrupted: true) == .otherAppHasMicrophone)
        #expect(cause(.paused, interrupted: true) == nil)
        #expect(cause(.idle, interrupted: true) == nil)
        #expect(cause(.listening, interrupted: true, byCall: true) == nil)
        #expect(cause(.listening, interrupted: false) == nil)
    }

    @Test("sound alerts alone, which leave the phase idle or paused, are told about when another app or a stuck call has the microphone")
    func soundsOnlyInterrupted() {
        #expect(cause(.idle, interrupted: true, soundsOnly: true) == .soundAlertsPausedByAnotherApp)
        #expect(cause(.paused, interrupted: true, soundsOnly: true) == .soundAlertsPausedByAnotherApp)
        #expect(cause(.idle, interrupted: true, byCall: true, soundsOnly: true) == nil)
        #expect(cause(.idle, interrupted: true, byCall: true, callEnded: true, soundsOnly: true) == .soundAlertsStoppedAfterCall)
        #expect(cause(.idle, interrupted: true) == nil)
    }

    @Test("the other-app notice goes out after a minute, once, and is cancelled when the app opens or the microphone is back")
    func otherAppScheduled() {
        var notice = StoppedCaptionsNotice()
        #expect(StoppedCaptionsNotice.otherAppDelay == 60)
        #expect(notice.update(for: .otherAppHasMicrophone, appIsActive: false, isEnabled: false) == nil)

        guard case .schedule(let content, let delay) = notice.update(for: .otherAppHasMicrophone, appIsActive: false, isEnabled: true) else {
            Issue.record("expected a notification to schedule")
            return
        }
        #expect(delay == 60)
        #expect(content.identifier == StoppedCaptionsNotice.identifier)
        #expect(content.isUrgent)
        #expect(notice.update(for: .otherAppHasMicrophone, appIsActive: false, isEnabled: true) == nil)

        #expect(notice.update(for: .otherAppHasMicrophone, appIsActive: true, isEnabled: true) == .cancelScheduled(identifier: StoppedCaptionsNotice.identifier))
        #expect(notice.update(for: .otherAppHasMicrophone, appIsActive: false, isEnabled: true) == nil)

        #expect(notice.update(for: nil, appIsActive: false, isEnabled: true) == nil)
        guard case .schedule = notice.update(for: .otherAppHasMicrophone, appIsActive: false, isEnabled: true) else {
            Issue.record("a new interruption should be told again")
            return
        }
        #expect(notice.update(for: nil, appIsActive: false, isEnabled: true) == .cancelScheduled(identifier: StoppedCaptionsNotice.identifier))
    }

    @Test("a scheduled sound-alerts notice is dropped and the failure is posted at once with its own wording")
    func scheduledThenFailed() {
        var notice = StoppedCaptionsNotice()
        let id = StoppedCaptionsNotice.identifier
        guard case .schedule = notice.update(for: .soundAlertsNotWorking, appIsActive: false, isEnabled: true) else {
            Issue.record("expected a schedule")
            return
        }
        let failed = StoppedCaptionsNotice.Cause.failed(glitch)
        guard case .replace(let old, .post(let content))? = notice.update(for: failed, appIsActive: false, isEnabled: true) else {
            Issue.record("expected a cancel plus a post")
            return
        }
        #expect(old == .cancelScheduled(identifier: id))
        #expect(content.title == "הכתוביות נעצרו")
        let next = StoppedCaptionsNotice.Cause.failed(engineFailure(.noInternet))
        #expect(notice.update(for: next, appIsActive: false, isEnabled: true) == .realert(StoppedCaptionsNotice.content(for: next)))
        #expect(notice.update(for: nil, appIsActive: false, isEnabled: true) == .withdraw(identifier: id))
    }

    @Test("a scheduled other-app notice is dropped and sound alerts are scheduled in its place")
    func otherAppThenSoundAlerts() {
        var notice = StoppedCaptionsNotice()
        let id = StoppedCaptionsNotice.identifier
        _ = notice.update(for: .otherAppHasMicrophone, appIsActive: false, isEnabled: true)
        guard case .replace(let old, .schedule(let content, let delay))? = notice.update(for: .soundAlertsNotWorking, appIsActive: false, isEnabled: true) else {
            Issue.record("expected a cancel plus a schedule")
            return
        }
        #expect(old == .cancelScheduled(identifier: id))
        #expect(delay == StoppedCaptionsNotice.soundAlertsDelay)
        #expect(content.title == StoppedCaptionsNotice.soundAlertsNotWorkingTitle)
        #expect(notice.update(for: .soundAlertsNotWorking, appIsActive: false, isEnabled: true) == nil)
    }

    @Test("a posted failure is withdrawn when the cause becomes another app, which is then scheduled")
    func failedThenOtherApp() {
        var notice = StoppedCaptionsNotice()
        let id = StoppedCaptionsNotice.identifier
        _ = notice.update(for: .failed(glitch), appIsActive: false, isEnabled: true)
        guard case .replace(let old, .schedule(_, let delay))? = notice.update(for: .otherAppHasMicrophone, appIsActive: false, isEnabled: true) else {
            Issue.record("expected a withdraw plus a schedule")
            return
        }
        #expect(old == .withdraw(identifier: id))
        #expect(delay == StoppedCaptionsNotice.otherAppDelay)
    }

    @Test("a new cause seen while the app is open is told once the phone is put away")
    func changedWhileOpen() {
        var notice = StoppedCaptionsNotice()
        _ = notice.update(for: .soundAlertsNotWorking, appIsActive: false, isEnabled: true)
        #expect(notice.update(for: .soundAlertsNotWorking, appIsActive: true, isEnabled: true) == .cancelScheduled(identifier: StoppedCaptionsNotice.identifier))
        #expect(notice.update(for: .soundAlertsNotWorking, appIsActive: false, isEnabled: true) == nil)
        #expect(notice.update(for: .failed(glitch), appIsActive: true, isEnabled: true) == nil)
        guard case .post? = notice.update(for: .failed(glitch), appIsActive: false, isEnabled: true) else {
            Issue.record("the worse cause should be posted")
            return
        }
    }

    @Test("the other-app notice says another app is using the microphone and what to do")
    func otherAppWording() {
        let body = StoppedCaptionsNotice.content(for: .otherAppHasMicrophone).body
        #expect(body.contains("אפליקציה אחרת"))
        #expect(!body.contains("שיחת הטלפון"))
        Localization.$override.withValue(.english) {
            let content = StoppedCaptionsNotice.content(for: .otherAppHasMicrophone)
            #expect(content.title == "Captions paused")
            #expect(content.body.contains("Another app"))
            #expect(content.body.contains("sound alerts"))
            #expect(content.body.contains("Open Ozen"))
            #expect(!content.body.contains("After the call"))
        }
    }

    @Test("posted once while the phone is put away, never while the app is on screen or switched off")
    func postsOnce() {
        var notice = StoppedCaptionsNotice()
        #expect(notice.update(for: .failed(glitch), appIsActive: true, isEnabled: true) == nil)
        #expect(notice.update(for: .failed(glitch), appIsActive: false, isEnabled: false) == nil)

        guard case .post(let content) = notice.update(for: .failed(glitch), appIsActive: false, isEnabled: true) else {
            Issue.record("expected a notification")
            return
        }
        #expect(content.identifier == StoppedCaptionsNotice.identifier)
        #expect(content.title == "הכתוביות נעצרו")
        #expect(notice.update(for: .failed(glitch), appIsActive: false, isEnabled: true) == nil)
        // A different immediate cause is not told again; only the words are brought up to date, quietly.
        #expect(notice.update(for: .callEnded, appIsActive: false, isEnabled: true) == .revise(StoppedCaptionsNotice.content(for: .callEnded)))
    }

    @Test("once captions run again the notice is withdrawn, and a later stop is told again")
    func withdrawsAndRearms() {
        var notice = StoppedCaptionsNotice()
        #expect(notice.update(for: nil, appIsActive: false, isEnabled: true) == nil)
        _ = notice.update(for: .callEnded, appIsActive: false, isEnabled: true)

        #expect(notice.update(for: nil, appIsActive: false, isEnabled: true) == .withdraw(identifier: StoppedCaptionsNotice.identifier))
        #expect(notice.update(for: nil, appIsActive: false, isEnabled: true) == nil)

        if case .post = notice.update(for: .failed(glitch), appIsActive: false, isEnabled: true) {} else {
            Issue.record("a new stop after recovering should notify again")
        }
    }

    @Test("opening the app while captions are still stopped takes the notice away, without posting it again later")
    func withdrawnOnScreen() {
        var notice = StoppedCaptionsNotice()
        _ = notice.update(for: .failed(glitch), appIsActive: false, isEnabled: true)
        #expect(notice.update(for: .failed(glitch), appIsActive: true, isEnabled: true) == .withdraw(identifier: StoppedCaptionsNotice.identifier))
        #expect(notice.update(for: .failed(glitch), appIsActive: true, isEnabled: true) == nil)
        #expect(notice.update(for: .failed(glitch), appIsActive: false, isEnabled: true) == nil)

        // Captions ran again, then stopped again: that's news.
        #expect(notice.update(for: nil, appIsActive: true, isEnabled: true) == nil)
        if case .post = notice.update(for: .callEnded, appIsActive: false, isEnabled: true) {} else {
            Issue.record("a new stop after recovering should notify again")
        }
    }

    @Test("the notice breaks through Focus: captions stopping in a pocket is something to know now")
    func urgent() {
        #expect(StoppedCaptionsNotice.content(for: .callEnded).isUrgent)
        #expect(StoppedCaptionsNotice.content(for: .failed(glitch)).isUrgent)
        #expect(StoppedCaptionsNotice.content(for: .failed(glitch)).threadIdentifier == "status")
    }

    @Test("a plain ws:// address out on the internet points to the wss:// one, not to a computer that may well be on")
    func plainAddressNotice() {
        let plain = PipelineFailure(
            kind: .engineUnavailable, detail: "",
            engineUnavailability: EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.needsEncryption)
        )
        let body = StoppedCaptionsNotice.content(for: .failed(plain)).body
        #expect(body.contains("wss://"))
        #expect(!body.contains("אין תשובה מהמחשב"))
    }

    @Test("a computer that answered wrongly is not described as one that did not answer")
    func answeredWronglyNotice() {
        let wrong = PipelineFailure(
            kind: .engineUnavailable, detail: "",
            engineUnavailability: EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.answeredWronglyPrefix + "unexpected reply")
        )
        Localization.$override.withValue(.english) {
            let body = StoppedCaptionsNotice.content(for: .failed(wrong)).body
            #expect(body == "The computer answered, but not as Ozen expected. Restart Ozen on the computer, or scan its QR code again. Open Ozen to continue.")
        }
        #expect(!StoppedCaptionsNotice.content(for: .failed(wrong)).body.contains("אין תשובה מהמחשב"))
    }

    @Test("a computer that cannot caption the language says so, not that it did not answer")
    func languageNotCoveredNotice() {
        let why = PipelineFailure(
            kind: .engineUnavailable, detail: "",
            engineUnavailability: EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.unsupportedLanguage)
        )
        #expect(StoppedCaptionsNotice.content(for: .failed(why)).body == HomeServer.languageNotCoveredNoticeText())
        Localization.$override.withValue(.english) {
            #expect(StoppedCaptionsNotice.content(for: .failed(why)).body == "The home computer can’t caption this language. Open Ozen to continue.")
        }
    }

    @Test("the message says what she can do about it")
    func wording() {
        let callEnded = StoppedCaptionsNotice.content(for: .callEnded).body
        let permission = StoppedCaptionsNotice.content(for: .failed(PipelineFailure(kind: .microphonePermissionDenied, detail: ""))).body
        let speechPermission = StoppedCaptionsNotice.content(for: .failed(engineFailure(.permissionDenied))).body
        let storage = StoppedCaptionsNotice.content(for: .failed(engineFailure(.notEnoughStorage))).body
        let noMic = StoppedCaptionsNotice.content(for: .failed(PipelineFailure(kind: .noAudioInputs, detail: ""))).body
        let other = StoppedCaptionsNotice.content(for: .failed(glitch)).body
        let cloudKey = StoppedCaptionsNotice.content(for: .failed(engineFailure(.cloudKeyNeeded))).body
        let cloudCredit = StoppedCaptionsNotice.content(for: .failed(engineFailure(.cloudOutOfCredit))).body
        let offline = StoppedCaptionsNotice.content(for: .failed(engineFailure(.noInternet))).body
        let computer = StoppedCaptionsNotice.content(for: .failed(engineFailure(.homeServerUnreachable))).body

        #expect(callEnded.contains("אחרי שיחת הטלפון"))
        #expect(permission != speechPermission)
        #expect(speechPermission.contains("דיבור"))
        #expect(permission.contains("הרשאה"))
        #expect(storage.contains("מקום"))
        #expect(noMic.contains("מיקרופון"))
        // Running out of credit is not a key to check: whoever helps her
        // tops up the account instead.
        #expect(cloudKey != cloudCredit)
        #expect(cloudCredit.contains("הקרדיט") && !cloudCredit.contains("מפתח"))
        #expect(offline.contains("אינטרנט"))
        #expect(offline.contains("זיהוי הדיבור שבטלפון") && !offline.contains("Whisper"))
        // Opening the app doesn't wake the computer; captions come back by
        // themselves once it answers.
        #expect(computer.contains("אין תשובה מהמחשב"))
        #expect(Set([callEnded, permission, storage, noMic, other, cloudKey, cloudCredit, offline, computer, StoppedCaptionsNotice.content(for: .otherAppHasMicrophone).body]).count == 10)
    }

    @Test("the message is in English when the app is")
    func englishWording() {
        Localization.$override.withValue(.english) {
            let content = StoppedCaptionsNotice.content(for: .callEnded)
            #expect(content.title == "Captions stopped")
            #expect(content.body.contains("After the call"))
            let permission = StoppedCaptionsNotice.content(for: .failed(PipelineFailure(kind: .microphonePermissionDenied, detail: ""))).body
            #expect(permission.contains("permission"))
            let computer = StoppedCaptionsNotice.content(for: .failed(engineFailure(.homeServerUnreachable))).body
            #expect(computer.hasPrefix("No answer from the computer"))
        }
    }

    @Test("sound alerts that can't work are a cause while captions run, are retried or wait, and not otherwise")
    func soundAlertsNotWorkingCause() {
        #expect(cause(.listening, soundAlertsNotWorking: true) == .soundAlertsNotWorking)
        #expect(cause(.idle, soundsOnly: true, soundAlertsNotWorking: true) == .soundAlertsNotWorking)
        #expect(cause(.failed(glitch), retryScheduled: true, soundAlertsNotWorking: true) == .soundAlertsNotWorking)
        #expect(cause(.failed(engineFailure(.waitingForWiFi)), soundAlertsNotWorking: true) == .soundAlertsNotWorking)
        #expect(cause(.failed(glitch), soundAlertsNotWorking: true) == .failed(glitch))
        #expect(cause(.listening, interrupted: true, byCall: true, soundAlertsNotWorking: true) == nil)
        #expect(cause(.listening) == nil)
    }

    @Test("the not-working notice goes out after a minute of it not working, once, and is cancelled when sound alerts work again or the app opens")
    func soundAlertsNotWorkingNotice() {
        var notice = StoppedCaptionsNotice()
        #expect(StoppedCaptionsNotice.soundAlertsDelay == 60)
        #expect(notice.update(for: .soundAlertsNotWorking, appIsActive: true, isEnabled: true) == nil)
        #expect(notice.update(for: .soundAlertsNotWorking, appIsActive: false, isEnabled: false) == nil)
        guard case .schedule(let content, let delay) = notice.update(for: .soundAlertsNotWorking, appIsActive: false, isEnabled: true) else {
            Issue.record("expected a notification to schedule")
            return
        }
        #expect(delay == 60)
        #expect(content.identifier == StoppedCaptionsNotice.identifier)
        #expect(content.isUrgent)
        #expect(notice.update(for: .soundAlertsNotWorking, appIsActive: false, isEnabled: true) == nil)
        #expect(notice.update(for: nil, appIsActive: false, isEnabled: true) == .cancelScheduled(identifier: StoppedCaptionsNotice.identifier))
        guard case .schedule = notice.update(for: .soundAlertsNotWorking, appIsActive: false, isEnabled: true) else {
            Issue.record("a new stop should be told again")
            return
        }
        #expect(notice.update(for: .soundAlertsNotWorking, appIsActive: true, isEnabled: true) == .cancelScheduled(identifier: StoppedCaptionsNotice.identifier))
    }

    private func scheduledDelay(_ update: StoppedCaptionsNotice.Update?) -> TimeInterval? {
        guard case .schedule(_, let delay)? = update else { return nil }
        return delay
    }

    @Test("a retained sound warning changes its advice when the microphone goes silent")
    func retainedWarningChanges() {
        var notice = StoppedCaptionsNotice()
        func update(_ cause: StoppedCaptionsNotice.Cause?, at now: TimeInterval) -> StoppedCaptionsNotice.Update? {
            notice.update(for: cause, appIsActive: false, isEnabled: true, now: now)
        }
        #expect(update(.soundAlertsNotWorking, at: 0) != nil)
        #expect(update(nil, at: 61) == nil)
        #expect(update(.soundAlertsNotWorking, at: 65) == nil)
        #expect(update(nil, at: 66) == nil)
        #expect(update(.soundAlertsMicrophoneSilent, at: 70) == .realert(StoppedCaptionsNotice.content(for: .soundAlertsMicrophoneSilent)))
        #expect(update(.soundAlertsMicrophoneSilent, at: 71) == nil)
        #expect(update(nil, at: 72) == nil)
        #expect(update(.soundAlertsNotWorking, at: 73) == .revise(StoppedCaptionsNotice.content(for: .soundAlertsNotWorking)))
    }

    @Test("sound alerts that fail 50 seconds, work 20, and fail again are still told: the minute counts across the gaps")
    func soundAlertsFlappingIsStillTold() {
        var notice = StoppedCaptionsNotice()
        let down = StoppedCaptionsNotice.Cause.soundAlertsNotWorking
        #expect(scheduledDelay(notice.update(for: down, appIsActive: false, isEnabled: true, now: 0)) == 60)
        #expect(notice.update(for: nil, appIsActive: false, isEnabled: true, now: 50) == .cancelScheduled(identifier: StoppedCaptionsNotice.identifier))
        #expect(scheduledDelay(notice.update(for: down, appIsActive: false, isEnabled: true, now: 70)) == 10)
        _ = notice.update(for: nil, appIsActive: false, isEnabled: true, now: 75)
        #expect(scheduledDelay(notice.update(for: down, appIsActive: false, isEnabled: true, now: 95)) == StoppedCaptionsNotice.soundAlertsMinimumDelay)
    }

    @Test("an hour of sound alerts failing 50 seconds and working 20 delivers one notice, not one per cycle")
    func soundAlertsFlappingForAnHourIsOneNotice() {
        var notice = StoppedCaptionsNotice()
        var schedules = 0
        var withdrawals = 0
        var now: TimeInterval = 0
        while now < 3600 {
            for (cause, length) in [(StoppedCaptionsNotice.Cause.soundAlertsNotWorking, 50.0), (nil, 20.0)] {
                switch notice.update(for: cause, appIsActive: false, isEnabled: true, now: now) {
                case .schedule?, .post?, .replace?, .revise?, .realert?: schedules += 1
                case .cancelScheduled?, .withdraw?: withdrawals += 1
                case nil: break
                }
                now += length
            }
        }
        #expect(schedules == 2)  // the first 50 s stretch is under a minute and is dropped; the second one delivers
        #expect(withdrawals == 1)
        #expect(notice.update(for: nil, appIsActive: false, isEnabled: true, now: now + StoppedCaptionsNotice.soundAlertsWindow + 1) == .cancelScheduled(identifier: StoppedCaptionsNotice.identifier))
    }

    @Test("one short blip of sound alerts failing does not bring the notice forward, and a long gap forgets old failures")
    func soundAlertsBlipAndWindow() {
        var notice = StoppedCaptionsNotice()
        let down = StoppedCaptionsNotice.Cause.soundAlertsNotWorking
        _ = notice.update(for: down, appIsActive: false, isEnabled: true, now: 0)
        _ = notice.update(for: nil, appIsActive: false, isEnabled: true, now: 5)
        #expect(scheduledDelay(notice.update(for: down, appIsActive: false, isEnabled: true, now: 30)) == 55)
        _ = notice.update(for: nil, appIsActive: false, isEnabled: true, now: 35)
        let later = 35 + StoppedCaptionsNotice.soundAlertsWindow + 1
        #expect(scheduledDelay(notice.update(for: down, appIsActive: false, isEnabled: true, now: later)) == 60)
    }

    @Test("the not-working notice says sounds may be missed and that Ozen keeps trying")
    func soundAlertsNotWorkingWording() {
        Localization.$override.withValue(.english) {
            let content = StoppedCaptionsNotice.content(for: .soundAlertsNotWorking)
            #expect(content.title == "Sound alerts aren’t working")
            #expect(content.body.contains("keeps trying"))
            #expect(content.body.contains("doorbell"))
        }
        let hebrew = Localization.$override.withValue(.hebrew) { StoppedCaptionsNotice.content(for: .soundAlertsNotWorking) }
        #expect(hebrew.title == "ההתראות על צלילים לא פועלות")
        #expect(hebrew.body.contains("ממשיכה לנסות"))
    }

}

@Suite("CaptionPipeline phase change callback")
@MainActor
struct CaptionPipelinePhaseChangeTests {
    @Test("each step is reported once, not every bit of download progress")
    func reportsSteps() async {
        let engine = FakeEngine(progressUpdates: [
            EnginePreparationProgress(stage: .downloadingModel, fraction: 0.1),
            EnginePreparationProgress(stage: .downloadingModel, fraction: 0.5),
            EnginePreparationProgress(stage: .downloadingModel, fraction: 0.9),
        ])
        let pipeline = CaptionPipeline(
            audio: FakeAudioCapturer(),
            engineFactory: { _ in engine },
            embedder: FakeEmbedder(),
            recovery: .disabled,
            audioWatchdog: .disabled
        )
        var reported: [String] = []
        pipeline.onPhaseChange = { phase in
            switch phase {
            case .idle: reported.append("idle")
            case .requestingMicrophonePermission: reported.append("permission")
            case .preparingEngine: reported.append("preparing")
            case .startingAudio: reported.append("audio")
            case .listening: reported.append("listening")
            case .paused: reported.append("paused")
            case .failed: reported.append("failed")
            }
        }

        await pipeline.start(settings: .default)
        try? await Task.sleep(for: .milliseconds(100))
        pipeline.pause()

        #expect(reported == ["permission", "preparing", "audio", "listening", "paused"])
    }

    @Test("a refused pairing has its own words that say to scan the QR code again, a changed certificate included")
    func refusedPairingHasItsOwnWords() {
        func body(_ detail: String) -> String {
            let why = EngineUnavailability(kind: .homeServerRejected, detail: detail)
            let failure = PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: why)
            return StoppedCaptionsNotice.content(for: .failed(failure)).body
        }
        Localization.$override.withValue(.english) {
            #expect(body(HomeServer.pairingChanged) == "The computer’s pairing changed. Open Ozen and scan its QR code again.")
            #expect(body("unauthorized") == "The computer didn’t accept the pairing code. Open Ozen and scan its QR code again.")
        }
    }

    @Test("a phone with no saved pairing code says so, since no code was sent to be refused")
    func missingPairingCodeHasItsOwnWords() {
        let why = EngineUnavailability(kind: .homeServerRejected, detail: HomeServer.noCode)
        let failure = PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: why)
        Localization.$override.withValue(.english) {
            #expect(StoppedCaptionsNotice.content(for: .failed(failure)).body == "No pairing code for the home computer is saved on this phone. Open Ozen and scan its QR code.")
        }
    }

    @Test("a phone with no saved address does not tell her to check that the computer is on")
    func missingAddressHasItsOwnWords() {
        let why = EngineUnavailability(kind: .homeServerUnreachable, detail: HomeServer.noAddress)
        let failure = PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: why)
        Localization.$override.withValue(.english) {
            #expect(StoppedCaptionsNotice.content(for: .failed(failure)).body == "The address or code is missing. Open Ozen to continue.")
        }
    }

    @Test("a cloud that did not answer in time is not called a lost internet")
    func slowCloudIsNotNoInternet() {
        let slow = PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: CloudSpeechError.timedOut.unavailability)
        let offline = PipelineFailure(kind: .engineUnavailable, detail: "", engineUnavailability: CloudSpeechError.offline.unavailability)
        Localization.$override.withValue(.english) {
            #expect(StoppedCaptionsNotice.content(for: .failed(slow)).body == "Cloud transcription isn’t available right now. Open Ozen to continue.")
            #expect(StoppedCaptionsNotice.content(for: .failed(offline)).body.hasPrefix("There’s no internet"))
        }
    }

    @Test("a delivered not-working notice survives a recovery, but not sound alerts being turned off, paused or stopped")
    func deliveredNoticeIsWithdrawnWhenSoundAlertsAreNoLongerMeantToRun() {
        var kept = StoppedCaptionsNotice()
        _ = kept.update(for: .soundAlertsNotWorking, appIsActive: false, isEnabled: true, now: 0)
        #expect(kept.update(for: nil, appIsActive: false, isEnabled: true, soundAlertsMeantToRun: true, now: 70) == nil)

        var off = StoppedCaptionsNotice()
        _ = off.update(for: .soundAlertsNotWorking, appIsActive: false, isEnabled: true, now: 0)
        #expect(off.update(for: nil, appIsActive: false, isEnabled: true, soundAlertsMeantToRun: false, now: 70) == .cancelScheduled(identifier: StoppedCaptionsNotice.identifier))
        #expect(off.update(for: nil, appIsActive: false, isEnabled: true, soundAlertsMeantToRun: false, now: 80) == nil)
    }

    @Test("sound alerts that stopped by themselves are posted at once, with the text the other phone uses")
    func soundAlertsStoppedNotice() {
        var notice = StoppedCaptionsNotice()
        guard case .post(let content)? = notice.update(for: .soundAlertsStopped, appIsActive: false, isEnabled: true, now: 0) else {
            Issue.record("expected a notification at once")
            return
        }
        Localization.$override.withValue(.english) {
            #expect(StoppedCaptionsNotice.content(for: .soundAlertsStopped).title == "Sound alerts stopped")
            #expect(StoppedCaptionsNotice.content(for: .soundAlertsStopped).body == "The microphone stopped and didn’t come back. Open Ozen to turn sound alerts on again.")
        }
        #expect(content.isUrgent)
        #expect(notice.update(for: nil, appIsActive: false, isEnabled: true, now: 5) == .withdraw(identifier: StoppedCaptionsNotice.identifier))
    }
}
