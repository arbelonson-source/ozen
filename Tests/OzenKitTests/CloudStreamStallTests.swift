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

@Suite("A live cloud connection that stays open but stops answering is closed, so the phone's model can take over")
struct CloudStreamStallTests {
    private let frames = SonioxSpeechTests.frames

    private func speech(_ microphone: AsyncStream<[Float]>.Continuation, seconds: Double) {
        for _ in 0..<Int(seconds * 10) {
            microphone.yield((0..<1_600).map { $0 % 2 == 0 ? 0.2 : -0.2 })
        }
    }

    private func silence(_ microphone: AsyncStream<[Float]>.Continuation, seconds: Double) {
        for _ in 0..<Int(seconds * 10) {
            microphone.yield([Float](repeating: 0, count: 1_600))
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

    @Test("speech going out with no reply for the stall time, while pings are still answered, ends the stream as a service that did not answer in time, the line on screen marked cut", .timeLimit(.minutes(1)))
    func speechWithNoReply() async {
        let socket = StreamSocket(onConfig: [frames[0]])
        let soniox = SonioxEngine(connector: StreamDialer(socket), pingSeconds: 0.05, pongSeconds: 5, stallSeconds: 1, apiKey: { "sx-test" })
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        let listening = Task { await listen(soniox, audio) }
        let giveUp = deadline { await socket.drop() }
        speech(microphone, seconds: 3)
        let heard = await listening.value
        giveUp.cancel()
        #expect(heard.error as? CloudSpeechError == .timedOut)
        #expect(heard.tokens.map(\.text) == ["מה", CaptionStabilizer.markingCutOff("מה")])
        #expect(await socket.isClosed)
        microphone.finish()
    }

    @Test("a quiet room with no reply keeps the connection open, and replies coming while someone talks keep it open too", .timeLimit(.minutes(1)))
    func quietOrAnswered() async {
        let quietSocket = StreamSocket(afterEnd: [frames.last!])
        let quiet = SonioxEngine(connector: StreamDialer(quietSocket), stallSeconds: 1, apiKey: { "sx-test" })
        let (quietAudio, quietMicrophone) = AsyncStream<[Float]>.makeStream()
        let quietListening = Task { await listen(quiet, quietAudio) }
        silence(quietMicrophone, seconds: 3)
        quietMicrophone.finish()
        #expect(await quietListening.value.error == nil)

        let socket = StreamSocket(afterEnd: [frames.last!])
        let soniox = SonioxEngine(connector: StreamDialer(socket), stallSeconds: 1, apiKey: { "sx-test" })
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        let listening = Task { await listen(soniox, audio) }
        let giveUp = deadline { microphone.finish() }
        for _ in 0..<6 {
            speech(microphone, seconds: 0.6)
            #expect(await waitUntil { await socket.sentChunks > 0 })
            await socket.deliver(frames[0])
            try? await Task.sleep(for: .milliseconds(100))
        }
        microphone.finish()
        let heard = await listening.value
        giveUp.cancel()
        #expect(heard.error == nil)
    }

    @Test("an opening that never finishes, the settings never taken, ends the stream as no internet within the opening time", .timeLimit(.minutes(1)))
    func settingsNeverTaken() async {
        let socket = UnopenedSocket()
        let dialer = UnopenedDialer(socket)
        let engine = SonioxEngine(connector: dialer, handshakeSeconds: 0.2, apiKey: { "sx-test" })
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        speech(microphone, seconds: 1)
        let began = ContinuousClock.now
        let giveUp = deadline { await socket.close() }
        let heard = await listen(engine, audio)
        giveUp.cancel()
        #expect(ContinuousClock.now - began < .seconds(10))
        #expect(heard.error as? CloudSpeechError == .offline)
        #expect(await socket.isClosed)
        microphone.finish()
    }

    @Test("Speechmatics taking the settings and never saying it has started ends the stream as no internet within the opening time", .timeLimit(.minutes(1)))
    func neverStarted() async {
        let socket = StreamSocket(endsAudio: { $0.contains("EndOfStream") })
        let engine = SpeechmaticsEngine(connector: StreamDialer(socket), handshakeSeconds: 0.2, apiKey: { "sm-test" })
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        speech(microphone, seconds: 1)
        let began = ContinuousClock.now
        let giveUp = deadline { await socket.drop() }
        let heard = await listen(engine, audio)
        giveUp.cancel()
        #expect(ContinuousClock.now - began < .seconds(10))
        #expect(heard.error as? CloudSpeechError == .offline)
        #expect(await socket.isClosed)
        #expect(await socket.sentChunks == 0)
        microphone.finish()
    }
}

private final class UnopenedDialer: CloudSocketConnecting, @unchecked Sendable {
    private let socket: UnopenedSocket

    init(_ socket: UnopenedSocket) { self.socket = socket }

    func open(_ url: URL, headers: [String: String]) async throws -> any HomeServerSocket { socket }
}
