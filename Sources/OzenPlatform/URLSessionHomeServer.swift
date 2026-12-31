import Foundation
import OzenKit

public struct URLSessionHomeServerConnector: HomeServerConnecting, CloudSocketConnecting {
    public init() {}

    public func open(_ url: URL) async throws -> any HomeServerSocket {
        try await open(url, headers: [:])
    }

    public func open(_ url: URL, headers: [String: String]) async throws -> any HomeServerSocket {
        try await open(url, headers: headers, pinnedTo: nil)
    }

    /// The pin makes this one connection trust the paired computer's own
    /// certificate; no other connection is affected.
    public func open(_ url: URL, pinnedTo pin: String?) async throws -> any HomeServerSocket {
        try await open(url, headers: [:], pinnedTo: pin)
    }

    private func open(_ url: URL, headers: [String: String], pinnedTo pin: String?) async throws -> any HomeServerSocket {
        var request = URLRequest(url: url)
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        var session = URLSession.shared
        var delegate: PinnedTrustDelegate?
        if let pin {
            let pinned = PinnedTrustDelegate(pin: pin)
            delegate = pinned
            session = URLSession(configuration: .default, delegate: pinned, delegateQueue: nil)
        }
        let task = session.webSocketTask(with: request)
        task.maximumMessageSize = 1 << 20
        task.resume()
        return URLSessionHomeServerSocket(task: task, pinned: delegate.map { ($0, session) })
    }
}

final class URLSessionHomeServerSocket: HomeServerSocket, @unchecked Sendable {
    private let task: URLSessionWebSocketTask
    private let pinned: (delegate: PinnedTrustDelegate, session: URLSession)?

    init(task: URLSessionWebSocketTask, pinned: (delegate: PinnedTrustDelegate, session: URLSession)? = nil) {
        self.task = task
        self.pinned = pinned
    }

    func send(text: String) async throws {
        do {
            try await task.send(.string(text))
        } catch {
            throw reason(for: error)
        }
    }

    func send(data: Data) async throws {
        do {
            try await task.send(.data(data))
        } catch {
            throw reason(for: error)
        }
    }

    func receive() async throws -> String {
        while true {
            if case .text(let text) = try await receiveFrame() { return text }
        }
    }

    func receiveFrame() async throws -> SocketFrame {
        while true {
            let message: URLSessionWebSocketTask.Message
            do {
                message = try await task.receive()
            } catch {
                throw reason(for: error)
            }
            switch message {
            case .string(let text): return .text(text)
            case .data(let data): return .data(data)
            @unknown default: continue
            }
        }
    }

    func ping() async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            task.sendPing { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            }
        }
    }

    func close() async {
        task.cancel(with: .normalClosure, reason: nil)
        pinned?.session.finishTasksAndInvalidate()
    }

    /// A close with a code, or an HTTP answer that never became a
    /// connection, says more than the error URLSession throws for it.
    private func reason(for error: any Error) -> any Error {
        if pinned?.delegate.sawMismatch == true {
            pinned?.session.invalidateAndCancel()
            return CertificateMismatch()
        }
        if task.closeCode != .invalid {
            return SocketClosed(code: task.closeCode.rawValue, reason: String(decoding: task.closeReason ?? Data(), as: UTF8.self))
        }
        if let answer = task.response as? HTTPURLResponse, answer.statusCode != 101 {
            return SocketRefused(status: answer.statusCode)
        }
        return error
    }
}
