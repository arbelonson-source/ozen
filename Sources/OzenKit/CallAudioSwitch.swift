import Foundation
import Observation

/// Both directions of one connected call's sound, 16 kHz mono. Safe from
/// any thread: the caller's sound arrives from the network and the room's
/// from the microphone, neither on the main thread.
///
/// What the caller says while nobody listens is kept, up to `keptSamples`,
/// for the next `listen()`. Captions can take many seconds to load their
/// model, or start over in the middle of a call, and the first words of a
/// call are the ones that say who it is.
public final class CallSound: @unchecked Sendable {
    /// One minute.
    public static let keptSamples = 16_000 * 60

    private let lock = NSLock()
    private let send: @Sendable ([Float]) -> Void
    private var listener: (id: UUID, sink: AsyncStream<[Float]>.Continuation)?
    private var kept: [[Float]] = []
    private var keptCount = 0
    private var finished = false
    private var open = false

    public init(toCaller send: @escaping @Sendable ([Float]) -> Void = { _ in }) {
        self.send = send
    }

    /// Whether `sendRoom` reaches the caller. The line opens it once the
    /// call is connected, and closes it for mute and at
    /// the end. Closed at first.
    public var sendsRoom: Bool {
        get { lock.withLock { open && !finished } }
        set { lock.withLock { open = newValue } }
    }

    /// What the microphone hears. Dropped unless `sendsRoom`.
    public func sendRoom(_ samples: [Float]) {
        // Under the lock: once the line has closed the microphone, not even
        // a chunk that was already on its way goes out.
        lock.withLock { if open, !finished, !samples.isEmpty { send(samples) } }
    }

    /// What the caller says, as it arrives.
    public func hear(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        lock.withLock {
            guard !finished else { return }
            if let listener {
                listener.sink.yield(samples)
                return
            }
            kept.append(samples)
            keptCount += samples.count
            while keptCount > Self.keptSamples, kept.count > 1 { keptCount -= kept.removeFirst().count }
        }
    }

    /// The caller's sound from here on, after whatever was kept. A new
    /// listener takes over from the one before, whose stream ends.
    public func listen() -> AsyncStream<[Float]> {
        let (stream, sink) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(AudioFanOut.defaultBufferLimit))
        let id = UUID()
        sink.onTermination = { [weak self] _ in self?.forget(id) }
        let (earlier, ended) = lock.withLock {
            let earlier = listener?.sink
            for chunk in kept { sink.yield(chunk) }
            kept = []
            keptCount = 0
            listener = finished ? nil : (id, sink)
            return (earlier, finished)
        }
        earlier?.finish()
        if ended { sink.finish() }
        return stream
    }

    /// The call is over: the listener's stream ends once it is read.
    public func finish() {
        let last = lock.withLock {
            finished = true
            defer { listener = nil }
            return listener?.sink
        }
        last?.finish()
    }

    private func forget(_ id: UUID) {
        lock.withLock { if listener?.id == id { listener = nil } }
    }
}

/// The microphone the caption pipeline gets when calls are possible. With
/// no call it hands everything to the real microphone and back unchanged.
/// In a call `startCapture` gives the caller's sound, `roomSound` is the
/// microphone, for the sound detector, and the microphone also goes to the
/// caller for as long as the call's `CallSound` lets it.
///
/// `enter` and `leave` are for `CallCaptions`; they take effect at the next
/// `startCapture`.
@MainActor
@Observable
public final class CallAudioSwitch: AudioCapturing {
    @ObservationIgnored private let microphone: any AudioCapturing
    @ObservationIgnored private var call: CallSound?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored public private(set) var roomSound: AsyncStream<[Float]>?
    /// The microphone is running, in a call or not.
    public private(set) var isCapturing = false

    public init(_ microphone: any AudioCapturing) {
        self.microphone = microphone
    }

    public var isInCall: Bool { call != nil }

    public func enter(_ call: CallSound) { self.call = call }
    public func leave() { call = nil }

    public var availableInputs: [AudioInputDescriptor] { microphone.availableInputs }
    public var selectedInputUID: String? { microphone.selectedInputUID }
    public var inputInUse: String? { microphone.inputInUse }
    public var inputLevel: Float { microphone.inputLevel }
    public var isRecoveringSession: Bool { microphone.isRecoveringSession }
    public var onInputsChanged: (@MainActor () -> Void)? {
        get { microphone.onInputsChanged }
        set { microphone.onInputsChanged = newValue }
    }
    public var onInputRemoved: (@MainActor (String) -> Void)? {
        get { microphone.onInputRemoved }
        set { microphone.onInputRemoved = newValue }
    }
    public var onCaptureLost: (@MainActor () -> Void)? {
        get { microphone.onCaptureLost }
        set { microphone.onCaptureLost = newValue }
    }

    public func requestPermission() async -> AudioPermission { await microphone.requestPermission() }
    public func prepareSession(preferredInputUID: String?) async throws {
        try await microphone.prepareSession(preferredInputUID: preferredInputUID)
    }
    public func endSession() { microphone.endSession() }
    public func selectInput(uid: String) throws { try microphone.selectInput(uid: uid) }
    public func refreshInputs() { microphone.refreshInputs() }

    public func startCapture() throws -> AsyncStream<[Float]> {
        endTasks()
        let room = try microphone.startCapture()
        isCapturing = true
        guard let call else { return room }
        let (caller, callerSink) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(AudioFanOut.defaultBufferLimit))
        let (heard, heardSink) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(AudioFanOut.defaultBufferLimit))
        roomSound = heard
        let pace = CallPace(sink: callerSink)
        let listening = call.listen()
        tasks = [
            Task { for await chunk in listening { pace.callerSaid(chunk) } },
            Task {
                for await chunk in room {
                    heardSink.yield(chunk)
                    call.sendRoom(chunk)
                    pace.timePassed(chunk.count)
                }
                heardSink.finish()
                callerSink.finish()
            },
        ]
        return caller
    }

    public func stopCapture() {
        microphone.stopCapture()
        isCapturing = false
        endTasks()
    }

    private func endTasks() {
        tasks.forEach { $0.cancel() }
        tasks = []
        roomSound = nil
    }
}

/// Keeps the caller's sound running at the pace of the microphone. A page
/// sends nothing while its connection stutters or once the call is over;
/// the speech engines finish a line at the silence after it, so without
/// this the caller's last words would never become a finished line.
private final class CallPace: @unchecked Sendable {
    /// How late the caller's sound may be before silence takes its place.
    static let grace = 4_800

    private let lock = NSLock()
    private let sink: AsyncStream<[Float]>.Continuation
    private var quiet = 0

    init(sink: AsyncStream<[Float]>.Continuation) { self.sink = sink }

    func callerSaid(_ samples: [Float]) {
        lock.withLock {
            quiet = 0
            _ = sink.yield(samples)
        }
    }

    func timePassed(_ samples: Int) {
        lock.withLock {
            quiet += samples
            if quiet > Self.grace { _ = sink.yield([Float](repeating: 0, count: samples)) }
        }
    }
}
