import Foundation

/// What happened to the captions, kept on disk.
///
/// `PipelineEventLog` lives in memory: when iOS ends the app, or she closes
/// it after an evening that went badly, the account of that evening is gone
/// before anyone can read it. This keeps the same kind of lines (and the
/// slower facts around them: which model and microphone, how long the model
/// took to load, heat, the app leaving the screen) in a small file, so the
/// diagnostics report can still say what happened last time.
///
/// Writes go through a private queue: a line is a few dozen bytes, but the
/// callers are on the main actor in the middle of captioning.
///
/// Lines are held in a memory buffer and only actually written to disk in
/// batches (`flushDelay` apart, or sooner if `entries()` is asked for
/// them), instead of opening, seeking and closing a `FileHandle` for every
/// single line: during captioning the journal is appended to constantly
/// (a line per token, per stat), and unbuffered disk I/O for each one would
/// waste battery and flash wear for no benefit anyone reads in real time.
/// `flushDelay` bounds what a crash could lose; `entries()` always flushes
/// first, so it never misses a line that was already asked to be appended.
public final class SessionJournal: @unchecked Sendable {
    public static let maximumBytes = 96_000
    public static let keptLines = 500
    static let textLimit = 400
    static let flushDelay: TimeInterval = 2

    public struct Entry: Sendable, Equatable {
        public let at: TimeInterval
        public let text: String
    }

    private let fileURL: URL
    /// One queue for every journal, so two of them on one file (tests, or a
    /// second one made by mistake) still write and read in order. Also
    /// guards the pending-lines buffers below, which are keyed by file
    /// rather than by instance for the same reason: a line appended by one
    /// instance must be visible to `entries()` on another instance opened
    /// on the same file right after (e.g. across a simulated relaunch).
    private static let queue = DispatchQueue(label: "ozen.session-journal", qos: .utility)
    /// Only ever touched while running on `queue`, which is what actually
    /// makes these safe to share; `nonisolated(unsafe)` because that
    /// discipline is external to what the compiler can see.
    nonisolated(unsafe) private static var pendingLines: [URL: [String]] = [:]
    nonisolated(unsafe) private static var flushScheduled: Set<URL> = []

    private let flushAfter: TimeInterval
    private let rewrite: (Data, URL) throws -> Void

    public convenience init(fileURL: URL) {
        self.init(fileURL: fileURL, flushAfter: Self.flushDelay)
    }

    /// `flushAfter` is how long a first buffered line waits before the timed
    /// write; tests pass a very long one so that write never races them.
    init(fileURL: URL, flushAfter: TimeInterval, rewrite: @escaping (Data, URL) throws -> Void = { try $0.write(to: $1, options: .privateFile) }) {
        self.rewrite = rewrite
        self.fileURL = fileURL
        self.flushAfter = flushAfter
    }

    public func append(_ text: String, at time: TimeInterval) {
        let singleLine = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
        let clipped = singleLine.count > Self.textLimit ? String(singleLine.prefix(Self.textLimit)) + "…" : singleLine
        let line = "\(String(format: "%.2f", time))\t\(clipped)\n"
        Self.queue.async { [fileURL, flushAfter] in
            Self.pendingLines[fileURL, default: []].append(line)
            guard !Self.flushScheduled.contains(fileURL) else { return }
            Self.flushScheduled.insert(fileURL)
            Self.queue.asyncAfter(deadline: .now() + flushAfter) {
                Self.flushScheduled.remove(fileURL)
                Self.flush(fileURL)
            }
        }
    }

    /// Writes what is buffered now, for the moment iOS may end the app
    /// before the delayed write would run.
    public func flush() {
        Self.queue.sync { Self.flush(fileURL) }
    }

    /// Everything kept, oldest first. Flushes anything buffered first, so
    /// this always sees every line already asked to be appended; lines a
    /// full phone refused are listed from where they wait, or the report
    /// sent from Diagnostics left out the problem she had just marked.
    public func entries() -> [Entry] {
        Self.queue.sync {
            Self.flush(fileURL)
            return Self.read(fileURL) + Self.parse(Self.pendingLines[fileURL, default: []].joined())
        }
    }

    /// Writes every buffered line for `fileURL` in one batch. Must only be
    /// called on `queue`.
    private static func flush(_ fileURL: URL) {
        guard let lines = pendingLines.removeValue(forKey: fileURL), !lines.isEmpty else { return }
        // A full phone refuses the write; a problem she just marked would
        // go with it while the screen said it was saved. Kept for the next
        // flush instead, no more than the file itself would keep.
        guard write(lines.joined(), to: fileURL) else {
            pendingLines[fileURL] = Array((lines + pendingLines[fileURL, default: []]).suffix(keptLines))
            return
        }
    }

    /// Takes out every kept line `shouldRemove` picks, whether still
    /// buffered or on disk; the rest stay, in order.
    @discardableResult
    public func removeEntries(where shouldRemove: (String) -> Bool) -> Bool {
        remove { _, text in shouldRemove(text) }
    }

    /// A deleted conversation takes the caption lines marked problems
    /// kept of it. A block whose header names the conversation is tied by
    /// that identity, whatever the clock says. An older block, with no id,
    /// is tied by the moment it was marked, inside the conversation's
    /// start up to where the next saved conversation starts (`nextStartedAt`,
    /// in the journal's hundredths, so a mark in that same hundredth stays),
    /// or with no end when none follows or it is still running: the saved
    /// end time may be only the newest caption's, and a mark in the quiet
    /// after it is still this conversation's. Events, headers and stats stay.
    public func removeCaptionLines(of summary: TranscriptSessionSummary, running: Bool, nextStartedAt: TimeInterval? = nil) {
        removeCaptionLines(ofAll: [(summary, running, nextStartedAt)])
    }

    /// Several deleted conversations at once, the journal read and written
    /// once for all of them: each line goes by the same rules as above.
    public func removeCaptionLines(ofAll removed: [(summary: TranscriptSessionSummary, running: Bool, nextStartedAt: TimeInterval?)]) {
        guard !removed.isEmpty else { return }
        let ids = Set(removed.map(\.summary.id))
        let windows = removed.map { $0.summary.journalWindow(running: $0.running, nextStartedAt: $0.nextStartedAt) }
        _ = removeCaptionLines(ids: ids, windows: windows)
    }

    public func removeCaptionLines(conversationIDs: Set<UUID>) {
        _ = removeCaptionLines(ids: conversationIDs, windows: [])
    }

    func removeCaptionLines(ids: Set<UUID>, windows: [(start: TimeInterval, end: TimeInterval?)], checkOnly: Bool = false) -> Bool {
        guard !ids.isEmpty || !windows.isEmpty else { return true }
        var ranges: [Range<TimeInterval>] = []
        for window in windows.sorted(by: { $0.start < $1.start }) {
            let end = window.end ?? .infinity
            guard end > window.start else { continue }
            if let last = ranges.last, window.start <= last.upperBound {
                ranges[ranges.count - 1] = last.lowerBound..<max(end, last.upperBound)
            } else {
                ranges.append(window.start..<end)
            }
        }
        var blockConversation: UUID?
        return remove(checkOnly: checkOnly) { at, text in
            if ProblemSnapshot.isHeader(text) {
                blockConversation = ProblemSnapshot.conversationID(inHeader: text)
                return false
            }
            guard ProblemSnapshot.isCaptionLine(text) else { return false }
            if let owner = ProblemSnapshot.conversationID(inCaptionLine: text) ?? blockConversation { return ids.contains(owner) }
            var low = 0
            var high = ranges.count
            while low < high {
                let middle = (low + high) / 2
                if ranges[middle].upperBound <= at { low = middle + 1 } else { high = middle }
            }
            return low < ranges.count && ranges[low].contains(at)
        }
    }

    @discardableResult
    private func remove(checkOnly: Bool = false, where shouldRemove: (TimeInterval, String) -> Bool) -> Bool {
        Self.queue.sync {
            Self.flush(fileURL)
            let entries: [Entry]
            do {
                entries = Self.parse(String(decoding: try Data(contentsOf: fileURL), as: UTF8.self))
            } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
                entries = []
            } catch {
                return false
            }
            let kept = entries.filter { !shouldRemove($0.at, $0.text) }
            if checkOnly { return kept.count == entries.count && Self.pendingLines[fileURL, default: []].isEmpty }
            if let pending = Self.pendingLines[fileURL] {
                Self.pendingLines[fileURL] = pending.filter { line in
                    guard let tab = line.firstIndex(of: "\t"), let at = TimeInterval(line[..<tab]) else { return true }
                    return !shouldRemove(at, String(line[line.index(after: tab)...].dropLast()))
                }
            }
            guard kept.count < entries.count else { return true }
            let text = kept.map { "\(String(format: "%.2f", $0.at))\t\($0.text)\n" }.joined()
            do {
                try rewrite(Data(text.utf8), fileURL)
                Self.excludeFromBackup(fileURL)
                return true
            } catch {
                return false
            }
        }
    }

    /// "2026-09-18 14:02:07 listening", oldest first.
    public func reportLines(utcOffsetSeconds: Int) -> [String] {
        reportLines(utcOffsetAt: { _ in utcOffsetSeconds })
    }

    /// Each line at the offset its own moment had: the journal keeps days
    /// of lines, and today's offset put those from before a daylight-saving
    /// change an hour off.
    public func reportLines(utcOffsetAt offset: (TimeInterval) -> Int) -> [String] {
        Self.format(entries(), utcOffsetAt: offset)
    }

    /// What a report for whoever helps her carries: every line the journal
    /// has, but caption rows only from the newest marked problem, the ones
    /// the screen said were saved. Rows of older problems, whose
    /// conversations may have been deleted since, stay on the phone.
    public func helperReportLines(utcOffsetAt offset: (TimeInterval) -> Int) -> [String] {
        let all = entries()
        let newestMarked = all.lastIndex { $0.text.hasPrefix(ProblemSnapshot.headerPrefix) }
        let kept = all.enumerated().filter { index, entry in
            newestMarked.map { index > $0 } == true || !ProblemSnapshot.isCaptionLine(entry.text)
        }.map(\.element)
        return Self.format(kept, utcOffsetAt: offset)
    }

    private static func format(_ entries: [Entry], utcOffsetAt offset: (TimeInterval) -> Int) -> [String] {
        entries.map { entry in
            let seconds = offset(entry.at)
            return "\(formattedDay(entry.at, utcOffsetSeconds: seconds)) \(TranscriptHistoryStore.formattedClockTime(entry.at, utcOffsetSeconds: seconds)) \(entry.text)"
        }
    }

    private static func write(_ line: String, to fileURL: URL) -> Bool {
        let manager = FileManager.default
        if !manager.fileExists(atPath: fileURL.path) {
            try? manager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            _ = manager.createFile(atPath: fileURL.path, contents: nil, attributes: privateFileAttributes)
            excludeFromBackup(fileURL)
        }
        guard let handle = try? FileHandle(forUpdating: fileURL) else { return false }
        defer { try? handle.close() }
        guard let end = try? handle.seekToEnd() else { return false }
        var data = Data(line.utf8)
        // A last line cut off by the app being killed or the disk filling
        // mid-write has no newline: the next line was glued onto it, and
        // the two read back as one garbled entry.
        if end > 0, (try? handle.seek(toOffset: end - 1)) != nil,
           let last = try? handle.read(upToCount: 1), last != Data("\n".utf8) {
            data.insert(UInt8(ascii: "\n"), at: 0)
        }
        guard (try? handle.seekToEnd()) != nil, (try? handle.write(contentsOf: data)) != nil else { return false }
        // Checked against the size after this write, not before: a
        // buffered flush can write many lines at once, and a batch alone
        // can carry the file past the limit in a single call.
        if end + UInt64(data.count) > UInt64(maximumBytes) {
            try? handle.close()
            // Down to half, not to just under the limit, or every line
            // after the first trim would rewrite the whole file.
            var budget = maximumBytes / 2
            var kept: [String] = []
            for entry in read(fileURL).suffix(keptLines).reversed() {
                let line = "\(String(format: "%.2f", entry.at))\t\(entry.text)\n"
                budget -= line.utf8.count
                if budget < 0 { break }
                kept.append(line)
            }
            try? Data(kept.reversed().joined().utf8).write(to: fileURL, options: .privateFile)
            // The atomic rewrite is a new file, without the old one's flag.
            excludeFromBackup(fileURL)
        }
        return true
    }

    /// Marked problems carry caption lines, and the screen says they stay
    /// on the phone, like the audio clips: no iCloud or computer backup.
    private static func excludeFromBackup(_ fileURL: URL) {
        #if canImport(Darwin)
        var url = fileURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        #endif
    }

    private static func read(_ fileURL: URL) -> [Entry] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return parse(String(decoding: data, as: UTF8.self))
    }

    private static func parse(_ text: String) -> [Entry] {
        text
            .split(separator: "\n")
            .compactMap { line in
                let parts = line.split(separator: "\t", maxSplits: 1)
                guard parts.count == 2, let at = TimeInterval(parts[0]) else { return nil }
                return Entry(at: at, text: String(parts[1]))
            }
    }

    static func formattedDay(_ timestamp: TimeInterval, utcOffsetSeconds: Int) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: utcOffsetSeconds) ?? TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: timestamp))
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
