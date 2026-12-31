import Foundation
import Observation

/// Where the line connects, read again at each try.
public struct CallComputer: Sendable, Equatable {
    public var address: String
    public var certificatePin: String?
    public var pairingCode: String
    /// Shown to callers; empty shows none.
    public var shownName: String

    public init(address: String, certificatePin: String? = nil, pairingCode: String, shownName: String = "") {
        self.address = address
        self.certificatePin = certificatePin
        self.pairingCode = pairingCode
        self.shownName = shownName
    }
}

/// One connection to the home computer for calls, separate from the
/// captions' own, held for as long as calls are on (`CallLineMachine` has
/// the rules of a call, this has the connection, the clock and the sound).
/// It needs nothing else of the app, so an app that a push woke from closed
/// can make it first and answer through it.
///
/// A lost connection is tried again by itself after `waits`, longer each
/// time, so a computer that is off all night costs a phone little.
@MainActor
@Observable
public final class HomeCallLine: CallLine {
    static let waits: [Double] = [1, 2, 5, 10, 20, 40, 60]
    static let helloSeconds = 10.0
    static let pingSeconds = 20.0
    static let pingSecondsInCall = 5.0
    static let pongSeconds = 8.0
    /// For a line that seems to be up when the app comes back.
    static let proofSeconds = 2.0
    static let goodbyeSeconds = 1.0

    public private(set) var state: CallLineState = .off
    public private(set) var link: URL?
    public private(set) var needsAwayAddress = false
    public private(set) var reach: CallReach?
    public private(set) var phase: CallPhase = .idle
    public private(set) var isQuiet = false
    public private(set) var endsSoon = false
    public var isMuted = false {
        didSet { openMicrophone() }
    }
    @ObservationIgnored public private(set) var sound: CallSound?
    @ObservationIgnored public var onPhaseChange: (@MainActor (CallPhase) -> Void)?
    @ObservationIgnored public var mayRing: @MainActor (IncomingCall) -> Bool = { _ in true }

    @ObservationIgnored private let connector: any HomeServerConnecting
    @ObservationIgnored private let computer: @MainActor () async -> CallComputer?
    @ObservationIgnored private let client: String
    @ObservationIgnored private let now: @Sendable () -> TimeInterval
    @ObservationIgnored private let sleep: @Sendable (Duration) async throws -> Void

    @ObservationIgnored private var machine = CallLineMachine()
    @ObservationIgnored private var news: [CallPhase] = []
    @ObservationIgnored private var tellingNews = false
    /// Which opening of the line everything below belongs to: what an
    /// earlier one still has under way changes nothing any more.
    @ObservationIgnored private var run = UUID()
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var nap: Task<Void, Never>?
    @ObservationIgnored private var clock: Task<Void, Never>?
    @ObservationIgnored private var connection: Connection?
    @ObservationIgnored private var connectedTo: CallComputer?
    @ObservationIgnored private var reconnectAfterCall = false
    /// The settings name another computer or code than this connection's,
    /// which stays for the call going on. What it still says about its link
    /// and its calls isn't about the one in the settings.
    @ObservationIgnored private var isOutdated = false
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var device: (pushToken: String?, sandbox: Bool)?
    /// A computer was given the address this phone is woken at.
    @ObservationIgnored public var onComputerKnows: (@MainActor (CallComputer, _ pushToken: String, _ sandbox: Bool) -> Void)?

    private struct Connection {
        let socket: any HomeServerSocket
        let outbox = CallOutbox()
        let incoming = CallIncoming()
    }

    /// `computer` gives the saved address, certificate pin and pairing code,
    /// or nil when none is set up. `client` names the app build for the
    /// computer's log, as for captions. A test passes its own `now` (seconds
    /// since 1970) and `sleep`.
    public init(
        connector: any HomeServerConnecting,
        client: String = "",
        now: @escaping @Sendable () -> TimeInterval = { Date().timeIntervalSince1970 },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        computer: @escaping @MainActor () async -> CallComputer?
    ) {
        self.connector = connector
        self.client = client
        self.now = now
        self.sleep = sleep
        self.computer = computer
    }

    // MARK: - The line

    public func open() {
        switch state {
        case .off:
            state = .connecting
            start()
        // Shown until a try works: the words about what is wrong would
        // otherwise blink at every change of the settings.
        case .needsAttention:
            start()
        case .unreachable:
            failures = 0
            nap?.cancel()
        case .connecting, .ready:
            let run = run
            if let connection { prove(connection, run: run) }
            Task { [weak self] in
                guard let self else { return }
                let wanted = await computer()
                guard self.run == run, let connectedTo else { return }
                isOutdated = wanted?.address != connectedTo.address || wanted?.pairingCode != connectedTo.pairingCode
                guard wanted != connectedTo else { return }
                // What another computer said about its link and its calls is
                // gone now, not once this one answers: a computer from
                // before `call_status` never says anything about them.
                if isOutdated { dropLink() }
                if phase.isBusy { reconnectAfterCall = true } else { start() }
            }
        }
    }

    public func open(for call: IncomingCall) {
        let rings = mayRing(call)
        change { $0.announced(call, mayRing: rings); return [] }
        open()
    }

    public func registerDevice(pushToken: String?, sandbox: Bool) {
        device = (pushToken, sandbox)
        tellDevice()
    }

    private func tellDevice() {
        guard let device, let connection else { return }
        connection.outbox.put(CallMessage.device(pushToken: device.pushToken, sandbox: device.sandbox))
        if let token = device.pushToken, let connectedTo { onComputerKnows?(connectedTo, token, device.sandbox) }
    }

    /// The app is back, or a push came for a call the computer hasn't
    /// mentioned here: the system may have cut the connection while the app
    /// slept, and nothing says so. Not simply connected again, because if
    /// this one is alive the computer would take its end for the end of the
    /// ring.
    private func prove(_ connection: Connection, run: UUID) {
        Task { [weak self, sleep] in
            let answered = CallIncoming()
            let ping = Task { [weak self] in
                guard (try? await connection.socket.ping()) != nil, let self, self.run == run else { return }
                answered.markArrived()
                self.change { $0.lineUp(); return [] }
            }
            guard (try? await sleep(.seconds(Self.proofSeconds))) != nil else { return }
            ping.cancel()
            if !answered.takeArrived() { await connection.socket.close() }
        }
    }

    public func close() {
        guard state != .off else { return }
        change { $0.decline() + $0.hangUp() }
        letGo()
        clock?.cancel()
        clock = nil
        state = .off
        dropLink()
    }

    public func makeNewLink() {
        connection?.outbox.put(CallMessage.newLink)
    }

    private func start() {
        letGo()
        failures = 0
        let run = run
        running = Task { [weak self] in
            while let self, self.run == run, !Task.isCancelled {
                let problem = await self.connect(run: run)
                guard self.run == run, !Task.isCancelled else { return }
                self.change { $0.lineLost(forGood: problem != nil); return [] }
                self.dropLink()
                if let problem {
                    self.state = .needsAttention(problem)
                    return
                }
                self.state = .unreachable
                // Someone is waiting for this phone: no long waits then.
                let wait = Self.waits[self.machine.expected ? 0 : min(self.failures, Self.waits.count - 1)]
                self.failures += 1
                let nap = Task { [sleep = self.sleep] in try? await sleep(.seconds(wait)); return }
                self.nap = nap
                await withTaskCancellationHandler { await nap.value } onCancel: { nap.cancel() }
                self.nap = nil
            }
        }
    }

    /// Ends the connection there is, after what still waits to be said: a
    /// computer that never hears `hang_up` tells the caller the line broke.
    private func letGo() {
        run = UUID()
        reconnectAfterCall = false
        connectedTo = nil
        nap?.cancel()
        let ended = running
        running = nil
        guard let last = connection else {
            ended?.cancel()
            return
        }
        connection = nil
        last.outbox.finish()
        Task { [sleep] in
            try? await sleep(.seconds(Self.goodbyeSeconds))
            await last.socket.close()
            ended?.cancel()
        }
    }

    private func dropLink() {
        link = nil
        needsAwayAddress = false
        reach = nil
    }

    private func use(path: String, of computer: CallComputer) {
        link = CallLink.url(address: computer.address, pin: computer.certificatePin, path: path)
        needsAwayAddress = link == nil
    }

    // MARK: - One connection

    /// Connects and stays until the connection is gone. What it returns
    /// keeps the line from being tried again.
    private func connect(run: UUID) async -> CallLineProblem? {
        let computer = await computer()
        guard self.run == run else { return nil }
        guard let computer, !computer.pairingCode.isEmpty, let url = HomeServer.url(from: computer.address) else { return .notSetUp }
        connectedTo = computer
        isOutdated = false
        let socket: any HomeServerSocket
        do {
            socket = try await connector.open(url, pinnedTo: computer.certificatePin)
        } catch {
            return error is CertificateMismatch ? .refused : nil
        }
        // A socket's receive doesn't notice that its task was cancelled.
        return await withTaskCancellationHandler {
            let problem = await carry(Connection(socket: socket), computer: computer, run: run)
            await socket.close()
            return problem
        } onCancel: {
            Task { await socket.close() }
        }
    }

    private func carry(_ connection: Connection, computer: CallComputer, run: UUID) async -> CallLineProblem? {
        let socket = connection.socket
        let tooLate = Task { [sleep] in
            guard (try? await sleep(.seconds(Self.helloSeconds))) != nil else { return }
            await socket.close()
        }
        defer { tooLate.cancel() }
        let answer: CallMessage?
        do {
            try await socket.send(text: CallMessage.hello(token: computer.pairingCode, client: client, name: computer.shownName))
            answer = CallMessage(json: try await socket.receive())
        } catch {
            return error is CertificateMismatch ? .refused : nil
        }
        tooLate.cancel()
        guard self.run == run else { return nil }
        switch answer {
        case .ready(let path?): use(path: path, of: computer)
        case .ready(nil): return .needsUpdate
        case .refused(let code) where code == "unauthorized": return .refused
        default: return nil
        }
        self.connection = connection
        state = .ready
        tellDevice()
        change { $0.lineUp(); return [] }
        let sending = Task { await connection.outbox.send(through: socket) }
        let heart = Task { [weak self] in await self?.watch(socket, run: run) }
        defer {
            sending.cancel()
            heart.cancel()
            if self.run == run { self.connection = nil }
        }
        await Self.read(socket, into: connection.incoming) { [weak self] message in
            guard let self, self.run == run else { return }
            if case .link(let path) = message, !self.isOutdated { self.use(path: path, of: computer) }
            if case .reach(let reach) = message, !self.isOutdated { self.reach = reach }
            var rings = true
            if case .ringing(let call) = message { rings = self.mayRing(call) }
            self.change { $0.received(message, mayRing: rings, at: self.now()) }
        }
        return nil
    }

    /// Off the main thread, so a busy screen never holds up the caller's
    /// sound. A frame is read only once the message before it has been
    /// acted on: sound can't slip into the call before or after its own.
    private nonisolated static func read(_ socket: any HomeServerSocket, into incoming: CallIncoming, message: @MainActor (CallMessage) -> Void) async {
        while let frame = try? await socket.receiveFrame() {
            switch frame {
            case .data(let data):
                if let samples = CallPCM.samples(data) { incoming.hear(samples) }
            case .text(let text):
                if let said = CallMessage(json: text) { await message(said) }
            }
        }
    }

    /// A connection that died without a word (Wi-Fi gone, the computer
    /// asleep) sends no error. An unanswered ping is how it shows, and
    /// closing the socket is how the reader above hears of it.
    private func watch(_ socket: any HomeServerSocket, run: UUID) async {
        while self.run == run, !Task.isCancelled {
            guard (try? await sleep(.seconds(phase.isBusy ? Self.pingSecondsInCall : Self.pingSeconds))) != nil else { return }
            let answered = CallIncoming()
            let ping = Task { if (try? await socket.ping()) != nil { answered.markArrived() } }
            guard (try? await sleep(.seconds(Self.pongSeconds))) != nil else { return }
            ping.cancel()
            guard answered.takeArrived() else {
                await socket.close()
                return
            }
            failures = 0
        }
    }

    // MARK: - The call

    public func answer() { change { $0.answer() } }
    public func decline() { change { $0.decline() } }
    public func hangUp() { change { $0.hangUp() } }
    public func clearEnded() { change { $0.clearEnded(); return [] } }

    public func say(_ text: String, to call: IncomingCall.ID) {
        guard isConnected(to: call) else { return }
        CallMessage.say(call, text).forEach { connection?.outbox.put($0) }
    }

    public func heard(_ text: String, of call: IncomingCall.ID) {
        guard isConnected(to: call) else { return }
        connection?.outbox.put(CallMessage.heard(call, text))
    }

    private func change(_ step: (inout CallLineMachine) -> [String]) {
        let answers = step(&machine)
        // The microphone closes before anything else hears of the change.
        if !machine.phase.isConnected { endSound() }
        answers.forEach { connection?.outbox.put($0) }
        if isQuiet != machine.isQuiet { isQuiet = machine.isQuiet }
        if endsSoon != machine.endsSoon { endsSoon = machine.endsSoon }
        news += machine.takeChanges()
        // A listener that answers one change with another, such as putting an
        // ended call away, must not hear of the two in the wrong order.
        guard !tellingNews else { return }
        tellingNews = true
        while !news.isEmpty {
            phase = news.removeFirst()
            // Not as the sound starts: a mute from before the connection,
            // which the iPhone's call screen offers, has to stay.
            if !phase.isBusy, isMuted { isMuted = false }
            if phase.isConnected, machine.phase == phase { startSound() }
            onPhaseChange?(phase)
        }
        tellingNews = false
        if machine.phase.isBusy {
            runClock()
        } else {
            clock?.cancel()
            clock = nil
            if reconnectAfterCall { start() }
        }
    }

    private func runClock() {
        guard clock == nil else { return }
        clock = Task { [weak self, sleep] in
            while !Task.isCancelled {
                guard (try? await sleep(.seconds(1))) != nil, let self, !Task.isCancelled else { return }
                self.change { machine in
                    if self.connection?.incoming.takeArrived() == true { machine.soundArrived() }
                    return machine.secondPassed()
                }
                // Closing is how the reader hears of it, and connects again.
                if self.machine.takeLineDied(), let socket = self.connection?.socket { Task { await socket.close() } }
            }
        }
    }

    private func startSound() {
        guard let connection else { return }
        let outbox = connection.outbox
        let sound = CallSound(toCaller: { outbox.put(sound: $0) }, goesOut: { outbox.soundGoesOut })
        self.sound = sound
        connection.incoming.begin(sound)
        openMicrophone()
    }

    private func endSound() {
        guard let ended = sound else { return }
        ended.sendsRoom = false
        ended.finish()
        connection?.incoming.begin(nil)
        connection?.outbox.dropSound()
        sound = nil
    }

    private func openMicrophone() {
        sound?.sendsRoom = sendsMicrophone
        if !sendsMicrophone { connection?.outbox.dropSound() }
    }
}

/// Where the caller's sound goes, for the reader that isn't on the main
/// thread. Outside a call it goes nowhere.
private final class CallIncoming: @unchecked Sendable {
    private let lock = NSLock()
    private var sound: CallSound?
    private var arrived = false

    func begin(_ sound: CallSound?) {
        lock.withLock {
            self.sound = sound
            arrived = false
        }
    }

    func hear(_ samples: [Float]) {
        lock.withLock {
            arrived = sound != nil
            return sound
        }?.hear(samples)
    }

    func markArrived() { lock.withLock { arrived = true } }

    func takeArrived() -> Bool {
        lock.withLock {
            defer { arrived = false }
            return arrived
        }
    }
}

/// What waits to go to the computer. Text always goes, and first. Of the
/// microphone's sound at most `mostSound` waits and the oldest is dropped:
/// on a slow connection the caller hears a gap, not a growing delay.
final class CallOutbox: @unchecked Sendable {
    /// One second.
    static let mostSound = 16_000

    enum Item: Sendable, Equatable {
        case text(String)
        case sound(Data)
    }

    private let lock = NSLock()
    private let changes: AsyncStream<Void>
    private let changed: AsyncStream<Void>.Continuation
    private var texts: [String] = []
    private var sounds: [Data] = []
    private var short: [Float] = []
    /// Another one each time the microphone closes.
    private var opening = 0
    private var openingInHand = 0
    private var openingTaken: Int?

    /// The connection has taken a frame of what the microphone heard since
    /// it was last opened, and isn't stuck. What only waits here, or isn't
    /// enough for a frame yet, reaches nobody.
    var soundGoesOut: Bool { lock.withLock { openingTaken == opening } }

    init() {
        (changes, changed) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    func put(_ text: String) {
        lock.withLock { texts.append(text) }
        changed.yield()
    }

    func put(sound samples: [Float]) {
        lock.withLock {
            short += samples
            sounds += CallPCM.frames(from: &short)
            var waiting = sounds.reduce(0) { $0 + $1.count / 2 }
            while waiting > Self.mostSound {
                waiting -= sounds.removeFirst().count / 2
                openingTaken = nil
            }
        }
        changed.yield()
    }

    func dropSound() {
        lock.withLock {
            sounds = []
            short = []
            opening += 1
        }
    }

    /// Nothing more comes: what text there is still goes, and then the
    /// connection closes.
    func finish() {
        dropSound()
        changed.finish()
    }

    func next() -> Item? {
        lock.withLock {
            if !texts.isEmpty { return .text(texts.removeFirst()) }
            openingInHand = opening
            return sounds.isEmpty ? nil : .sound(sounds.removeFirst())
        }
    }

    func send(through socket: any HomeServerSocket) async {
        do {
            for await _ in changes { try await sendAll(through: socket) }
            try await sendAll(through: socket)
        } catch {}
        await socket.close()
    }

    private func sendAll(through socket: any HomeServerSocket) async throws {
        while !Task.isCancelled, let item = next() {
            switch item {
            case .text(let text): try await socket.send(text: text)
            case .sound(let data):
                try await socket.send(data: data)
                lock.withLock { openingTaken = openingInHand }
            }
        }
    }
}
