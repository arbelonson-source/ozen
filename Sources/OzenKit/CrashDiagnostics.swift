import Foundation

public struct CrashDiagnostic: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable {
        case crash, hang, cpu, disk
    }

    static let reasonLimit = 200
    static let frameLimit = 80
    public static let keptFrames = 5

    public let kind: Kind
    public let appVersion: String
    public let at: TimeInterval
    public let durationSeconds: Double?
    public let exceptionType: Int?
    public let exceptionCode: Int?
    public let signal: Int?
    public let terminationReason: String?
    public let frames: [String]

    public init(
        kind: Kind,
        appVersion: String,
        at: TimeInterval,
        durationSeconds: Double? = nil,
        exceptionType: Int? = nil,
        exceptionCode: Int? = nil,
        signal: Int? = nil,
        terminationReason: String? = nil,
        frames: [String]
    ) {
        self.kind = kind
        self.appVersion = Self.clean(appVersion, limit: Self.frameLimit)
        self.at = at
        self.durationSeconds = durationSeconds
        self.exceptionType = exceptionType
        self.exceptionCode = exceptionCode
        self.signal = signal
        self.terminationReason = terminationReason.map { Self.clean($0, limit: Self.reasonLimit) }
        self.frames = frames.prefix(Self.keptFrames).map { Self.clean($0, limit: Self.frameLimit) }
    }

    static func clean(_ text: String, limit: Int) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace }).map { word -> String in
            guard word.contains("/") else { return String(word) }
            return String(word.split(separator: "/").last ?? "")
        }
        return String(words.filter { !$0.isEmpty }.joined(separator: " ").prefix(limit))
    }
}

public enum CrashDiagnosticsText {
    public static func lines(_ entries: [CrashDiagnostic], utcOffsetAt: (TimeInterval) -> Int) -> [String] {
        entries.map { line($0, utcOffsetSeconds: utcOffsetAt($0.at)) }
    }

    static func line(_ entry: CrashDiagnostic, utcOffsetSeconds: Int) -> String {
        var parts = [timestamp(entry.at, utcOffsetSeconds: utcOffsetSeconds), entry.kind.rawValue]
        if let seconds = entry.durationSeconds {
            parts[1] += String(format: " %.1f s", seconds)
        }
        parts.append("app \(entry.appVersion)")
        let exception = [
            entry.exceptionType.map { "exception \($0)" },
            entry.exceptionCode.map { "code \($0)" },
            entry.signal.map { "signal \($0)" }
        ].compactMap { $0 }
        if !exception.isEmpty { parts.append(exception.joined(separator: " ")) }
        if let reason = entry.terminationReason, !reason.isEmpty { parts.append("reason \(reason)") }
        if !entry.frames.isEmpty { parts.append("frames " + entry.frames.joined(separator: " <- ")) }
        return parts.joined(separator: " | ")
    }

    static func timestamp(_ time: TimeInterval, utcOffsetSeconds: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: utcOffsetSeconds) ?? .gmt
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: time))
        return String(format: "%04d-%02d-%02d %02d:%02d:%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
    }
}

public final class CrashDiagnosticStore: @unchecked Sendable {
    public static let maximumEntries = 20
    public static let maximumBytes = 16_000

    private let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func entries() -> [CrashDiagnostic] {
        lock.lock()
        defer { lock.unlock() }
        return load()
    }

    public func add(_ entry: CrashDiagnostic) {
        lock.lock()
        defer { lock.unlock() }
        var all = load() + [entry]
        all = Array(all.suffix(Self.maximumEntries))
        while all.count > 1, encode(all).count > Self.maximumBytes {
            all.removeFirst()
        }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? encode(all).write(to: fileURL, options: .atomic)
    }

    private func load() -> [CrashDiagnostic] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder().decode([CrashDiagnostic].self, from: data)) ?? []
    }

    private func encode(_ all: [CrashDiagnostic]) -> Data {
        (try? JSONEncoder().encode(all)) ?? Data()
    }
}
