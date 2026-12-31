import Foundation
import Testing
@testable import OzenKit

/// Time that only moves when a test says so.
final class StepClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time = 0.0
    private var sleepers: [UUID: (until: Double, wait: Double, done: CheckedContinuation<Void, any Error>)] = [:]
    private var cancelled: Set<UUID> = []

    var now: Double { lock.withLock { time } }

    /// How long each sleeper asked for, shortest first.
    var waits: [Double] { lock.withLock { sleepers.values.map(\.wait).sorted() } }

    func sleep(_ duration: Duration) async throws {
        let id = UUID()
        let wait = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                let gone = lock.withLock {
                    if cancelled.remove(id) != nil { return true }
                    sleepers[id] = (time + wait, wait, done)
                    return false
                }
                if gone { done.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let sleeper = lock.withLock {
                let sleeper = sleepers.removeValue(forKey: id)
                if sleeper == nil { cancelled.insert(id) }
                return sleeper
            }
            sleeper?.done.resume(throwing: CancellationError())
        }
    }

    func pass(_ seconds: Double) {
        let due = lock.withLock {
            time += seconds
            let due = sleepers.filter { $0.value.until <= time + 1e-9 }
            due.keys.forEach { sleepers[$0] = nil }
            return due.values.sorted { $0.until < $1.until }
        }
        due.forEach { $0.done.resume() }
    }
}

extension CallSound {
    /// Heard by the microphone at this moment.
    func sendRoom(_ samples: [Float]) {
        sendRoom(RecordedChunk(samples: samples, began: ProcessInfo.processInfo.systemUptime))
    }
}

/// The home computer's end of a call line, played by a test.
final class CallSocket: HomeServerSocket, @unchecked Sendable {
    struct Closed: Error {}

    private let lock = NSLock()
    private var texts: [String] = []
    private var data: [Data] = []
    private var queue: [SocketFrame] = []
    private var reader: CheckedContinuation<SocketFrame, any Error>?
    private var closed = false
    private var answering = true
    private var taking = true
    private var pinged = 0
    private let helloReply: String?

    static let path = "/call/AbCdEfGhIjKlMnOpQrStUv"
    static let ready = #"{"type":"ready","version":1,"server":"1.0","model":"","calls":{"protocol":1,"path":"\#(path)"}}"#

    init(helloReply: String? = CallSocket.ready) { self.helloReply = helloReply }

    var isClosed: Bool { lock.withLock { closed } }
    var pings: Int { lock.withLock { pinged } }
    var sentSound: [Data] { lock.withLock { data } }
    var sentTexts: [String] { lock.withLock { texts } }
    var answersPings: Bool {
        get { lock.withLock { answering } }
        set { lock.withLock { answering = newValue } }
    }

    /// False for a connection that is stuck: nothing more fits into it.
    var takesSound: Bool {
        get { lock.withLock { taking } }
        set { lock.withLock { taking = newValue } }
    }

    /// Everything after the hello, as "type id".
    var said: [String] { sentTexts.dropFirst().map { Self.short($0) } }

    static func short(_ text: String) -> String {
        let fields = (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]) ?? [:]
        return [fields["type"], fields["id"]].compactMap { $0 as? String }.joined(separator: " ")
    }

    func call(_ id: String, _ state: String, _ more: String = "") {
        deliver(.text(#"{"type":"call","id":"\#(id)","state":"\#(state)"\#(more)}"#))
    }

    func deliver(_ frame: SocketFrame) {
        let reader = lock.withLock {
            defer { self.reader = nil }
            if self.reader == nil { queue.append(frame) }
            return self.reader
        }
        reader?.resume(returning: frame)
    }

    func drop() {
        let reader = lock.withLock {
            closed = true
            defer { self.reader = nil }
            return self.reader
        }
        reader?.resume(throwing: Closed())
    }

    func send(text: String) async throws {
        try lock.withLock {
            if closed { throw Closed() }
            texts.append(text)
        }
        if text.contains(#""type":"hello""#), let helloReply { deliver(.text(helloReply)) }
    }

    func send(data: Data) async throws {
        while !takesSound { try await Task.sleep(for: .milliseconds(1)) }
        try lock.withLock {
            if closed { throw Closed() }
            self.data.append(data)
        }
    }

    func receive() async throws -> String {
        while true { if case .text(let text) = try await receiveFrame() { return text } }
    }

    func receiveFrame() async throws -> SocketFrame {
        try await withCheckedThrowingContinuation { reader in
            let now: Result<SocketFrame, any Error>? = lock.withLock {
                if !queue.isEmpty { return .success(queue.removeFirst()) }
                if closed { return .failure(Closed()) }
                self.reader = reader
                return nil
            }
            if let now { reader.resume(with: now) }
        }
    }

    func ping() async throws {
        let answers = try lock.withLock {
            if closed { throw Closed() }
            pinged += 1
            return answering
        }
        if !answers { try await Task.sleep(for: .seconds(3_600)) }
    }

    func close() async { drop() }
}

final class CallConnector: HomeServerConnecting, @unchecked Sendable {
    private let lock = NSLock()
    private var next: [Result<CallSocket, any Error>]
    private var opened: [(url: URL, pin: String?)] = []

    init(_ next: [Result<CallSocket, any Error>]) { self.next = next }
    convenience init(_ sockets: CallSocket...) { self.init(sockets.map { .success($0) }) }

    var urls: [String] { lock.withLock { opened.map(\.url.absoluteString) } }
    var pins: [String?] { lock.withLock { opened.map(\.pin) } }

    func open(_ url: URL) async throws -> any HomeServerSocket { try await open(url, pinnedTo: nil) }

    func open(_ url: URL, pinnedTo pin: String?) async throws -> any HomeServerSocket {
        let result = lock.withLock {
            opened.append((url, pin))
            return next.isEmpty ? .failure(URLError(.cannotConnectToHost)) : next.removeFirst()
        }
        return try result.get()
    }
}

/// Waits for what other tasks still have to do. Only the outcome is
/// checked, so a slow machine makes a test slower, not wrong.
@MainActor
func soon(_ what: Comment, sourceLocation: SourceLocation = #_sourceLocation, _ holds: @MainActor () -> Bool) async {
    if await !eventually(holds) { Issue.record("never came: \(what)", sourceLocation: sourceLocation) }
}
