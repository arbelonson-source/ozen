import Foundation
import Testing
@testable import OzenKit

private actor ConfirmingSocket: HomeServerSocket {
    private let onConfig: [String]
    private let confirms: Int
    private let endsAudio: Bool
    private let holdsAudio: Bool
    private var heldSends: [CheckedContinuation<Void, Never>] = []
    private var textsSent = 0
    private var queue: [String] = []
    private var waiters: [CheckedContinuation<String, Error>] = []
    private(set) var sentChunks = 0
    private(set) var resumedAudio = 0
    private(set) var isClosed = false

    init(onConfig: [String] = [], confirms: Int, endsAudio: Bool = true, holdsAudio: Bool = false) {
        self.onConfig = onConfig
        self.confirms = confirms
        self.endsAudio = endsAudio
        self.holdsAudio = holdsAudio
    }

    var receiverWaiting: Bool { !waiters.isEmpty }
    var heldAudio: Int { heldSends.count }

    func releaseAudio() {
        let held = heldSends
        heldSends = []
        held.forEach { $0.resume() }
    }

    func deliver(_ frame: String) {
        if waiters.isEmpty { queue.append(frame) } else { waiters.removeFirst().resume(returning: frame) }
    }

    private func drop() {
        isClosed = true
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume(throwing: StreamGone()) }
    }

    func send(text: String) async throws {
        if isClosed { throw StreamGone() }
        textsSent += 1
        if textsSent == 1 { onConfig.forEach(deliver) }
        if endsAudio, text.contains("EndOfStream") { drop() }
    }

    func send(data: Data) async throws {
        if isClosed { throw StreamGone() }
        if holdsAudio {
            await withCheckedContinuation { heldSends.append($0) }
            resumedAudio += 1
        }
        sentChunks += 1
        if sentChunks <= confirms { deliver(#"{"message":"AudioAdded","seq_no":\#(sentChunks)}"#) }
    }

    func receive() async throws -> String {
        if !queue.isEmpty { return queue.removeFirst() }
        if isClosed { throw StreamGone() }
        return try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    func ping() async throws {
        if isClosed { throw StreamGone() }
    }

    func close() async { drop() }
}

private final class ConfirmingDialer: CloudSocketConnecting, @unchecked Sendable {
    private let lock = NSLock()
    private var sockets: [ConfirmingSocket]

    init(_ sockets: [ConfirmingSocket]) { self.sockets = sockets }

    func open(_ url: URL, headers: [String: String]) async throws -> any HomeServerSocket {
        try lock.withLock {
            guard !sockets.isEmpty else { throw StreamGone() }
            return sockets.removeFirst()
        }
    }
}

private final class StallHandClock: @unchecked Sendable {
    private let lock = NSLock()
    private var moment = 0.0
    private var sleepers: [(id: UUID, until: Double, resume: CheckedContinuation<Void, Error>)] = []

    var waiting: Int { lock.withLock { sleepers.count } }

    var stallClock: StallClock {
        StallClock(now: { [self] in lock.withLock { moment } }, pause: { [self] seconds in try await wait(seconds) })
    }

    private func wait(_ seconds: Double) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let cancelled = lock.withLock { () -> Bool in
                    if Task.isCancelled { return true }
                    sleepers.append((id, moment + seconds, continuation))
                    return false
                }
                if cancelled { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let gone = lock.withLock { () -> CheckedContinuation<Void, Error>? in
                guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                return sleepers.remove(at: index).resume
            }
            gone?.resume(throwing: CancellationError())
        }
    }

    func advance(by seconds: Double) {
        let due = lock.withLock { () -> [CheckedContinuation<Void, Error>] in
            moment += seconds
            let ready = sleepers.filter { $0.until <= moment + 1e-9 }.map(\.resume)
            sleepers.removeAll { $0.until <= moment + 1e-9 }
            return ready
        }
        due.forEach { $0.resume() }
    }
}

private final class Finished: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

@Suite("A cloud service that takes audio in and never sends words is handed over from, and a live quiet one never is")
struct CloudStreamStallTests {
    private let started = #"{"message":"RecognitionStarted","id":"x"}"#
    private let words = #"{"message":"AddPartialTranscript","results":[{"type":"word","alternatives":[{"content":"מה"}]}]}"#
    private let info = #"{"message":"Info","type":"recognition_quality"}"#

    private func speechmatics(_ sockets: [ConfirmingSocket], _ clock: StallHandClock, stall: Double = 12) -> SpeechmaticsEngine {
        SpeechmaticsEngine(
            connector: ConfirmingDialer(sockets),
            pingSeconds: 0.05,
            pongSeconds: 60,
            stallSeconds: stall,
            stallClock: clock.stallClock,
            apiKey: { "sm-test" }
        )
    }

    private func tone(_ samples: Int = 1_600) -> [Float] { (0..<samples).map { $0 % 2 == 0 ? 0.2 : -0.2 } }
    private func faint() -> [Float] { (0..<1_600).map { $0 % 2 == 0 ? 0.01 : -0.01 } }

    private func feed(_ microphone: AsyncStream<[Float]>.Continuation, seconds: Double, _ chunk: () -> [Float]) {
        for _ in 0..<Int((seconds * 10).rounded()) { microphone.yield(chunk()) }
    }

    private func listen(_ engine: some TranscriptionEngine, _ audio: AsyncStream<[Float]>, done: Finished) async -> StreamHeard {
        var heard = StreamHeard()
        do {
            for try await token in engine.stream(languageCode: "he", audio: audio) {
                heard.tokens.append(token)
            }
        } catch {
            heard.error = error
        }
        done.set()
        return heard
    }

    private func deadline(_ end: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        Task {
            guard (try? await Task.sleep(for: .seconds(30))) != nil else { return }
            await end()
        }
    }

    private func pump(_ clock: StallHandClock, until done: Finished) -> Task<Void, Never> {
        Task {
            while !done.isSet, !Task.isCancelled {
                if clock.waiting > 0 { clock.advance(by: 0.1) }
                try? await Task.sleep(for: .milliseconds(3))
            }
        }
    }

    @Test("Speechmatics leaving the stall time of audio unconfirmed while pings are answered ends the stream as timed out, the line on screen marked cut", .timeLimit(.minutes(1)))
    func stalledService() async {
        let clock = StallHandClock()
        let socket = ConfirmingSocket(onConfig: [started, words], confirms: 3)
        let engine = speechmatics([socket], clock, stall: 1)
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        feed(microphone, seconds: 3, { tone() })
        let giveUp = deadline { await socket.close() }
        let done = Finished()
        let listening = Task { await listen(engine, audio, done: done) }
        let parked = await waitUntil(within: 25) { clock.waiting == 1 }
        _ = await waitUntil(within: 25) { await socket.receiverWaiting }
        clock.advance(by: 2.1)
        let heard = await listening.value
        giveUp.cancel()
        microphone.finish()
        let shown = heard.tokens.first?.text ?? ""
        #expect(parked)
        #expect(heard.error as? CloudSpeechError == .timedOut)
        #expect(heard.tokens.map(\.text) == [shown, CaptionStabilizer.markingCutOff(shown)])
        #expect(await socket.isClosed)
        #expect((4...13).contains(await socket.sentChunks))
    }

    @Test("a healthy Speechmatics stream whose confirmations are still queued when the stall time of audio has gone out is not ended", .timeLimit(.minutes(1)))
    func queuedConfirmations() async {
        let clock = StallHandClock()
        let socket = ConfirmingSocket(onConfig: [started], confirms: .max)
        let engine = speechmatics([socket], clock)
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        feed(microphone, seconds: 15, { tone() })
        microphone.finish()
        let giveUp = deadline { await socket.close() }
        let done = Finished()
        let pumping = pump(clock, until: done)
        let heard = await listen(engine, audio, done: done)
        giveUp.cancel()
        pumping.cancel()
        #expect(heard.error == nil)
        #expect(await socket.sentChunks == 150)
    }

    @Test("a quiet room on a live Speechmatics connection that is slow to confirm but keeps sending is never ended", .timeLimit(.minutes(1)))
    func quietRoomKeepsSending() async {
        let clock = StallHandClock()
        let socket = ConfirmingSocket(onConfig: [started], confirms: 0)
        let engine = speechmatics([socket], clock)
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        feed(microphone, seconds: 15, { faint() })
        microphone.finish()
        let giveUp = deadline { await socket.close() }
        let done = Finished()
        let listening = Task { await listen(engine, audio, done: done) }
        let reachedStall = await waitUntil(within: 25) { await socket.sentChunks >= 120 && clock.waiting == 1 }
        _ = await waitUntil(within: 25) { await socket.receiverWaiting }
        for _ in 0..<6 {
            clock.advance(by: 0.5)
            await socket.deliver(info)
            _ = await waitUntil(within: 25) { await socket.receiverWaiting }
        }
        await socket.deliver(#"{"message":"AudioAdded","seq_no":150}"#)
        _ = await waitUntil(within: 25) { await socket.receiverWaiting }
        let pumping = pump(clock, until: done)
        let heard = await listening.value
        giveUp.cancel()
        pumping.cancel()
        #expect(reachedStall)
        #expect(heard.error == nil)
        #expect(await socket.sentChunks == 150)
    }

    @Test("a quiet room that sends only the silence gate's keep-alive pieces on a live Speechmatics connection is never ended", .timeLimit(.minutes(3)))
    func keepAlivePieces() async {
        let clock = StallHandClock()
        let socket = ConfirmingSocket(onConfig: [started], confirms: .max)
        let engine = speechmatics([socket], clock)
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        feed(microphone, seconds: 120, { [Float](repeating: 0, count: 1_600) })
        microphone.finish()
        let giveUp = deadline { await socket.close() }
        let done = Finished()
        let pumping = pump(clock, until: done)
        let heard = await listen(engine, audio, done: done)
        giveUp.cancel()
        pumping.cancel()
        #expect(heard.error == nil)
        #expect((20...40).contains(await socket.sentChunks))
    }

    @Test("a connection that keeps sending frames but never confirms the audio is ended once the unconfirmed audio would no longer fit in what the phone's model is given again", .timeLimit(.minutes(3)))
    func framesWithoutConfirmations() async {
        let clock = StallHandClock()
        let socket = ConfirmingSocket(onConfig: [started], confirms: 0)
        let engine = speechmatics([socket], clock)
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        feed(microphone, seconds: 12, { tone() })
        let giveUp = deadline { await socket.close() }
        let done = Finished()
        let listening = Task { await listen(engine, audio, done: done) }
        // The 12 s fed so far go out without a wait; the clock is only waited
        // on from the next piece, so there is nothing parked to wait for yet.
        let fed = await waitUntil(within: 25) { await socket.sentChunks == 120 }
        #expect(fed)
        _ = await waitUntil(within: 25) { await socket.receiverWaiting }
        var step = 0
        while !done.isSet, step < 600 {
            step += 1
            microphone.yield(tone())
            if step % 10 == 0 {
                await socket.deliver(info)
                _ = await waitUntil(within: 25) { await socket.receiverWaiting }
            }
            clock.advance(by: 0.1)
            _ = await waitUntil(within: 25) { clock.waiting == 1 || done.isSet }
        }
        let heard = await listening.value
        giveUp.cancel()
        microphone.finish()
        let unconfirmed = Double(await socket.sentChunks) / 10
        #expect(heard.error as? CloudSpeechError == .timedOut)
        #expect(unconfirmed + 5 <= CaptionPipeline.replayMaxSeconds + 0.5, "\(unconfirmed) s unconfirmed")
    }

    @Test("a last partial piece of audio that a stalled Speechmatics never confirms ends the stream once the stall time has passed, the microphone already stopped", .timeLimit(.minutes(1)))
    func lastPartialPiece() async {
        let clock = StallHandClock()
        let socket = ConfirmingSocket(onConfig: [started], confirms: 0, endsAudio: false)
        let engine = speechmatics([socket], clock, stall: 1)
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        microphone.yield(tone(400))
        microphone.finish()
        let giveUp = deadline { await socket.close() }
        let done = Finished()
        let pumping = pump(clock, until: done)
        let heard = await listen(engine, audio, done: done)
        giveUp.cancel()
        pumping.cancel()
        #expect(heard.error as? CloudSpeechError == .timedOut)
        #expect(await socket.isClosed)
        #expect(await socket.sentChunks == 1)
    }

    @Test("a stall is caught while all the audio the service never confirmed still fits in what the phone's model is given again, with room for the handover", .timeLimit(.minutes(1)))
    func caughtInTime() async {
        let clock = StallHandClock()
        let confirmed = 10
        let socket = ConfirmingSocket(onConfig: [started], confirms: confirmed)
        let engine = speechmatics([socket], clock)
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        feed(microphone, seconds: 25, { tone() })
        microphone.finish()
        let giveUp = deadline { await socket.close() }
        let done = Finished()
        let pumping = pump(clock, until: done)
        let heard = await listen(engine, audio, done: done)
        giveUp.cancel()
        pumping.cancel()
        let unconfirmed = Double(await socket.sentChunks - confirmed) / 10
        #expect(heard.error as? CloudSpeechError == .timedOut)
        #expect(unconfirmed + 5 <= CaptionPipeline.replayMaxSeconds, "\(unconfirmed) s unconfirmed")
    }

    @Test("loud sound with no words in it keeps every service's connection open, Speechmatics confirming the audio, Soniox and AssemblyAI saying nothing at all", .timeLimit(.minutes(1)))
    func loudWithoutWords() async {
        let clock = StallHandClock()
        let confirming = ConfirmingSocket(onConfig: [started], confirms: .max)
        let silentSoniox = StreamSocket()
        let silentAssembly = StreamSocket(endsAudio: { $0.contains("Terminate") })
        let engines: [(String, any TranscriptionEngine, @Sendable () async -> Int)] = [
            ("Speechmatics", speechmatics([confirming], clock, stall: 1), { await confirming.sentChunks }),
            ("Soniox", SonioxEngine(connector: StreamDialer(silentSoniox), stallSeconds: 1, stallClock: clock.stallClock, apiKey: { "sx-test" }), { await silentSoniox.sentChunks }),
            ("AssemblyAI", AssemblyAIEngine(connector: StreamDialer(silentAssembly), stallSeconds: 1, stallClock: clock.stallClock, apiKey: { "aai-test" }), { await silentAssembly.sentChunks }),
        ]
        for (name, engine, sent) in engines {
            let (audio, microphone) = AsyncStream<[Float]>.makeStream()
            feed(microphone, seconds: 3, { tone() })
            microphone.finish()
            let done = Finished()
            let pumping = pump(clock, until: done)
            let heard = await listen(engine, audio, done: done)
            pumping.cancel()
            #expect(heard.error == nil, "\(name)")
            #expect(await sent() == 30, "\(name)")
        }
    }

    @Test("a piece admitted after waiting is aged from where it was captured, not from where the wait ended")
    func pieceKeepsItsOwnCapturePosition() {
        let stall = RunStall(startedAt: 0)
        #expect(stall.verdict(piece: true, pieceCaptured: 1_000, captured: 1_500, stallSamples: 4_000, replaySamples: 100_000, quietSeconds: 60, now: 0) == .send)
        #expect(stall.verdict(piece: false, pieceCaptured: 0, captured: 5_000, stallSamples: 4_000, replaySamples: 100_000, quietSeconds: 60, now: 0) == .wait)
    }

    @Test("a sender left over from a stopped connection doesn't count its audio into the next one, which stays open", .timeLimit(.minutes(1)))
    func staleSender() async {
        let clock = StallHandClock()
        let first = ConfirmingSocket(onConfig: [started], confirms: 0, holdsAudio: true)
        let second = ConfirmingSocket(onConfig: [started], confirms: .max)
        let engine = speechmatics([first, second], clock, stall: 0.25)
        let (firstAudio, firstMicrophone) = AsyncStream<[Float]>.makeStream()
        for _ in 0..<4 { firstMicrophone.yield(tone(8_000)) }
        let firstDone = Finished()
        let stopped = Task { await listen(engine, firstAudio, done: firstDone) }
        _ = await waitUntil(within: 25) { await first.heldAudio > 0 }
        stopped.cancel()
        _ = await stopped.value

        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        let done = Finished()
        let pumping = pump(clock, until: done)
        let listening = Task { await listen(engine, audio, done: done) }
        feed(microphone, seconds: 0.3, { faint() })
        _ = await waitUntil(within: 25) { await second.sentChunks >= 3 }
        let held = await first.heldAudio
        await first.releaseAudio()
        _ = await waitUntil(within: 25) { await first.resumedAudio >= held }
        for index in 0..<5 {
            microphone.yield(faint())
            _ = await waitUntil(within: 25) { await second.sentChunks >= 4 + index }
        }
        microphone.finish()
        firstMicrophone.finish()
        let heard = await listening.value
        pumping.cancel()
        #expect(heard.error == nil)
        #expect(await second.sentChunks == 8)
    }

    @Test("Speechmatics' audio confirmations are read from AudioAdded and from nothing else")
    func readsConfirmations() {
        #expect(SpeechmaticsSpeech.confirmsAudio)
        #expect(SpeechmaticsSpeech.audioTaken(from: #"{"message":"AudioAdded","seq_no":3}"#) == 3)
        #expect(SpeechmaticsSpeech.audioTaken(from: started) == nil)
        #expect(SpeechmaticsSpeech.audioTaken(from: "not json") == nil)
        #expect(SpeechmaticsSpeech.reply(from: #"{"message":"AudioAdded","seq_no":3}"#, languageCode: "he") == nil)
        #expect(!SonioxSpeech.confirmsAudio)
        #expect(!AssemblyAISpeech.confirmsAudio)
    }
}
