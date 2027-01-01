import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public struct RecentAudio: Sendable {
    public let capacity: Int
    private var storage: [Float]
    private var next = 0
    private var isFull = false

    public init(seconds: Double, sampleRate: Double) {
        capacity = max(1, Int(seconds * sampleRate))
        storage = [Float](repeating: 0, count: capacity)
    }

    public var count: Int { isFull ? capacity : next }
    public private(set) var totalAppended = 0

    public mutating func append(_ samples: [Float]) {
        totalAppended += samples.count
        let tail = samples.count > capacity ? samples.suffix(capacity) : samples[...]
        guard !tail.isEmpty else { return }
        let sanitized = tail.map { $0.isFinite ? $0 : 0 }
        let firstCount = min(sanitized.count, capacity - next)
        storage.replaceSubrange(next..<(next + firstCount), with: sanitized[..<firstCount])
        let secondCount = sanitized.count - firstCount
        if secondCount > 0 {
            storage.replaceSubrange(0..<secondCount, with: sanitized[firstCount...])
            next = secondCount
            isFull = true
        } else {
            next += firstCount
            if next == capacity {
                next = 0
                isFull = true
            }
        }
    }

    public func samples() -> [Float] {
        guard isFull else { return Array(storage[..<next]) }
        var result: [Float] = []
        result.reserveCapacity(capacity)
        result.append(contentsOf: storage[next...])
        result.append(contentsOf: storage[..<next])
        return result
    }

    public func tail(since position: Int, maxSamples: Int) -> [Float] {
        let wanted = min(max(totalAppended - position, 0), maxSamples, count)
        guard wanted > 0 else { return [] }
        return Array(samples().suffix(wanted))
    }

    public mutating func clear() {
        next = 0
        isFull = false
    }
}

/// The recent audio of a captions session, kept as each chunk arrives from
/// the microphone rather than as the voice reader takes it: what waited for
/// the reader while it worked on a voice was missing from a marked
/// problem's clip and from the home computer's replay, and was never kept
/// at all when the session ended first. The audio fan-out appends on its own
/// task while the pipeline reads on the main actor, hence the lock.
///
/// Each fan-out appends as a writer of its own. Only the newest writer is
/// kept: a fan-out that a pause, a failure or a stop cancelled can still be
/// handing over a chunk, which must not land among the next session's audio.
public final class SharedRecentAudio: @unchecked Sendable {
    private let lock = NSLock()
    private var audio: RecentAudio
    private var writers = 0

    public init(seconds: Double, sampleRate: Double) {
        audio = RecentAudio(seconds: seconds, sampleRate: sampleRate)
    }

    /// A new writer, for a fan-out about to start: from now on only its
    /// chunks are kept. The next writer, or a clear, moves past it.
    public func newWriter() -> Int {
        lock.withLock {
            writers += 1
            return writers
        }
    }

    public var totalAppended: Int { lock.withLock { audio.totalAppended } }

    public func append(_ samples: [Float], writer: Int) {
        lock.withLock {
            guard writer == writers else { return }
            audio.append(samples)
        }
    }

    public func samples() -> [Float] { lock.withLock { audio.samples() } }

    public func tail(since position: Int, maxSamples: Int) -> [Float] {
        lock.withLock { audio.tail(since: position, maxSamples: maxSamples) }
    }

    /// `tail`, with the position just after its last sample, both read under
    /// one hold of the lock so a chunk arriving between them cannot shift it.
    public func tailAndEnd(since position: Int, maxSamples: Int) -> (samples: [Float], end: Int) {
        lock.withLock { (audio.tail(since: position, maxSamples: maxSamples), audio.totalAppended) }
    }

    public func clear() {
        lock.withLock {
            audio.clear()
            writers += 1
        }
    }
}

/// The conversations deleted since the app opened. Writing a clip and
/// deleting a conversation's clips take turns here: a write still waiting
/// when its conversation went must not bring the sound back.
private final class DeletedConversations: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: Set<UUID> = []

    func withLock<T>(_ body: (inout Set<UUID>) -> T) -> T {
        lock.withLock { body(&ids) }
    }
}

public struct ProblemAudioStore: Sendable {
    public let directory: URL
    public let keep: Int
    private let deleted = DeletedConversations()

    public init(directory: URL, keep: Int = 5) {
        self.directory = directory
        self.keep = keep
    }

    /// `conversation` is the one the sound was heard in. The clip carries it
    /// in its name, so it goes when that conversation is deleted. Clips of
    /// older versions name none and keep only their own deletion.
    @discardableResult
    public func save(_ samples: [Float], sampleRate: Int, at date: Date, conversation: UUID? = nil) -> URL? {
        guard !samples.isEmpty else { return nil }
        return deleted.withLock { gone in
            if let conversation, gone.contains(conversation) { return nil }
            return write(samples, sampleRate: sampleRate, at: date, conversation: conversation)
        }
    }

    private func write(_ samples: [Float], sampleRate: Int, at date: Date, conversation: UUID?) -> URL? {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        excludeFromBackup()
        let owner = conversation.map { "-\($0.uuidString)" } ?? ""
        let url = directory.appendingPathComponent("problem-\(Self.nameFormatter().string(from: date))\(owner).wav")
        do {
            try WAVFile.pcm16(samples, sampleRate: sampleRate).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return nil
        }
        // Never the clip just written: names follow the local clock, and one
        // set back (daylight saving ending, a flight west) names it oldest.
        for old in clips().filter({ $0.lastPathComponent != url.lastPathComponent }).dropFirst(max(keep - 1, 0)) {
            _ = deleteClip(old)
        }
        return url
    }

    // A missing folder is empty. An unreadable one must still offer a retry.
    private func clipCandidates() -> [URL]? {
        let files = FileManager.default
        do {
            let attributes = try files.attributesOfItem(atPath: directory.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else { return nil }
            return try files.contentsOfDirectory(atPath: directory.path)
                .filter { $0.hasPrefix("problem-") && $0.hasSuffix(".wav") }
                .sorted(by: >)
                .map { directory.appendingPathComponent($0, isDirectory: false) }
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return []
        } catch {
            return nil
        }
    }

    public func clips() -> [URL] {
        (clipCandidates() ?? []).filter { (try? isRegularClip($0)) == true }
    }

    private func isRegularClip(_ url: URL) throws -> Bool {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return attributes[.type] as? FileAttributeType == .typeRegular
    }

    public func remove(_ url: URL) {
        guard clipCandidates()?.contains(url) == true else { return }
        _ = deleteClip(url)
    }

    private func deleteClip(_ url: URL) -> Bool {
        do {
            guard try isRegularClip(url) else { return false }
            // Never recurse, even if a folder replaces the clip after the check.
            return url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return false }
                return unlink(path) == 0 || errno == ENOENT
            }
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return true
        } catch {
            return false
        }
    }

    private static func nameParts(_ clip: URL) -> (stamp: String, conversation: UUID?) {
        let name = String(clip.deletingPathExtension().lastPathComponent.dropFirst("problem-".count))
        guard name.count == 54, name.dropFirst(17).first == "-", let id = UUID(uuidString: String(name.suffix(36))) else { return (name, nil) }
        return (String(name.prefix(17)), id)
    }

    /// The moment in a clip's name, without the conversation it belongs to.
    public static func stamp(of clip: URL) -> String { nameParts(clip).stamp }

    /// The conversations that still have a clip here.
    func conversations() -> Set<UUID> {
        Set((clipCandidates() ?? []).compactMap { Self.nameParts($0).conversation })
    }

    private func clips(of conversations: Set<UUID>) -> [URL]? {
        clipCandidates()?.filter { Self.nameParts($0).conversation.map(conversations.contains) == true }
    }

    func hasClips(of conversations: Set<UUID>) -> Bool {
        clips(of: conversations)?.isEmpty != true
    }

    /// Takes the clips of deleted conversations, and refuses any still
    /// waiting to be written. False when one could not go.
    func deleteClips(of conversations: Set<UUID>) -> Bool {
        guard !conversations.isEmpty else { return true }
        return deleted.withLock { gone in
            gone.formUnion(conversations)
            return clips(of: conversations)?.filter { !deleteClip($0) }.isEmpty == true
        }
    }

    public func hasPendingDeletion() -> Bool {
        clipCandidates()?.isEmpty != true
    }

    @discardableResult
    public func deleteAll() -> Bool {
        guard let candidates = clipCandidates() else { return false }
        var success = true
        for clip in candidates where !deleteClip(clip) { success = false }
        return success && !hasPendingDeletion()
    }

    /// The screen says clips stay on the phone only; an iCloud or computer
    /// backup would otherwise copy them off it.
    public var isExcludedFromBackup: Bool {
        #if canImport(Darwin)
        return (try? directory.resourceValues(forKeys: [.isExcludedFromBackupKey]))?.isExcludedFromBackup == true
        #else
        return false
        #endif
    }

    private func excludeFromBackup() {
        #if canImport(Darwin)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = directory
        try? url.setResourceValues(values)
        #endif
    }

    /// Clips are her voice: they follow the same "delete after" choice as
    /// her saved conversations instead of staying on the phone for good.
    @discardableResult
    public func deleteClips(olderThan cutoff: TimeInterval) -> Int {
        clips(olderThan: cutoff).filter(deleteClip).count
    }

    func clips(olderThan cutoff: TimeInterval) -> [URL] {
        let formatter = Self.nameFormatter()
        return clips().filter { clip in
            formatter.date(from: Self.stamp(of: clip)).map { $0.timeIntervalSince1970 < cutoff } ?? false
        }
    }

    private static func nameFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter
    }
}
