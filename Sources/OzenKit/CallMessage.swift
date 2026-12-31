import CoreFoundation
import Foundation

/// What the home computer says about calls. Anything unknown or malformed
/// is no message at all: the line carries on as if it never came.
enum CallMessage: Sendable, Equatable {
    /// The answer to the hello; no path when the computer's Ozen is from
    /// before calls.
    case ready(path: String?)
    case refused(code: String)
    case link(path: String)
    case ringing(IncomingCall)
    case connected(id: String)
    /// The longest call the computer allows is nearly over.
    case ending(id: String)
    case ended(id: String, CallEndReason)
    /// Every few seconds while a call rings or goes on here. Computers from
    /// before it never say so.
    case alive
    /// Whether ordinary calls can get here; see `CallReach`.
    case reach(CallReach)

    static let longestName = 40
    static let longestText = 500

    init?(json: String) {
        guard let data = json.data(using: .utf8),
              let frame = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = frame["type"] as? String
        else { return nil }
        switch type {
        case "ready":
            let calls = frame["calls"] as? [String: Any]
            self = .ready(path: Self.path(calls?["path"]))
        case "error":
            self = .refused(code: frame["code"] as? String ?? "")
        case "alive": self = .alive
        case "call_status":
            guard let line = Self.flag(frame["line"]), let push = Self.flag(frame["push"]) else { return nil }
            self = .reach(CallReach(line: line, push: push))
        case "link":
            guard let path = Self.path(frame["path"]) else { return nil }
            self = .link(path: path)
        case "call":
            guard let id = frame["id"] as? String, !id.isEmpty, let state = frame["state"] as? String else { return nil }
            switch state {
            case "ringing":
                let source = (frame["source"] as? String).flatMap(CallSource.init(rawValue:)) ?? .link
                self = .ringing(IncomingCall(id: id, name: Self.plain(frame["name"] as? String ?? ""), source: source, from: Self.phoneNumber(frame["from"])))
            case "connected": self = .connected(id: id)
            case "ending": self = .ending(id: id)
            // An end is an end, whatever a newer computer calls the reason.
            case "ended": self = .ended(id: id, (frame["reason"] as? String).flatMap(CallEndReason.init(rawValue:)) ?? .lineLost)
            default: return nil
            }
        default: return nil
        }
    }

    /// A real true or false: a number is none, though it would convert.
    private static func flag(_ value: Any?) -> Bool? {
        guard let value = value as? NSNumber, CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return value.boolValue
    }

    /// The link's own part of the address. It ends up in a link the person
    /// sends to their family, so only the shape the computer makes counts.
    private static func path(_ value: Any?) -> String? {
        guard let path = value as? String, path.hasPrefix("/call/") else { return nil }
        let key = path.dropFirst("/call/".count)
        let allowed = key.unicodeScalars.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || $0.properties.numericType != nil || $0 == "-" || $0 == "_") }
        return (16...64).contains(key.count) && allowed ? path : nil
    }

    /// A name as one short line with nothing in it that hides or reorders
    /// other text: a stranger typed it. The computer does the same; the
    /// phone doesn't count on it.
    static func plain(_ text: String) -> String {
        var words = "".unicodeScalars
        for scalar in text.unicodeScalars.prefix(longestName * 8) {
            switch scalar.properties.generalCategory {
            case .spaceSeparator, .lineSeparator, .paragraphSeparator: words.append(" ")
            case .control: if (0x09...0x0D).contains(scalar.value) || (0x1C...0x1F).contains(scalar.value) || scalar.value == 0x85 { words.append(" ") }
            // Joiners are part of spelling in some languages and of some emoji.
            case .format: if scalar.value == 0x200C || scalar.value == 0x200D { words.append(scalar) }
            case .surrogate, .privateUse: break
            default: words.append(blankLetters.contains(scalar.value) ? " " : scalar)
            }
        }
        let line = String(words).split(separator: " ").joined(separator: " ").unicodeScalars.prefix(longestName)
        let shows = line.contains { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .spaceSeparator, .nonspacingMark, .spacingMark, .enclosingMark, .unassigned: false
            default: true
            }
        }
        return shows ? String(String.UnicodeScalarView(line)).trimmingCharacters(in: .whitespaces) : ""
    }

    /// A number to dial, or nothing: a caller who hides theirs can arrive
    /// as a word.
    static func phoneNumber(_ value: Any?) -> String? {
        guard let text = value as? String else { return nil }
        let number = text.filter { !" -().".contains($0) }
        let digits = number.hasPrefix("+") ? number.dropFirst() : Substring(number)
        return (2...20).contains(digits.count) && digits.allSatisfy { $0.isASCII && ($0.isNumber || $0 == "*" || $0 == "#") } ? number : nil
    }

    private static let blankLetters: Set<UInt32> = [0x115F, 0x1160, 0x2800, 0x3164, 0xFFA0]

    // MARK: - What the phone says

    static func hello(token: String, client: String, name: String) -> String {
        var fields: [String: Any] = ["type": "hello", "version": HomeServer.protocolVersion, "token": token, "purpose": "calls", "client": client]
        let shown = plain(name)
        if !shown.isEmpty { fields["name"] = shown }
        return encode(fields)
    }

    static func answer(_ id: String) -> String { encode(["type": "answer", "id": id]) }
    static func decline(_ id: String) -> String { encode(["type": "decline", "id": id]) }
    static func hangUp(_ id: String) -> String { encode(["type": "hang_up", "id": id]) }
    static let newLink = #"{"type":"new_link"}"#

    static func device(pushToken: String?, sandbox: Bool) -> String {
        guard let pushToken else { return #"{"push":null,"type":"device"}"# }
        return encode(["type": "device", "push": pushToken, "sandbox": sandbox])
    }

    /// The computer cuts a text past `longestText`, so a longer one goes as
    /// several, split between words: nothing the person typed is lost.
    static func say(_ id: String, _ text: String) -> [String] {
        parts(of: text).map { encode(["type": "say", "id": id, "text": $0]) }
    }

    static func parts(of text: String) -> [String] {
        var parts: [String] = []
        var rest = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars)
        while rest.count > longestText {
            let cut = rest[..<longestText].lastIndex { $0.properties.isWhitespace }.flatMap { $0 > 0 ? $0 : nil } ?? longestText
            parts.append(string(rest[..<cut]))
            rest = Array(string(rest[cut...]).unicodeScalars)
        }
        if !rest.isEmpty { parts.append(string(rest[...])) }
        return parts.filter { !$0.isEmpty }
    }

    /// The end of it when it is long: the caller checks the words they said
    /// last.
    static func heard(_ id: String, _ text: String) -> String {
        encode(["type": "heard", "id": id, "text": string(Array(text.unicodeScalars).suffix(longestText))])
    }

    private static func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func encode(_ fields: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// The link the person hands out, or why there is none: a browser gives a
/// page the microphone only over https with a certificate it trusts, and a
/// relative can only open an address that works outside the home.
enum CallLink {
    static func url(address: String, pin: String?, path: String) -> URL? {
        guard pin == nil, let base = HomeServer.url(from: address), base.scheme?.lowercased() == "wss",
              let host = base.host?.lowercased(), host.hasSuffix(".ts.net") || !HomeServer.isPrivate(host: host)
        else { return nil }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = host
        if let port = base.port, port != 443 { parts.port = port }
        parts.path = path
        return parts.url
    }
}

/// A call's sound on the wire: 16-bit little-endian PCM, 20 to 200 ms a
/// frame.
enum CallPCM {
    static let shortestFrame = 320
    static let longestFrame = 3_200
    static let mostBytes = 32_000

    /// Nil for a frame that can't be sound.
    static func samples(_ data: Data) -> [Float]? {
        guard !data.isEmpty, data.count <= mostBytes, data.count.isMultiple(of: 2) else { return nil }
        var samples = [Float]()
        samples.reserveCapacity(data.count / 2)
        var low: UInt8?
        for byte in data {
            guard let first = low else { low = byte; continue }
            samples.append(Float(Int16(bitPattern: UInt16(first) | (UInt16(byte) << 8))) / 32_768)
            low = nil
        }
        return samples
    }

    /// Microphones deliver chunks of any size: `waiting` takes them, and
    /// gives whole frames back once there is enough for one.
    static func frames(from waiting: inout [Float]) -> [Data] {
        var frames: [Data] = []
        while waiting.count >= shortestFrame {
            let count = min(waiting.count, longestFrame)
            frames.append(HomeServer.pcm16(Array(waiting.prefix(count))))
            waiting.removeFirst(count)
        }
        return frames
    }
}
