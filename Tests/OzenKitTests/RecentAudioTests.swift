import Foundation
import Testing
@testable import OzenKit

@Suite("Keeping the last half-minute of sound for a marked problem")
struct RecentAudioTests {
    @Test("keeps only the newest samples, oldest first, and a broken sample as silence")
    func ring() {
        var recent = RecentAudio(seconds: 1, sampleRate: 4)
        recent.append([1, 2])
        #expect(recent.samples() == [1, 2])
        recent.append([3, 4, 5])
        #expect(recent.samples() == [2, 3, 4, 5])
        recent.append([6, .nan, 8, 9, 10, 11])
        #expect(recent.samples() == [8, 9, 10, 11])
        recent.append([12, .infinity])
        #expect(recent.samples() == [10, 11, 12, 0])
        recent.clear()
        #expect(recent.samples().isEmpty)
    }

    @Test("appending exactly one capacity's worth in a single call replaces every sample, in order, from wherever the ring currently sits")
    func fullCapacityAppendWrapsCleanly() {
        var recent = RecentAudio(seconds: 1, sampleRate: 4)
        recent.append([1, 2, 3])
        recent.append([10, 20, 30, 40])
        #expect(recent.samples() == [10, 20, 30, 40])
    }

    @Test("a single chunk bigger than capacity is truncated to its newest samples, without upsetting count")
    func truncatesAChunkBiggerThanCapacity() {
        var recent = RecentAudio(seconds: 1, sampleRate: 100)
        recent.append((1...150).map(Float.init))
        #expect(recent.count == 100)
        #expect(recent.samples() == (51...150).map(Float.init))
    }

    @Test("shared between the microphone and captions: a chunk of an ended session arriving after the clear is not kept")
    func sharedDropsAChunkFromBeforeTheClear() {
        let recent = SharedRecentAudio(seconds: 1, sampleRate: 4)
        let ended = recent.newWriter()
        recent.append([1, 2], writer: ended)
        #expect(recent.samples() == [1, 2])
        #expect(recent.totalAppended == 2)
        recent.clear()
        recent.append([3], writer: ended)
        #expect(recent.samples().isEmpty)
        let next = recent.newWriter()
        recent.append([4, 5], writer: next)
        #expect(recent.samples() == [4, 5])
        #expect(recent.tail(since: 3, maxSamples: 10) == [5])
    }

    @Test("shared: once captions start again after a pause or a failure, a late chunk of the cancelled fan-out is not kept")
    func sharedDropsAChunkOfAReplacedWriter() {
        let recent = SharedRecentAudio(seconds: 2, sampleRate: 4)
        let paused = recent.newWriter()
        recent.append([1, 2], writer: paused)
        let resumed = recent.newWriter()
        recent.append([3], writer: paused)
        recent.append([4], writer: resumed)
        #expect(recent.samples() == [1, 2, 4])
    }

    @Test("a saved clip is a WAV file; only the newest few are kept; nothing is saved from silence never heard")
    func store() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-problem-audio-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProblemAudioStore(directory: directory, keep: 2)
        #expect(store.save([], sampleRate: 16_000, at: Date()) == nil)
        var saved: [URL] = []
        for second in 0..<3 {
            saved.append(try #require(store.save([0.1, -0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: 1_790_000_000 + Double(second)))))
        }
        let clips = store.clips()
        #expect(clips.map(\.lastPathComponent) == [saved[2], saved[1]].map(\.lastPathComponent))
        let data = try Data(contentsOf: try #require(clips.first))
        #expect(String(decoding: data.prefix(4), as: UTF8.self) == "RIFF")
        #expect(data.count == 44 + 4)
        store.remove(try #require(clips.first))
        #expect(store.clips().count == 1)
    }

    @Test("the clip just saved stays even when the clock went back since the last one")
    func justSavedClipSurvivesAClockSetBack() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-problem-audio-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProblemAudioStore(directory: directory, keep: 2)
        let start = 1_792_879_800.0
        _ = store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: start))
        _ = store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: start + 300))
        let afterClockChange = try #require(store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: start - 2_400)))
        #expect(FileManager.default.fileExists(atPath: afterClockChange.path))
        #expect(store.clips().count == 2)
    }

    @Test("deleting everything removes every clip")
    func deleteAll() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-problem-audio-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProblemAudioStore(directory: directory, keep: 5)
        for second in 0..<3 {
            _ = try #require(store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: 1_790_000_000 + Double(second))))
        }
        #expect(store.deleteAll())
        #expect(store.clips().isEmpty)
        #expect(!store.hasPendingDeletion())
    }

    @Test("Delete all leaves a blocked folder intact, removes the other clips and can retry")
    func blockedClipDeletion() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("ozen-problem-audio-\(UUID())")
        defer { try? files.removeItem(at: directory) }
        let store = ProblemAudioStore(directory: directory)
        let first = try #require(store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: 1_790_000_000)))
        let second = try #require(store.save([0.2], sampleRate: 16_000, at: Date(timeIntervalSince1970: 1_790_000_010)))
        let blocked = directory.appendingPathComponent("problem-2099-12-31-235959.wav")
        try files.createDirectory(at: blocked, withIntermediateDirectories: false)
        let marker = blocked.appendingPathComponent("keep")
        let contents = Data([1, 2, 3])
        try contents.write(to: marker)

        #expect(store.hasPendingDeletion())
        #expect(!store.deleteAll())
        #expect(!files.fileExists(atPath: first.path))
        #expect(!files.fileExists(atPath: second.path))
        #expect(try Data(contentsOf: marker) == contents)
        #expect(store.hasPendingDeletion())

        try files.removeItem(at: marker)
        #expect(!store.deleteAll())
        try files.removeItem(at: blocked)
        try contents.write(to: blocked)
        #expect(store.deleteAll())
        #expect(!files.fileExists(atPath: blocked.path))
        #expect(!store.hasPendingDeletion())
    }

    @Test("A missing clips folder is empty but an unlistable path still needs deletion")
    func missingOrUnlistableClipFolder() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent("ozen-problem-audio-\(UUID())")
        defer { try? files.removeItem(at: directory) }
        let store = ProblemAudioStore(directory: directory)
        #expect(!store.hasPendingDeletion())
        #expect(store.deleteAll())

        let contents = Data([4, 5, 6])
        try contents.write(to: directory)
        #expect(store.hasPendingDeletion())
        #expect(!store.deleteAll())
        #expect(store.hasPendingDeletion())
        #expect(try Data(contentsOf: directory) == contents)
    }

    #if canImport(Darwin)
    @Test("clips stay out of iCloud and computer backups, as the screen promises")
    func notBackedUp() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-problem-audio-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProblemAudioStore(directory: directory)
        try #require(store.save([0.1], sampleRate: 16_000, at: Date()))
        #expect(store.isExcludedFromBackup)
        let clip = try #require(store.save([0.1], sampleRate: 16_000, at: Date(), conversation: UUID()))
        let values = try clip.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
    }
    #endif

    @Test("a clip past the keep-for time that the phone can't remove shows as a failed deletion until it goes")
    func clipThatCannotExpire() throws {
        let folder = TemporaryFolder("ozen-clip-refused")
        let store = ProblemAudioStore(directory: folder.url.appendingPathComponent("clips", isDirectory: true))
        let history = TranscriptHistoryStore(directoryURL: folder.url.appendingPathComponent("history", isDirectory: true))
        let writer = TranscriptHistoryWriter(store: history)
        let now: TimeInterval = 1_790_000_000
        try #require(store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: now - 40 * 86_400)) != nil)
        let recent = try #require(store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: now), conversation: UUID()))
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: store.directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: store.directory.path) }
        writer.deleteExpiredNow(retention: .month, now: now, protecting: [], clips: store)
        #expect(store.clips().count == 2)
        #expect(history.lastAutomaticExpiryFailed)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: store.directory.path)
        writer.deleteExpiredNow(retention: .month, now: now, protecting: [], clips: store)
        #expect(store.clips().map(\.lastPathComponent) == [recent.lastPathComponent])
        #expect(!history.lastAutomaticExpiryFailed)
    }

    @Test("the newest few are kept and listed newest first across conversations and older loose clips, each named by its time alone")
    func clipsAcrossFolders() throws {
        let folder = TemporaryFolder("ozen-clip-folders")
        let store = ProblemAudioStore(directory: folder.url, keep: 3)
        let (first, second) = (UUID(), UUID())
        let clips = try [nil, first, nil, second, first].enumerated().map { index, owner in
            try #require(store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: 1_790_000_000 + Double(index)), conversation: owner))
        }
        #expect(store.clips().map(\.path) == clips.suffix(3).reversed().map(\.path))
        #expect(!FileManager.default.fileExists(atPath: clips[0].path) && !FileManager.default.fileExists(atPath: clips[1].path))
        #expect(clips.allSatisfy { $0.lastPathComponent.wholeMatch(of: /problem-\d{4}-\d{2}-\d{2}-\d{6}\.wav/) != nil })
        store.remove(clips[3])
        #expect(store.clips().map(\.path) == [clips[4].path, clips[2].path])
        #expect(!FileManager.default.fileExists(atPath: clips[3].deletingLastPathComponent().path))
        #expect(store.deleteClips(olderThan: 1_790_000_003) == 1)
        #expect(store.clips().map(\.path) == [clips[4].path])
    }

    @Test("only folders of deleted conversations are swept, and a link in one is never followed")
    func sweepsOnlyItsOwn() throws {
        let folder = TemporaryFolder("ozen-clip-sweep")
        let files = FileManager.default
        let store = ProblemAudioStore(directory: folder.url.appendingPathComponent("clips", isDirectory: true))
        let outside = folder.url.appendingPathComponent("outside", isDirectory: true)
        let trash = store.directory.appendingPathComponent("deleted-\(UUID().uuidString)", isDirectory: true)
        let other = store.directory.appendingPathComponent("deleted-things", isDirectory: true)
        for made in [outside, trash, other] { try files.createDirectory(at: made, withIntermediateDirectories: true) }
        for made in [outside, trash, other] { try Data([1]).write(to: made.appendingPathComponent("file")) }
        try files.createSymbolicLink(at: trash.appendingPathComponent("link"), withDestinationURL: outside)
        try files.createSymbolicLink(at: store.directory.appendingPathComponent("deleted-\(UUID().uuidString)"), withDestinationURL: outside)
        let linked = UUID().uuidString
        try files.createSymbolicLink(at: store.directory.appendingPathComponent(linked), withDestinationURL: outside)
        let copy = outside.appendingPathComponent(".dat.nosync0a1b.Xy12Zq")
        try Data([1]).write(to: copy)
        #expect(store.emptyTrash())
        #expect(try Set(files.contentsOfDirectory(atPath: store.directory.path)) == ["deleted-things", linked])
        for kept in [outside, other] { #expect(files.fileExists(atPath: kept.appendingPathComponent("file").path)) }
        #expect(files.fileExists(atPath: copy.path))
    }

    @Test("no new clip is kept until the request of a delete all is gone, so no later sweep takes one")
    func requestThatStays() throws {
        let folder = TemporaryFolder("ozen-clip-request")
        let store = ProblemAudioStore(directory: folder.url.appendingPathComponent("clips", isDirectory: true))
        func setRights(_ rights: Int, _ url: URL) throws {
            try FileManager.default.setAttributes([.posixPermissions: rights], ofItemAtPath: url.path)
        }
        defer { for url in [folder.url, store.directory] { try? setRights(0o700, url) } }
        func save(_ seconds: TimeInterval) -> URL? {
            store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: 1_790_000_000 + seconds), conversation: UUID())
        }
        try #require(save(0) != nil)
        try setRights(0, store.directory)
        #expect(!store.deleteAll())
        try setRights(0o700, store.directory)
        try setRights(0o500, folder.url)
        #expect(save(1) == nil)
        #expect(!store.emptyTrash())
        #expect(store.hasPendingDeletion())
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.directory.path) == [])
        try setRights(0o700, folder.url)
        let kept = try #require(save(2))
        #expect(store.emptyTrash())
        #expect(store.clips().map(\.path) == [kept.path])
    }

    @Test("a deletion that failed still says so when the sound can't come back either")
    func soundThatCannotComeBack() throws {
        let folder = TemporaryFolder("ozen-clip-back")
        let files = FileManager.default
        let store = ProblemAudioStore(directory: folder.url.appendingPathComponent("clips", isDirectory: true))
        let history = TranscriptHistoryStore(directoryURL: folder.url.appendingPathComponent("history", isDirectory: true))
        let id = UUID()
        try history.save(TranscriptSessionRecord(
            id: id, startedAt: 1_790_000_000, endedAt: nil, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [SavedSegment(id: UUID(), text: "Words", speakerName: nil, speakerClusterID: nil, startTimestamp: 1_790_000_000, isCommitted: true)]
        ))
        try #require(store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: 1_790_000_000), conversation: id) != nil)
        // A folder in the way, so the clip's folder can't be moved, nor moved back.
        let inTheWay = store.directory.appendingPathComponent("deleted-\(id.uuidString)", isDirectory: true)
        try files.createDirectory(at: inTheWay, withIntermediateDirectories: true)
        try Data([1]).write(to: inTheWay.appendingPathComponent("file"))
        try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.url.appendingPathComponent("history").path)
        defer { try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.url.appendingPathComponent("history").path) }
        #expect(throws: (any Error).self) { try TranscriptHistoryWriter(store: history).deleteNow(id: id, clips: store) }
        #expect(history.lastAutomaticExpiryFailed)
    }

    @Test("asking what is still to be deleted is safe while conversations are being deleted")
    func readsWhileDeleting() throws {
        let folder = TemporaryFolder("ozen-clip-threads")
        let store = ProblemAudioStore(directory: folder.url.appendingPathComponent("clips", isDirectory: true))
        try #require(store.save([0.1], sampleRate: 16_000, at: Date()) != nil)
        // Nothing can be moved or noted down, so every request stays in memory.
        for (url, rights) in [(store.directory, 0), (folder.url, 0o500)] { try FileManager.default.setAttributes([.posixPermissions: rights], ofItemAtPath: url.path) }
        defer { for url in [folder.url, store.directory] { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path) } }
        DispatchQueue.concurrentPerform(iterations: 4) { worker in
            for _ in 0..<2_000 {
                if worker == 0 { store.discard(UUID()) } else { _ = store.hasPendingDeletion() }
            }
        }
        #expect(store.hasPendingDeletion())
    }

    @Test("a copy left by a write that was cut short is gone after the next mark")
    func abandonedCopies() throws {
        let folder = TemporaryFolder("ozen-clip-copies")
        let store = ProblemAudioStore(directory: folder.url)
        let clip = try #require(store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: 1_790_000_000), conversation: UUID()))
        let copies = [folder.url, clip.deletingLastPathComponent()].map { $0.appendingPathComponent(".dat.nosync0a1b.Xy12Zq") }
        for copy in copies { try Data([1]).write(to: copy) }
        #expect(store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: 1_790_000_001), conversation: UUID()) != nil)
        for copy in copies { #expect(!FileManager.default.fileExists(atPath: copy.path)) }
        #expect(store.clips().count == 2)
    }

    @Test("clips older than the chosen keep-for time are deleted; newer ones stay")
    func clipsExpire() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-problem-audio-\(UUID())")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ProblemAudioStore(directory: directory, keep: 5)
        let now: TimeInterval = 1_790_000_000
        let old = try #require(store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: now - 10 * 86_400)))
        let recent = try #require(store.save([0.1], sampleRate: 16_000, at: Date(timeIntervalSince1970: now - 2 * 86_400)))
        let cutoff = try #require(HistoryRetention.week.cutoff(now: now))
        #expect(store.deleteClips(olderThan: cutoff) == 1)
        #expect(store.clips().map(\.lastPathComponent) == [recent.lastPathComponent])
        #expect(!FileManager.default.fileExists(atPath: old.path))
    }
}
