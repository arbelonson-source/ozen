import Foundation
import Testing
@testable import OzenKit

/// A live connection whose opening never finishes: the settings message
/// is never taken, as on a network that accepts the connection and then
/// sends nothing back.
private actor UnopenedSocket: HomeServerSocket {
    private(set) var isClosed = false
    private var held: [CheckedContinuation<Void, Error>] = []
    private var waiters: [CheckedContinuation<String, Error>] = []

    func send(text: String) async throws {
        if isClosed { throw StreamGone() }
        try await withCheckedThrowingContinuation { held.append($0) }
    }

    func send(data: Data) async throws {
        if isClosed { throw StreamGone() }
    }

    func receive() async throws -> String {
        if isClosed { throw StreamGone() }
        return try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    func ping() async throws {
        if isClosed { throw StreamGone() }
    }

    func close() async {
        isClosed = true
        let sends = held
        held = []
        sends.forEach { $0.resume(throwing: StreamGone()) }
        let receives = waiters
        waiters = []
        receives.forEach { $0.resume(throwing: StreamGone()) }
    }
}

@Suite("A live cloud connection whose opening never finishes is closed, so the phone's model can take over")
struct CloudStreamOpeningTests {
    private func speech(_ microphone: AsyncStream<[Float]>.Continuation, seconds: Double) {
        for _ in 0..<Int(seconds * 10) {
            microphone.yield((0..<1_600).map { $0 % 2 == 0 ? 0.2 : -0.2 })
        }
    }

    /// Ends a stream the engine never ends by itself, so the test fails
    /// instead of waiting forever.
    private func deadline(_ end: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        Task {
            guard (try? await Task.sleep(for: .seconds(15))) != nil else { return }
            await end()
        }
    }

    private func listen(_ engine: some TranscriptionEngine, _ audio: AsyncStream<[Float]>) async -> StreamHeard {
        var heard = StreamHeard()
        do {
            for try await token in engine.stream(languageCode: "he", audio: audio) {
                heard.tokens.append(token)
            }
        } catch {
            heard.error = error
        }
        return heard
    }

    @Test("an opening that never finishes, the settings never taken, ends the stream as no internet within the opening time", .timeLimit(.minutes(1)))
    func settingsNeverTaken() async {
        let socket = UnopenedSocket()
        let dialer = UnopenedDialer(socket)
        let clock = HandClock()
        let engine = SonioxEngine(connector: dialer, handshakeSeconds: 0.2, openingTimer: clock.timer, apiKey: { "sx-test" })
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        speech(microphone, seconds: 1)
        let fallbackFired = Flag()
        let giveUp = deadline { fallbackFired.set(); await socket.close() }
        let listening = Task { await listen(engine, audio) }
        let watching = await waitUntil(within: 30) { clock.waiting == 1 }
        clock.advance(bySeconds: 0.2)
        let heard = await listening.value
        giveUp.cancel()
        #expect(watching)
        #expect(!fallbackFired.isSet)
        #expect(heard.error as? CloudSpeechError == .offline)
        #expect(await socket.isClosed)
        microphone.finish()
    }

    @Test("Speechmatics taking the settings and never saying it has started ends the stream as no internet within the opening time", .timeLimit(.minutes(1)))
    func neverStarted() async {
        let socket = StreamSocket(endsAudio: { $0.contains("EndOfStream") })
        let clock = HandClock()
        let engine = SpeechmaticsEngine(connector: StreamDialer(socket), handshakeSeconds: 0.2, openingTimer: clock.timer, apiKey: { "sm-test" })
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        speech(microphone, seconds: 1)
        let fallbackFired = Flag()
        let giveUp = deadline { fallbackFired.set(); await socket.drop() }
        let listening = Task { await listen(engine, audio) }
        let watching = await waitUntil(within: 30) { clock.waiting == 1 }
        clock.advance(bySeconds: 0.2)
        let heard = await listening.value
        giveUp.cancel()
        #expect(watching)
        #expect(!fallbackFired.isSet)
        #expect(heard.error as? CloudSpeechError == .offline)
        #expect(await socket.isClosed)
        #expect(await socket.sentChunks == 0)
        microphone.finish()
    }

    private let started = #"{"message":"RecognitionStarted","id":"x"}"#

    @Test("a slow send of the settings followed by silence is given up on after one opening time, not one for the send and another for the wait", .timeLimit(.minutes(1)))
    func slowSendThenSilence() async {
        let clock = HandClock()
        let socket = ScriptedSocket(sendDelay: .zero, holdsSend: true, endsReceiveOnClose: true)
        let engine = SpeechmaticsEngine(connector: ScriptedDialer([socket]), handshakeSeconds: 4, openingTimer: clock.timer, apiKey: { "sm-test" })
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        speech(microphone, seconds: 1)
        let fallbackFired = Flag()
        let giveUp = deadline { fallbackFired.set(); await socket.close() }
        let listening = Task { await listen(engine, audio) }
        let sending = await waitUntil(within: 30) { await !socket.attemptedTexts.isEmpty && clock.waiting == 1 }
        clock.advance(bySeconds: 3)
        await socket.releaseSend()
        let sendDone = await waitUntil(within: 30) { await socket.sendReturned }
        clock.advance(bySeconds: 0.9)
        let stillOpen = await !socket.isClosed
        clock.advance(bySeconds: 0.1)
        let heard = await listening.value
        giveUp.cancel()
        #expect(!fallbackFired.isSet)
        #expect(sending)
        #expect(sendDone)
        #expect(stillOpen)
        #expect(heard.error as? CloudSpeechError == .offline)
        #expect(await socket.isClosed)
        #expect(await socket.sentChunks == 0)
        microphone.finish()
    }

    @Test("an opening timer that fails for another reason than being stopped still closes the connection, as the opening time ending does", .timeLimit(.minutes(1)))
    func timerFailsThenSilence() async {
        let socket = ScriptedSocket(sendDelay: .zero, endsReceiveOnClose: true)
        let broken: SpeechmaticsEngine.OpeningTimer = { _ in { throw StreamGone() } }
        let engine = SpeechmaticsEngine(connector: ScriptedDialer([socket]), handshakeSeconds: 4, openingTimer: broken, apiKey: { "sm-test" })
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        speech(microphone, seconds: 1)
        let fallbackFired = Flag()
        let giveUp = deadline { fallbackFired.set(); await socket.close() }
        let heard = await listen(engine, audio)
        giveUp.cancel()
        #expect(!fallbackFired.isSet)
        #expect(heard.error as? CloudSpeechError == .offline)
        #expect(await socket.isClosed)
        microphone.finish()
    }

    @Test("a start heard before the opening time ends still releases the audio, and the connection is left open past that time", .timeLimit(.minutes(1)))
    func startHeardInTime() async {
        let clock = HandClock()
        let socket = ScriptedSocket(sendDelay: .zero, holdsSend: true, endsReceiveOnClose: true)
        let engine = SpeechmaticsEngine(connector: ScriptedDialer([socket]), handshakeSeconds: 1, openingTimer: clock.timer, apiKey: { "sm-test" })
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        speech(microphone, seconds: 1)
        let giveUp = deadline { await socket.close() }
        let listening = Task { await listen(engine, audio) }
        _ = await waitUntil(within: 30) { await !socket.attemptedTexts.isEmpty && clock.waiting == 1 }
        clock.advance(bySeconds: 0.3)
        await socket.releaseSend()
        clock.advance(bySeconds: 0.2)
        await socket.deliver(started)
        let sent = await waitUntil(within: 30) { await socket.sentChunks > 0 }
        clock.advance(bySeconds: 1.2)
        _ = await waitUntil(within: 30) { clock.waiting == 0 }
        let closedEarly = await waitUntil(within: 0.3) { await socket.isClosed }
        giveUp.cancel()
        listening.cancel()
        _ = await listening.value
        microphone.finish()
        #expect(sent)
        #expect(!closedEarly)
    }

    @Test("a start that a stopped earlier stream's connection delivers late does not release the next stream's opening watch", .timeLimit(.minutes(1)))
    func staleStartFromStoppedStream() async {
        let old = ScriptedSocket(sendDelay: .zero, endsReceiveOnClose: false)
        let next = ScriptedSocket(sendDelay: .zero, endsReceiveOnClose: true)
        let clock = HandClock()
        let engine = SpeechmaticsEngine(connector: ScriptedDialer([old, next]), handshakeSeconds: 1, openingTimer: clock.timer, apiKey: { "sm-test" })
        let (firstAudio, firstMicrophone) = AsyncStream<[Float]>.makeStream()
        let first = Task { await listen(engine, firstAudio) }
        let opened = await waitUntil(within: 30) { await !old.attemptedTexts.isEmpty }
        first.cancel()
        _ = await first.value
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        speech(microphone, seconds: 1)
        let fallbackFired = Flag()
        let giveUp = deadline { fallbackFired.set(); await next.close() }
        let second = Task { await listen(engine, audio) }
        let reopened = await waitUntil(within: 30) { await !next.attemptedTexts.isEmpty && clock.waiting == 2 }
        let framesBefore = await old.framesReturned
        await old.deliver(started)
        let processed = await waitUntil(within: 30) { await old.framesReturned > framesBefore }
        clock.advance(bySeconds: 1)
        let heard = await second.value
        giveUp.cancel()
        #expect(opened)
        #expect(reopened)
        #expect(processed)
        #expect(!fallbackFired.isSet)
        #expect(heard.error as? CloudSpeechError == .offline)
        #expect(await next.isClosed)
        microphone.finish()
        firstMicrophone.finish()
    }
}

private actor ScriptedSocket: HomeServerSocket {
    private let sendDelay: Duration
    private let holdsSend: Bool
    private let endsReceiveOnClose: Bool
    private var sendHeld: CheckedContinuation<Void, Never>?
    private var released = false
    private(set) var sendReturned = false
    private(set) var isClosed = false
    private(set) var attemptedTexts: [String] = []
    private(set) var sentChunks = 0
    private(set) var framesReturned = 0
    private var queue: [String] = []
    private var waiters: [CheckedContinuation<String, Error>] = []

    init(sendDelay: Duration, holdsSend: Bool = false, endsReceiveOnClose: Bool) {
        self.sendDelay = sendDelay
        self.holdsSend = holdsSend
        self.endsReceiveOnClose = endsReceiveOnClose
    }

    func deliver(_ frame: String) {
        if waiters.isEmpty { queue.append(frame) } else { waiters.removeFirst().resume(returning: frame) }
    }

    func send(text: String) async throws {
        attemptedTexts.append(text)
        if isClosed { throw StreamGone() }
        if holdsSend, !released {
            await withCheckedContinuation { sendHeld = $0 }
        } else {
            try? await Task.sleep(for: sendDelay)
        }
        sendReturned = true
        if isClosed { throw StreamGone() }
    }

    func releaseSend() {
        released = true
        sendHeld?.resume()
        sendHeld = nil
    }

    func send(data: Data) async throws {
        if isClosed { throw StreamGone() }
        sentChunks += 1
    }

    func receive() async throws -> String {
        if !queue.isEmpty { framesReturned += 1; return queue.removeFirst() }
        if isClosed && endsReceiveOnClose { throw StreamGone() }
        let frame = try await withCheckedThrowingContinuation { waiters.append($0) }
        framesReturned += 1
        return frame
    }

    func ping() async throws {
        if isClosed { throw StreamGone() }
    }

    func close() async {
        isClosed = true
        guard endsReceiveOnClose else { return }
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume(throwing: StreamGone()) }
    }
}

private final class ScriptedDialer: CloudSocketConnecting, @unchecked Sendable {
    private let lock = NSLock()
    private var sockets: [ScriptedSocket]

    init(_ sockets: [ScriptedSocket]) { self.sockets = sockets }

    func open(_ url: URL, headers: [String: String]) async throws -> any HomeServerSocket {
        try lock.withLock {
            guard !sockets.isEmpty else { throw StreamGone() }
            return sockets.removeFirst()
        }
    }
}

private final class UnopenedDialer: CloudSocketConnecting, @unchecked Sendable {
    private let socket: UnopenedSocket

    init(_ socket: UnopenedSocket) { self.socket = socket }

    func open(_ url: URL, headers: [String: String]) async throws -> any HomeServerSocket { socket }
}

/// A clock the test moves by hand, so an opening time passes without
/// anyone waiting for it.
private final class HandClock: @unchecked Sendable {
    private let lock = NSLock()
    private var now = 0.0
    private var sleepers: [(id: UUID, until: Double, resume: CheckedContinuation<Void, Error>)] = []

    var waiting: Int { lock.withLock { sleepers.count } }

    var timer: @Sendable (_ seconds: Double) -> @Sendable () async throws -> Void {
        { [self] seconds in
            let until = lock.withLock { now } + seconds
            return { [self] in try await wait(until: until) }
        }
    }

    private func wait(until: Double) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                enum Outcome { case due, cancelled, parked }
                let outcome = lock.withLock { () -> Outcome in
                    if Task.isCancelled { return .cancelled }
                    if now >= until { return .due }
                    sleepers.append((id, until, continuation))
                    return .parked
                }
                switch outcome {
                case .due: continuation.resume()
                case .cancelled: continuation.resume(throwing: CancellationError())
                case .parked: break
                }
            }
        } onCancel: {
            let gone = lock.withLock { () -> CheckedContinuation<Void, Error>? in
                guard let index = sleepers.firstIndex(where: { $0.id == id }) else { return nil }
                return sleepers.remove(at: index).resume
            }
            gone?.resume(throwing: CancellationError())
        }
    }

    func advance(bySeconds seconds: Double) {
        let due = lock.withLock { () -> [CheckedContinuation<Void, Error>] in
            now += seconds
            let ready = sleepers.filter { $0.until <= now + 1e-9 }.map(\.resume)
            sleepers.removeAll { $0.until <= now + 1e-9 }
            return ready
        }
        due.forEach { $0.resume() }
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}
