import Foundation

public enum AudioPermission: Sendable, Equatable {
    case granted
    case denied
}

/// Everything the caption pipeline needs from the microphone side, as a
/// protocol so the pipeline's startup sequence can be tested end to end on
/// Linux with a fake that yields synthetic audio and fake input lists. The
/// real conformance (`AVAudioInputManager` in OzenPlatform) is the thin,
/// hardware-facing layer that CI verifies compiles and the phone verifies
/// works.
///
/// Deliberately split into `prepareSession` and `startCapture`: listing
/// microphones only needs the session, not the recording, so the mic picker
/// can be populated immediately on launch instead of after a model finishes
/// downloading — the exact gap that made the first build look broken.
@MainActor
public protocol AudioCapturing: AnyObject {
    var availableInputs: [AudioInputDescriptor] { get }
    var selectedInputUID: String? { get }
    /// The listed input the system records from right now, when it can
    /// tell. Asking for an input and being told yes doesn't mean the
    /// recording moved there.
    var inputInUse: String? { get }
    /// Live input level in 0...1, for the meter in the mic picker so the
    /// user can see at a glance whether the mic they picked is actually
    /// hearing anything.
    var inputLevel: Float { get }
    /// Called on the main actor whenever the system reports a route
    /// change (AirPods reconnecting, a USB mic unplugged, ...).
    var onInputsChanged: (@MainActor () -> Void)? { get set }
    /// Only a device removal naming the previous input can confirm an unplug.
    var onInputRemoved: (@MainActor (String) -> Void)? { get set }
    var onCaptureLost: (@MainActor () -> Void)? { get set }
    /// `true` while the capturer is itself getting the session back (after
    /// the audio system started over, or a call ended): audio is not
    /// expected meanwhile, so the stall watch holds off.
    var isRecoveringSession: Bool { get }

    func requestPermission() async -> AudioPermission
    /// Configures and activates the audio session and enumerates inputs.
    /// Safe to call more than once.
    func prepareSession(preferredInputUID: String?) async throws
    /// Begins delivering 16 kHz mono Float32 chunks. Requires
    /// `prepareSession` first.
    func startCapture() throws -> AsyncStream<[Float]>
    /// The room's microphone, while `startCapture` gave something else: in
    /// a call it gives the caller's sound, and the sound detector must keep
    /// hearing the room (see `CallAudioSwitch`). Nil when the capture is
    /// the microphone itself. Read it after `startCapture`; one reader.
    var roomSound: AsyncStream<[Float]>? { get }
    func stopCapture()
    func endSession()
    func selectInput(uid: String) throws
    /// Asks the system for the current inputs again, even when no session
    /// has been prepared (captions never started, or failed before the
    /// microphone was set up). Must not start recording.
    func refreshInputs()
}

extension AudioCapturing {
    public func endSession() {}
    public var inputInUse: String? { nil }
    public var roomSound: AsyncStream<[Float]>? { nil }
}

public extension AudioCapturing {
    var isRecoveringSession: Bool { false }
    var onInputRemoved: (@MainActor (String) -> Void)? {
        get { nil }
        set {}
    }
}
