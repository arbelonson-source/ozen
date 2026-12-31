import Foundation
import Observation

/// A piece of the microphone's sound with the moment its first sample was
/// recorded, on the clock of `ProcessInfo.systemUptime`. Nil when nobody can
/// say: such a piece never goes to a caller, because it may be from before
/// the microphone was opened to them.
public struct RecordedChunk: Sendable, Equatable {
    public let samples: [Float]
    public let began: TimeInterval?

    public init(samples: [Float], began: TimeInterval?) {
        self.samples = samples
        self.began = began
    }

    static func untimed(_ chunks: AsyncStream<[Float]>) -> AsyncStream<RecordedChunk> {
        let (stream, sink) = AsyncStream<RecordedChunk>.makeStream()
        let task = Task {
            for await chunk in chunks { sink.yield(RecordedChunk(samples: chunk, began: nil)) }
            sink.finish()
        }
        sink.onTermination = { _ in task.cancel() }
        return stream
    }
}

/// Says when each piece of the microphone's sound was recorded, for a
/// microphone that doesn't tell, or only now and then. That decides whether
/// something was said before an unmute, so it may only be wrong towards too
/// early.
///
/// The moment a piece arrives isn't good enough: a muted word that was held
/// up on its way would look as if it was said after the unmute. But samples
/// are recorded without a gap and are counted here, so every arrival gives a
/// moment the count began at the latest. The earliest of those moments
/// holds for all pieces, and one that was held up, for however long, changes
/// nothing. What stays unknown is the shortest way any piece ever took.
/// `reserve` stands for it, a whole second: nothing goes out in the first
/// second after an unmute. Half a word lost is better than one let out that
/// was said during the mute.
///
/// Where sound was lost, the count falls behind and pieces look older than
/// they are, until ten seconds without a hold-up have shown the new moment.
public final class RoomClock: @unchecked Sendable {
    static let reserve = 1.0
    /// How long arrivals are watched before the first answer: a reader that
    /// starts late has caught up by then.
    static let firstWatch = 0.5
    static let watch = 10.0
    /// A pause this long between two arrivals starts the watch over.
    static let holdUp = 1.0

    private let lock = NSLock()
    private let now: @Sendable () -> TimeInterval
    private var samples = 0
    private var countBegan: TimeInterval?
    private var watchBegan = 0.0
    private var earliestInWatch = 0.0
    private var lastArrival: TimeInterval?

    public init(now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) { self.now = now }

    /// For the next `count` samples. `told` is what the microphone says.
    public func began(_ count: Int, told: TimeInterval?) -> TimeInterval? {
        lock.withLock {
            let arrival = now()
            let start = Double(samples) / 16_000
            samples += count
            let latest = arrival - Double(samples) / 16_000
            if let lastArrival, arrival - lastArrival <= Self.holdUp {
                earliestInWatch = min(earliestInWatch, latest)
            } else {
                watchBegan = arrival
                earliestInWatch = latest
            }
            lastArrival = arrival
            if arrival - watchBegan >= (countBegan == nil ? Self.firstWatch : Self.watch) {
                countBegan = earliestInWatch
                watchBegan = arrival
                earliestInWatch = latest
            }
            countBegan = countBegan.map { min($0, latest) }
            if let told { return min(told, arrival - Double(count) / 16_000) }
            return countBegan.map { $0 + start - Self.reserve }
        }
    }
}

/// Both directions of one connected call's sound, 16 kHz mono. Safe from
/// any thread: the caller's sound arrives from the network and the room's
/// from the microphone, neither on the main thread.
///
/// What the caller says while nobody listens is kept, up to `keptSamples`,
/// for the next `listen()`. Captions can take many seconds to load their
/// model, or start over in the middle of a call, and the first words of a
/// call are the ones that say who it is.
public final class CallSound: @unchecked Sendable {
    /// Three minutes: the last words of the call before may take a while,
    /// and a model to be loaded another.
    public static let keptSamples = 16_000 * 180
    /// Many small pieces are joined to a tenth of a second each: all of it has
    /// to fit the buffers on the way to the recognizer.
    private static let keptPieces = 1_000, joinedPiece = 1_600

    private let lock = NSLock()
    private let send: @Sendable ([Float]) -> Void
    private let goesOut: @Sendable () -> Bool
    private var listener: (id: UUID, hear: @Sendable ([Float]) -> Void, finish: @Sendable () -> Void)?
    private var kept: [[Float]] = []
    private var keptCount = 0
    private var finished = false
    private var ear: (@Sendable ([Float]) -> Void)?
    /// Since when the caller may hear the room; nil while they may not.
    private var openSince: TimeInterval?
    private var changes = 0
    private let now: @Sendable () -> TimeInterval

    /// `goesOut` says whether anything given to `send` since the microphone
    /// was last opened has really left the phone, for a `send` that only
    /// puts it in line.
    public init(
        toCaller send: @escaping @Sendable ([Float]) -> Void = { _ in },
        goesOut: @escaping @Sendable () -> Bool = { true },
        now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.now = now
        self.send = send
        self.goesOut = goesOut
    }

    /// Whether `sendRoom` reaches the caller. The line opens it once the
    /// call is connected, and closes it for mute and at the end. Closed at
    /// first.
    public var sendsRoom: Bool {
        get { lock.withLock { openSince != nil && !finished } }
        set {
            lock.withLock {
                if (openSince != nil) != newValue { changes += 1 }
                openSince = newValue ? openSince ?? now() : nil
            }
        }
    }

    /// Another one after every mute and unmute: what is known about one
    /// opening of the microphone says nothing about the next.
    var opening: Int { lock.withLock { changes } }

    /// Some of what the caller said waits for a listener.
    var hasUnheard: Bool { lock.withLock { !kept.isEmpty } }

    /// What the microphone heard. Goes out only if `sendsRoom` was on when
    /// it was recorded and still is: a piece can wait on its way here, and
    /// what was said while muted must not go out once the mute is over.
    /// True when it was let through and the caller is really being reached.
    @discardableResult
    public func sendRoom(_ chunk: RecordedChunk) -> Bool {
        // Under the lock: once the line has closed the microphone, not even
        // a chunk that was already on its way goes out.
        lock.withLock {
            guard !finished, !chunk.samples.isEmpty, let openSince, let began = chunk.began, began > openSince else { return false }
            send(chunk.samples)
            return goesOut()
        }
    }

    /// The caller's voice for the ear, a piece at a time as it arrives and
    /// never what was kept (see `CallVoice`). Called on the network's thread.
    public var voice: (@Sendable ([Float]) -> Void)? {
        get { lock.withLock { ear } }
        set { lock.withLock { ear = newValue } }
    }

    /// What the caller says, as it arrives.
    public func hear(_ samples: [Float]) {
        guard !samples.isEmpty else { return }
        voice?(samples)
        lock.withLock {
            guard !finished else { return }
            if let listener {
                listener.hear(samples)
                return
            }
            if kept.count > Self.keptPieces, let last = kept.last, last.count < Self.joinedPiece {
                kept[kept.count - 1] = last + samples
            } else {
                kept.append(samples)
            }
            keptCount += samples.count
            forgetTheOldest()
        }
    }

    private func forgetTheOldest() {
        while keptCount > Self.keptSamples, kept.count > 1 { keptCount -= kept.removeFirst().count }
    }

    /// The caller's sound from here on, after whatever was kept. A new
    /// listener takes over from the one before, whose stream ends.
    public func listen() -> AsyncStream<[Float]> {
        let (stream, sink) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(AudioFanOut.defaultBufferLimit))
        let id = UUID()
        sink.onTermination = { [weak self] _ in self?.forget(id) }
        listen(id, hear: { sink.yield($0) }, finish: { sink.finish() })
        return stream
    }

    /// The same for a listener that takes each piece at once, on the thread
    /// it arrives on.
    func listen(_ id: UUID = UUID(), hear: @escaping @Sendable ([Float]) -> Void, finish: @escaping @Sendable () -> Void) {
        let (earlier, ended) = lock.withLock {
            let earlier = listener?.finish
            kept.forEach(hear)
            kept = []
            keptCount = 0
            listener = finished ? nil : (id, hear, finish)
            return (earlier, finished)
        }
        earlier?()
        if ended { finish() }
    }

    /// The listener stopped before it had passed these on. They come first
    /// for the next one.
    func keepAgain(_ unheard: [[Float]]) {
        lock.withLock {
            kept = unheard + kept
            keptCount += unheard.reduce(0) { $0 + $1.count }
            forgetTheOldest()
        }
    }

    /// The listener stopped. Said at once rather than when its task gets
    /// round to ending: what the caller says in between would go to nobody.
    public func stopListening() {
        let last = lock.withLock {
            defer { listener = nil }
            return listener?.finish
        }
        last?()
    }

    /// The call is over: the listener's stream ends once it is read.
    public func finish() {
        let last = lock.withLock {
            finished = true
            defer { listener = nil }
            return listener?.finish
        }
        last?()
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
/// A microphone can also deliver nothing but exact zeros, silenced by the
/// system or by a headset's own button, or nothing at all, when the audio
/// session never came up. Then no alarm in the room is heard, and the caller
/// hears nothing. In a call the switch watches the room as the pipeline
/// watches the microphone otherwise, but what follows is different: captions
/// come from the caller and are fine, so they go on, while `roomIsSilent`
/// says it and the microphone is started over.
///
/// Who hears the room and whose words are captioned are two things. Once
/// the caller is gone captions still get what they said last, to its end,
/// and by then the next caller may already hear the room.
///
/// `enter`, `callerLeft`, `captionsTurn` and `leave` are for `CallCaptions`.
/// What `startCapture` gives changes at the next `startCapture`.
@MainActor
@Observable
public final class CallAudioSwitch: AudioCapturing {
    @ObservationIgnored private let microphone: any AudioCapturing
    /// Who hears the room.
    @ObservationIgnored private var call: CallSound?
    /// Whose words are captioned: this call's, or those of the one before
    /// it that isn't finished yet.
    @ObservationIgnored private var captioned: CallSound?
    /// Where the room goes while captions capture in a call. The microphone
    /// can start over under it.
    @ObservationIgnored private var feed: Feed?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored public private(set) var roomSound: AsyncStream<[Float]>?
    /// Open for the caller alone.
    @ObservationIgnored private var holding = false
    @ObservationIgnored private var sessionEndsAfterCall = false
    /// Which start of the microphone counts: a late word that an earlier one
    /// was lost changes nothing.
    @ObservationIgnored private var start = UUID()
    @ObservationIgnored private var startingOver: Task<Void, Never>?
    @ObservationIgnored private var forgetting: Task<Void, Never>?
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void
    @ObservationIgnored private var preferredInput: String??

    @ObservationIgnored private var silence: AudioStallWatchdog
    @ObservationIgnored private var silentInput: String?
    @ObservationIgnored private(set) var silentRounds = 0
    /// Seconds of a call without any sound at all.
    static let longestWithoutSound = 3
    @ObservationIgnored private var soundArrived = false
    @ObservationIgnored private var secondsWithoutSound = 0
    @ObservationIgnored var onRoomSilent: (@MainActor () -> Void)?

    /// The microphone is running, in a call or not.
    public private(set) var isCapturing = false
    /// The opening of the microphone in which the newest piece of the room
    /// went out to the caller.
    private var openingHeard: Int?
    /// The caller hears the room right now. Over after a second in which
    /// nothing went out. Starts from nothing at every mute, unmute, call and
    /// start of the microphone.
    public var reachesCaller: Bool { openingHeard != nil && openingHeard == call?.opening }
    /// In a call the microphone has been delivering nothing, or nothing but
    /// zeros, for seconds: neither the sound alerts nor the caller hear the
    /// room. Over with the first real sound.
    public private(set) var roomIsSilent = false
    /// In a call, and the person hasn't allowed Ozen to hear the
    /// microphone. The room is silent then from the start.
    public private(set) var isNotAllowed = false

    /// The microphone gets the very callback, never a stand-in for the
    /// latest one: a late word that an old recording was lost must not
    /// reach the newer captions. In a call it isn't told: the switch starts
    /// the microphone over itself.
    @ObservationIgnored public var onCaptureLost: (@MainActor () -> Void)? {
        didSet { if !isForACall { microphone.onCaptureLost = onCaptureLost } }
    }

    private struct Feed {
        let heard: AsyncStream<[Float]>.Continuation
        let pace: CallPace?
        /// Whose sound goes through `pace`.
        let caller: CallSound?
    }

    public init(
        _ microphone: any AudioCapturing,
        silenceSeconds: Double = 8,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.microphone = microphone
        self.sleep = sleep
        silence = AudioStallWatchdog(silenceSeconds: silenceSeconds)
        onCaptureLost = microphone.onCaptureLost
    }

    public var isInCall: Bool { call != nil }
    private var isForACall: Bool { call != nil || captioned != nil }

    public func enter(_ call: CallSound) {
        self.call = call
        if captioned == nil { captioned = call }
        openingHeard = nil
        forgetSilence()
        isNotAllowed = !microphone.isAllowed
        if isNotAllowed {
            sayRoomIsSilent()
            Task { [microphone] in _ = await microphone.requestPermission() }
        }
        if !isCapturing { try? startMicrophone() }
    }

    /// The call and its captions are over.
    public func leave() {
        captioned = nil
        callerLeft()
        microphone.onCaptureLost = onCaptureLost
    }

    /// The captions of the call before are done.
    func captionsTurn(to next: CallSound) { captioned = next }

    /// The caller neither hears the room any more nor says anything.
    /// Captions still get the last they said, until `leave` or the next
    /// turn, and the microphone they have goes on for the sound alerts.
    func callerLeft() {
        call = nil
        isNotAllowed = false
        openingHeard = nil
        forgetSilence()
        startingOver?.cancel()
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

    public var isAllowed: Bool { microphone.isAllowed }

    /// In a call captions need no permission, and don't wait for one: a call
    /// answered on the lock screen can't even show the question. It is asked
    /// as the call begins, and what comes of it is noticed within a second.
    public func requestPermission() async -> AudioPermission {
        isForACall ? .granted : await microphone.requestPermission()
    }

    public func selectInput(uid: String) throws { try microphone.selectInput(uid: uid) }
    public func refreshInputs() { microphone.refreshInputs() }

    /// In a call a session that can't be set up is no error: captions hear
    /// the caller and need no microphone. It is tried again meanwhile.
    public func prepareSession(preferredInputUID: String?) async throws {
        preferredInput = preferredInputUID
        do {
            try await microphone.prepareSession(preferredInputUID: preferredInputUID)
        } catch {
            guard isForACall else { throw error }
            return
        }
        sessionEndsAfterCall = false
        if call != nil, !isCapturing { try? startMicrophone() }
    }

    public func endSession() {
        // Captions gave the session up; the caller still needs it.
        sessionEndsAfterCall = holding
        if !holding { microphone.endSession() }
    }

    public func startCapture() throws -> AsyncStream<[Float]> {
        guard let captioned else { return try startOutsideCall() }
        let pace = CallPace()
        roomSound = try startFeed(pace: pace, caller: captioned)
        // At the end of the call nothing more comes, and the recognizer has
        // to hear that: it closes a sentence at the silence after it, or at
        // the end of its sound.
        captioned.listen(hear: pace.callerSaid, finish: pace.finish)
        return pace.sound
    }

    /// For whoever wants the room and nothing else, call or no call: sound
    /// alerts on their own, and a voice being enrolled.
    public func startRoomCapture() throws -> AsyncStream<[Float]> {
        call == nil ? try startOutsideCall() : try startFeed(pace: nil, caller: nil)
    }

    public func stopCapture() {
        letGo()
        if call != nil { try? startMicrophone() }
    }

    private func startOutsideCall() throws -> AsyncStream<[Float]> {
        endTasks()
        let room = try microphone.startCapture()
        isCapturing = true
        return room
    }

    /// The room for the sound detector, while it also goes to the caller.
    /// With a `pace` it is for captions of the caller, which go on without
    /// a microphone: it is tried again as if it had been lost.
    private func startFeed(pace: CallPace?, caller: CallSound?) throws -> AsyncStream<[Float]> {
        if holding { letGo() } else { endTasks() }
        let (heard, sink) = AsyncStream<[Float]>.makeStream(bufferingPolicy: .bufferingNewest(AudioFanOut.defaultBufferLimit))
        feed = Feed(heard: sink, pace: pace, caller: caller)
        do {
            try startMicrophone()
        } catch {
            guard pace != nil else {
                endTasks()
                throw error
            }
            startOver(lost: true)
        }
        return heard
    }

    /// The microphone in a call, for the captions' feed or the caller alone.
    private func startMicrophone() throws {
        guard call != nil else { return }
        let mine = UUID()
        start = mine
        holding = feed == nil
        isCapturing = false
        openingHeard = nil
        microphone.onCaptureLost = { [weak self] in
            if let self, start == mine { startOver(lost: true) }
        }
        let room = try microphone.startTimedCapture()
        isCapturing = true
        tasks.append(Task { [weak self, feed] in
            for await chunk in room {
                feed?.heard.yield(chunk.samples)
                // To whoever is in the call by now: the microphone can go
                // on from one call into the next.
                let call = self?.call
                let opening = call?.opening
                let wentOut = call?.sendRoom(chunk) == true
                feed?.pace?.timePassed(chunk.samples.count)
                guard let self else { continue }
                let heard = wentOut ? opening : nil
                if openingHeard != heard { openingHeard = heard }
                if wentOut { self.forgetItInASecond() }
                checkForSilence(chunk.samples)
            }
        })
    }

    /// With the session set up anew, because one that never came up after the
    /// answer is a reason for no sound at all. If it fails, captions of the
    /// caller go on without a microphone, and the next round tries again.
    private func startOver(lost: Bool = false) {
        // Forbidden, it can't start: only the permission changes that.
        guard !isNotAllowed else { return }
        let call = call
        let input = preferredInput ?? microphone.selectedInputUID
        startingOver?.cancel()
        startingOver = Task { [weak self] in
            guard let self else { return }
            try? await microphone.prepareSession(preferredInputUID: input)
            guard !Task.isCancelled, let call, self.call === call, lost || roomIsSilent else { return }
            microphone.stopCapture()
            try? startMicrophone()
        }
    }

    private func letGo() {
        start = UUID()
        microphone.stopCapture()
        holding = false
        isCapturing = false
        openingHeard = nil
        endTasks()
    }

    private func endTasks() {
        feed?.caller?.stopListening()
        tasks.forEach { $0.cancel() }
        tasks = []
        feed?.heard.finish()
        if let pace = feed?.pace { feed?.caller?.keepAgain(pace.takeBack()) }
        feed = nil
        roomSound = nil
    }

    private func forgetItInASecond() {
        forgetting?.cancel()
        forgetting = Task { [weak self, sleep] in
            guard (try? await sleep(.seconds(1))) != nil, !Task.isCancelled else { return }
            self?.openingHeard = nil
        }
    }

    private func checkForSilence(_ samples: [Float]) {
        guard call != nil else { return }
        soundArrived = true
        silence.heard(samples, systemInterrupted: microphone.isRecoveringSession)
        // Only real sound ends a silent room. The count starting over, as
        // it does while the system brings the microphone back, is none.
        guard !samples.contains(where: { $0 != 0 }) else {
            forgetSilence()
            return
        }
        // Another microphone starts its own count.
        if silentInput != microphone.inputInUse {
            silentInput = microphone.inputInUse
            silence.resetSilence()
        }
        guard silence.isSilent else { return }
        silence.resetSilence()
        roomStaysSilent()
    }

    /// For `CallCaptions`, once a second during a call.
    func secondPassed() {
        guard call != nil else { return }
        if isNotAllowed, microphone.isAllowed {
            isNotAllowed = false
            startOver(lost: true)
        }
        if !soundArrived { feed?.pace?.secondWithoutMicrophone() }
        secondsWithoutSound = soundArrived ? 0 : secondsWithoutSound + 1
        soundArrived = false
        // While the system still brings the microphone up, nothing is wrong
        // yet; the seconds count all the same, so that a microphone it gave
        // up on is said at once.
        guard secondsWithoutSound >= Self.longestWithoutSound, !microphone.isRecoveringSession else { return }
        secondsWithoutSound = 0
        roomStaysSilent()
    }

    private func roomStaysSilent() {
        silentRounds += 1
        sayRoomIsSilent()
        // The system's own recovery is under way.
        guard !microphone.isRecoveringSession else { return }
        // At once, then less and less often, but for as long as the call.
        if silentRounds & (silentRounds - 1) == 0 || silentRounds % 8 == 0 { startOver() }
    }

    private func sayRoomIsSilent() {
        guard !roomIsSilent else { return }
        roomIsSilent = true
        onRoomSilent?()
    }

    private func forgetSilence() {
        silence.resetSilence()
        silentRounds = 0
        secondsWithoutSound = 0
        if roomIsSilent { roomIsSilent = false }
    }
}

/// The caller's sound on its way to the captions, kept running at the pace of
/// the microphone. A page sends nothing while its connection stutters; the
/// speech engines finish a line at the silence after it, so without this what
/// the caller said before would stay a guess until they go on.
///
/// Captions take it piece by piece, and whatever they haven't taken when they
/// stop can be had back. They start over in the middle of a call when a
/// recognizer is lost, and a word that was on its way then must not be lost
/// with it.
private final class CallPace: @unchecked Sendable {
    /// How late the caller's sound may be before silence takes its place.
    static let grace = 4_800

    private let lock = NSLock()
    private var waiting: [(samples: [Float], isCallers: Bool)] = []
    private var taken = 0
    private var reader: CheckedContinuation<[Float]?, Never>?
    private var ended = false
    private var quiet = 0
    private var hasSaidMore = false

    /// For one reader.
    var sound: AsyncStream<[Float]> { AsyncStream { await self.next() } }

    @Sendable func callerSaid(_ samples: [Float]) {
        lock.withLock {
            quiet = 0
            hasSaidMore = true
            put(samples, isCallers: true)
        }
    }

    /// Nothing more comes after what is waiting.
    @Sendable func finish() {
        let reader = lock.withLock {
            ended = true
            defer { self.reader = nil }
            return self.reader
        }
        reader?.resume(returning: nil)
    }

    /// Ends it, and gives back what the caller said that nobody took.
    func takeBack() -> [[Float]] {
        finish()
        return lock.withLock {
            defer {
                waiting = []
                taken = 0
            }
            return waiting[taken...].filter(\.isCallers).map(\.samples)
        }
    }

    func timePassed(_ samples: Int) {
        lock.withLock {
            quiet += samples
            if quiet > Self.grace { put([Float](repeating: 0, count: samples), isCallers: false) }
        }
    }

    /// Once a second while the microphone, which counts the time otherwise,
    /// delivers nothing. A second in which the caller spoke is no silence.
    func secondWithoutMicrophone() {
        lock.withLock {
            if !hasSaidMore { put([Float](repeating: 0, count: 16_000), isCallers: false) }
            hasSaidMore = false
        }
    }

    private func put(_ samples: [Float], isCallers: Bool) {
        guard !ended else { return }
        if let reader {
            self.reader = nil
            reader.resume(returning: samples)
            return
        }
        waiting.append((samples, isCallers))
        if waiting.count - taken > AudioFanOut.defaultBufferLimit { taken += 1 }
    }

    private func next() async -> [Float]? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { reader in
                let answer: [Float]?? = lock.withLock {
                    if taken < waiting.count {
                        defer {
                            taken += 1
                            if taken == waiting.count || taken > 1_000 {
                                waiting.removeFirst(taken)
                                taken = 0
                            }
                        }
                        return waiting[taken].samples
                    }
                    if ended || Task.isCancelled { return .some(nil) }
                    self.reader = reader
                    return nil
                }
                if let answer { reader.resume(returning: answer) }
            }
        } onCancel: {
            let reader = lock.withLock {
                defer { self.reader = nil }
                return self.reader
            }
            reader?.resume(returning: nil)
        }
    }
}
