import Foundation
import Network
import OzenKit
import OzenPlatform
import Testing

private final class LocalWebSocketServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "local-web-socket")

    init(greeting: [(Data, NWProtocolWebSocket.Opcode)]) throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.defaultProtocolStack.applicationProtocols.insert(NWProtocolWebSocket.Options(), at: 0)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [queue] connection in
            connection.start(queue: queue)
            for (content, opcode) in greeting {
                let context = NWConnection.ContentContext(identifier: "frame", metadata: [NWProtocolWebSocket.Metadata(opcode: opcode)])
                connection.send(content: content, contentContext: context, completion: .contentProcessed { _ in })
            }
        }
    }

    func start() async throws -> URL {
        let port: UInt16 = await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { [listener] state in
                guard case .ready = state else { return }
                listener.stateUpdateHandler = nil
                ready.resume(returning: listener.port?.rawValue ?? 0)
            }
            listener.start(queue: queue)
        }
        return try #require(URL(string: "ws://127.0.0.1:\(port)"))
    }

    func stop() { listener.cancel() }
}

@Suite("The home computer's socket", .timeLimit(.minutes(1)))
struct HomeServerSocketFramesTests {
    private static let frames: [(Data, NWProtocolWebSocket.Opcode)] = [
        (Data([1, 2]), .binary), (Data("one".utf8), .text), (Data([3, 4, 5]), .binary), (Data("two".utf8), .text),
    ]

    @Test func aCallGetsTextAndSoundInTheOrderTheyWereSent() async throws {
        let server = try LocalWebSocketServer(greeting: Self.frames)
        defer { server.stop() }
        let socket = try await URLSessionHomeServerConnector().open(try await server.start())
        var frames: [SocketFrame] = []
        for _ in Self.frames { frames.append(try await socket.receiveFrame()) }
        #expect(frames == [.data(Data([1, 2])), .text("one"), .data(Data([3, 4, 5])), .text("two")])
        await socket.close()
    }

    @Test func captionsStillGetTextAlone() async throws {
        let server = try LocalWebSocketServer(greeting: Self.frames)
        defer { server.stop() }
        let socket = try await URLSessionHomeServerConnector().open(try await server.start())
        #expect(try await socket.receive() == "one")
        #expect(try await socket.receive() == "two")
        await socket.close()
    }
}
