import Foundation
import Testing
@testable import OzenKit

private struct HandshakeFailed: Error {}

private actor HandshakeSocket: HomeServerSocket {
    private let handshakeWorks: Bool
    private var closed = false
    private var waiters: [CheckedContinuation<String, Error>] = []

    init(handshakeWorks: Bool) { self.handshakeWorks = handshakeWorks }

    func send(text: String) async throws {}

    func send(data: Data) async throws {}

    func receive() async throws -> String {
        if closed || !handshakeWorks { throw HandshakeFailed() }
        return try await withCheckedThrowingContinuation { waiters.append($0) }
    }

    func ping() async throws {
        if closed || !handshakeWorks { throw HandshakeFailed() }
    }

    func close() async {
        closed = true
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume(throwing: HandshakeFailed()) }
    }
}

private final class OneSocketDialer: CloudSocketConnecting, @unchecked Sendable {
    private let socket: HandshakeSocket
    init(_ socket: HandshakeSocket) { self.socket = socket }

    func open(_ url: URL, headers: [String: String]) async throws -> any HomeServerSocket { socket }
}

private final class Count: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func bump() { lock.withLock { value += 1 } }
    var current: Int { lock.withLock { value } }
}

@Suite("A cloud stream without a start reply says it is connected only once the handshake is done")
struct CloudStreamConnectedTests {
    @Test("a connection that opens and then fails its handshake is never reported connected", .timeLimit(.minutes(1)))
    func failedHandshakeIsNotConnected() async {
        let engine = AssemblyAIEngine(connector: OneSocketDialer(HandshakeSocket(handshakeWorks: false)), apiKey: { "aa-test" })
        let connected = Count()
        await engine.setConnectionReport { connected.bump() }
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        var failed = false
        do { for try await _ in engine.stream(languageCode: "en", audio: audio) {} } catch { failed = true }
        microphone.finish()
        #expect(failed)
        try? await Task.sleep(for: .milliseconds(200))
        #expect(connected.current == 0)
    }

    @Test("a connection whose handshake is done is reported connected once, before any caption", .timeLimit(.minutes(1)))
    func finishedHandshakeIsConnected() async {
        let engine = AssemblyAIEngine(connector: OneSocketDialer(HandshakeSocket(handshakeWorks: true)), apiKey: { "aa-test" })
        let connected = Count()
        await engine.setConnectionReport { connected.bump() }
        let (audio, microphone) = AsyncStream<[Float]>.makeStream()
        let run = Task { () -> Void in
            do { for try await _ in engine.stream(languageCode: "en", audio: audio) {} } catch {}
        }
        #expect(await waitUntil(within: 30) { connected.current == 1 })
        run.cancel()
        microphone.finish()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(connected.current == 1)
    }
}
