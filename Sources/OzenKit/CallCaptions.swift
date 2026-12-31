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
///     let calls = CallCaptions(line: line, audio: audio, pipeline: pipeline, settings: { ... }, newConversation: { ... })
///     calls.settingsChanged()
///
/// The line works before any of the rest exists. An app woken from closed by
/// a push makes the line first and answers through it; what the caller says
/// until captions are ready is kept, and captioned then.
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
    /// For the bar over the captions: the caller hears this phone's
    /// microphone right now. False while muted, and also for the moment the
    /// microphone itself is starting over.
    public var microphoneIsOn: Bool { line.sendsMicrophone && audio.isCapturing }

    @ObservationIgnored private let line: any CallLine
    @ObservationIgnored private let audio: CallAudioSwitch
    @ObservationIgnored private let pipeline: CaptionPipeline
    @ObservationIgnored private let settings: @MainActor () -> AppSettings
    @ObservationIgnored private let newConversation: @MainActor (IncomingCall?) -> Void

    /// `audio` is the one the pipeline was made with. `settings` gives the
    /// settings as they are now. A call that is already connected is taken
    /// up at once.
    ///
    /// `newConversation` is asked to close the conversation on screen and
    /// start another, because only the app knows History: with the call, as
    /// it connects and before its first line, for one titled "Call with
    /// Dana" (the name may be empty); with nil after its last line, for an
    /// ordinary one.
    public init(
        line: any CallLine,
        audio: CallAudioSwitch,
        pipeline: CaptionPipeline,
        settings: @escaping @MainActor () -> AppSettings,
        newConversation: @escaping @MainActor (IncomingCall?) -> Void
    ) {
        self.line = line
        self.audio = audio
        self.pipeline = pipeline
        self.settings = settings
        self.newConversation = newConversation
        line.onPhaseChange = { [weak self] in self?.changed(to: $0) }
        line.mayRing = { [weak pipeline] in $0.source == .line || pipeline?.soundsOnlyChosen != true }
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
        if case .connected = phase, let sound = line.sound { audio.enter(sound) } else { audio.leave() }
    }
}

/// `showsCallerWhatWasHeard`: the caller sees the captions of what they say,
/// and can repeat a word that came out wrong.
public struct CallSettings: Codable, Sendable, Equatable {
    public var takesCalls: Bool
    public var nameShownToCallers: String
    public var showsCallerWhatWasHeard: Bool
    /// During a call only who is calling, very large captions and one button.
    public var usesSimpleScreen: Bool

    public init(takesCalls: Bool = false, nameShownToCallers: String = "", showsCallerWhatWasHeard: Bool = true, usesSimpleScreen: Bool = false) {
        self.takesCalls = takesCalls
        self.nameShownToCallers = nameShownToCallers
        self.showsCallerWhatWasHeard = showsCallerWhatWasHeard
        self.usesSimpleScreen = usesSimpleScreen
    }

    private enum CodingKeys: String, CodingKey {
        case takesCalls, nameShownToCallers, showsCallerWhatWasHeard, usesSimpleScreen
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            takesCalls: container.lenient(Bool.self, forKey: .takesCalls) ?? false,
            nameShownToCallers: container.lenient(String.self, forKey: .nameShownToCallers) ?? "",
            showsCallerWhatWasHeard: container.lenient(Bool.self, forKey: .showsCallerWhatWasHeard) ?? true,
            usesSimpleScreen: container.lenient(Bool.self, forKey: .usesSimpleScreen) ?? false
        )
    }
}
