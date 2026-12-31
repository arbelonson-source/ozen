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
    /// call is connected, and closes it for mute and at the end. Closed at
    /// first.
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

    /// The listener stopped. Said at once rather than when its task gets
    /// round to ending: what the caller says in between would go to nobody.
    public func stopListening() {
        let last = lock.withLock {
            defer { listener = nil }
            return listener?.sink
        }
        last?.finish()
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
/// A call goes on when captions don't: while their model loads, or when they
/// can't start at all. The caller still has to hear the person, so in a call
/// the microphone stays open here even while nobody captures.
///
/// `enter` and `leave` are for `CallCaptions`. What `startCapture` gives
/// changes at the next `startCapture`.
@MainActor
@Observable
public final class CallAudioSwitch: AudioCapturing {
    @ObservationIgnored private let microphone: any AudioCapturing
    @ObservationIgnored private var call: CallSound?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored public private(set) var roomSound: AsyncStream<[Float]>?
    @ObservationIgnored public var onCaptureLost: (@MainActor () -> Void)?
    /// Open for the caller alone.
    @ObservationIgnored private var holding = false
    @ObservationIgnored private var sessionEndsAfterCall = false
    /// The microphone is running, in a call or not.
    public private(set) var isCapturing = false

    public init(_ microphone: any AudioCapturing) {
        self.microphone = microphone
        onCaptureLost = microphone.onCaptureLost
        microphone.onCaptureLost = { [weak self] in
            guard let self else { return }
            if holding { letGo(); hold() } else { onCaptureLost?() }
        }
    }

    public var isInCall: Bool { call != nil }

    public func enter(_ call: CallSound) {
        self.call = call
        if !isCapturing { hold() }
    }

    public func leave() {
        call = nil
        guard holding else { return }
        letGo()
        if sessionEndsAfterCall { endSession() }
    }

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

    public func requestPermission() async -> AudioPermission { await microphone.requestPermission() }
    public func selectInput(uid: String) throws { try microphone.selectInput(uid: uid) }
    public func refreshInputs() { microphone.refreshInputs() }

    public func prepareSession(preferredInputUID: String?) async throws {
        try await microphone.prepareSession(preferredInputUID: preferredInputUID)
        sessionEndsAfterCall = false
        if call != nil, !isCapturing { hold() }
    }

    public func endSession() {
        // Captions gave the session up; the caller still needs it.
        sessionEndsAfterCall = holding
        if !holding { microphone.endSession() }
    }

    public func startCapture() throws -> AsyncStream<[Float]> {
        let room = try openMicrophone()
        guard let call else { return room }
        let (caller, sink) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(AudioFanOut.defaultBufferLimit))
        let pace = CallPace(sink: sink)
        roomSound = carry(room, to: call, pace: pace)
        let listening = call.listen()
        tasks.append(Task { for await chunk in listening { pace.callerSaid(chunk) } })
        return caller
    }

    /// For whoever wants the room and nothing else, call or no call: sound
    /// alerts on their own, and a voice being enrolled.
    public func startRoomCapture() throws -> AsyncStream<[Float]> {
        let room = try openMicrophone()
        return call.map { carry(room, to: $0) } ?? room
    }

    public func stopCapture() {
        letGo()
        hold()
    }

    private func openMicrophone() throws -> AsyncStream<[Float]> {
        if holding { letGo() } else { endTasks() }
        let room = try microphone.startCapture()
        isCapturing = true
        return room
    }

    private func hold() {
        guard let call, let room = try? microphone.startCapture() else { return }
        holding = true
        isCapturing = true
        tasks = [Task { for await chunk in room { call.sendRoom(chunk) } }]
    }

    private func letGo() {
        microphone.stopCapture()
        holding = false
        isCapturing = false
        endTasks()
    }

    /// The room for the sound detector, while it also goes to the caller.
    private func carry(_ room: AsyncStream<[Float]>, to call: CallSound, pace: CallPace? = nil) -> AsyncStream<[Float]> {
        let (heard, sink) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(AudioFanOut.defaultBufferLimit))
        tasks.append(Task {
            for await chunk in room {
                sink.yield(chunk)
                call.sendRoom(chunk)
                pace?.timePassed(chunk.count)
            }
            sink.finish()
            pace?.finish()
        })
        return heard
    }

    private func endTasks() {
        call?.stopListening()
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

    func finish() { sink.finish() }

    func timePassed(_ samples: Int) {
        lock.withLock {
            quiet += samples
            if quiet > Self.grace { _ = sink.yield([Float](repeating: 0, count: samples)) }
        }
    }
}
