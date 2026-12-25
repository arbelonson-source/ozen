import Foundation
import Testing
@testable import OzenKit

private struct Closed: Error {}

private actor OneReplySocket: HomeServerSocket {
    let reply: String?
    private let afterEnd: [String]
    private var queue: [String] = []
    private var waiter: CheckedContinuation<String, Error>?
    private var isClosed = false

    init(reply: String?, afterEnd: [String] = []) {
        self.reply = reply
        self.afterEnd = afterEnd
    }

    func send(text: String) async throws {
        if isClosed { throw Closed() }
        if text == HomeServer.end {
            afterEnd.forEach(deliver)
            close()
        }
        guard text.contains(#""type":"hello""#), let reply else { return }
        deliver(reply)
    }

    private func deliver(_ frame: String) {
        if let waiter { self.waiter = nil; waiter.resume(returning: frame) } else { queue.append(frame) }
    }

    func send(data: Data) async throws {}

    func receive() async throws -> String {
        if !queue.isEmpty { return queue.removeFirst() }
        if isClosed { throw Closed() }
        return try await withCheckedThrowingContinuation { waiter = $0 }
    }

    func ping() async throws {}

    func close() {
        isClosed = true
        waiter?.resume(throwing: Closed())
        waiter = nil
    }
}

private struct OneSocketConnector: HomeServerConnecting {
    let socket: OneReplySocket
    func open(_ url: URL) async throws -> any HomeServerSocket { socket }
}

@Suite("Home computer protocol shared cases")
struct HomeServerProtocolSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/home-computer-protocol.json")

    private static func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    private static func list(_ table: [String: Any], _ key: String) -> [[String: Any]] {
        table[key] as! [[String: Any]]
    }

    private static func canonical(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "null" }
        let data = try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
        return String(decoding: data, as: UTF8.self)
    }

    private static func parsed(_ text: String) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
    }

    private static func text(of item: [String: Any]) -> String {
        if let raw = item["raw"] as? String { return raw }
        return String(decoding: try! JSONSerialization.data(withJSONObject: item["json"] ?? item["reply"] as Any, options: [.sortedKeys]), as: UTF8.self)
    }

    private static func view(_ message: HomeServerMessage?) -> [String: Any]? {
        switch message {
        case nil: return nil
        case .ready(let model, let release)?:
            return ["kind": "ready", "model": model, "release": release ?? NSNull(), "outOfDate": HomeServerRelease.isOutOfDate(release)]
        case .refused(let code, let detail)?:
            return ["kind": "refused", "code": code, "detail": detail]
        case .reportSaved(let name)?:
            return ["kind": "reportSaved", "name": name]
        case .text(let utterance, let text, let isFinal, let confidence, let segments, let voicedChunks)?:
            var view: [String: Any] = [
                "kind": "text", "utterance": utterance, "text": text, "final": isFinal,
                "confidence": confidence.map { Double($0) } ?? NSNull(),
                "segments": segments.map { list in
                    list.map { ["text": $0.text, "noSpeech": Double($0.noSpeechProb), "logprob": Double($0.avgLogprob), "compression": Double($0.compressionRatio)] as [String: Any] }
                } ?? NSNull(),
            ]
            if let voicedChunks { view["voicedChunks"] = voicedChunks }
            return view
        }
    }

    @Test("every hello the phone writes is the one in the table")
    func hellos() throws {
        for item in Self.list(try Self.table(), "phoneHellos") {
            let args = item["args"] as! [String: Any]
            let text = HomeServer.hello(
                token: args["token"] as! String,
                languageCode: args["language"] as! String,
                vocabulary: args["vocabulary"] as! [String],
                purpose: args["purpose"] as? String ?? "captions",
                client: args["client"] as? String ?? "",
                beam: (args["beam"] as? NSNumber)?.intValue
            )
            #expect(Self.canonical(Self.parsed(text)) == Self.canonical(item["expected"]), "\(item["name"] as! String)")
        }
    }

    @Test("every message the phone writes after the hello is the one in the table")
    func messages() throws {
        for item in Self.list(try Self.table(), "phoneMessages") {
            let args = item["args"] as! [String: Any]
            let text: String
            switch item["make"] as! String {
            case "vocabularyUpdate": text = HomeServer.vocabularyUpdate(args["terms"] as! [String])
            case "end": text = HomeServer.end
            case "report": text = HomeServer.report(args["text"] as! String)
            default: text = ""
            }
            #expect(Self.canonical(Self.parsed(text)) == Self.canonical(item["expected"]), "\(item["name"] as! String)")
        }
    }

    @Test("every chunk of audio the phone writes is the bytes in the table")
    func audio() throws {
        for item in Self.list(try Self.table(), "audio") {
            guard let samples = item["samples"] as? [Any] else { continue }
            let floats = samples.map { sample -> Float in
                if let word = sample as? String { return word == "nan" ? .nan : word == "inf" ? .infinity : -.infinity }
                return (sample as! NSNumber).floatValue
            }
            let hex = HomeServer.pcm16(floats).map { String(format: "%02x", $0) }.joined()
            #expect(hex == item["bytes"] as! String, "\(item["name"] as! String)")
        }
    }

    @Test("every frame the server can send is read as the table says")
    func frames() throws {
        let table = try Self.table()
        for item in Self.list(table, "serverFrames") + Self.list(table, "oddFrames") {
            let expected = (item["swift"] ?? item["decoded"]) as Any
            #expect(Self.canonical(Self.view(HomeServerMessage(json: Self.text(of: item)))) == Self.canonical(expected), "\(item["name"] as! String)")
            if item["swift"] != nil { #expect(item["reason"] != nil, "\(item["name"] as! String) differs on this platform without a reason") }
        }
    }

    @Test("every first reply to the hello ends the way the table says")
    func handshake() async throws {
        for item in Self.list(try Self.table(), "handshake") {
            let engine = HomeServerEngine(
                address: "10.0.0.5", token: { "1234" }, connector: OneSocketConnector(socket: OneReplySocket(reply: Self.text(of: item))),
                handshakeSeconds: 30, client: "Ozen 36, iOS 18.2"
            )
            let answer = await engine.checkAvailability(languageCode: "he")
            let outcome = item["outcome"] as! [String: Any]
            switch answer {
            case .available:
                #expect(outcome["result"] as! String == "available", "\(item["name"] as! String)")
            case .unavailable(let why):
                #expect(outcome["result"] as! String == why.kind.rawValue, "\(item["name"] as! String)")
                #expect(outcome["detail"] as? String == why.detail, "\(item["name"] as! String)")
            }
        }
    }

    /// What a person sees of these frames, sent one after another: each goes
    /// through the engine and then the pipeline's quiet-room guard.
    private static func shown(_ frames: [[String: Any]], names: [String], language: String) async throws -> [String] {
        var guardian = SilencePhraseGuard()
        guardian.setListedWords(names)
        var shown: [String] = []
        for frame in frames {
            let text = String(decoding: try JSONSerialization.data(withJSONObject: frame["json"] as Any, options: [.sortedKeys]), as: UTF8.self)
            let socket = OneReplySocket(reply: #"{"type":"ready","model":"m","version":1}"#, afterEnd: [text])
            let engine = HomeServerEngine(address: "10.0.0.5", token: { "1234" }, connector: OneSocketConnector(socket: socket), handshakeSeconds: 30, client: "")
            await engine.setVocabulary(names)
            let audio = AsyncStream<[Float]> { $0.finish() }
            let at = (frame["at"] as! NSNumber).doubleValue
            for try await token in engine.stream(languageCode: language, audio: audio) {
                if guardian.admits(token, at: at) { shown.append(token.text) }
            }
        }
        return shown
    }

    @Test("a line from the computer is shown or dropped as the table says, with its voice count and without one")
    func captions() async throws {
        let cases = Self.list(try Self.table(), "captions")
        for item in cases {
            let frames = item["frames"] as! [[String: Any]]
            let names = item["names"] as! [String]
            let language = item["language"] as! String
            let counted = try await Self.shown(frames, names: names, language: language)
            #expect(counted == item["shown"] as! [String], "\(item["name"] as! String)")
            var older: [[String: Any]] = []
            for frame in frames {
                var json = frame["json"] as! [String: Any]
                let count = json.removeValue(forKey: "voiced_chunks")
                #expect(count != nil, "\(item["name"] as! String) has a frame without a count")
                older.append(["at": frame["at"] as Any, "json": json])
            }
            let uncounted = try await Self.shown(older, names: names, language: language)
            #expect(uncounted == item["shownWithoutCount"] as! [String], "\(item["name"] as! String), from an older server")
        }
        #expect(cases.count > 10)
    }
}
