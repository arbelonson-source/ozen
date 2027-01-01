import Dispatch
import Foundation
import Testing
@testable import OzenKit

@Suite("History retention")
struct HistoryRetentionTests {
    private let day: TimeInterval = 86_400
    private let now: TimeInterval = 2_000_000_000

    private func makeStore() -> (TranscriptHistoryStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-retention-\(UUID())", isDirectory: true)
        return (TranscriptHistoryStore(directoryURL: dir), dir)
    }

    private func conversation(
        startedDaysAgo: Double,
        endedDaysAgo: Double?,
        starred: Bool = false,
        title: String? = nil,
        titleIsAutomatic: Bool = false,
        lastLineDaysAgo: Double? = nil,
        id: UUID = UUID()
    ) -> TranscriptSessionRecord {
        TranscriptSessionRecord(
            id: id,
            startedAt: now - startedDaysAgo * day,
            endedAt: endedDaysAgo.map { now - $0 * day },
            engine: .whisperKit,
            modelVariant: nil,
            inputName: nil,
            segments: [
                SavedSegment(id: UUID(), text: "שלום", speakerName: nil, speakerClusterID: nil, startTimestamp: now - startedDaysAgo * day, isCommitted: true, isStarred: starred),
            ] + (lastLineDaysAgo.map { [SavedSegment(id: UUID(), text: "להתראות", speakerName: nil, speakerClusterID: nil, startTimestamp: now - $0 * day, isCommitted: true)] } ?? []),
            title: title,
            titleIsAutomatic: titleIsAutomatic
        )
    }

    @Test("forever keeps everything; the others count back whole days")
    func cutoffs() {
        #expect(HistoryRetention.forever.cutoff(now: now) == nil)
        #expect(HistoryRetention.week.cutoff(now: now) == now - 7 * day)
        #expect(HistoryRetention.month.cutoff(now: now) == now - 30 * day)
        #expect(HistoryRetention.threeMonths.cutoff(now: now) == now - 90 * day)
        #expect(HistoryRetention.year.cutoff(now: now) == now - 365 * day)
    }

    @Test("old conversations go; recent ones, starred ones and named ones stay")
    func deletesOnlyExpired() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let old = conversation(startedDaysAgo: 40, endedDaysAgo: 40)
        let recent = conversation(startedDaysAgo: 3, endedDaysAgo: 3)
        let oldStarred = conversation(startedDaysAgo: 40, endedDaysAgo: 40, starred: true)
        let oldNamed = conversation(startedDaysAgo: 40, endedDaysAgo: 40, title: "יום הולדת")
        // Began long ago but went on until yesterday: judged by its end.
        let longRunning = conversation(startedDaysAgo: 40, endedDaysAgo: 1)
        // Never closed (the app was killed): judged by its newest line.
        let neverClosed = conversation(startedDaysAgo: 40, endedDaysAgo: nil)
        let neverClosedButTalkedYesterday = conversation(startedDaysAgo: 40, endedDaysAgo: nil, lastLineDaysAgo: 1)
        for record in [old, recent, oldStarred, oldNamed, longRunning, neverClosed, neverClosedButTalkedYesterday] {
            try store.save(record)
        }

        let deleted = store.deleteConversations(inactiveBefore: now - 30 * day)

        #expect(deleted == 2)
        let left = Set(store.listSummaries().map(\.id))
        #expect(left == [recent.id, oldStarred.id, oldNamed.id, longRunning.id, neverClosedButTalkedYesterday.id])
        #expect(store.load(id: old.id) == nil)
        #expect(store.search("שלום").count == 5)
    }

    @Test("a transcribed recording titled by its file name is cleared out like any untitled conversation, until the person renames it")
    func fileNameTitleIsNotAChoice() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fromFile = conversation(startedDaysAgo: 40, endedDaysAgo: 40, title: "IMG_0042", titleIsAutomatic: true)
        let renamed = conversation(startedDaysAgo: 40, endedDaysAgo: 40, title: "IMG_0043", titleIsAutomatic: true)
        let named = conversation(startedDaysAgo: 40, endedDaysAgo: 40, title: "יום הולדת")
        for record in [fromFile, renamed, named] {
            try store.save(record)
        }
        try store.rename(id: renamed.id, title: "ביקור אצל הרופא")

        let summaries = store.listSummaries()
        #expect(summaries.first { $0.id == fromFile.id }?.title == "IMG_0042")
        #expect(summaries.first { $0.id == fromFile.id }?.isKeptByChoice == false)
        #expect(summaries.first { $0.id == renamed.id }?.isKeptByChoice == true)
        #expect(HistoryRetention.month.expiringCount(in: summaries, now: now) == 1)
        #expect(store.deleteConversations(inactiveBefore: now - 30 * day) == 1)
        #expect(Set(store.listSummaries().map(\.id)) == [renamed.id, named.id])
    }

    @Test("a later save without a title keeps the file-name title as automatic, from memory and from disk")
    func titlelessSaveKeepsTheMark() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let fromMemory = conversation(startedDaysAgo: 40, endedDaysAgo: 40, title: "IMG_1", titleIsAutomatic: true)
        let fromDisk = conversation(startedDaysAgo: 40, endedDaysAgo: 40, title: "IMG_2", titleIsAutomatic: true)
        try store.save(fromMemory)
        try TranscriptHistoryStore(directoryURL: dir).save(fromDisk)
        try store.save(conversation(startedDaysAgo: 40, endedDaysAgo: 40, id: fromMemory.id))
        try store.save(conversation(startedDaysAgo: 40, endedDaysAgo: 40, id: fromDisk.id))

        for id in [fromMemory.id, fromDisk.id] {
            #expect(store.load(id: id)?.titleIsAutomatic == true)
            #expect(store.listSummaries().first { $0.id == id }?.isKeptByChoice == false)
        }
        #expect(store.deleteConversations(inactiveBefore: now - 30 * day) == 2)
    }

    @Test("a record saved before the automatic-title mark existed reads as named, and an unreadable mark reads as none")
    func recordWithoutTheMarkReadsAsNamed() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let automatic = conversation(startedDaysAgo: 1, endedDaysAgo: 1, title: "IMG_1", titleIsAutomatic: true)
        try store.save(automatic)
        #expect(store.load(id: automatic.id)?.titleIsAutomatic == true)

        let data = try JSONEncoder().encode(automatic)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "titleIsAutomatic")
        let old = try JSONDecoder().decode(TranscriptSessionRecord.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(old.title == "IMG_1")
        #expect(!old.titleIsAutomatic)
        object["titleIsAutomatic"] = "yes"
        let damaged = try JSONDecoder().decode(TranscriptSessionRecord.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(!damaged.titleIsAutomatic)
    }

    @Test("a saved file with a damaged automatic-title mark still keeps its title through a save without one")
    func damagedMarkKeepsTheTitle() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let saved = conversation(startedDaysAgo: 1, endedDaysAgo: 1, title: "IMG_7", titleIsAutomatic: true)
        _ = try store.save(saved, updateSearchCaches: false)
        let file = dir.appendingPathComponent("\(saved.id.uuidString).json")
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        object["titleIsAutomatic"] = "yes"
        try JSONSerialization.data(withJSONObject: object).write(to: file)

        let fresh = TranscriptHistoryStore(directoryURL: dir)
        _ = try fresh.save(conversation(startedDaysAgo: 1, endedDaysAgo: 1, id: saved.id), updateSearchCaches: false)
        #expect(fresh.load(id: saved.id)?.title == "IMG_7")
    }

    @Test("picking a shorter time counts what it would delete from every saved conversation, and doesn't know while that list isn't loaded")
    func expiringCount() {
        let summaries = [
            conversation(startedDaysAgo: 40, endedDaysAgo: 40),
            conversation(startedDaysAgo: 3, endedDaysAgo: 3),
            conversation(startedDaysAgo: 40, endedDaysAgo: 40, starred: true),
            conversation(startedDaysAgo: 40, endedDaysAgo: 40, title: "יום הולדת"),
            conversation(startedDaysAgo: 400, endedDaysAgo: nil),
        ].map(TranscriptSessionSummary.init(summarizing:))

        #expect(HistoryRetention.month.expiringCount(in: summaries, now: now) == 2)
        #expect(HistoryRetention.year.expiringCount(in: summaries, now: now) == 1)
        #expect(HistoryRetention.week.expiringCount(in: [], now: now) == 0)
        #expect(HistoryRetention.week.expiringCount(in: nil, now: now) == nil)
        #expect(HistoryRetention.forever.expiringCount(in: nil, now: now) == 0)
    }

    @Test("the conversation still on screen is never deleted")
    func protectsLiveConversation() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let live = conversation(startedDaysAgo: 40, endedDaysAgo: nil)
        try store.save(live)

        #expect(store.deleteConversations(inactiveBefore: now - 30 * day, protecting: [live.id]) == 0)
        #expect(store.load(id: live.id) != nil)
    }

    private func markedConversations(in store: TranscriptHistoryStore, at dir: URL, rewriteRefused: Bool, markOld: Bool = true) throws
        -> (journal: SessionJournal, old: TranscriptSessionRecord, live: TranscriptSessionRecord, recent: TranscriptSessionRecord) {
        let journal = SessionJournal(fileURL: dir.appendingPathComponent("journal.log"), flushAfter: 600) { data, url in
            if rewriteRefused { throw CocoaError(.fileWriteOutOfSpace) }
            try data.write(to: url, options: .privateFile)
        }
        let old = conversation(startedDaysAgo: 40, endedDaysAgo: 40)
        let live = conversation(startedDaysAgo: 35, endedDaysAgo: 35)
        let recent = conversation(startedDaysAgo: 3, endedDaysAgo: 3)
        for (record, label) in [(old, "old"), (live, "live"), (recent, "recent")] {
            try store.save(record)
            if record.id == old.id && !markOld { continue }
            journal.append("PROBLEM MARKED: engine whisperKit model - lang he microphone - conversation \(record.id.uuidString)", at: record.startedAt)
            journal.append("  line (1): \(label)", at: record.startedAt)
        }
        return (journal, old, live, recent)
    }

    @Test("Manual deletion clears the warning only after journal cleanup", arguments: [false, true])
    func manualDeletionAfterFailedExpiry(blocked: Bool) throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (journal, old, live, recent) = try markedConversations(in: store, at: dir, rewriteRefused: blocked)
        let queues = [".pending-caption-removals", ".pending-expiry-removals"].map { dir.appendingPathComponent($0) }
        for url in queues { try Data("broken".utf8).write(to: url) }
        #expect(store.deleteConversations(inactiveBefore: now - 30 * day, protecting: [live.id], journal: journal) == 0)
        #expect(store.lastAutomaticExpiryFailed)
        for url in queues { try FileManager.default.removeItem(at: url) }
        for id in [recent.id, live.id] {
            try store.delete(id: id, journal: journal, log: { _ in })
            #expect(store.lastAutomaticExpiryFailed)
        }
        try store.delete(id: old.id, journal: journal, log: { _ in })
        #expect(store.load(id: old.id) == nil)
        #expect(store.lastAutomaticExpiryFailed == blocked)
    }

    @Test("A listing missing the newest caption time is rebuilt before deletion")
    func missingLineTime() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let record = conversation(startedDaysAgo: 40, endedDaysAgo: 40, lastLineDaysAgo: 1)
        try store.save(record)
        let file = dir.appendingPathComponent(TranscriptHistoryStore.summariesFolderName).appendingPathComponent("\(record.id).json")
        var cached = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var summary = try #require(cached["summary"] as? [String: Any])
        summary["lastLineAt"] = nil
        cached["summary"] = summary
        try JSONSerialization.data(withJSONObject: cached).write(to: file)
        let listing = store.historyForDisplay(query: "", protecting: [])
        #expect(HistoryRetention.month.expiringCount(in: listing.summaries, now: now) == 0)
        let reads = store.recordFileReads
        #expect(store.deleteConversations(inactiveBefore: now - 30 * day) == 0)
        #expect(store.recordFileReads == reads)
    }

    @Test("Never clears a refused deletion when no captions await cleanup")
    func neverWithoutPendingCaptions() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (journal, old, live, _) = try markedConversations(in: store, at: dir, rewriteRefused: true)
        for name in [".pending-caption-removals", ".pending-expiry-removals"] {
            try Data("blocked".utf8).write(to: dir.appendingPathComponent(name))
        }
        #expect(store.deleteConversations(inactiveBefore: now - 30 * day, protecting: [live.id], journal: journal) == 0)
        #expect(store.lastAutomaticExpiryFailed)
        let writer = TranscriptHistoryWriter(store: store)
        #expect(writer.deleteExpiredNow(retention: .forever, now: now, protecting: [], journal: journal) == 0)
        #expect(!store.lastAutomaticExpiryFailed)
        #expect(store.load(id: old.id) != nil)
    }

    @Test("Never still retries a failed journal rewrite", arguments: ["unchanged", "invalidID", "damaged", "alternate"])
    func retryWithNever(record: String) throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (journal, old, live, _) = try markedConversations(in: store, at: dir, rewriteRefused: true)
        let primary = dir.appendingPathComponent(".pending-caption-removals")
        if record == "alternate" { try Data("blocked".utf8).write(to: primary) }
        #expect(store.deleteConversations(inactiveBefore: now - 30 * day, protecting: [live.id], journal: journal) == 1)
        #expect(store.load(id: old.id) == nil)
        let file = record == "alternate" ? dir.appendingPathComponent(".pending-expiry-removals") : primary
        if record == "alternate" { try FileManager.default.removeItem(at: primary) }
        if record == "invalidID" {
            let saved = try String(contentsOf: file, encoding: .utf8)
            try Data(("[{\"stem\":\"invalid\"}," + saved.dropFirst()).utf8).write(to: file)
        } else if record == "damaged" || record == "alternate" {
            try Data((record == "alternate" ? "[{}]" : "broken").utf8).write(to: file)
        }
        let restarted = TranscriptHistoryStore(directoryURL: dir)
        let writer = TranscriptHistoryWriter(store: restarted)
        #expect(writer.deleteExpiredNow(retention: .forever, now: now, protecting: [], journal: journal) == 0)
        #expect(restarted.lastAutomaticExpiryFailed)
        let writable = SessionJournal(fileURL: dir.appendingPathComponent("journal.log"))
        #expect(writer.deleteExpiredNow(retention: .forever, now: now, protecting: [], journal: writable) == 0)
        #expect(!writable.entries().map(\.text).contains("  line (1): old"))
        #expect(!restarted.lastAutomaticExpiryFailed)
        #expect(restarted.load(id: live.id) != nil)
    }

    @Test("Caption lines the journal can't drop show as a failed deletion until a retry drops them")
    func journalLeftBehindShowsAsFailed() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (journal, old, live, _) = try markedConversations(in: store, at: dir, rewriteRefused: true)
        let before = journal.entries().map(\.text)

        #expect(store.deleteConversations(inactiveBefore: now - 30 * day, protecting: [live.id], journal: journal) == 1)
        #expect(store.load(id: old.id) == nil)
        #expect(journal.entries().map(\.text) == before)
        #expect(store.lastAutomaticExpiryFailed)

        // Nothing is left to expire, and the retry fails again.
        #expect(store.deleteConversations(inactiveBefore: now - 30 * day, protecting: [live.id], journal: journal) == 0)
        #expect(store.lastAutomaticExpiryFailed)
        #expect(store.deleteUnreadable(modifiedBefore: now - 30 * day, journal: journal) == 0)
        #expect(store.lastAutomaticExpiryFailed)

        let writable = SessionJournal(fileURL: dir.appendingPathComponent("journal.log"))
        #expect(store.deleteConversations(inactiveBefore: now - 30 * day, protecting: [live.id], journal: writable) == 0)
        #expect(writable.entries().map(\.text) == before.filter { $0 != "  line (1): old" })
        #expect(!store.lastAutomaticExpiryFailed)
    }

    @Test("A warning about caption lines left behind stays when their retry record can't be read", arguments: [HistoryRetention.forever, .month])
    func warningOutlivesItsRecord(retention: HistoryRetention) throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (journal, _, live, _) = try markedConversations(in: store, at: dir, rewriteRefused: true)
        #expect(store.deleteConversations(inactiveBefore: now - 30 * day, protecting: [live.id], journal: journal) == 1)
        for name in [".pending-caption-removals", ".pending-caption-removals.recovery"] {
            try Data("broken".utf8).write(to: dir.appendingPathComponent(name))
        }
        TranscriptHistoryWriter(store: store).deleteExpiredNow(retention: retention, now: now, protecting: [live.id], journal: journal)
        #expect(journal.entries().map(\.text).contains("  line (1): old"))
        #expect(store.lastAutomaticExpiryFailed)
    }

    @Test("When the retry record is unusable, expiry reserves an alternate one", arguments: [false, true], [false, true])
    func expiryWithoutRetry(directoryAtQueue: Bool, journalBlocked: Bool) throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (journal, old, live, recent) = try markedConversations(in: store, at: dir, rewriteRefused: journalBlocked)
        let queue = dir.appendingPathComponent(".pending-caption-removals")
        if directoryAtQueue { try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: false) }
        let marker = directoryAtQueue ? queue.appendingPathComponent("kept") : queue
        try Data("not json".utf8).write(to: marker)
        let before = journal.entries().map(\.text)
        let deleted = store.deleteConversations(inactiveBefore: now - 30 * day, protecting: [live.id], journal: journal)
        #expect(deleted == 1)
        #expect(store.lastAutomaticExpiryFailed == journalBlocked)
        #expect(store.load(id: old.id) == nil)
        #expect(store.load(id: live.id) != nil)
        #expect(store.load(id: recent.id) != nil)
        let cleaned = before.filter { $0 != "  line (1): old" }
        #expect(journal.entries().map(\.text) == (journalBlocked ? before : cleaned))
        #expect(try Data(contentsOf: marker) == Data("not json".utf8))
        let alternate = dir.appendingPathComponent(".pending-expiry-removals")
        #expect(FileManager.default.fileExists(atPath: alternate.path) == journalBlocked)
        guard journalBlocked else { return }

        try FileManager.default.removeItem(at: marker)
        if directoryAtQueue { try FileManager.default.removeItem(at: queue) }
        // The usual record works again, but the alternate one still can't be finished.
        _ = store.deleteConversations(inactiveBefore: now - 30 * day, protecting: [live.id], journal: journal)
        #expect(store.lastAutomaticExpiryFailed)
        try store.delete(id: live.id)
        try store.delete(id: recent.id)
        #expect(store.lastAutomaticExpiryFailed)
        let reopened = SessionJournal(fileURL: dir.appendingPathComponent("journal.log"))
        TranscriptHistoryStore(directoryURL: dir).retryJournalCleanup(reopened, log: { _ in })
        #expect(reopened.entries().map(\.text) == cleaned)
        #expect(!FileManager.default.fileExists(atPath: alternate.path))
    }

    @Test("Without either retry record, only unmarked conversations can expire", arguments: [false, true], [false, true])
    func expiryBlockedWithoutAnyRetry(markOld: Bool, refuseRewrite: Bool) throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (journal, old, live, recent) = try markedConversations(in: store, at: dir, rewriteRefused: refuseRewrite, markOld: markOld)
        let markers = try [".pending-caption-removals", ".pending-expiry-removals"].map { name in
            let blocker = dir.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: blocker, withIntermediateDirectories: false)
            let marker = blocker.appendingPathComponent("kept")
            try Data("not json".utf8).write(to: marker)
            return marker
        }
        let before = journal.entries().map(\.text)
        var logged: [String] = []
        let result = store.deleteExpiredFiles(before: now - 30 * day, protecting: [live.id], onlyDamaged: false, journal: journal) { logged.append($0) }
        #expect(result.count == (markOld ? 0 : 1))
        #expect(result.ids == (markOld ? [] : [old.id]))
        #expect((store.load(id: old.id) != nil) == markOld)
        for record in [live, recent] { #expect(store.load(id: record.id) != nil) }
        #expect(journal.entries().map(\.text) == before)
        for marker in markers { #expect(try Data(contentsOf: marker) == Data("not json".utf8)) }
        #expect(logged.contains("journal cleanup blocked expiry") == markOld)
        _ = store.listSummaries()
        #expect(store.lastAutomaticExpiryFailed == markOld)

        if refuseRewrite {
            try store.deleteAll()
        } else {
            for marker in markers { try FileManager.default.removeItem(at: marker.deletingLastPathComponent()) }
            _ = store.deleteConversations(inactiveBefore: now - 30 * day, protecting: [live.id], journal: journal)
            #expect(store.load(id: old.id) == nil)
        }
        #expect(!store.lastAutomaticExpiryFailed)
    }

    @Test("the writer says which conversations it deleted")
    func writerNamesWhatItDeleted() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = TranscriptHistoryWriter(store: store, queue: DispatchQueue(label: "test.retention.ids"))
        let old = conversation(startedDaysAgo: 400, endedDaysAgo: 400)
        let onScreen = conversation(startedDaysAgo: 400, endedDaysAgo: 400)
        let recent = conversation(startedDaysAgo: 1, endedDaysAgo: 1)
        for record in [old, onScreen, recent] { try store.save(record) }

        #expect(writer.deleteExpiredIDsNow(retention: .forever, now: now, protecting: []).isEmpty)
        #expect(writer.deleteExpiredIDsNow(retention: .year, now: now, protecting: [onScreen.id]) == [old.id])
        #expect(store.load(id: onScreen.id) != nil)
        #expect(store.load(id: recent.id) != nil)
    }

    @Test("the writer does nothing when set to keep forever, and prunes behind queued saves otherwise")
    func writerPrunes() async throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let queue = DispatchQueue(label: "test.retention")
        let writer = TranscriptHistoryWriter(store: store, queue: queue)
        let old = conversation(startedDaysAgo: 400, endedDaysAgo: 400)
        writer.saveNow(old)

        #expect(writer.deleteExpiredNow(retention: .forever, now: now, protecting: []) == 0)
        #expect(store.load(id: old.id) != nil)

        // An autosave of the same old conversation is still waiting to be
        // written; pruning must run after it, not before.
        queue.suspend()
        writer.saveInBackground(old)
        let count = LockedCount()
        let pruned = OffThreadCall.start {
            count.set(writer.deleteExpiredNow(retention: .year, now: self.now, protecting: []))
        }
        // Waited for without holding one of the few threads every test
        // shares (a semaphore wait held one for at least the 200 ms), and
        // counted from when the side thread starts the call: a busy machine
        // can start it late, and a call that has not begun has not been
        // held up behind the autosave.
        let returnedEarly = await pruned.hasReturned(within: .milliseconds(200))
        queue.resume()
        await pruned.finish()
        writer.waitUntilIdle()

        #expect(returnedEarly == false)
        #expect(count.value == 1)
        #expect(store.listSummaries().isEmpty)
    }

    @Test("settings default to keeping forever, and an unknown choice from a newer build reads as forever")
    func settingDecoding() throws {
        #expect(AppSettings.default.historyRetention == .forever)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(old.historyRetention == .forever)
        let unknown = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"historyRetention":"fortnight"}"#.utf8))
        #expect(unknown.historyRetention == .forever)

        var settings = AppSettings.default
        settings.historyRetention = .month
        let roundTripped = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(roundTripped.historyRetention == .month)
    }
}

private final class LockedCount: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = -1
    var value: Int {
        lock.lock(); defer { lock.unlock() }
        return stored
    }
    func set(_ newValue: Int) {
        lock.lock(); defer { lock.unlock() }
        stored = newValue
    }
}
