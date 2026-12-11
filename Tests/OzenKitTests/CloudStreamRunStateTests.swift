import Foundation
import Testing
@testable import OzenKit

private actor PingHoldingSocket: HomeServerSocket {
    private(set) var isClosed = false
    private(set) var pings = 0
    private var held: [CheckedContinuation<Void, Error>] = []
    private var waiters: [CheckedContinuation<String, Error>] = []

    func send(text: String) async throws {
        if isClosed { throw StreamGone() }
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
        pings += 1
        try await withCheckedThrowingContinuation { held.append($0) }
    }

    func answerPings() {
        let pending = held
        held = []
        pending.forEach { $0.resume() }
    }

    func close() async {
        isClosed = true
        let receives = waiters
        waiters = []
        receives.forEach { $0.resume(throwing: StreamGone()) }
    }
}

private final class TwoRunsDialer: CloudSocketConnecting, @unchecked Sendable {
    private let lock = NSLock()
    private var sockets: [PingHoldingSocket]

    init(_ sockets: [PingHoldingSocket]) { self.sockets = sockets }

    func open(_ url: URL, headers: [String: String]) async throws -> any HomeServerSocket {
        try lock.withLock {
            guard !sockets.isEmpty else { throw StreamGone() }
            return sockets.removeFirst()
        }
    }
}

@Suite("A cloud stream's connection checks belong to its own run")
struct CloudStreamRunStateTests {
    @Test("a ping the first run sent, answered after the second run began, does not count as the second run's answer", .timeLimit(.minutes(1)))
    func lateAnswerFromTheFirstRun() async {
        let first = PingHoldingSocket()
        let second = PingHoldingSocket()
        let engine = SonioxEngine(connector: TwoRunsDialer([first, second]), pingSeconds: 0.05, pongSeconds: 3_600, apiKey: { "sx-test" })
        let (firstAudio, firstMicrophone) = AsyncStream<[Float]>.makeStream()
        let firstRun = Task { () -> Void in
            do { for try await _ in engine.stream(languageCode: "he", audio: firstAudio) {} } catch {}
        }
        #expect(await waitUntil(within: 30) { await first.pings == 1 })
        firstRun.cancel()
        #expect(await waitUntil(within: 30) { await first.isClosed })
        firstMicrophone.finish()

        let (secondAudio, secondMicrophone) = AsyncStream<[Float]>.makeStream()
        let secondRun = Task { () -> Void in
            do { for try await _ in engine.stream(languageCode: "he", audio: secondAudio) {} } catch {}
        }
        #expect(await waitUntil(within: 30) { await second.pings == 1 })
        await first.answerPings()
        try? await Task.sleep(for: .milliseconds(600))
        #expect(await second.pings == 1)
        secondRun.cancel()
        secondMicrophone.finish()
        _ = await secondRun.value
    }
}
