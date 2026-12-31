import Foundation

/// Counts, per conversation file, the writes any store on one folder has made.
/// An autosave memory trusts its entry only while the count is what it was when
/// the entry was made: a rename through another store to a title of the same
/// length, within the clock's resolution, leaves the file's date and size as
/// they were, and the count is then the only thing that shows the change.
final class TranscriptFolderEdits: @unchecked Sendable {
    private let lock = NSLock()
    private var epoch = 0
    private var counts: [String: Int] = [:]

    func version(of key: String) -> (epoch: Int, count: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (epoch, counts[key] ?? 0)
    }

    static let trackedLimit = 512

    var trackedKeys: Int {
        lock.lock()
        defer { lock.unlock() }
        return counts.count
    }

    func bump(_ key: String) {
        lock.lock()
        if counts.count >= Self.trackedLimit, counts[key] == nil {
            epoch += 1
            counts.removeAll()
        }
        counts[key, default: 0] += 1
        lock.unlock()
    }

    func bumpAll() {
        lock.lock()
        epoch += 1
        lock.unlock()
    }
}

/// What the last save of each recent conversation wrote (its name and the
/// engine, microphone and language of its first save), with the file's date and size
/// then, and when its History caches were last rebuilt. Each
/// `TranscriptHistoryStore` has its own, which stores on one folder keep
/// honest through a shared `TranscriptFolderEdits`; a file changed since, by
/// anything, no longer matches its date and size and is read again.
final class TranscriptAutosaveMemory: @unchecked Sendable {
    struct Remembered {
        let title: String?
        let titleIsAutomatic: Bool
        let engine: TranscriptionEngineKind
        let modelVariant: String?
        let inputName: String?
        let languageCode: String?
        let utcOffsetSeconds: Int?
        let timeZoneIdentifier: String?
        let modifiedAt: Date
        let size: Int
        let version: (epoch: Int, count: Int)
    }

    private let edits: TranscriptFolderEdits
    private let lock = NSLock()
    private var entries: [String: Remembered] = [:]
    private var order: [String] = []
    private var lastRefresh: [String: Date] = [:]
    private var readCount = 0
    private var refreshCount = 0
    private var writtenByteCount = 0
    private var recordReadCount = 0

    init(edits: TranscriptFolderEdits = TranscriptFolderEdits()) {
        self.edits = edits
    }

    var reads: Int { locked { readCount } }
    var refreshes: Int { locked { refreshCount } }
    var recordReads: Int { locked { recordReadCount } }

    var writtenBytes: Int { locked { writtenByteCount } }

    func countWritten(_ bytes: Int) { locked { writtenByteCount += bytes } }
    func countRead() { locked { readCount += 1 } }
    func countRefresh() { locked { refreshCount += 1 } }
    func countRecordRead() { locked { recordReadCount += 1 } }

    func remembered(_ url: URL) -> Remembered? {
        let key = url.lastPathComponent
        let stamp = Self.stamp(of: url)
        return locked {
            guard let entry = entries[key] else { return nil }
            let version = edits.version(of: key)
            guard let stamp, stamp.modifiedAt == entry.modifiedAt, stamp.size == entry.size,
                  version.epoch == entry.version.epoch, version.count == entry.version.count else {
                drop(key)
                return nil
            }
            touch(key)
            return entry
        }
    }

    func remember(_ record: TranscriptSessionRecord, at url: URL) {
        guard let stamp = Self.stamp(of: url) else { return }
        let key = url.lastPathComponent
        let entry = Remembered(
            title: record.title,
            titleIsAutomatic: record.titleIsAutomatic,
            engine: record.engine,
            modelVariant: record.modelVariant,
            inputName: record.inputName,
            languageCode: record.languageCode,
            utcOffsetSeconds: record.utcOffsetSeconds,
            timeZoneIdentifier: record.timeZoneIdentifier,
            modifiedAt: stamp.modifiedAt,
            size: stamp.size,
            version: edits.version(of: key)
        )
        locked {
            entries[key] = entry
            touch(key)
            while order.count > TranscriptHistoryStore.rememberedConversations {
                drop(order[0])
            }
        }
    }

    func forget(_ url: URL) {
        edits.bump(url.lastPathComponent)
        locked { drop(url.lastPathComponent) }
    }

    func forgetAll() {
        edits.bumpAll()
        locked {
            entries.removeAll()
            order.removeAll()
        }
    }

    func cacheRefreshDue(_ url: URL, at now: Date) -> Bool {
        let key = url.lastPathComponent
        return locked {
            if let last = lastRefresh[key] {
                let age = now.timeIntervalSince(last)
                if age >= 0, age < TranscriptHistoryStore.cacheRefreshInterval { return false }
            }
            if lastRefresh.count >= TranscriptHistoryStore.rememberedConversations * 4 {
                lastRefresh.removeAll()
            }
            lastRefresh[key] = now
            return true
        }
    }

    private func touch(_ key: String) {
        order.removeAll { $0 == key }
        order.append(key)
    }

    private func drop(_ key: String) {
        entries[key] = nil
        order.removeAll { $0 == key }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private static func stamp(of url: URL) -> (modifiedAt: Date, size: Int)? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modifiedAt = attributes[.modificationDate] as? Date,
              let size = (attributes[.size] as? NSNumber)?.intValue
        else { return nil }
        return (modifiedAt, size)
    }
}

/// The encoded lines of the conversation a store saved last, so its next
/// autosave encodes only the lines that are new or changed.
///
/// Every twenty seconds the autosave encoded the whole conversation again:
/// after three hours about a megabyte, a quarter of a second each time and
/// growing with the talk, though only the last line or two had changed. Each
/// line's encoding is kept with the line it was made from and used again only
/// for a line equal to it in every field, its letters compared as stored (two
/// spellings of "é" are equal strings but are written apart) and its numbers
/// bit for bit (0 and -0 are equal but are written apart); any other line is
/// encoded afresh. Write the metadata first so a file cut off in a line
/// still has the conversation's ID, start time and title. The array stays
/// last on every save so adding a line changes only the end of the file.
final class TranscriptEncodedLines: @unchecked Sendable {
    private static let segmentsField = Data(#","segments":"#.utf8)
    private static let emptyLines = segmentsField + Data("[]".utf8)

    static let keptOutputLimit = 32 * 1024 * 1024

    private let lock = NSLock()
    private let outputLimit: Int
    private var conversation: UUID?
    private var lines: [UUID: (line: SavedSegment, data: Data)] = [:]
    private var count = 0
    private var output: (id: UUID, data: Data)?

    init(outputLimit: Int = TranscriptEncodedLines.keptOutputLimit) {
        self.outputLimit = outputLimit
    }

    var heldOutputBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return output?.data.count ?? 0
    }

    /// What the last `encode` produced, if it was this conversation.
    func lastOutput(of id: UUID) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard let output, output.id == id else { return nil }
        return output.data
    }

    /// Lines encoded so far, for tests.
    var encodes: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    /// Lets go of the lines of a deleted conversation (of whichever is held,
    /// without an id), so its words don't stay in memory.
    func forget(_ id: UUID? = nil) {
        lock.lock()
        defer { lock.unlock() }
        guard id == nil || conversation == id else { return }
        conversation = nil
        lines = [:]
        output = nil
    }

    func encode(_ record: TranscriptSessionRecord) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        let data = try encodeLocked(record)
        output = data.count <= outputLimit ? (record.id, data) : nil
        return data
    }

    private func encodeLocked(_ record: TranscriptSessionRecord) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var shellRecord = record
        shellRecord.segments = []
        let shell = try encoder.encode(shellRecord)
        guard !record.segments.isEmpty,
              let found = shell.range(of: Self.emptyLines),
              shell.range(of: Self.emptyLines, in: (found.lowerBound + 1)..<shell.endIndex) == nil
        else {
            conversation = nil
            lines = [:]
            count += record.segments.count
            return try encoder.encode(record)
        }
        let known = conversation == record.id ? lines : [:]
        var next: [UUID: (line: SavedSegment, data: Data)] = [:]
        next.reserveCapacity(record.segments.count)
        var parts: [Data] = []
        parts.reserveCapacity(record.segments.count)
        var size = shell.count + record.segments.count
        for line in record.segments {
            let data: Data
            if let kept = known[line.id], Self.encodesSame(kept.line, line) {
                data = kept.data
            } else {
                data = try encoder.encode(line)
                count += 1
            }
            next[line.id] = (line, data)
            parts.append(data)
            size += data.count
        }
        conversation = record.id
        lines = next
        var out = Data(capacity: size)
        out.append(shell[..<found.lowerBound])
        out.append(shell[found.upperBound..<(shell.endIndex - 1)])
        out.append(Self.segmentsField)
        out.append(UInt8(ascii: "["))
        for (index, part) in parts.enumerated() {
            if index > 0 { out.append(UInt8(ascii: ",")) }
            out.append(part)
        }
        out.append(contentsOf: "]}".utf8)
        return out
    }

    /// Edits keep fields written by newer versions, including any inside a line.
    static func encodeEdited(_ object: [String: Any]) throws -> Data {
        guard object.count > 1, let segments = object["segments"] as? [Any] else {
            return try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        }
        var metadata = object
        metadata.removeValue(forKey: "segments")
        var out = try JSONSerialization.data(withJSONObject: metadata, options: .sortedKeys)
        let rows = try JSONSerialization.data(withJSONObject: segments, options: .sortedKeys)
        out.reserveCapacity(out.count + segmentsField.count + rows.count)
        out.removeLast()
        out.append(segmentsField)
        out.append(rows)
        out.append(UInt8(ascii: "}"))
        return out
    }

    private static func encodesSame(_ a: SavedSegment, _ b: SavedSegment) -> Bool {
        a == b
            && a.text.utf8.elementsEqual(b.text.utf8)
            && sameLetters(a.speakerName, b.speakerName)
            && sameLetters(a.scoredBy?.model, b.scoredBy?.model)
            && sameLetters(a.languageCode, b.languageCode)
            && a.startTimestamp.bitPattern == b.startTimestamp.bitPattern
            && a.confidence?.bitPattern == b.confidence?.bitPattern
    }

    private static func sameLetters(_ a: String?, _ b: String?) -> Bool {
        switch (a, b) {
        case (nil, nil): true
        case let (a?, b?): a.utf8.elementsEqual(b.utf8)
        default: false
        }
    }
}

/// The search form of each line of the conversation a store saved last, so
/// its next rebuild of History's search text works out only the lines that
/// are new or changed.
///
/// Every two minutes of captions, and when one ended, the whole conversation
/// went through `normalizedForSearch` again: over a second at 20,000 lines on
/// a laptop, growing with the talk, and any save or History read waiting its
/// turn on the writer's queue waited for it too. A form is used again only
/// for the same text stored the same way (two spellings of "é" are equal
/// strings but are worked out apart); the form of a line of the conversation
/// held is kept until the next save of it, and only the forms that save used
/// are kept after it.
final class TranscriptSearchLines: @unchecked Sendable {
    private let lock = NSLock()
    private var conversation: UUID?
    private var forms: [String: (said: String, form: String)] = [:]

    /// Lets go of the lines of a deleted conversation (of whichever is held,
    /// without an id), so its words don't stay in memory.
    func forget(_ id: UUID? = nil) {
        lock.lock()
        defer { lock.unlock() }
        guard id == nil || conversation == id else { return }
        conversation = nil
        forms = [:]
    }

    func searchableText(of record: TranscriptSessionRecord) -> String {
        lock.lock()
        defer { lock.unlock() }
        let known = conversation == record.id ? forms : [:]
        var next: [String: (said: String, form: String)] = [:]
        next.reserveCapacity(known.count + 1)
        let text = TranscriptHistoryStore.searchableText(of: record) { said in
            if let kept = next[said] ?? known[said], kept.said.utf8.elementsEqual(said.utf8) {
                next[said] = kept
                return kept.form
            }
            let form = TranscriptHistoryStore.normalizedForSearch(said)
            if next[said] == nil { next[said] = (said, form) }
            return form
        }
        conversation = record.id
        forms = next
        return text
    }
}
