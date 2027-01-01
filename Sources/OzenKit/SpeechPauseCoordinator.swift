import Foundation

/// Anything that can say text aloud. The real one wraps
/// `AVSpeechSynthesizer` (OzenPlatform); tests use a scripted fake.
@MainActor
public protocol SpeechSynthesizing: AnyObject {
    /// Speaking right now (drives the UI's speaker icon).
    var isSpeaking: Bool { get }
    /// Speaking *or* holding a queued utterance that hasn't started yet.
    /// A cancel callback can arrive while the next phrase is already
    /// queued, and only this tells the two apart.
    var isBusy: Bool { get }
    var hasHebrewVoice: Bool { get }
    /// The speaking state and the generation supplied for that utterance.
    var onSpeakingChanged: (@MainActor (Bool, Int) -> Void)? { get set }
    /// Re-checks which Hebrew voice is installed. `hasHebrewVoice` is only
    /// ever set once at launch otherwise, so installing or removing a
    /// voice in iOS Settings and coming straight back would go unnoticed
    /// until the app relaunches.
    func refreshVoice()
    /// Whether the phone has a voice for `language`; without one iOS reads
    /// the text with another language's voice, which nobody understands.
    func hasVoice(for language: UILanguage) -> Bool
    func speak(_ text: String, rate: Float, generation: Int)
    func stop()
}

extension SpeechSynthesizing {
    public func hasVoice(for language: UILanguage) -> Bool {
        language == .hebrew ? hasHebrewVoice : true
    }

    /// True unless the app is in a language beyond Hebrew and English with
    /// no voice on the phone. Hebrew has its own hint, and English always
    /// has a voice.
    public func hasVoiceOrOwnHint(for appLanguage: UILanguage) -> Bool {
        appLanguage == .hebrew || appLanguage == .english || hasVoice(for: appLanguage)
    }

    /// Whether `text` would come out as speech someone can understand:
    /// only text in a language the phone has no voice for is held back.
    public func canSay(_ text: String) -> Bool {
        guard let language = UILanguage.forSpeaking(text, otherwise: Localization.language) else { return false }
        return hasVoice(for: language)
    }
}

/// Decides when captions pause for the phone's own voice and when they
/// come back.
///
/// The naive rule, "resume when the synthesizer says it stopped", fails in
/// the most common case: tapping a second ready-made phrase while the
/// first is still playing. Starting the second cancels the first, the
/// cancel reports "stopped", captions resume, and the microphone captions
/// the phone saying the second phrase. So every request to speak bumps a
/// generation, a "went quiet" report waits a short settle time, and
/// captions resume only if nothing new was asked for in the meantime and
/// the synthesizer really is idle.
public struct SpeechPauseCoordinator: Sendable, Equatable {
    /// Long enough for the speaker's tail to die away before the
    /// microphone opens again.
    public static let settleSeconds: Double = 0.35

    /// True while captions are paused because of speech (and not by hand).
    public private(set) var isHoldingCaptions = false
    public private(set) var generation = 0
    /// Someone paused, resumed, started or stopped captions by hand since
    /// the last phrase was asked for.
    private var userChoseSinceSpeaking = false
    private var releaseAfterCall: Int?

    public init() {}

    /// Call before speaking. Returns true when captions are live and the
    /// caller should pause them now.
    public mutating func willSpeak(captionsListening: Bool) -> Bool {
        generation += 1
        userChoseSinceSpeaking = false
        guard captionsListening else { return false }
        isHoldingCaptions = true
        return true
    }

    /// The synthesizer reported it stopped (finished or cancelled).
    /// Returns the generation to re-check after `settleSeconds`, or nil
    /// when these captions aren't ours to bring back.
    public func speechWentQuiet() -> Int? {
        isHoldingCaptions ? generation : nil
    }

    /// After the settle delay. True means: resume captions now. Not during
    /// a phone call: the call stops the phrase, and resuming then asked for
    /// the microphone the call holds. The hold stays, and `callEnded`
    /// brings captions back.
    public mutating func shouldResume(generation checked: Int, synthesizerBusy: Bool, captionsPaused: Bool, duringCall: Bool = false) -> Bool {
        guard isHoldingCaptions, checked == generation, !synthesizerBusy, !duringCall else { return false }
        isHoldingCaptions = false
        return captionsPaused
    }

    /// The call that cut a phrase short is over. True means: resume
    /// captions now, as the phrase's end would have.
    public mutating func callEnded(captionsPaused: Bool) -> Bool {
        guard isHoldingCaptions else { return false }
        isHoldingCaptions = false
        return captionsPaused
    }

    /// Another call came before captions were back after the last one.
    public mutating func holdThroughNextCall() {
        isHoldingCaptions = true
    }

    public enum CallEndAction: Sendable, Equatable {
        case none, resumeCaptions, releaseSession
    }

    public mutating func actionAfterCall(phase: PipelinePhase, synthesizerBusy: Bool, soundsOnly: Bool) -> CallEndAction {
        defer { releaseAfterCall = nil }
        if callEnded(captionsPaused: phase == .paused) { return .resumeCaptions }
        guard let pending = releaseAfterCall,
              shouldReleaseSession(generation: pending, synthesizerBusy: synthesizerBusy, phase: phase, soundsOnly: soundsOnly)
        else { return .none }
        return .releaseSession
    }

    /// After the settle delay, when no captions are held for the phrase: the
    /// phone talking set the audio session up again, and with captions
    /// stopped or paused by hand nothing else will hand it back, so the
    /// music or podcast the person had playing stays silent. True means:
    /// give the session back now. Not while captions run or are held for the
    /// phrase, nor when another phrase was asked for or is still playing,
    /// nor during a call (the system has the session then), nor while sound
    /// alerts listen on their own (`soundsOnly`): they keep the phase idle or
    /// paused and need the session.
    public mutating func shouldReleaseSession(generation checked: Int, synthesizerBusy: Bool, phase: PipelinePhase, duringCall: Bool = false, soundsOnly: Bool = false) -> Bool {
        guard !isHoldingCaptions, checked == generation, !synthesizerBusy, !soundsOnly,
              phase == .idle || phase == .paused else { return false }
        releaseAfterCall = duringCall ? checked : nil
        return !duringCall
    }

    /// The user paused, resumed, stopped or restarted by hand. Their
    /// choice wins over any automatic resume still pending.
    public mutating func userTookControl() {
        isHoldingCaptions = false
        userChoseSinceSpeaking = true
    }

    /// Captions came on while the phone was still talking: they were
    /// still starting up (loading a model takes seconds) when the phrase
    /// was asked for, or an automatic retry landed mid-phrase. True means:
    /// pause them now, and they come back when the phone is done. Not when
    /// someone turned them on by hand meanwhile; that choice wins.
    public mutating func captionsCameOnWhileSpeaking() -> Bool {
        guard !userChoseSinceSpeaking else { return false }
        isHoldingCaptions = true
        return true
    }
}
