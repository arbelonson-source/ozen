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
/// never finishes opening, and one that answers its pings but has sent
/// nothing back for `stallSeconds` of speech: a service stuck that way
/// left the screen empty for as long as she talked, and was paid for all
/// of it. Either way the line on screen is marked cut, as the other
/// engines mark theirs.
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
    private let stallSeconds: Double
    private let handshakeSeconds: Double
    private var vocabulary: [String] = []
    /// The key the last check approved, trusted for `approvalSeconds`
    /// after the check or the last reply, as `CloudSpeechEngine` trusts
    /// its own: the checks for whether the cloud is back use this engine.
    private var approvedKey: String?
    private var approvedAt: ContinuousClock.Instant?
    private var endSent = false
    private var pingSentAt: ContinuousClock.Instant?
    private var pongLost = false
    private var stalled = false
    private var startHeard = false
    private var speechSinceReply = 0
    private var speechDetector = EnergyVoiceDetector.forWhisperLines()

    public init(
        http: any CloudHTTP = URLSessionCloudHTTP(),
        connector: any CloudSocketConnecting,
        pingSeconds: Double = 5,
        pongSeconds: Double = 8,
        approvalSeconds: Double = CloudSpeechEngine.defaultApprovalSeconds,
        stallSeconds: Double = 30,
        handshakeSeconds: Double = 10,
        apiKey: @escaping @Sendable () -> String?
    ) {
        self.http = http
        self.connector = connector
        self.pingSeconds = pingSeconds
        self.pongSeconds = pongSeconds
        self.approvalSeconds = approvalSeconds
        self.stallSeconds = stallSeconds
        self.handshakeSeconds = handshakeSeconds
        self.apiKey = apiKey
    }

    /// The service takes the names list with the settings that open the
    /// connection, so a change made while captions run is used from the
    /// next start.
    public func setVocabulary(_ terms: [String]) async {
        vocabulary = terms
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
        let response: CloudHTTPResponse
        do {
            response = try await http.send(Service.keyCheckRequest(apiKey: key))
        } catch {
            return .unavailable(CloudSpeechError.offline.unavailability)
        }
        guard (200..<300).contains(response.status) else {
            return .unavailable(Service.failure(from: response).unavailability)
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
            throw CloudSpeechError.offline
        }
        endSent = false
        pongLost = false
        pingSentAt = nil
        stalled = false
        startHeard = !Service.waitsForStart
        speechSinceReply = 0
        speechDetector = EnergyVoiceDetector.forWhisperLines()
        let settings = Service.config(languageCode: languageCode, vocabulary: vocabulary)
        if !settings.isEmpty {
            // A network that takes the connection and then sends nothing
            // back held the settings until the system gave up a minute
            // later, with nothing on screen to say why.
            let opening = Task {
                try await Task.sleep(for: .seconds(self.handshakeSeconds))
                await socket.close()
            }
            do {
                try await socket.send(text: settings)
                opening.cancel()
            } catch {
                opening.cancel()
                await socket.close()
                throw failure(after: error)
            }
        }
        let (started, start) = AsyncStream<Void>.makeStream()
        if !Service.waitsForStart { start.finish() }
        let startWatch = Task {
            guard Service.waitsForStart else { return }
            try await Task.sleep(for: .seconds(self.handshakeSeconds))
            if !self.startHeard { await socket.close() }
        }
        let sender = Task {
            for await _ in started { break }
            if Task.isCancelled { return }
            var chunks = 0
            // The microphone hands over about 43 ms at a time; AssemblyAI
            // closes a session over a piece shorter than 50 ms or longer
            // than a second (3007), so the audio goes in pieces between.
            var pieces = CloudAudioFrames()
            for await chunk in audio {
                if Task.isCancelled { return }
                for piece in pieces.add(chunk) {
                    try? await socket.send(data: HomeServer.pcm16(piece))
                    chunks += 1
                }
                if self.noteSent(chunk) {
                    await socket.close()
                    return
                }
            }
            // A stream that was stopped never ended its audio, and its
            // engine may already be running the next one.
            if Task.isCancelled { return }
            if let last = pieces.finish() {
                try? await socket.send(data: HomeServer.pcm16(last))
                chunks += 1
            }
            // Marked before it is sent: the service may close the
            // connection as soon as it has answered the last words.
            self.markEndSent()
            try? await socket.send(text: Service.endMessage(chunksSent: chunks))
        }
        let heartbeat = Task {
            var nextCheck = Duration.seconds(self.pingSeconds)
            while !Task.isCancelled {
                try? await Task.sleep(for: nextCheck)
                if Task.isCancelled { return }
                nextCheck = .seconds(self.pingSeconds)
                switch self.heartbeatStep() {
                case .wait(let overdueIn):
                    nextCheck = min(nextCheck, overdueIn)
                case .lost:
                    await socket.close()
                    return
                case .ping:
                    Task {
                        guard (try? await socket.ping()) != nil else { return }
                        self.notePong()
                    }
                }
            }
        }
        defer {
            sender.cancel()
            heartbeat.cancel()
            startWatch.cancel()
        }
        // A socket's receive doesn't notice cancellation: stopping
        // captions closes the connection, which ends it.
        try await withTaskCancellationHandler {
            try await receive(from: socket, key: key, languageCode: languageCode, start: start, continuation: continuation)
        } onCancel: {
            Task { await socket.close() }
        }
    }

    private func receive(
        from socket: any HomeServerSocket,
        key: String,
        languageCode: String,
        start: AsyncStream<Void>.Continuation,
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
                if endSent && !pongLost && !stalled {
                    lines.finish(at: Date().timeIntervalSince1970).forEach { continuation.yield($0) }
                    return
                }
                if let cut = lines.cutOff(at: Date().timeIntervalSince1970) {
                    continuation.yield(cut)
                }
                // Asked again for real next time: the pipeline checks
                // whether the cloud is back.
                approvedKey = nil
                if stalled { throw CloudSpeechError.timedOut }
                throw failure(after: error)
            }
            guard let reply = Service.reply(from: frame, languageCode: languageCode) else { continue }
            speechSinceReply = 0
            if approvedKey == key { approvedAt = .now }
            let now = Date().timeIntervalSince1970
            switch reply {
            case .started:
                startHeard = true
                start.finish()
            case .failure(let error):
                if let cut = lines.cutOff(at: now) {
                    continuation.yield(cut)
                }
                if error.needsPerson { approvedKey = nil }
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

    /// What a connection that failed means: the service's own reason when
    /// it refused to open it or closed it with a code, else no internet.
    private func failure(after error: any Error) -> CloudSpeechError {
        if let refused = error as? SocketRefused {
            return Service.failure(from: CloudHTTPResponse(status: refused.status, body: Data()))
        }
        if let closed = error as? SocketClosed, let failure = Service.failure(closedWith: closed.code, reason: closed.reason) {
            return failure
        }
        return .offline
    }

    private func markEndSent() {
        endSent = true
    }

    /// A live service answers within a second or two of words, so this
    /// much speech sent with no reply at all means it is stuck: true here
    /// closes the connection. Only speech counts, not the time between: a
    /// service may say nothing at all through a quiet room.
    private func noteSent(_ chunk: [Float]) -> Bool {
        if speechDetector.isSpeech(chunk) { speechSinceReply += chunk.count }
        guard Double(speechSinceReply) >= stallSeconds * Double(CloudSpeechEngine.sampleRate) else { return false }
        stalled = true
        return true
    }

    /// A connection that died without closing (Wi-Fi gone under a router
    /// that never says so) sends no error, and in a quiet room there are
    /// no words to miss. A ping left unanswered for `pongSeconds` means
    /// the path is gone; a ping is only sent once the last one was
    /// answered.
    private func heartbeatStep() -> HeartbeatStep {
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

    private enum HeartbeatStep { case ping, wait(Duration), lost }

    private func notePong() {
        pingSentAt = nil
    }
}
