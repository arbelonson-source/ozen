import Foundation

/// Live captions from the family's own GPU computer (see `HomeServer`).
/// The server decides where lines start and end, exactly as the phone's
/// Whisper engine would; this side only streams the microphone and turns
/// each reply into a token for the line it belongs to.
///
/// Anything that stops the server being reachable (no answer to the
/// hello, the connection dropping mid-sentence) ends the stream with
/// `homeServerUnreachable`, which `CloudCover` answers by carrying on with
/// the phone's own model; a pairing code the server turns down ends it
/// with `homeServerRejected`, which only a person can fix.
public actor HomeServerEngine: TranscriptionEngine {
    public nonisolated let kind: TranscriptionEngineKind = .homeServer

    public nonisolated let address: String
    private let token: @Sendable () -> String?
    private let connector: any HomeServerConnecting
    private let certificatePin: String?
    private let handshakeSeconds: Double
    private let client: String
    private let stallSeconds: Double
    private let pingSeconds: Double
    private let pongSeconds: Double
    private let beam: Int?
    /// Told what release the computer says it runs, at each hello it answers.
    private let onRelease: @Sendable (_ address: String, _ release: String?) -> Void
    private var speechDetector = EnergyVoiceDetector.forWhisperLines()
    private var samplesSent = 0
    private var speechBlock: [Float] = []
    private var answeredInBlock = 0
    private var speechSinceReply = 0
    /// Where the last speech that was sent ended, and how far the finished
    /// lines reach: what lies between has no answer yet. Nil until a line
    /// says how far it reaches. A computer that never does (all since
    /// 0.2.31 do) answers all that was sent with any answer.
    private var lastSpeechSent = 0
    private var answeredThrough: Int?
    private var owesAnswer: Bool { answeredThrough.map { lastSpeechSent > $0 + 8 } ?? (speechSinceReply > 0) }
    private nonisolated let wordless = WordlessEnd()
    public nonisolated var wordlessThrough: Int? { wordless.end }
    private var stalled = false
    private var pingSentAt: ContinuousClock.Instant?
    private var pongLost = false
    private var vocabulary: [String] = []
    private var echo: PromptEchoDetector?
    private let filter = WhisperResultFilter()
    private let droppedLines: DroppedLines
    private var liveSocket: (any HomeServerSocket)?
    /// Which run `liveSocket` belongs to, so only that run unhooks it.
    private var liveSocketRun: UUID?
    private var verified: (url: URL, token: String)?
    /// The pin `verified` was checked with: a computer paired again with a
    /// new certificate is asked for real, not trusted from the old pairing.
    private var verifiedPin: String?
    /// The last time the computer answered anything. An approval older
    /// than `approvalSeconds` is checked again: trusted the next morning,
    /// a computer that went to sleep overnight showed "Listening" for the
    /// handshake's 5 s, and what was said then was thrown away when the
    /// phone's model took over. Shorter than the minute between switch-back
    /// checks (`CaptionPipeline.homeServerRecheckSeconds`), so each check
    /// really asks the computer and the restart right after one trusts a
    /// fresh answer, not one from a check a minute before. The closer checks
    /// right after a fall-back call `forgetApproval` first.
    private var lastHeardAt: ContinuousClock.Instant?
    private let approvalSeconds: Double
    public static let defaultApprovalSeconds: Double = 30
    private var endSent = false
    /// The clock the approval and the ping checks read, and the heartbeat's
    /// wait between checks: the real ones, but a test can hold time still
    /// and step it, so a busy machine can't make an answer look late.
    private let now: @Sendable () -> ContinuousClock.Instant
    private let heartbeatSleep: @Sendable (Duration) async throws -> Void
    /// The wait for the server's answer to a hello; a test ends it itself.
    private let handshakeSleep: @Sendable (Duration) async throws -> Void

    public init(
        address: String,
        token: @escaping @Sendable () -> String?,
        connector: any HomeServerConnecting,
        handshakeSeconds: Double = 5,
        client: String = "",
        stallSeconds: Double = 35,
        pingSeconds: Double = 5,
        pongSeconds: Double = 8,
        beam: Int? = nil,
        approvalSeconds: Double = HomeServerEngine.defaultApprovalSeconds,
        certificatePin: String? = nil,
        droppedLines: DroppedLines = .shared,
        onRelease: @escaping @Sendable (_ address: String, _ release: String?) -> Void = { _, _ in },
        now: @escaping @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now },
        heartbeatSleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        handshakeSleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.now = now
        self.heartbeatSleep = heartbeatSleep
        self.handshakeSleep = handshakeSleep
        self.certificatePin = certificatePin
        self.droppedLines = droppedLines
        self.approvalSeconds = approvalSeconds
        self.address = address
        self.token = token
        self.connector = connector
        self.handshakeSeconds = handshakeSeconds
        self.client = client
        self.stallSeconds = stallSeconds
        self.pingSeconds = pingSeconds
        self.pongSeconds = pongSeconds
        self.beam = beam
        self.onRelease = onRelease
    }

    public func setVocabulary(_ terms: [String]) async {
        vocabulary = terms
        let detector = PromptEchoDetector(terms: terms)
        echo = detector.isEmpty ? nil : detector
        if let liveSocket {
            try? await liveSocket.send(text: HomeServer.vocabularyUpdate(terms))
        }
    }

    /// The next `prepare` asks the computer again however lately it answered.
    /// `async` like the protocol's: a plain method loses, in an `await` call, to the protocol's empty default.
    public func forgetApproval() async { verified = nil }

    public func prepare(
        languageCode: String,
        progress: @escaping @Sendable (EnginePreparationProgress) -> Void
    ) async -> EngineAvailability {
        progress(EnginePreparationProgress(stage: .checkingSupport))
        let target: (url: URL, token: String)
        switch destination() {
        case .success(let found): target = found
        case .failure(let why): return .unavailable(why)
        }
        if let verified, verified.url == target.url, verified.token == target.token, verifiedPin == certificatePin,
           let lastHeardAt, now() - lastHeardAt < .seconds(approvalSeconds) {
            return .available
        }
        do {
            let socket = try await handshake(target, languageCode: languageCode, purpose: "check", vocabulary: vocabulary)
            await socket.close()
            verified = target
            verifiedPin = certificatePin
            lastHeardAt = now()
            return .available
        } catch let why as EngineUnavailability {
            return .unavailable(why)
        } catch {
            return .unavailable(.homeServerUnreachable("\(error)"))
        }
    }

    public nonisolated func stream(
        languageCode: String,
        audio: AsyncStream<[Float]>
    ) -> AsyncThrowingStream<TranscriptToken, Error> {
        let stream = wordless.begin()
        return AsyncThrowingStream { continuation in
            let task = Task { await self.run(stream, languageCode: languageCode, audio: audio, continuation: continuation) }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Sends a diagnostics report to the server, which keeps it in its
    /// reports folder. True once the server says it was saved.
    public func sendReport(_ text: String, languageCode: String) async -> Bool {
        guard case .success(let target) = destination(),
              let socket = try? await handshake(target, languageCode: languageCode, purpose: "report", vocabulary: vocabulary)
        else { return false }
        defer { Task { await socket.close() } }
        guard (try? await socket.send(text: HomeServer.report(text))) != nil,
              let reply = try? await Self.firstReply(from: socket, within: handshakeSeconds, sleep: handshakeSleep),
              case .reportSaved? = HomeServerMessage(json: reply)
        else { return false }
        return true
    }

    public func diagnosticsSummary() async -> String? {
        "home server \(address)"
    }

    // MARK: - Streaming

    private func run(
        _ stream: UUID,
        languageCode: String,
        audio: AsyncStream<[Float]>,
        continuation: AsyncThrowingStream<TranscriptToken, Error>.Continuation
    ) async {
        let target: (url: URL, token: String)
        switch destination() {
        case .success(let found): target = found
        case .failure(let why):
            continuation.finish(throwing: why)
            return
        }
        let socket: any HomeServerSocket
        let helloVocabulary = vocabulary
        do {
            socket = try await handshake(target, languageCode: languageCode, purpose: "captions", vocabulary: helloVocabulary)
        } catch {
            verified = nil
            continuation.finish(throwing: error as? EngineUnavailability ?? .homeServerUnreachable("\(error)"))
            return
        }
        guard !Task.isCancelled else {
            await socket.close()
            continuation.finish()
            return
        }
        let run = UUID()
        liveSocket = socket
        liveSocketRun = run
        lastHeardAt = now()
        // A name added while the hello waited for its answer found no live
        // socket to send on; the server would keep the old list all session.
        if vocabulary != helloVocabulary {
            try? await socket.send(text: HomeServer.vocabularyUpdate(vocabulary))
        }
        guard !Task.isCancelled, liveSocketRun == run else {
            if liveSocketRun == run {
                liveSocket = nil
                liveSocketRun = nil
            }
            await socket.close()
            continuation.finish()
            return
        }
        endSent = false
        stalled = false
        pongLost = false
        pingSentAt = nil
        samplesSent = 0
        speechBlock.removeAll(keepingCapacity: true)
        answeredInBlock = 0
        speechSinceReply = 0
        lastSpeechSent = 0
        answeredThrough = nil
        speechDetector = EnergyVoiceDetector.forWhisperLines()
        let sender = Task {
            for await chunk in audio {
                guard !Task.isCancelled, self.liveSocketRun == run else { return }
                // A reply can reach receive() before send() resumes.
                let pcm = HomeServer.pcm16(chunk)
                self.noteSending(pcm)
                try? await socket.send(data: pcm)
                guard !Task.isCancelled, self.liveSocketRun == run else { return }
                if self.noReplyAfterSpeech() {
                    await socket.close()
                    return
                }
            }
            // Marked before the send, not after: a computer with nothing
            // left to write closes the moment it reads this, and a close
            // that arrived while the send was still finishing was taken
            // for a lost connection.
            guard !Task.isCancelled, self.liveSocketRun == run else { return }
            self.markEndSent()
            try? await socket.send(text: HomeServer.end)
        }
        let heartbeat = Task {
            var nextCheck = Duration.seconds(self.pingSeconds)
            while !Task.isCancelled {
                try? await self.heartbeatSleep(nextCheck)
                if Task.isCancelled { return }
                nextCheck = .seconds(self.pingSeconds)
                switch self.heartbeatStep() {
                case .wait(let overdueIn):
                    // Checked again when the answer is overdue, not a whole
                    // ping later: that made 8 s mean 10, and 15 for a
                    // computer that hung just after answering.
                    nextCheck = min(nextCheck, overdueIn)
                    continue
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
        }

        // Stopping captions cancels this task, but a socket's receive
        // doesn't notice cancellation: without the close the connection
        // (and this loop) would stay open for as long as the server did.
        await withTaskCancellationHandler {
            await receive(from: socket, run: run, stream: stream, filter: filter.forSpeech(in: languageCode), continuation: continuation)
        } onCancel: {
            Task { await socket.close() }
        }
    }

    private struct SpeechBounds {
        private var lastFinal = 0
        private var hasStart = true

        mutating func span(end: Int?, final: Bool, sent: Int) -> AudioSpan? {
            // end_s rounds to milliseconds, up to eight samples either way.
            // A final may trim silence included in an earlier live pass.
            guard let end, end > lastFinal, end - 8 <= sent, sent > lastFinal else {
                if final { hasStart = false }
                return nil
            }
            let span = AudioSpan(start: lastFinal, end: min(end, sent))
            let known = hasStart
            if final {
                lastFinal = span.end
                hasStart = true
            }
            return known ? span : nil
        }
    }

    private func receive(
        from socket: any HomeServerSocket,
        run: UUID,
        stream: UUID,
        filter: WhisperResultFilter,
        continuation: AsyncThrowingStream<TranscriptToken, Error>.Continuation
    ) async {
        var ids: [Int: UUID] = [:]
        var shown: [Int: (words: String, span: AudioSpan?)] = [:]
        var bounds = SpeechBounds()
        // A frame for a line that already got its final would otherwise
        // get a fresh id and show the same words again as a new line.
        var finished = Set<Int>()
        // An error frame the computer sends before it closes: it answered,
        // so the loss is not "can't be reached".
        var closedBecause: String?
        while true {
            let frame: String
            do {
                frame = try await socket.receive()
            } catch {
                // Only its own: an old run whose connection closed late
                // unhooked the new run's, and names added after that never
                // reached the computer.
                if liveSocketRun == run {
                    liveSocket = nil
                    liveSocketRun = nil
                }
                await socket.close()
                // A line still showing a live guess never gets its final
                // pass now: the rest of that sentence is lost, so it is
                // marked as cut (as the cloud engine does when it gives up)
                // instead of settling as if it were finished. Stopping
                // captions cancels this task and leaves her lines as they are.
                if !Task.isCancelled {
                    for number in shown.keys.sorted() {
                        guard let id = ids[number], let live = shown[number] else { continue }
                        let words = live.words.trimmingCharacters(in: .whitespaces)
                        guard !words.isEmpty else { continue }
                        continuation.yield(TranscriptToken(
                            utteranceID: id,
                            text: CaptionStabilizer.markingCutOff(words),
                            isFinal: true,
                            timestamp: Date().timeIntervalSince1970,
                            speechStartSample: live.span?.start,
                            speechEndSample: live.span?.end,
                            isCutOff: true
                        ))
                    }
                }
                if stalled {
                    verified = nil
                    continuation.finish(throwing: EngineUnavailability.homeServerUnreachable("no reply for \(Int(stallSeconds)) s of speech"))
                } else if pongLost {
                    verified = nil
                    continuation.finish(throwing: EngineUnavailability.homeServerUnreachable("no answer to a ping for \(Int(pongSeconds)) s"))
                } else if Task.isCancelled || (endSent && ((error as? SocketClosed)?.code == 1_000 || (shown.isEmpty && !owesAnswer))) {
                    // After the end the computer answers what is left and
                    // closes with 1000. A connection that breaks while an
                    // answer is still owed lost the last words: someone else
                    // has to recognize them.
                    continuation.finish()
                } else {
                    // Checked again for real next time: the pipeline asks
                    // whether the computer is back.
                    verified = nil
                    if let closedBecause {
                        continuation.finish(throwing: EngineUnavailability.homeServerUnreachable("\(HomeServer.answeredWronglyPrefix)server said \(closedBecause)"))
                    } else {
                        continuation.finish(throwing: EngineUnavailability.homeServerUnreachable("connection lost: \(error)"))
                    }
                }
                return
            }
            // Only a frame the phone understands proves the server is
            // working: garbage arriving often enough would otherwise keep
            // the stall check from ever handing captions to the phone.
            guard let message = HomeServerMessage(json: frame) else { continue }
            noteReply()
            if case .refused(let code, _) = message, !code.isEmpty { closedBecause = code }
            guard case .text(let number, let received, let isFinal, let confidence, let segments, let end) = message,
                  !finished.contains(number)
            else { continue }
            // Even a silent or filtered final consumes its audio.
            let span = bounds.span(end: end, final: isFinal, sent: samplesSent)
            if isFinal, let end { answeredThrough = max(answeredThrough ?? 0, end) }
            let id = ids[number] ?? UUID()
            ids[number] = id
            // The same checks the phone's own model gets: the names list
            // read back in a quiet moment, a TV sign-off, a "thanks" the
            // model barely heard. A server that sends no segments gets its
            // whole text checked as one, without Whisper's numbers.
            let pass = filter.passText(
                from: segments ?? [WhisperSegmentSummary(text: received, noSpeechProb: 0, avgLogprob: 0, compressionRatio: 1)],
                voicedChunks: nil,
                echo: echo
            )
            let text = pass.text
            // A final pass that comes back empty (the model changed its
            // mind about a quiet tail) keeps what was already on screen.
            let words = text.isEmpty ? (shown[number]?.words ?? "") : text
            if isFinal {
                if !text.isEmpty || words.isEmpty { droppedLines.add(pass.dropped) }
                ids[number] = nil
                shown[number] = nil
                finished.insert(number)
                if finished.count > 200 { finished = finished.filter { $0 > number - 100 } }
            } else {
                shown[number] = (words, span)
            }
            guard !words.isEmpty else {
                if isFinal, let end { wordless.reaches(min(end, samplesSent), in: stream) }
                continue
            }
            continuation.yield(TranscriptToken(
                utteranceID: id,
                text: words,
                isFinal: isFinal,
                timestamp: Date().timeIntervalSince1970,
                confidence: confidence,
                speechStartSample: span?.start,
                speechEndSample: span?.end
            ))
        }
    }

    private func markEndSent() {
        endSent = true
    }

    /// Count speech in the same blocks as the server, even when a block
    /// crosses two sends. A brief noise followed by silence must never
    /// turn into 35 seconds of unanswered speech.
    private func noteSending(_ pcm: Data) {
        let sentBefore = samplesSent
        samplesSent += pcm.count / 2
        for offset in stride(from: 0, to: pcm.count, by: 2) {
            let value = UInt16(pcm[offset]) | (UInt16(pcm[offset + 1]) << 8)
            speechBlock.append(Float(Int16(bitPattern: value)) / 32768)
            if speechBlock.count == EnergyVoiceDetector.blockSamples {
                if speechDetector.isSpeech(speechBlock) {
                    speechSinceReply += speechBlock.count - answeredInBlock
                    lastSpeechSent = sentBefore + offset / 2 + 1
                }
                speechBlock.removeAll(keepingCapacity: true)
                answeredInBlock = 0
            }
        }
    }

    private func noReplyAfterSpeech() -> Bool {
        guard Double(speechSinceReply) >= stallSeconds * 16_000 else { return false }
        stalled = true
        return true
    }

    private func noteReply() {
        speechSinceReply = 0
        answeredInBlock = speechBlock.count
        lastHeardAt = now()
    }

    /// A connection that died without closing (Wi-Fi dropped under a
    /// router that never says so) sends no error, and the stall check
    /// only notices after `stallSeconds` of speech. The server answers a
    /// ping even while it is busy on a line, so one left unanswered for
    /// `pongSeconds` means the path is gone: true here closes it, and the
    /// phone's own model takes over. A ping is only sent once the last
    /// one was answered.
    private func heartbeatStep() -> HeartbeatStep {
        let current = now()
        guard let sent = pingSentAt else {
            pingSentAt = current
            return .ping
        }
        let overdueIn = Duration.seconds(pongSeconds) - sent.duration(to: current)
        guard overdueIn <= .zero else { return .wait(overdueIn) }
        pongLost = true
        return .lost
    }

    private enum HeartbeatStep { case ping, wait(Duration), lost }

    /// Whether the last ping sent still waits for its answer to be taken
    /// in, so a test moving its own clock can wait until it has been.
    var pingOutstanding: Bool { pingSentAt != nil }

    private func notePong() {
        pingSentAt = nil
        lastHeardAt = now()
    }

    // MARK: - Connecting

    private func destination() -> Result<(url: URL, token: String), EngineUnavailability> {
        guard let url = HomeServer.url(from: address) else {
            return .failure(.homeServerUnreachable(HomeServer.needsEncryptedAddress(address) ? HomeServer.needsEncryption : HomeServer.noAddress))
        }
        guard let token = token(), !token.isEmpty else {
            return .failure(.homeServerRejected(HomeServer.noCode))
        }
        return .success((url, token))
    }

    /// Opens a connection, says hello and waits for the server's answer.
    /// A server that never answers is closed after `handshakeSeconds`, so
    /// a dead address doesn't leave captions waiting.
    private func handshake(_ target: (url: URL, token: String), languageCode: String, purpose: String, vocabulary terms: [String]) async throws -> any HomeServerSocket {
        let socket: any HomeServerSocket
        do {
            socket = try await connector.open(target.url, pinnedTo: certificatePin)
        } catch {
            if error is CertificateMismatch { throw EngineUnavailability.homeServerRejected(HomeServer.pairingChanged) }
            throw HomeServer.connectionFailure(error, prefix: "could not connect: ")
        }
        do {
            // Sent inside the timed wait: a connection that never completes
            // (a computer asleep, a route that goes nowhere) holds the send
            // itself, for the system's minute rather than these seconds.
            let hello = HomeServer.hello(
                token: target.token, languageCode: languageCode, vocabulary: terms, purpose: purpose, client: client, beam: beam
            )
            let reply = try await Self.firstReply(from: socket, within: handshakeSeconds, after: hello, sleep: handshakeSleep)
            switch HomeServerMessage(json: reply) {
            case .ready(_, let release)?:
                onRelease(address, release)
                return socket
            case .refused(let code, let detail)? where code == "unauthorized":
                throw EngineUnavailability.homeServerRejected("pairing code refused \(detail)")
            case .refused(let code, _)? where code == "unsupported_language":
                throw EngineUnavailability.homeServerUnreachable(HomeServer.unsupportedLanguage)
            case .refused(let code, let detail)?:
                throw EngineUnavailability.homeServerUnreachable("\(HomeServer.answeredWronglyPrefix)server said \(code) \(detail)")
            default:
                throw EngineUnavailability.homeServerUnreachable("\(HomeServer.answeredWronglyPrefix)unexpected reply")
            }
        } catch {
            await socket.close()
            if error is CertificateMismatch { throw EngineUnavailability.homeServerRejected(HomeServer.pairingChanged) }
            throw error as? EngineUnavailability ?? HomeServer.connectionFailure(error)
        }
    }

    private static func firstReply(
        from socket: any HomeServerSocket, within seconds: Double, after message: String? = nil,
        sleep: @escaping @Sendable (Duration) async throws -> Void
    ) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                if let message { try await socket.send(text: message) }
                return try await socket.receive()
            }
            group.addTask {
                try await sleep(.seconds(seconds))
                // Closing is what makes a receive that ignores
                // cancellation give up.
                await socket.close()
                throw EngineUnavailability.homeServerUnreachable("no answer within \(seconds) s")
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw EngineUnavailability.homeServerUnreachable("no answer")
            }
            return first
        }
    }
}

/// Kept for one stream at a time: what a connection that is still closing
/// says must not count for the sound of the next.
private final class WordlessEnd: @unchecked Sendable {
    private let lock = NSLock()
    private var stream = UUID()
    private var reached: Int?

    var end: Int? { lock.withLock { reached } }

    func begin() -> UUID {
        lock.withLock {
            stream = UUID()
            reached = nil
            return stream
        }
    }

    func reaches(_ end: Int, in stream: UUID) {
        lock.withLock { if stream == self.stream { reached = end } }
    }
}
