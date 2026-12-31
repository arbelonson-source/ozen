import Foundation
import Observation

/// Ties the call line to the captions, so neither screen has to: opens and
/// closes the line as the settings say, turns the captions to the caller
/// when a call connects and back afterwards, shows the caller what was
/// understood, and ends the call when captions stop or a real phone call
/// comes in. Built once by the app, next to the pipeline, and kept.
///
/// Screens show the line itself; from here they need `settingsChanged()`
/// and `microphoneIsOn`. In the app:
///
///     let audio = CallAudioSwitch(AVAudioInputManager())
///     let pipeline = CaptionPipeline(audio: audio, ...)
///     let line = HomeCallLine(connector: URLSessionHomeServerConnector()) { computer from the settings, or nil }
///     let calls = CallCaptions(line: line, audio: audio, pipeline: pipeline, settings: { ... }, speaker: { ... }, newConversation: { ... })
///     calls.settingsChanged()
///
/// The line works before any of the rest exists. An app woken from closed by
/// a push makes the line first and answers through it; what the caller says
/// until captions are ready is kept, and captioned then.
///
/// Captions that are paused, off or were never started are started for the
/// call, with no screen needed, and afterwards are again what they were. If
/// they can't start, the call goes on without them and the pipeline's
/// `phase` has the reason. A person who pauses or stops them ends the call,
/// and they stay as the person left them.
///
/// What it sees to, whatever the screens do:
/// - The microphone reaches the caller only once the computer says the call
///   is connected, never at the tap of Answer.
/// - A call by link never rings during a sounds-only night. An ordinary
///   call always rings.
/// - The caller is shown only this call's own lines, never what the room
///   said, an earlier line, or anyone marked not to be captioned.
/// - Sound alerts go on listening to the room.
@MainActor
@Observable
public final class CallCaptions {
    /// How often the caller's page is told what was understood.
    static let heardSeconds = 0.5
    /// The caller checks what they said last, so older lines aren't sent.
    static let heardLines = 12

    /// For the bar over the captions: the caller hears this phone's
    /// microphone right now. False while muted, while the microphone is
    /// starting over, and from the moment the call connects or a mute ends
    /// until the first piece of sound has really gone out: a tenth of a
    /// second, or about a second on an Android phone whose recorder doesn't
    /// say when it recorded.
    public var microphoneIsOn: Bool { line.sendsMicrophone && audio.isCapturing && audio.reachesCaller && !audio.roomIsSilent }
    /// In this call the microphone delivers nothing, though it should be on:
    /// the caller hears nothing, and no sound in the room can alert. It is
    /// started over again and again meanwhile. Captions of the caller go on.
    public var roomIsSilent: Bool { audio.roomIsSilent }
    /// Why `roomIsSilent`: the person hasn't allowed Ozen to hear the
    /// microphone, or hasn't been asked yet. False when the microphone is
    /// allowed and just doesn't work, which nobody can do much about.
    public var microphoneIsNotAllowed: Bool { audio.isNotAllowed }

    @ObservationIgnored private let line: any CallLine
    @ObservationIgnored private let audio: CallAudioSwitch
    @ObservationIgnored private let pipeline: CaptionPipeline
    @ObservationIgnored private let settings: @MainActor () -> AppSettings
    @ObservationIgnored private let speaker: @MainActor (IncomingCall) -> String
    @ObservationIgnored private let newConversation: @MainActor (IncomingCall?) -> Void
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void

    private enum Before: Equatable {
        case running, paused, off
        case soundsOnly(paused: Bool)
    }

    /// What captions were when the call began; nil outside a call.
    @ObservationIgnored private var before: Before?
    /// The person stopped or paused them since: that is their newest wish.
    @ObservationIgnored private var personDecided = false
    /// Captions wait for a real phone call to give the microphone back.
    @ObservationIgnored private var resumesAfterPhoneCall = false
    @ObservationIgnored private var turn = UUID()
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var watching: Task<Void, Never>?

    /// `audio` is the one the pipeline was made with. `settings` gives the
    /// settings as they are now. A call that is already connected is taken
    /// up at once.
    ///
    /// `speaker` is what stands over the lines of a caller who typed a name.
    /// Say there that it is someone in the call ("Dana (in the call)"): the
    /// name is only what was typed, and a saved voice may have it too.
    ///
    /// `newConversation` is asked to close the conversation on screen and
    /// start another, because only the app knows History: with the call, as
    /// it connects and before its first line, for one titled "Call with
    /// Dana" (the name may be empty); with nil after its last line, for an
    /// ordinary one. It runs just before captions start for the call, so it
    /// is also the place for what the system wants before that.
    public init(
        line: any CallLine,
        audio: CallAudioSwitch,
        pipeline: CaptionPipeline,
        settings: @escaping @MainActor () -> AppSettings,
        speaker: @escaping @MainActor (IncomingCall) -> String,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        newConversation: @escaping @MainActor (IncomingCall?) -> Void
    ) {
        self.line = line
        self.audio = audio
        self.pipeline = pipeline
        self.settings = settings
        self.speaker = speaker
        self.sleep = sleep
        self.newConversation = newConversation
        line.onPhaseChange = { [weak self] in self?.changed(to: $0) }
        line.mayRing = { [weak pipeline] in
            guard let pipeline else { return true }
            return !pipeline.isInPhoneCall && ($0.source == .line || !pipeline.soundsOnlyChosen)
        }
        audio.onRoomSilent = { [weak pipeline] in pipeline?.roomWentSilent() }
        pipeline.onCallEvent = { [weak self] in self?.captionsSaid($0) }
        if line.phase.isConnected { changed(to: line.phase) }
    }

    /// Call at launch and after every change of the settings: opens the line
    /// when calls are on, closes it when they are off, and connects again
    /// when the computer's address, its code or the shown name changed. Safe
    /// to call often.
    public func settingsChanged() {
        if settings().calls.takesCalls { line.open() } else { line.close() }
    }

    private func changed(to phase: CallPhase) {
        switch phase {
        case .connected(let call, _):
            guard let sound = line.sound else { return }
            audio.enter(sound)
            watchTheRoom()
            let turn = UUID()
            self.turn = turn
            Task { await begin(call, turn: turn) }
        case .ended where audio.isInCall:
            audio.leave()
            watching?.cancel()
            watching = nil
            let turn = UUID()
            self.turn = turn
            Task { await finish(turn: turn) }
        default: break
        }
    }

    private func captionsSaid(_ event: CaptionPipeline.CallEvent) {
        switch event {
        case .captionsEnded:
            guard before != nil || audio.isInCall else { return }
            personDecided = true
            resumesAfterPhoneCall = false
            line.hangUp()
        case .phoneCall(true):
            line.decline()
            line.hangUp()
        case .phoneCall(false):
            guard resumesAfterPhoneCall else { return }
            resumesAfterPhoneCall = false
            guard pipeline.phase == .paused, before == nil else { return }
            Task { await pipeline.resume(settings: settings()) }
        }
    }

    private func begin(_ call: IncomingCall, turn: UUID) async {
        guard self.turn == turn else { return }
        if before == nil {
            before = whatCaptionsAre
            personDecided = false
        }
        resumesAfterPhoneCall = false
        if pipeline.phase != .idle || pipeline.soundsOnlyChosen { pipeline.pauseForCall() }
        newConversation(call)
        follow(call)
        await pipeline.resume(settings: settings())
        if pipeline.phase == .idle { await pipeline.start(settings: settings()) }
        // Captions that never got as far as the microphone (another file is
        // being transcribed, say) must not leave the caller with silence.
        guard self.turn == turn, audio.isInCall, !audio.isCapturing, await audio.requestPermission() == .granted,
              self.turn == turn, audio.isInCall, !audio.isCapturing
        else { return }
        try? await audio.prepareSession(preferredInputUID: settings().preferredInputUID)
    }

    private func finish(turn: UUID) async {
        guard self.turn == turn, before != nil else { return }
        await pipeline.waitForLastWords()
        guard self.turn == turn, let before else { return }
        self.before = nil
        following?.cancel()
        following = nil
        if personDecided {
            pipeline.callIsOver()
            newConversation(nil)
            return
        }
        pipeline.pauseForCall(releasingAudio: before == .paused)
        pipeline.callIsOver()
        newConversation(nil)
        switch before {
        case .running where pipeline.isInPhoneCall: resumesAfterPhoneCall = true
        case .running: await pipeline.resume(settings: settings())
        case .paused: break
        case .off: pipeline.stop()
        case .soundsOnly(let paused):
            if !paused { pipeline.stop() }
            await pipeline.listenForSoundsOnly(settings: settings(), broughtBack: true)
        }
    }

    private func watchTheRoom() {
        watching?.cancel()
        watching = Task { [weak self, sleep] in
            while (try? await sleep(.seconds(1))) != nil, let self, !Task.isCancelled { audio.secondPassed() }
        }
    }

    private var whatCaptionsAre: Before {
        if pipeline.soundsOnlyChosen { return .soundsOnly(paused: pipeline.phase == .paused) }
        return switch pipeline.phase {
        case .idle: .off
        case .paused: .paused
        default: .running
        }
    }

    /// Shows the caller their newest lines as they come, when the setting is
    /// on. Only what is on this phone's screen: a line held back for a
    /// hidden voice never gets here.
    private func follow(_ call: IncomingCall) {
        pipeline.callBegan(label: call.source == .link && !call.name.isEmpty ? speaker(call) : "")
        following?.cancel()
        following = nil
        guard call.source == .link else { return }
        following = Task { [weak self, sleep] in
            var told = ""
            while !Task.isCancelled {
                guard let self else { return }
                if settings().calls.showsCallerWhatWasHeard {
                    let heard = pipeline.newestLinesOfThisCall(Self.heardLines).map(\.text).joined(separator: " ")
                    if heard != told {
                        told = heard
                        line.heard(heard)
                    }
                }
                guard (try? await sleep(.seconds(Self.heardSeconds))) != nil else { return }
            }
        }
    }
}

/// Where the caller's own voice plays when a call begins. Chosen once in
/// Settings, for a person who shouldn't have to choose in every call.
public enum CallerVoice: String, Codable, Sendable, CaseIterable {
    /// Only where one person listens: the earpiece, headphones, hearing aids.
    case ear
    /// On the loudspeaker, unless headphones or hearing aids are connected.
    case aloud
    /// Not at all. Captions don't depend on it.
    case off
}

/// `showsCallerWhatWasHeard`: the caller sees the captions of what they say,
/// and can repeat a word that came out wrong.
public struct CallSettings: Codable, Sendable, Equatable {
    public var takesCalls: Bool
    public var nameShownToCallers: String
    public var showsCallerWhatWasHeard: Bool
    /// During a call only who is calling, very large captions and one button.
    public var usesSimpleScreen: Bool
    public var callerVoice: CallerVoice

    public init(
        takesCalls: Bool = false, nameShownToCallers: String = "", showsCallerWhatWasHeard: Bool = true,
        usesSimpleScreen: Bool = false, callerVoice: CallerVoice = .ear
    ) {
        self.takesCalls = takesCalls
        self.nameShownToCallers = nameShownToCallers
        self.showsCallerWhatWasHeard = showsCallerWhatWasHeard
        self.usesSimpleScreen = usesSimpleScreen
        self.callerVoice = callerVoice
    }

    private enum CodingKeys: String, CodingKey {
        case takesCalls, nameShownToCallers, showsCallerWhatWasHeard, usesSimpleScreen, callerVoice
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            takesCalls: container.lenient(Bool.self, forKey: .takesCalls) ?? false,
            nameShownToCallers: container.lenient(String.self, forKey: .nameShownToCallers) ?? "",
            showsCallerWhatWasHeard: container.lenient(Bool.self, forKey: .showsCallerWhatWasHeard) ?? true,
            usesSimpleScreen: container.lenient(Bool.self, forKey: .usesSimpleScreen) ?? false,
            callerVoice: container.lenient(CallerVoice.self, forKey: .callerVoice) ?? .ear
        )
    }
}
