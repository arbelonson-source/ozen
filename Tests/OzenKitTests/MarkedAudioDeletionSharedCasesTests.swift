import Foundation
import Testing
@testable import OzenKit

@Suite("Marked audio deletion shared cases")
struct MarkedAudioDeletionSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/marked-audio-deletion.json")
    private let temporary = TemporaryFolder("ozen-marked-audio")
    private let day: TimeInterval = 86_400
    private let now: TimeInterval = 2_000_000_000

    @Test("a deleted conversation takes the sound its marked problems kept, as in the shared table")
    func sharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let cases = table["cases"] as! [[String: Any]]
        #expect(cases.count > 8)
        #expect(table["retentionDays"] as? Int == HistoryRetention.month.days)
        for item in cases { try check(item) }
    }

    private func check(_ item: [String: Any]) throws {
        let note = item["note"] as! String
        let files = FileManager.default
        let folder = temporary.url.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let history = folder.appendingPathComponent("history", isDirectory: true)
        let store = TranscriptHistoryStore(directoryURL: history)
        let writer = TranscriptHistoryWriter(store: store)
        let journal = SessionJournal(fileURL: folder.appendingPathComponent("journal.log"))
        let clips = ProblemAudioStore(directory: folder.appendingPathComponent("clips", isDirectory: true), keep: 10)
        var ids: [String: UUID] = [:]
        for conversation in item["conversations"] as! [[String: Any]] {
            let started = now - (conversation["startedDaysAgo"] as! NSNumber).doubleValue * day
            let ended = now - (conversation["endedDaysAgo"] as! NSNumber).doubleValue * day
            let record = TranscriptSessionRecord(
                id: UUID(), startedAt: started, endedAt: ended, engine: .whisperKit, modelVariant: nil, inputName: nil,
                segments: [SavedSegment(id: UUID(), text: "Words", speakerName: nil, speakerClusterID: nil, startTimestamp: started, isCommitted: true, isStarred: conversation["starred"] as! Bool)]
            )
            try store.save(record)
            ids[conversation["name"] as! String] = record.id
        }
        func save(_ clip: [String: Any], sound: Float) -> URL? {
            let at = Date(timeIntervalSince1970: now - (clip["daysAgo"] as! NSNumber).doubleValue * day)
            return clips.save([sound, -sound], sampleRate: 16_000, at: at, conversation: (clip["of"] as? String).map { ids[$0]! })
        }
        let saved = try (item["clips"] as! [[String: Any]]).enumerated().map { try #require(save($1, sound: Float($0 + 1) / 16)) }
        let sounds = try saved.map { try Data(contentsOf: $0) }
        let blocked = (item["blocked"] as? [Int] ?? []).map { saved[$0] }
        for clip in blocked {
            try files.removeItem(at: clip)
            try files.createDirectory(at: clip.appendingPathComponent("inside"), withIntermediateDirectories: true)
        }

        switch item["action"] as! String {
        case "delete": try writer.deleteNow(id: ids[item["delete"] as! String]!, journal: journal, clips: clips)
        case "expire": #expect(writer.deleteExpiredNow(retention: .month, now: now, protecting: [], journal: journal, clips: clips) == (note.contains("star") ? 0 : 1), "\(note)")
        default:
            try writer.deleteAllNow()
            if !clips.deleteAll() { writer.retryLater(clips, journal: journal) }
        }
        for clip in item["held"] as! [[String: Any]] { #expect(save(clip, sound: 0.9) == nil, "\(note): written after its conversation went") }

        let left = item["left"] as! [Int]
        func checkLeft(_ step: String) throws {
            #expect(clips.clips().map(\.lastPathComponent).sorted() == left.map { saved[$0].lastPathComponent }.sorted(), "\(note)\(step)")
            for index in left { #expect((try? Data(contentsOf: saved[index])) == sounds[index], "\(note)\(step): sound \(index)") }
        }
        try checkLeft("")
        #expect(store.lastAutomaticExpiryFailed == (item["warning"] as! Bool), "\(note)")
        guard !blocked.isEmpty else { return }

        let reopened = TranscriptHistoryStore(directoryURL: history)
        let sweep = TranscriptHistoryWriter(store: reopened)
        sweep.deleteExpiredNow(retention: .forever, now: now, protecting: [], journal: journal, clips: clips)
        #expect(reopened.lastAutomaticExpiryFailed, "\(note): still blocked")
        for clip in blocked {
            try files.removeItem(at: clip)
            try Data([1]).write(to: clip)
        }
        sweep.deleteExpiredNow(retention: .forever, now: now, protecting: [], journal: journal, clips: clips)
        try checkLeft(", after the retry")
        #expect(!reopened.lastAutomaticExpiryFailed, "\(note): after the retry")
    }
}
