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
