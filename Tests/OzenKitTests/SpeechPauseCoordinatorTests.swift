import Testing
@testable import OzenKit

@Suite("SpeechPauseCoordinator")
struct SpeechPauseCoordinatorTests {
    @Test("speaking over live captions pauses them, and they return once speech settles")
    func simpleRoundTrip() {
        var coordinator = SpeechPauseCoordinator()
        let pause = coordinator.willSpeak(captionsListening: true)
        #expect(pause)
        let generation = coordinator.speechWentQuiet()
        #expect(generation != nil)
        let resume = coordinator.shouldResume(generation: generation ?? -1, synthesizerBusy: false, captionsPaused: true)
        #expect(resume)
        #expect(coordinator.isHoldingCaptions == false)
    }

    @Test("a phrase a phone call cut short keeps captions held through the call, and they return when it ends")
    func callCutsThePhraseShort() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: true)
        let generation = coordinator.speechWentQuiet()
        let resumeMidCall = coordinator.shouldResume(generation: generation ?? -1, synthesizerBusy: false, captionsPaused: true, duringCall: true)
        #expect(resumeMidCall == false)
        #expect(coordinator.isHoldingCaptions)
        let resumeAtEnd = coordinator.callEnded(captionsPaused: true)
        #expect(resumeAtEnd)
        #expect(coordinator.isHoldingCaptions == false)
        let resumeAgain = coordinator.callEnded(captionsPaused: true)
        #expect(resumeAgain == false)
    }

    @Test("a second call that comes before captions are back keeps them held, and its end brings them back")
    func twoCallsAfterAPhrase() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: true)
        let first = coordinator.actionAfterCall(phase: .paused, synthesizerBusy: false, soundsOnly: false)
        #expect(first == .resumeCaptions)
        coordinator.holdThroughNextCall()
        #expect(coordinator.isHoldingCaptions)
        let second = coordinator.actionAfterCall(phase: .paused, synthesizerBusy: false, soundsOnly: false)
        #expect(second == .resumeCaptions)
        #expect(!coordinator.isHoldingCaptions)
    }

    @Test("captions taken in hand during the call stay as she left them when it ends")
    func callEndAfterUserChoice() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: true)
        let generation = coordinator.speechWentQuiet()
        _ = coordinator.shouldResume(generation: generation ?? -1, synthesizerBusy: false, captionsPaused: true, duringCall: true)
        coordinator.userTookControl()
        let resume = coordinator.callEnded(captionsPaused: true)
        #expect(resume == false)
    }

    @Test("a second phrase tapped mid-speech keeps captions paused until the second one ends")
    func secondPhraseDuringFirst() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: true)
        // Second tap: captions are already paused (not listening).
        let pauseAgain = coordinator.willSpeak(captionsListening: false)
        #expect(pauseAgain == false)
        // The first utterance's cancel arrives; the second is queued.
        let afterCancel = coordinator.speechWentQuiet()
        let resumeOnCancel = coordinator.shouldResume(generation: afterCancel ?? -1, synthesizerBusy: true, captionsPaused: true)
        #expect(resumeOnCancel == false)
        #expect(coordinator.isHoldingCaptions)
        // The second utterance finishes.
        let afterFinish = coordinator.speechWentQuiet()
        let resumeOnFinish = coordinator.shouldResume(generation: afterFinish ?? -1, synthesizerBusy: false, captionsPaused: true)
        #expect(resumeOnFinish)
    }

    @Test("a quiet report that predates a newer request is ignored even if the synthesizer looks idle")
    func staleGeneration() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: true)
        let stale = coordinator.speechWentQuiet() ?? -1
        _ = coordinator.willSpeak(captionsListening: false)
        let resume = coordinator.shouldResume(generation: stale, synthesizerBusy: false, captionsPaused: true)
        #expect(resume == false)
        #expect(coordinator.isHoldingCaptions)
    }

    @Test("speaking while captions are off never turns them on")
    func captionsWereOff() {
        var coordinator = SpeechPauseCoordinator()
        let pause = coordinator.willSpeak(captionsListening: false)
        #expect(pause == false)
        #expect(coordinator.speechWentQuiet() == nil)
    }

    @Test("captions that finish starting up mid-phrase are held, and return when the phrase ends")
    func captionsCameOnMidPhrase() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: false)
        let hold = coordinator.captionsCameOnWhileSpeaking()
        #expect(hold)
        let generation = coordinator.speechWentQuiet()
        let resume = coordinator.shouldResume(generation: generation ?? -1, synthesizerBusy: false, captionsPaused: true)
        #expect(resume)
    }

    @Test("captions turned on by hand mid-phrase are not held; the next phrase asked for starts afresh")
    func captionsTurnedOnByHandMidPhrase() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: false)
        coordinator.userTookControl()
        let holdAfterManualStart = coordinator.captionsCameOnWhileSpeaking()
        #expect(holdAfterManualStart == false)
        #expect(coordinator.isHoldingCaptions == false)

        _ = coordinator.willSpeak(captionsListening: false)
        let holdForNewPhrase = coordinator.captionsCameOnWhileSpeaking()
        #expect(holdForNewPhrase)
    }

    @Test("a manual pause, stop or resume during speech cancels the automatic resume")
    func userTakesControl() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: true)
        let generation = coordinator.speechWentQuiet() ?? -1
        coordinator.userTookControl()
        let resume = coordinator.shouldResume(generation: generation, synthesizerBusy: false, captionsPaused: true)
        #expect(resume == false)
    }

    @Test("if captions are no longer paused when speech settles (restarted, failed), nothing is resumed")
    func captionsChangedMeanwhile() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: true)
        let generation = coordinator.speechWentQuiet() ?? -1
        let resume = coordinator.shouldResume(generation: generation, synthesizerBusy: false, captionsPaused: false)
        #expect(resume == false)
        #expect(coordinator.isHoldingCaptions == false)
    }

    @Test("without a Hebrew voice only Hebrew text is held back; English still has a voice")
    @MainActor
    func canSayWithoutHebrewVoice() {
        let synthesizer = FakeSynthesizer()
        #expect(synthesizer.canSay("שלום"))
        #expect(synthesizer.canSay("Hello"))
        synthesizer.hasHebrewVoice = false
        #expect(!synthesizer.canSay("שלום"))
        #expect(!synthesizer.canSay("OK, תודה"))
        #expect(synthesizer.canSay("Hello"))
        Localization.$override.withValue(.hebrew) { #expect(!synthesizer.canSay("123")) }
        Localization.$override.withValue(.english) { #expect(synthesizer.canSay("123")) }
    }

    @Test("with captions stopped or paused by hand, the session goes back once the phone is quiet")
    func releasesWhenCaptionsAreStopped() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: false)
        let generation = coordinator.generation
        let idle = coordinator.shouldReleaseSession(generation: generation, synthesizerBusy: false, phase: .idle)
        #expect(idle)
        let paused = coordinator.shouldReleaseSession(generation: generation, synthesizerBusy: false, phase: .paused)
        #expect(paused)
    }

    @Test("a call outlasting the settle delay hands audio back once for stopped or manually paused captions",
          arguments: [PipelinePhase.idle, .paused])
    func releaseAfterCall(phase: PipelinePhase) {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: false)
        let generation = coordinator.generation
        let during = coordinator.shouldReleaseSession(generation: generation, synthesizerBusy: false, phase: phase, duringCall: true)
        #expect(!during)
        let ended = coordinator.actionAfterCall(phase: phase, synthesizerBusy: false, soundsOnly: false)
        #expect(ended == .releaseSession)
        let repeated = coordinator.actionAfterCall(phase: phase, synthesizerBusy: false, soundsOnly: false)
        #expect(repeated == .none)
    }

    @Test("the call ending rechecks who needs the session and forgets a superseded phrase")
    func keepsSessionAfterCallWhenNeeded() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: false)
        let generation = coordinator.generation
        let early = coordinator.actionAfterCall(phase: .idle, synthesizerBusy: false, soundsOnly: false)
        #expect(early == .none)
        _ = coordinator.shouldReleaseSession(generation: generation, synthesizerBusy: false, phase: .idle, duringCall: true)
        for (phase, busy, sounds) in [(PipelinePhase.listening, false, false), (.idle, true, false), (.paused, false, true)] {
            var atEnd = coordinator
            let action = atEnd.actionAfterCall(phase: phase, synthesizerBusy: busy, soundsOnly: sounds)
            #expect(action == .none)
            let later = atEnd.actionAfterCall(phase: .idle, synthesizerBusy: false, soundsOnly: false)
            #expect(later == .none)
        }
        _ = coordinator.willSpeak(captionsListening: false)
        let replacement = coordinator.actionAfterCall(phase: .idle, synthesizerBusy: false, soundsOnly: false)
        #expect(replacement == .none)
    }

    @Test("running captions keep the session, and so do captions held for the phrase")
    func keepsItWhileCaptionsRun() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: false)
        let generation = coordinator.generation
        let listening = coordinator.shouldReleaseSession(generation: generation, synthesizerBusy: false, phase: .listening)
        #expect(!listening)
        let starting = coordinator.shouldReleaseSession(generation: generation, synthesizerBusy: false, phase: .startingAudio)
        #expect(!starting)

        var held = SpeechPauseCoordinator()
        let paused = held.willSpeak(captionsListening: true)
        #expect(paused)
        let holding = held.shouldReleaseSession(generation: held.generation, synthesizerBusy: false, phase: .paused)
        #expect(!holding)
    }

    @Test("a newer phrase, a phrase still playing or a call keep the session")
    func keepsItWhenSpeechContinues() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: false)
        let first = coordinator.generation
        _ = coordinator.willSpeak(captionsListening: false)
        let stale = coordinator.shouldReleaseSession(generation: first, synthesizerBusy: false, phase: .idle)
        #expect(!stale)
        let busy = coordinator.shouldReleaseSession(generation: coordinator.generation, synthesizerBusy: true, phase: .idle)
        #expect(!busy)
        let interrupted = coordinator.shouldReleaseSession(generation: coordinator.generation, synthesizerBusy: false, phase: .idle, duringCall: true)
        #expect(!interrupted)
        let quiet = coordinator.shouldReleaseSession(generation: coordinator.generation, synthesizerBusy: false, phase: .idle)
        #expect(quiet)
    }

    @Test("listening for sounds alone keeps the session, whatever the phase says")
    func keepsItForSoundsOnly() {
        var coordinator = SpeechPauseCoordinator()
        _ = coordinator.willSpeak(captionsListening: false)
        let generation = coordinator.generation
        let listening = coordinator.shouldReleaseSession(generation: generation, synthesizerBusy: false, phase: .idle, soundsOnly: true)
        #expect(!listening)
        let paused = coordinator.shouldReleaseSession(generation: generation, synthesizerBusy: false, phase: .paused, soundsOnly: true)
        #expect(!paused)
        let stopped = coordinator.shouldReleaseSession(generation: generation, synthesizerBusy: false, phase: .idle, soundsOnly: false)
        #expect(stopped)
    }
}
