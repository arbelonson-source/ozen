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

/// Shared by every copy of one store: one look at the folder or change to it
/// at a time, and the conversations deleted since the app opened. A write
/// still waiting when its conversation went must not bring the sound back.
private final class ProblemAudioGate: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    var deleted: Set<UUID> = []
    /// See `ProblemAudioStore.owed`.
    var owed: Set<String> = []
    /// Requests whose words could not be removed. While the file of one
    /// stays, nothing carries it out, and no clip is added that it would
    /// take once the app opens again.
    var withdrawn: Set<String> = []

    func inTurn<T>(_ body: () -> T) -> T { lock.withLock(body) }
}

/// The sound kept with marked problems. Each conversation's clips lie in a
/// folder named by its ID. Clips of older versions lie loose beside those
/// folders and keep only their own deletion.
///
/// Before a conversation's words are removed, its folder is renamed to
/// `deleted-…`. What lies in such a folder is nobody's: it goes at once, or
/// at a later sweep when the phone refused or the app was ended.
///
/// Words never wait for the sound: should the phone refuse to move it, they
/// go and the request stays in a file beside the folder (see `owed`). Until
/// that file is gone no clip is written that carrying it out would remove.
public struct ProblemAudioStore: Sendable {
    public let directory: URL
    public let keep: Int
    private let gate = ProblemAudioGate()

    public init(directory: URL, keep: Int = 5) {
        self.directory = directory
        self.keep = keep
    }

    /// `conversation` is the one the sound was heard in.
    @discardableResult
    public func save(_ samples: [Float], sampleRate: Int, at date: Date, conversation: UUID? = nil) -> URL? {
        guard !samples.isEmpty else { return nil }
        return gate.inTurn {
            if let conversation, gate.deleted.contains(conversation) { return nil }
            emptyTrash()
            guard let owed = owed(), owed.isDisjoint(with: [Self.all, conversation?.uuidString ?? Self.all]) else { return nil }
            let folder = conversation.map(folder(of:)) ?? directory
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            excludeFromBackup(directory)
            if conversation != nil { excludeFromBackup(folder) }
            let url = folder.appendingPathComponent("problem-\(Self.nameFormatter().string(from: date)).wav")
            do {
                try WAVFile.pcm16(samples, sampleRate: sampleRate).write(to: url, options: .privateFile)
            } catch {
                return nil
            }
            // Never the clip just written: names follow the local clock, and one
            // set back (daylight saving ending, a flight west) names it oldest.
            for old in clips().filter({ $0.path != url.path }).dropFirst(max(keep - 1, 0)) {
                _ = deleteClip(old)
            }
            return url
        }
    }

    private func folder(of conversation: UUID) -> URL {
        directory.appendingPathComponent(conversation.uuidString, isDirectory: true)
    }

    private static func isClip(_ name: String) -> Bool { name.hasPrefix("problem-") && name.hasSuffix(".wav") }
    private static func isConversation(_ name: String) -> Bool { UUID(uuidString: name) != nil }
    private static func isTrash(_ name: String) -> Bool { name.hasPrefix("deleted-") && isConversation(String(name.dropFirst(8))) }
    /// The copy an atomic write leaves when the app is ended before it is moved into place.
    private static func isAbandonedCopy(_ name: String) -> Bool { name.hasPrefix(".dat.nosync") }

    // A missing folder is empty. An unreadable one must still offer a retry.
    private func names(in folder: URL) -> [String]? {
        let files = FileManager.default
        do {
            let attributes = try files.attributesOfItem(atPath: folder.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else { return nil }
            return try files.contentsOfDirectory(atPath: folder.path)
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return []
        } catch {
            return nil
        }
    }

    private func conversationFolders(_ names: [String]) -> [URL] {
        names.filter(Self.isConversation).map { directory.appendingPathComponent($0, isDirectory: true) }
    }

    /// Newest first.
    public func clips() -> [URL] {
        gate.inTurn {
            ([directory] + conversationFolders(names(in: directory) ?? [])).flatMap { folder in
                (names(in: folder) ?? []).filter(Self.isClip).map { folder.appendingPathComponent($0, isDirectory: false) }
            }
            .filter { (try? isRegularClip($0)) == true }
            .sorted { ($0.lastPathComponent, $0.path) > ($1.lastPathComponent, $1.path) }
        }
    }

    private func isRegularClip(_ url: URL) throws -> Bool {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return attributes[.type] as? FileAttributeType == .typeRegular
    }

    public func remove(_ url: URL) {
        gate.inTurn {
            guard clips().contains(url) else { return }
            _ = deleteClip(url)
        }
    }

    private func deleteClip(_ url: URL) -> Bool {
        do {
            guard try isRegularClip(url) else { return false }
            // Never recurse, even if a folder replaces the clip after the check.
            let gone = url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return false }
                return unlink(path) == 0 || errno == ENOENT
            }
            // Only a conversation's folder that is empty now goes with it.
            let folder = url.deletingLastPathComponent()
            if Self.isConversation(folder.lastPathComponent) { rmdir(folder.path) }
            return gone
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return true
        } catch {
            return false
        }
    }

    private static let all = "all"

    private func request(_ what: String) -> URL {
        directory.deletingLastPathComponent().appendingPathComponent("\(directory.lastPathComponent).delete-\(what)", isDirectory: false)
    }

    /// The deletions still to be carried out: `all`, or the ID of one
    /// conversation. Each is a file beside the folder, and kept in memory
    /// should the phone refuse the file. Nil when the phone can't tell.
    private func owed() -> Set<String>? {
        let prefix = request("").lastPathComponent
        do {
            let names = try FileManager.default.contentsOfDirectory(atPath: directory.deletingLastPathComponent().path)
            let found = names.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) }
            return gate.owed.union(found.filter { $0 == Self.all || Self.isConversation($0) })
        } catch CocoaError.fileReadNoSuchFile, CocoaError.fileNoSuchFile {
            return gate.owed
        } catch {
            return nil
        }
    }

    private func owe(_ what: String) {
        gate.owed.insert(what)
        try? Data().write(to: request(what))
    }

    private func settle(_ what: String) -> Bool {
        guard unlink(request(what).path) == 0 || errno == ENOENT else { return false }
        gate.owed.remove(what)
        gate.withdrawn.remove(what)
        return true
    }

    /// Carries out the deletions still owed, and returns what is left of them.
    private func catchUp() -> Set<String>? {
        if owed()?.contains(Self.all) == true { setAside() }
        for id in owed() ?? [] where id != Self.all {
            if gate.withdrawn.contains(id) || moveToTrash(id) { _ = settle(id) }
        }
        return owed()
    }

    /// Takes a conversation's sound out of use before its words go.
    func discard(_ conversation: UUID) {
        gate.inTurn {
            gate.deleted.insert(conversation)
            gate.withdrawn.remove(conversation.uuidString)
            if !moveToTrash(conversation.uuidString) { owe(conversation.uuidString) }
        }
    }

    /// Its words could not be removed after all: its sound comes back, and it
    /// can be marked again. False when the sound can't come back: then the
    /// next sweep takes it.
    func restore(_ conversation: UUID) -> Bool {
        gate.inTurn {
            let name = conversation.uuidString
            gate.deleted.remove(conversation)
            gate.owed.remove(name)
            gate.withdrawn.insert(name)
            _ = settle(name)
            return move("deleted-\(name)", to: name)
        }
    }

    private func moveToTrash(_ name: String) -> Bool { move(name, to: "deleted-\(name)") }

    private func move(_ name: String, to other: String) -> Bool {
        rename(directory.appendingPathComponent(name).path, directory.appendingPathComponent(other).path) == 0 || errno == ENOENT || errno == ENOTDIR
    }

    /// Removes what is nobody's any more: the sound of deleted conversations
    /// and copies of writes that were cut short. False when some of it stays.
    @discardableResult
    func emptyTrash() -> Bool {
        gate.inTurn {
            var empty = catchUp()?.isEmpty == true
            guard let names = names(in: directory) else { return false }
            for name in names where Self.isTrash(name) {
                do { try FileManager.default.removeItem(at: directory.appendingPathComponent(name)) } catch { empty = false }
            }
            for folder in [directory] + conversationFolders(names) {
                for name in self.names(in: folder) ?? [] where Self.isAbandonedCopy(name) {
                    if !deleteClip(folder.appendingPathComponent(name)) { empty = false }
                }
            }
            return empty
        }
    }

    public func hasPendingDeletion() -> Bool {
        gate.inTurn {
            owed()?.isEmpty != true || names(in: directory)?.contains { Self.isClip($0) || Self.isConversation($0) || Self.isTrash($0) || Self.isAbandonedCopy($0) } != false
        }
    }

    /// The first step of Delete all, before any words go. What can't be
    /// moved now is moved before anything else is done here.
    func setAside() {
        gate.inTurn {
            let names = names(in: directory)
            for name in names ?? [] where Self.isClip(name) { _ = deleteClip(directory.appendingPathComponent(name)) }
            var moved = names != nil
            for name in names ?? [] {
                guard let id = UUID(uuidString: name) else { continue }
                if moveToTrash(name) { gate.deleted.insert(id) } else { moved = false }
            }
            if moved { _ = settle(Self.all) } else { owe(Self.all) }
        }
    }

    @discardableResult
    public func deleteAll() -> Bool {
        gate.inTurn {
            setAside()
            emptyTrash()
            return !hasPendingDeletion()
        }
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

    private func excludeFromBackup(_ folder: URL) {
        #if canImport(Darwin)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var url = folder
        try? url.setResourceValues(values)
        #endif
    }

    /// Clips are her voice: they follow the same "delete after" choice as
    /// her saved conversations instead of staying on the phone for good.
    @discardableResult
    public func deleteClips(olderThan cutoff: TimeInterval) -> Int {
        gate.inTurn { clips(olderThan: cutoff).filter(deleteClip).count }
    }

    func clips(olderThan cutoff: TimeInterval) -> [URL] {
        let formatter = Self.nameFormatter()
        return clips().filter { clip in
            let stamp = clip.deletingPathExtension().lastPathComponent.dropFirst("problem-".count)
            return formatter.date(from: String(stamp)).map { $0.timeIntervalSince1970 < cutoff } ?? false
        }
    }

    private static func nameFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter
    }
}
