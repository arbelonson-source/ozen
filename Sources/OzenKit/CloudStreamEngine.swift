import Foundation

public typealias SonioxEngine = CloudStreamEngine<SonioxSpeech>

/// Live captions from a service that streams (see `CloudStreamService`)
/// over one connection for the whole conversation, where the other cloud
/// services get a request per sentence: words come back while they are
/// said, and the service marks where each line ends and whose voice it is.
///
/// A key the service turns down, or no credit, ends the stream with that
/// reason, which only a person can fix. A connection that drops, or stops
/// answering pings, ends it as no internet, which `CloudCover` answers by
/// carrying on with the phone's own model. So does a connection that
/// never finishes opening within `handshakeSeconds`. So does, from a
/// service that confirms the audio it takes in, one that answers its
/// pings but has left `stallSeconds` of audio unconfirmed: a service
/// stuck that way left the screen empty for as long as people talked.
/// Either way the line on screen is marked cut, as the other engines
/// mark theirs.
public actor CloudStreamEngine<Service: CloudStreamService>: TranscriptionEngine {
    public nonisolated let kind: TranscriptionEngineKind = .cloud
    public nonisolated let provider = Service.provider
    public nonisolated let model = Service.model

    private let http: any CloudHTTP
    private let connector: any CloudSocketConnecting
    private let apiKey: @Sendable () -> String?
    private let pingSeconds: Double
    private let pongSeconds: Double
    private let approvalSeconds: Double
    private let handshakeSeconds: Double
    private let openingTimer: OpeningTimer
    private let stallSeconds: Double
    private let stallClock: StallClock
    private var vocabulary: [String] = []
    /// The key the last check approved, trusted for `approvalSeconds`
    /// after the check or the last reply, as `CloudSpeechEngine` trusts
    /// its own: the checks for whether the cloud is back use this engine.
    private var approvedKey: String?
    private var approvedAt: ContinuousClock.Instant?
    private var approvalGeneration = 0

    /// Starts the opening's one clock now and returns the wait for its end.
    public typealias OpeningTimer = @Sendable (_ seconds: Double) -> @Sendable () async throws -> Void

    public static var defaultStallSeconds: Double { 12 }

    public static var realOpeningTimer: OpeningTimer {
        { seconds in
            let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
            return { try await Task.sleep(until: deadline, clock: .continuous) }
        }
    }

    public init(
        http: any CloudHTTP = URLSessionCloudHTTP(),
        connector: any CloudSocketConnecting,
        pingSeconds: Double = 5,
        pongSeconds: Double = 8,
        approvalSeconds: Double = CloudSpeechEngine.defaultApprovalSeconds,
        handshakeSeconds: Double = 10,
        openingTimer: @escaping OpeningTimer = CloudStreamEngine.realOpeningTimer,
        stallSeconds: Double = CloudStreamEngine.defaultStallSeconds,
        stallClock: StallClock = .real,
        apiKey: @escaping @Sendable () -> String?
    ) {
        self.http = http
        self.connector = connector
        self.pingSeconds = pingSeconds
        self.pongSeconds = pongSeconds
        self.approvalSeconds = approvalSeconds
        self.handshakeSeconds = handshakeSeconds
        self.openingTimer = openingTimer
        self.stallSeconds = stallSeconds
        self.stallClock = stallClock
        self.apiKey = apiKey
    }

    /// The service takes the names list with the settings that open the
    /// connection, so a change made while captions run is used from the
    /// next start.
    public func setVocabulary(_ terms: [String]) async {
        vocabulary = terms
    }

    private var connectionReport: (@Sendable () -> Void)?

    public nonisolated var reportsConnection: Bool { true }

    public func setConnectionReport(_ report: (@Sendable () -> Void)?) async {
        connectionReport = report
    }

    public func forgetApproval() async {
        invalidateApproval()
    }

    private func invalidateApproval() {
        approvalGeneration += 1
        approvedKey = nil
        approvedAt = nil
    }

    public func prepare(
        languageCode: String,
        progress: @escaping @Sendable (EnginePreparationProgress) -> Void
    ) async -> EngineAvailability {
        progress(EnginePreparationProgress(stage: .checkingSupport))
        guard Service.provider.covers(languageCode: languageCode) else {
            return .unavailable(EngineUnavailability(kind: .cloudLanguageNotCovered, detail: "the cloud service does not know this language"))
        }
        guard let key = currentKey() else {
            return .unavailable(CloudSpeechError.keyMissing.unavailability)
        }
        if approvedKey == key, let approvedAt, ContinuousClock.now - approvedAt < .seconds(approvalSeconds) {
            return .available
        }
        let generation = approvalGeneration
        let response: CloudHTTPResponse
        do {
            response = try await http.send(Service.keyCheckRequest(apiKey: key))
        } catch {
            return .unavailable(CloudSpeechError.classifying(error).unavailability)
        }
        guard (200..<300).contains(response.status) else {
            return .unavailable(Service.failure(from: response).unavailability)
        }
        guard !Task.isCancelled, generation == approvalGeneration else {
            return .unavailable(CloudSpeechError.offline.unavailability)
        }
        approvedKey = key
        approvedAt = .now
        return .available
    }

    public nonisolated func stream(
        languageCode: String,
        audio: AsyncStream<[Float]>
    ) -> AsyncThrowingStream<TranscriptToken, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.run(languageCode: CloudProvider.plainCode(languageCode), audio: audio, continuation: continuation)
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func currentKey() -> String? {
        guard let key = apiKey()?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return nil }
        return key
    }

    private func run(
        languageCode: String,
        audio: AsyncStream<[Float]>,
        continuation: AsyncThrowingStream<TranscriptToken, Error>.Continuation
    ) async throws {
        guard let key = currentKey() else { throw CloudSpeechError.keyMissing }
        let socket: any HomeServerSocket
        do {
            socket = try await connector.open(Service.address(languageCode: languageCode, vocabulary: vocabulary), headers: Service.headers(apiKey: key))
        } catch {
            throw CloudSpeechError.classifying(error)
        }
        let liveness = RunLiveness()
        let stall = RunStall(startedAt: stallClock.now())
        let settings = Service.config(languageCode: languageCode, vocabulary: vocabulary)
        // One time for the whole opening, the settings going out and the
        // service's reply that it has started together: a network that
        // takes the connection and then sends nothing back held the
        // settings until the system gave up a minute later, with nothing
        // on screen to say why. The state is this run's own, so a frame
        // from an earlier stream's connection cannot end the watch.
        let opening = RunOpening(settingsPending: !settings.isEmpty, startPending: Service.waitsForStart)
        let untilDeadline = openingTimer(handshakeSeconds)
        let openingWatch = Task {
            guard !opening.isOpen else { return }
            do { try await untilDeadline() } catch {
                if Task.isCancelled { return }
            }
            if !opening.isOpen { await socket.close() }
        }
        defer { openingWatch.cancel() }
        if !settings.isEmpty {
            do {
                try await socket.send(text: settings)
                opening.noteSettingsTaken()
            } catch {
                await socket.close()
                throw failure(after: error)
            }
        }
        let connected = connectionReport
        let (started, start) = AsyncStream<Void>.makeStream()
        var handshake: Task<Void, Never>?
        if !Service.waitsForStart {
            start.finish()
            if let connected {
                handshake = Task {
                    guard (try? await socket.ping()) != nil, !Task.isCancelled else { return }
                    connected()
                }
            }
        }
        defer { handshake?.cancel() }
        let sender = Task {
            for await _ in started { break }
            if Task.isCancelled { return }
            var chunks = 0
            // The microphone hands over about 43 ms at a time; AssemblyAI
            // closes a session over a piece shorter than 50 ms or longer
            // than a second (3007), so the audio goes in pieces between.
            var pieces = CloudAudioFrames()
            var captured = 0
            for await chunk in audio {
                if Task.isCancelled { return }
                captured += chunk.count
                let ready = pieces.add(chunk)
                if ready.isEmpty, await !self.maySend(socket, stall, piece: nil, captured: captured) { return }
                for piece in ready {
                    if await !self.maySend(socket, stall, piece: piece.count, captured: captured) { return }
                    try? await socket.send(data: HomeServer.pcm16(piece))
                    chunks += 1
                    if Task.isCancelled { return }
                }
            }
            // A stream that was stopped never ended its audio, and its
            // engine may already be running the next one.
            if Task.isCancelled { return }
            if let last = pieces.finish() {
                if await !self.maySend(socket, stall, piece: last.count, captured: captured) { return }
                try? await socket.send(data: HomeServer.pcm16(last))
                chunks += 1
            }
            // Marked before it is sent: the service may close the
            // connection as soon as it has answered the last words.
            liveness.markEndSent()
            try? await socket.send(text: Service.endMessage(chunksSent: chunks))
            var waited = 0
            while !Task.isCancelled, stall.hasUnconfirmed {
                if await !self.maySend(socket, stall, piece: nil, captured: captured + waited) { return }
                try? await self.stallClock.pause(Self.pollSeconds)
                waited += Self.pollSamples
            }
        }
        let heartbeat = Task {
            var nextCheck = Duration.seconds(self.pingSeconds)
            while !Task.isCancelled {
                try? await Task.sleep(for: nextCheck)
                if Task.isCancelled { return }
                nextCheck = .seconds(self.pingSeconds)
                switch liveness.heartbeatStep(pongSeconds: self.pongSeconds) {
                case .wait(let overdueIn):
                    nextCheck = min(nextCheck, overdueIn)
                case .lost:
                    await socket.close()
                    return
                case .ping:
                    Task {
                        guard (try? await socket.ping()) != nil else { return }
                        liveness.notePong()
                    }
                }
            }
        }
        defer {
            sender.cancel()
            heartbeat.cancel()
        }
        // A socket's receive doesn't notice cancellation: stopping
        // captions closes the connection, which ends it.
        try await withTaskCancellationHandler {
            try await receive(from: socket, key: key, languageCode: languageCode, opening: opening, liveness: liveness, stall: stall, start: start, connected: connected, continuation: continuation)
        } onCancel: {
            Task { await socket.close() }
        }
    }

    private func receive(
        from socket: any HomeServerSocket,
        key: String,
        languageCode: String,
        opening: RunOpening,
        liveness: RunLiveness,
        stall: RunStall,
        start: AsyncStream<Void>.Continuation,
        connected: (@Sendable () -> Void)?,
        continuation: AsyncThrowingStream<TranscriptToken, Error>.Continuation
    ) async throws {
        var lines = CloudStreamLines(spaced: CloudStreamLines.spaced(languageCode))
        while true {
            let frame: String
            do {
                frame = try await socket.receive()
            } catch {
                await socket.close()
                // Stopping captions leaves the lines as they are.
                if Task.isCancelled { throw CancellationError() }
                if stall.stalled {
                    if let cut = lines.cutOff(at: Date().timeIntervalSince1970) {
                        continuation.yield(cut)
                    }
                    invalidateApproval()
                    throw CloudSpeechError.timedOut
                }
                // Closed by the service, or no line open. A connection that
                // breaks before the last answer lost it.
                if liveness.endedCleanly, (error as? SocketClosed)?.code == 1_000 || !lines.isOpen {
                    lines.finish(at: Date().timeIntervalSince1970).forEach { continuation.yield($0) }
                    return
                }
                if let cut = lines.cutOff(at: Date().timeIntervalSince1970) {
                    continuation.yield(cut)
                }
                // Asked again for real next time: the pipeline checks
                // whether the cloud is back.
                invalidateApproval()
                throw failure(after: error)
            }
            // A connection of a stream that was stopped can still hand over
            // a frame it had already received.
            if Task.isCancelled {
                await socket.close()
                throw CancellationError()
            }
            stall.noteFrame(at: stallClock.now())
            if Service.confirmsAudio, let taken = Service.audioTaken(from: frame) {
                stall.confirm(taken)
                continue
            }
            guard let reply = Service.reply(from: frame, languageCode: languageCode) else { continue }
            if approvedKey == key { approvedAt = .now }
            let now = Date().timeIntervalSince1970
            switch reply {
            case .started:
                opening.noteStarted()
                start.finish()
                if Service.waitsForStart { connected?() }
            case .failure(let error):
                if let cut = lines.cutOff(at: now) {
                    continuation.yield(cut)
                }
                if error.needsPerson || error == .secureLinkFailed { invalidateApproval() }
                await socket.close()
                throw error
            case .tokens(let tokens, let finished):
                lines.take(tokens, at: now).forEach { continuation.yield($0) }
                if finished {
                    lines.finish(at: now).forEach { continuation.yield($0) }
                    await socket.close()
                    return
                }
            }
        }
    }

    private static var pollSeconds: Double { 0.1 }
    private static var pollSamples: Int { Int(pollSeconds * Double(CloudSpeechEngine.sampleRate)) }
    private static var quietSeconds: Double { 2 }
    private static var handoverSeconds: Double { 5 }

    /// False closes the connection: the oldest audio the service has not
    /// confirmed was captured `stallSeconds` ago and it has also sent no
    /// frame of any kind for `quietSeconds`, or has waited so long that
    /// it would no longer fit in what the phone's model is given again
    /// less the handover, however many frames it sends. Age is counted
    /// in capture time, as the phone's model replay is, not in the audio
    /// forwarded, which the silence gate thins out. A service that
    /// confirms nothing says nothing through music or a quiet room
    /// alike, so its silence is never taken for a stall.
    nonisolated private func maySend(_ socket: any HomeServerSocket, _ stall: RunStall, piece: Int?, captured capturedBefore: Int) async -> Bool {
        guard Service.confirmsAudio else { return true }
        let rate = Double(CloudSpeechEngine.sampleRate)
        var waited = 0
        while true {
            let verdict = stall.verdict(
                piece: piece != nil,
                pieceCaptured: capturedBefore,
                captured: capturedBefore + waited,
                stallSamples: Int(stallSeconds * rate),
                replaySamples: Int((CaptionPipeline.replayMaxSeconds - Self.handoverSeconds) * rate),
                quietSeconds: Self.quietSeconds,
                now: stallClock.now()
            )
            switch verdict {
            case .send:
                return true
            case .stop:
                await socket.close()
                return false
            case .wait:
                do { try await stallClock.pause(Self.pollSeconds) } catch { return false }
                waited += Self.pollSamples
            }
        }
    }

    /// What a connection that failed means: the service's own reason when
    /// it refused to open it or closed it with a code, else no internet.
    private func failure(after error: any Error) -> CloudSpeechError {
        if let refused = error as? SocketRefused {
            return Service.failure(from: CloudHTTPResponse(status: refused.status, body: Data()))
        }
        if case .secureLinkFailed = CloudSpeechError.classifying(error) { return .secureLinkFailed }
        if let closed = error as? SocketClosed, let failure = Service.failure(closedWith: closed.code, reason: closed.reason) {
            return failure
        }
        return .offline
    }
}

/// How far one run's opening has got, kept apart from the engine's other
/// state so that nothing from an earlier run can change it.
private final class RunOpening: @unchecked Sendable {
    private let lock = NSLock()
    private var settingsPending: Bool
    private var startPending: Bool

    init(settingsPending: Bool, startPending: Bool) {
        self.settingsPending = settingsPending
        self.startPending = startPending
    }

    var isOpen: Bool { lock.withLock { !settingsPending && !startPending } }

    func noteSettingsTaken() { lock.withLock { settingsPending = false } }

    func noteStarted() { lock.withLock { startPending = false } }
}

/// What one run knows of its own connection (whether it said the audio
/// was over, the ping waiting for an answer), kept per run so a ping
/// answered late, or an end marked late, by an earlier run's connection
/// cannot change the next run's.
private final class RunLiveness: @unchecked Sendable {
    enum HeartbeatStep { case ping, wait(Duration), lost }

    private let lock = NSLock()
    private var endSent = false
    private var pingSentAt: ContinuousClock.Instant?
    private var pongLost = false

    var endedCleanly: Bool { lock.withLock { endSent && !pongLost } }

    func markEndSent() { lock.withLock { endSent = true } }

    func notePong() { lock.withLock { pingSentAt = nil } }

    /// A connection that died without closing (Wi-Fi gone under a router
    /// that never says so) sends no error, and in a quiet room there are
    /// no words to miss. A ping left unanswered for `pongSeconds` means
    /// the path is gone; a ping is only sent once the last one was
    /// answered.
    func heartbeatStep(pongSeconds: Double) -> HeartbeatStep {
        lock.withLock {
            let now = ContinuousClock.now
            guard let sent = pingSentAt else {
                pingSentAt = now
                return .ping
            }
            let overdueIn = Duration.seconds(pongSeconds) - sent.duration(to: now)
            guard overdueIn <= .zero else { return .wait(overdueIn) }
            pongLost = true
            return .lost
        }
    }
}

public struct StallClock: Sendable {
    public var now: @Sendable () -> Double
    public var pause: @Sendable (_ seconds: Double) async throws -> Void

    public init(now: @escaping @Sendable () -> Double, pause: @escaping @Sendable (_ seconds: Double) async throws -> Void) {
        self.now = now
        self.pause = pause
    }

    private static let origin = ContinuousClock.now

    public static let real = StallClock(
        now: {
            let elapsed = origin.duration(to: .now).components
            return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        },
        pause: { try await Task.sleep(for: .seconds($0)) }
    )
}

final class RunStall: @unchecked Sendable {
    enum Verdict { case send, stop, wait }

    private let lock = NSLock()
    private var unconfirmed: [Int] = []
    private var confirmedPieces = 0
    private var lastFrameAt: Double
    private var isStalled = false

    init(startedAt: Double) { lastFrameAt = startedAt }

    var stalled: Bool { lock.withLock { isStalled } }

    var hasUnconfirmed: Bool { lock.withLock { !unconfirmed.isEmpty } }

    func noteFrame(at now: Double) { lock.withLock { lastFrameAt = now } }

    func confirm(_ taken: Int) {
        lock.withLock {
            while confirmedPieces < taken, !unconfirmed.isEmpty {
                confirmedPieces += 1
                unconfirmed.removeFirst()
            }
        }
    }

    func verdict(piece: Bool, pieceCaptured: Int, captured: Int, stallSamples: Int, replaySamples: Int, quietSeconds: Double, now: Double) -> Verdict {
        lock.withLock {
            guard let first = unconfirmed.first, captured - first >= stallSamples else {
                if piece { unconfirmed.append(pieceCaptured) }
                return .send
            }
            if captured - first >= replaySamples || now - lastFrameAt >= quietSeconds {
                isStalled = true
                return .stop
            }
            return .wait
        }
    }
}
