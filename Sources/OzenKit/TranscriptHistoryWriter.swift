import Dispatch
import Foundation

/// Writes conversations to history away from the caption screen's thread.
///
/// The periodic autosave re-encodes the whole conversation, which for a
/// long afternoon with the family is enough work to stutter the captions
/// if it runs on the main thread every twenty seconds. Autosaves therefore
/// go to a serial queue and return at once.
///
/// Saves that matter right now (listening stopped, the app is leaving the
/// screen, a conversation break) wait instead: they queue behind any
/// autosave still in flight, so an older autosave can never land on top
/// of the final version of a conversation.
///
/// An autosave identical to what this writer last wrote is skipped: in a
/// quiet room the conversation doesn't change for hours, and writing the
/// same file again every twenty seconds only spends battery.
///
/// An autosave of a conversation still open rebuilds History's summary and
/// search text at most every two minutes (see `TranscriptHistoryStore.save`);
/// one that has ended always does.
public final class TranscriptHistoryWriter: Sendable {
    private let store: TranscriptHistoryStore
    private let queue: DispatchQueue
    private let failure = FailureBox()
    private let lastWritten = WrittenRecord()
    private let pendingRenames = PendingRenames()
    private let pendingSaves = PendingSaves()

    /// Why the most recent save or rename didn't reach the disk (a full
    /// phone, most likely), or nil when it did. Autosaves have no one to
    /// report to when they fail; without this a conversation could stop
    /// being saved with nothing on screen saying so.
    public var lastFailure: String? { failure.value }

    private let log: @Sendable (String) -> Void

    /// `log` hears of a delete the phone refused, in words that name the file and never what the conversation said.
    public init(
        store: TranscriptHistoryStore,
        queue: DispatchQueue = DispatchQueue(label: "ozen.history-writer", qos: .utility),
        log: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.store = store
        self.queue = queue
        self.log = log
    }

    /// Queues a save and returns immediately. `finished` runs on the
    /// writer's queue once the save is done, with `lastFailure` already
    /// saying how it went.
    public func saveInBackground(_ record: TranscriptSessionRecord, finished: (@Sendable () -> Void)? = nil) {
        saveInBackground(making: { record }, finished: finished)
    }

    /// `saveInBackground(_:finished:)` of a record `make` makes on the
    /// writer's queue, in turn with the rest, so a long conversation's
    /// record is not made on the thread that asks. `make` reads only what
    /// can't change meanwhile.
    public func saveInBackground(making make: @escaping @Sendable () -> TranscriptSessionRecord, onlyIfPresent: Bool = false, finished: (@Sendable () -> Void)? = nil) {
        queue.async { [store, failure, lastWritten, pendingRenames, pendingSaves] in
            var record = make()
            // A star or rename can arrive after a hand correction. The
            // original screen snapshot no longer owns the words.
            if record.wordsFrozen {
                let current: TranscriptSessionRecord?
                do {
                    current = try pendingSaves.records[record.id] ?? store.loadThrowing(id: record.id)
                } catch {
                    _ = failure.capture { throw error }
                    finished?()
                    return
                }
                guard let current else { finished?(); return }
                let labels = Dictionary(record.segments.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
                record = current
                for index in record.segments.indices {
                    guard let update = labels[record.segments[index].id] else { continue }
                    record.segments[index].speakerName = update.speakerName
                    record.segments[index].speakerClusterID = update.speakerClusterID
                    record.segments[index].isStarred = update.isStarred
                }
            }
            var saved = true
            if lastWritten.record != record {
                let saving = pendingSaves.keepingManualTitle(in: record)
                saved = failure.capture { try store.save(saving, throttleCaches: record.endedAt == nil, onlyIfPresent: onlyIfPresent) }
                lastWritten.record = saved ? record : nil
                pendingSaves.records[record.id] = saved ? nil : saving
                pendingRenames.dropTexts(of: record)
            }
            // Unchanged, this one wasn't written again, so nothing cleared
            // the error of a waiting one that has now gone through.
            if Self.catchUp(pendingSaves, other: record.id, pendingRenames, store: store, failure: failure), saved {
                failure.clear()
            }
            finished?()
        }
    }

    /// Waits for earlier queued saves, then writes this one before
    /// returning. Called directly from the main actor when a conversation
    /// stops or the app leaves the screen, so what it blocks on matters:
    /// the summary and search-text caches are skipped here (see
    /// `TranscriptHistoryStore.save(_:updateSearchCaches:)`) so this holds
    /// the caller up only for the one write that must not be lost, not for
    /// the whole conversation's search index too.
    public func saveNow(_ record: TranscriptSessionRecord) {
        queue.sync { [store, failure, lastWritten, pendingRenames, pendingSaves] in
            let saving = pendingSaves.keepingManualTitle(in: record)
            let saved = failure.capture { try store.save(saving, updateSearchCaches: false) }
            lastWritten.record = saved ? record : nil
            pendingSaves.records[record.id] = saved ? nil : saving
            pendingRenames.dropTexts(of: record)
            Self.catchUp(pendingSaves, other: record.id, pendingRenames, store: store, failure: failure)
        }
    }

    /// Names a conversation in the same queue as the saves, so an autosave
    /// that already read the old summary can't land after the new name
    /// and drop it.
    ///
    /// A version still waiting for room takes the name too: never written
    /// before, it had no file for the name to go into, and it was written
    /// later without one. False when the name was lost: the disk refused
    /// it, or the file is there but couldn't be read just now, and no
    /// waiting version keeps it, so the screen must say so.
    ///
    /// A name that wrote nothing (the file couldn't be read just now, or
    /// there is no such conversation) leaves `lastFailure` as it was: kept
    /// as the last save's outcome, it took away the warning of a save that
    /// really had failed.
    @discardableResult
    public func renameNow(id: UUID, title: String) -> Bool {
        queue.sync { [store, failure, lastWritten, pendingRenames, pendingSaves] in
            lastWritten.record = nil
            var read = false
            var kept = failure.capture(counts: { _ in read }) { try store.rename(id: id, title: title) { read = true } }
            if var waiting = pendingSaves.records[id] {
                waiting.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                waiting.titleIsAutomatic = false
                pendingSaves.records[id] = waiting
                kept = true
            }
            if read {
                Self.catchUp(pendingSaves, other: nil, pendingRenames, store: store, failure: failure)
            } else {
                Self.catchUpAfterNothingWritten(pendingSaves, pendingRenames, store: store, failure: failure)
            }
            return kept
        }
    }

    /// A saved conversation as it will be saved, in order with the saves
    /// already queued: its newer version still waiting for room (a phone
    /// too full), with the name and source its save keeps from the file
    /// (see `TranscriptHistoryStore.keepingSavedDetails(of:)`), or else its
    /// file, with the line texts still waiting put in. History shows this: read from the file alone, a word fixed
    /// while the phone was full kept its old words there though the fix
    /// was called done, and the person fixed the same word again.
    ///
    /// Throws when there is no waiting version and the file is there but
    /// can't be read just now (see `TranscriptHistoryStore.loadThrowing(id:)`);
    /// nil when there is no such conversation, or its file is damaged for
    /// good. Read as gone, the conversation open in History turned into
    /// "Conversation not found" right after its fix sheet said to try again
    /// in a moment.
    public func loadNow(id: UUID) throws -> TranscriptSessionRecord? {
        try queue.sync { [store, pendingRenames, pendingSaves] in
            let waiting = pendingSaves.records[id].map { (try? store.keepingSavedDetails(of: $0)) ?? $0 }
            guard var record = try waiting ?? store.loadThrowing(id: id) else { return nil }
            if waiting?.title == "" { record.title = nil }
            for waiting in pendingRenames.texts where waiting.sessionID == id {
                if let index = record.segments.firstIndex(where: { $0.id == waiting.segmentID }) {
                    record.segments[index].text = waiting.text
                }
            }
            return record
        }
    }

    public func replaceTextNow(sessionID: UUID, segmentID: UUID, text: String) {
        queue.sync { [store, failure, lastWritten, pendingRenames, pendingSaves] in
            lastWritten.record = nil
            Self.write(text, sessionID: sessionID, segmentID: segmentID, store: store, failure: failure, renames: pendingRenames, saves: pendingSaves)
        }
    }

    /// Fixes a word of a saved line in the words the line has when the
    /// write happens, newest first: a text of it still waiting for room,
    /// the waiting version of its conversation, then the file. History's
    /// sheet keeps the words the line had when it opened, and writing those
    /// back with the fix replaced newer ones. A waiting text is always the
    /// newest: any later save of its conversation takes its place (see
    /// `PendingRenames.dropTexts(of:)`). A fix that has to wait for room is
    /// `.saved`: it is written once there is room. `.lineChanged`, with
    /// nothing written, when the line is gone or no longer has the word, and
    /// when the version of its conversation waiting for room no longer has
    /// the line (a replay took it off the screen before the conversation
    /// closed): the fix was written to the file and called saved, then that
    /// version was written over it without the line. `.unreadable`, with
    /// nothing written, when the file is there but can't be read just now:
    /// it was read as no conversation, and History said the line changed or
    /// was gone, though the same fix went through once it could be read.
    @discardableResult
    public func fixTextNow(sessionID: UUID, segmentID: UUID, with fix: WordFix) -> WordFixResult {
        queue.sync { [store, failure, lastWritten, pendingRenames, pendingSaves] in
            if let version = pendingSaves.records[sessionID], !version.segments.contains(where: { $0.id == segmentID }) {
                if Self.catchUp(pendingSaves, other: nil, pendingRenames, store: store, failure: failure) {
                    failure.clear()
                }
                return .lineChanged
            }
            let waiting = pendingRenames.texts.last { $0.sessionID == sessionID && $0.segmentID == segmentID }?.text
            let stored: TranscriptSessionRecord?
            do {
                stored = try pendingSaves.records[sessionID] ?? (waiting == nil ? store.loadThrowing(id: sessionID) : nil)
            } catch {
                return .unreadable
            }
            guard let now = waiting ?? stored?.segments.first(where: { $0.id == segmentID })?.text else { return .lineChanged }
            let text = WordFixes.applyingEdit(fix, to: now)
            guard !text.utf8.elementsEqual(now.utf8) else { return .lineChanged }
            lastWritten.record = nil
            if var record = stored, record.wordsFrozen {
                guard let index = record.segments.firstIndex(where: { $0.id == segmentID }) else { return .lineChanged }
                record.segments[index].text = text
                let saved = failure.capture { try store.save(record) }
                pendingSaves.records[sessionID] = saved ? nil : record
                pendingRenames.dropTexts(of: record)
            } else {
                Self.write(text, sessionID: sessionID, segmentID: segmentID, store: store, failure: failure, renames: pendingRenames, saves: pendingSaves)
            }
            return .saved
        }
    }

    /// A line's new text, on the file and on a waiting version of its
    /// conversation; refused with neither, it waits for room by itself.
    /// An older text of the line still waiting goes either way: once there
    /// was room it was written after this one and brought the old words back.
    ///
    /// Words that wrote nothing (no such conversation or line, or the line
    /// has them already) leave `lastFailure` as it was, as a star or a name
    /// does. Kept as the last save's outcome, a fix on the caption screen of
    /// a line its saved conversation doesn't have took away the warning of a
    /// write that had really been refused, while the phone was still full.
    private static func write(_ text: String, sessionID: UUID, segmentID: UUID, store: TranscriptHistoryStore, failure: FailureBox, renames: PendingRenames, saves: PendingSaves) {
        if saves.records[sessionID]?.wordsFrozen == true { return }
        var tried = false
        let patched = failure.capture(counts: { _ in tried }) {
            try store.replaceText(segmentID: segmentID, inSession: sessionID, with: text) { tried = true }
        }
        renames.texts.removeAll { $0.sessionID == sessionID && $0.segmentID == segmentID }
        if var waiting = saves.records[sessionID],
           let index = waiting.segments.firstIndex(where: { $0.id == segmentID }) {
            waiting.segments[index].text = text
            saves.records[sessionID] = waiting
        } else if !patched {
            renames.texts.append((sessionID, segmentID, text))
        }
        if tried {
            catchUp(saves, other: nil, renames, store: store, failure: failure)
        } else {
            catchUpAfterNothingWritten(saves, renames, store: store, failure: failure)
        }
    }

    /// Renames a voice across every saved conversation, queued behind the
    /// saves already waiting so none of them lands the old name back.
    public func renameSpeakerInBackground(from oldName: String, to newName: String, finished: (@Sendable () -> Void)? = nil) {
        queue.async { [store, failure, lastWritten, pendingRenames, pendingSaves] in
            lastWritten.record = nil
            pendingSaves.renameSpeaker(from: oldName, to: newName)
            pendingRenames.list.append((oldName, newName))
            failure.capture { try Self.runRenames(pendingRenames, store: store) }
            if Self.catchUp(pendingSaves, other: nil, pendingRenames, store: store, failure: failure) {
                failure.clear()
            }
            finished?()
        }
    }

    /// A rename the disk refused part way (a full phone) left the rest of
    /// the saved conversations with the old name, and the next save that
    /// worked cleared the error. It stays waiting instead, is tried again
    /// after every save until it goes through, and until then its error
    /// is the one reported.
    private static func retry(_ pending: PendingRenames, store: TranscriptHistoryStore, failure: FailureBox) {
        if !pending.list.isEmpty {
            do {
                try runRenames(pending, store: store)
            } catch {
                failure.record(String(describing: error))
            }
        }
        for next in pending.texts {
            do {
                try store.replaceText(segmentID: next.segmentID, inSession: next.sessionID, with: next.text)
                pending.texts.removeAll { $0.sessionID == next.sessionID && $0.segmentID == next.segmentID }
            } catch {
                failure.record(String(describing: error))
            }
        }
    }

    /// A conversation the disk refused (a full phone) was never tried
    /// again: the next save of another one worked and cleared the error,
    /// and the warning with it, though the refused one was never written.
    /// It stays waiting instead, is tried after every save of another
    /// conversation, and until it is written its error is the one reported.
    private static func retry(_ pending: PendingSaves, other current: UUID?, store: TranscriptHistoryStore, failure: FailureBox) {
        for (id, record) in pending.records where id != current {
            do {
                try store.save(record)
                pending.records[id] = nil
            } catch {
                failure.record(String(describing: error))
            }
        }
    }

    /// Tries again everything the disk refused before, after any write:
    /// a star or a rename that worked used to clear the error, and the
    /// warning with it, while a conversation was still waiting. Says
    /// whether nothing is left waiting.
    @discardableResult
    private static func catchUp(_ saves: PendingSaves, other current: UUID?, _ renames: PendingRenames, store: TranscriptHistoryStore, failure: FailureBox) -> Bool {
        retry(saves, other: current, store: store, failure: failure)
        retry(renames, store: store, failure: failure)
        return saves.records.isEmpty && renames.list.isEmpty && renames.texts.isEmpty
    }

    /// `catchUp` after a star or a name that wrote nothing. When something
    /// waited for room and all of it is written now, there is room again,
    /// and the error of the write that left it waiting is gone: kept, the
    /// caption screen still said the phone was probably full until the next
    /// save. With nothing waiting, an earlier error stays as it was.
    private static func catchUpAfterNothingWritten(_ saves: PendingSaves, _ renames: PendingRenames, store: TranscriptHistoryStore, failure: FailureBox) {
        let waited = !saves.records.isEmpty || !renames.list.isEmpty || !renames.texts.isEmpty
        if catchUp(saves, other: nil, renames, store: store, failure: failure), waited {
            failure.clear()
        }
    }

    /// The waiting renames, oldest first; one refused stops the rest.
    private static func runRenames(_ pending: PendingRenames, store: TranscriptHistoryStore) throws {
        while let next = pending.list.first {
            try store.renameSpeaker(from: next.from, to: next.to)
            pending.list.removeFirst()
        }
    }

    /// Stars or unstars a line of a saved conversation, in order with the
    /// saves already queued. Nil when the line wasn't found or couldn't be
    /// saved.
    ///
    /// A newer version of the conversation still waiting for room takes the
    /// same state: starring only the older file on disk was undone when the
    /// waiting one was written over it. The tap follows the conversation as
    /// History shows it (see `loadNow(id:)`): the waiting version when it
    /// has the line, and the file then takes the waiting version's new
    /// state. Toggled on its own, a file without the waiting version's star
    /// got the star back when History offered to take it off. A file the
    /// disk still refuses gives the waiting version the star when
    /// `keepingRefused` (the caption screen, whose star shows from memory and
    /// is saved once there is room). History passes false: the person is
    /// told the star didn't change, so it mustn't turn up once there is room,
    /// or be undone by the tap that tries again. With `wanted`, the line
    /// takes that state instead: the starred lines list shows the files'
    /// stars, and its Remove the star, followed as a tap, put the star back
    /// on a line the waiting version had none on. A line only the waiting
    /// version has is not in the file, which then had nothing to refuse:
    /// History's star was called saved while it only waited. Without
    /// `keepingRefused` the waiting version is written first, and the star
    /// is refused while that version still can't be.
    ///
    /// A star that wrote nothing (the file couldn't be read just now, or has
    /// no such line) leaves `lastFailure` as it was: kept as the last save's
    /// outcome, it took away the warning of a save that really had failed,
    /// while the phone was still full.
    @discardableResult
    public func toggleStarNow(sessionID: UUID, segmentID: UUID, keepingRefused: Bool = true, to wanted: Bool? = nil) -> Bool? {
        queue.sync { [store, failure, lastWritten, pendingRenames, pendingSaves] in
            lastWritten.record = nil
            let starring = wanted ?? pendingSaves.records[sessionID]?.segments.first { $0.id == segmentID }.map { !$0.isStarred }
            var result: Bool?
            let star = {
                failure.capture(counts: { succeeded in !succeeded || result != nil }) {
                    result = try store.toggleStar(segmentID: segmentID, inSession: sessionID, to: starring)
                }
            }
            var reached = star()
            if reached, result == nil, !keepingRefused,
               pendingSaves.records[sessionID]?.segments.contains(where: { $0.id == segmentID }) == true {
                Self.catchUp(pendingSaves, other: nil, pendingRenames, store: store, failure: failure)
                guard pendingSaves.records[sessionID] == nil else { return nil }
                reached = star()
            }
            let counted = !reached || result != nil
            if reached || keepingRefused, var waiting = pendingSaves.records[sessionID],
               let index = waiting.segments.firstIndex(where: { $0.id == segmentID }) {
                waiting.segments[index].isStarred = result ?? wanted ?? !waiting.segments[index].isStarred
                pendingSaves.records[sessionID] = waiting
                result = waiting.segments[index].isStarred
            }
            if counted {
                Self.catchUp(pendingSaves, other: nil, pendingRenames, store: store, failure: failure)
            } else {
                Self.catchUpAfterNothingWritten(pendingSaves, pendingRenames, store: store, failure: failure)
            }
            return result
        }
    }

    /// Deletes a conversation after any autosave of it already queued, so
    /// that autosave can't write it back a moment after it was deleted.
    public func deleteNow(id: UUID, journal: SessionJournal? = nil, clips: ProblemAudioStore? = nil) throws {
        try queue.sync { [store, failure, lastWritten, pendingRenames, pendingSaves, log] in
            try store.delete(id: id, journal: journal, clips: clips, log: log)
            lastWritten.record = nil
            pendingSaves.records[id] = nil
            pendingRenames.texts.removeAll { $0.sessionID == id }
            // Deleting the one conversation that could not be written left
            // the warning up until the next save, while captions were stopped
            // for good.
            if pendingSaves.records.isEmpty, pendingRenames.list.isEmpty, pendingRenames.texts.isEmpty {
                failure.clear()
            }
        }
    }

    /// Deletes every conversation, after the saves already queued. The sound
    /// in `clips` is set aside first: were the app ended in between, no clip
    /// could outlive the words. When that fails the words still go.
    public func deleteAllNow(clips: ProblemAudioStore? = nil) throws {
        try queue.sync { [store, failure, lastWritten, pendingRenames, pendingSaves] in
            clips?.setAside()
            lastWritten.record = nil
            pendingSaves.records.removeAll()
            try store.deleteAll()
            if let clips { store.removeSound(in: clips) }
            pendingRenames.list.removeAll()
            pendingRenames.texts.removeAll()
            failure.clear()
        }
    }

    /// Deletes conversations that have outlived the retention setting,
    /// after the saves already queued. Returns how many were deleted. The
    /// caption lines marked problems kept of a deleted conversation leave
    /// `journal` too, and their sound leaves `clips`, as does any clip that
    /// is itself too old. A conversation whose newer version still waits for
    /// room stays: judged by its old file, it came back without its sound.
    @discardableResult
    public func deleteExpiredNow(retention: HistoryRetention, now: TimeInterval, protecting protected: Set<UUID>, journal: SessionJournal? = nil, clips: ProblemAudioStore? = nil) -> Int {
        deleteExpiredIDsNow(retention: retention, now: now, protecting: protected, journal: journal, clips: clips).count
    }

    /// The same as `deleteExpiredNow`, returning which conversations went.
    public func deleteExpiredIDsNow(retention: HistoryRetention, now: TimeInterval, protecting protected: Set<UUID>, journal: SessionJournal? = nil, clips: ProblemAudioStore? = nil) -> Set<UUID> {
        guard let cutoff = retention.cutoff(now: now) else {
            if let journal { store.retryJournalCleanup(journal, log: log) }
            if let clips { store.removeSound(in: clips) }
            return []
        }
        return queue.sync { [store, lastWritten, pendingSaves, log] in
            lastWritten.record = nil
            return store.deleteConversationIDs(inactiveBefore: cutoff, protecting: protected.union(pendingSaves.records.keys), journal: journal, clips: clips, log: log)
        }
    }

    /// Returns once every queued save has been written.
    public func waitUntilIdle() {
        queue.sync {}
    }
}

/// The last save error, shared between the writer's queue and whoever asks.
private final class FailureBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: String?

    var value: String? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func record(_ error: String) {
        lock.lock()
        stored = error
        lock.unlock()
    }

    func clear() {
        lock.lock()
        stored = nil
        lock.unlock()
    }

    /// Runs `work`, keeps its error (or that there was none), and returns
    /// whether it succeeded. When `counts`, asked once `work` is done with
    /// whether it succeeded, says it only read, the error kept before stays
    /// as it was.
    @discardableResult
    func capture(counts: (Bool) -> Bool = { _ in true }, _ work: () throws -> Any) -> Bool {
        let outcome: String?
        do {
            _ = try work()
            outcome = nil
        } catch {
            outcome = String(describing: error)
        }
        if counts(outcome == nil) {
            lock.lock()
            stored = outcome
            lock.unlock()
        }
        return outcome == nil
    }
}

/// Voice renames and line-text fixes not yet written to every saved
/// conversation. Only
/// touched on the writer's queue.
private final class PendingRenames: @unchecked Sendable {
    var list: [(from: String, to: String)] = []
    var texts: [(sessionID: UUID, segmentID: UUID, text: String)] = []

    /// A save of a conversation, written or left waiting, is newer than any
    /// text of its lines still waiting: that text was written after it once
    /// there was room, and History's next fix read those older words.
    func dropTexts(of record: TranscriptSessionRecord) {
        let lines = Set(record.segments.map(\.id))
        texts.removeAll { $0.sessionID == record.id && lines.contains($0.segmentID) }
    }
}

/// Conversations the disk refused, waiting to be written. Only touched on
/// the writer's queue.
private final class PendingSaves: @unchecked Sendable {
    var records: [UUID: TranscriptSessionRecord] = [:]

    /// The store takes nil to mean keep the saved name and an empty
    /// string to mean remove it. Later captions can arrive before a retry.
    func keepingManualTitle(in record: TranscriptSessionRecord) -> TranscriptSessionRecord {
        guard let waiting = records[record.id], !waiting.titleIsAutomatic, let name = waiting.title,
              record.title == nil || record.titleIsAutomatic else { return record }
        var saving = record
        saving.title = name
        saving.titleIsAutomatic = false
        return saving
    }

    /// A voice renamed while they wait would otherwise come back under the
    /// old name when they are finally written.
    func renameSpeaker(from oldName: String, to newName: String) {
        records = records.mapValues { record in
            var record = record
            for index in record.segments.indices where record.segments[index].speakerName == oldName {
                record.segments[index].speakerName = newName
            }
            return record
        }
    }
}

/// The conversation as the writer last wrote it; nil after a failure or
/// anything else that changed history. Only touched on the writer's queue.
private final class WrittenRecord: @unchecked Sendable {
    var record: TranscriptSessionRecord?
}
