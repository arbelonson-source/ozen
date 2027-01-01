import Foundation
import Testing
@testable import OzenKit

@Suite("Marked audio deletion shared cases")
struct MarkedAudioDeletionSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/marked-audio-deletion.json")
    nonisolated(unsafe) private static let table = try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    nonisolated(unsafe) private static let cases = table["cases"] as! [[String: Any]]
    private let temporary = TemporaryFolder("ozen-marked-audio")
    private let day: TimeInterval = 86_400
    private let now: TimeInterval = 2_000_000_000

    private func record(_ id: UUID, from: TimeInterval, to: TimeInterval, starred: Bool) -> TranscriptSessionRecord {
        TranscriptSessionRecord(
            id: id, startedAt: from, endedAt: to, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [SavedSegment(id: UUID(), text: "Words", speakerName: nil, speakerClusterID: nil, startTimestamp: from, isCommitted: true, isStarred: starred)]
        )
    }

    /// Gives or takes the rights on a folder and, when giving, on those inside it.
    private func setRights(_ rights: Int, on folder: URL) throws {
        let files = FileManager.default
        try files.setAttributes([.posixPermissions: rights], ofItemAtPath: folder.path)
        guard rights == 0o700 else { return }
        for name in try files.contentsOfDirectory(atPath: folder.path) {
            let inside = folder.appendingPathComponent(name)
            let type = try files.attributesOfItem(atPath: inside.path)[.type] as? FileAttributeType
            if type == .typeDirectory { try setRights(rights, on: inside) }
        }
    }

    @Test("a deleted conversation takes the sound its marked problems kept, as in the shared table", arguments: cases.indices)
    func sharedTable(index: Int) throws {
        let item = Self.cases[index]
        let note = Comment(rawValue: item["note"] as! String)
        #expect(Self.cases.count > 15 && Self.table["retentionDays"] as? Int == HistoryRetention.month.days)
        let files = FileManager.default
        let folder = temporary.url.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let history = folder.appendingPathComponent("history", isDirectory: true)
        let sound = folder.appendingPathComponent("clips", isDirectory: true)
        let journal = SessionJournal(fileURL: folder.appendingPathComponent("journal.log"))
        func open() -> (TranscriptHistoryStore, TranscriptHistoryWriter, ProblemAudioStore) {
            let store = TranscriptHistoryStore(directoryURL: history)
            return (store, TranscriptHistoryWriter(store: store), ProblemAudioStore(directory: sound, keep: 10))
        }
        var (store, writer, clips) = open()
        defer { try? setRights(0o700, on: folder) }

        var ids = ["N": UUID()]
        for conversation in item["conversations"] as! [[String: Any]] {
            let id = UUID()
            ids[conversation["name"] as! String] = id
            let ended = now - (conversation["endedDaysAgo"] as! NSNumber).doubleValue * day
            try store.save(record(id, from: now - (conversation["startedDaysAgo"] as! NSNumber).doubleValue * day, to: ended, starred: conversation["starred"] as! Bool))
        }
        func save(_ clip: [String: Any], _ level: Float) -> URL? {
            let at = Date(timeIntervalSince1970: now - (clip["daysAgo"] as! NSNumber).doubleValue * day)
            return clips.save([level, -level], sampleRate: 16_000, at: at, conversation: (clip["of"] as? String).map { ids[$0]! })
        }
        let marked = item["clips"] as! [[String: Any]]
        let saved = try marked.enumerated().map { try #require(save($1, Float($0 + 1) / 32), note) }
        func beside(_ name: Any?) -> URL? {
            marked.firstIndex { $0["of"] as? String == name as? String }.map { saved[$0].deletingLastPathComponent() }
        }
        let copy = (item["cutShort"] as? String).flatMap { beside($0)?.appendingPathComponent(".dat.nosync1f2e.a1B2c3") }
        if let copy { try Data([1]).write(to: copy) }
        if let waiting = item["waiting"] as? String {
            try files.setAttributes([.posixPermissions: 0o500], ofItemAtPath: history.path)
            writer.saveNow(record(ids[waiting]!, from: now - 31 * day, to: now - day, starred: true))
            try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: history.path)
            try #require(writer.lastFailure != nil, note)
        }
        let blocked = item["blocked"] as? String
        if let blocked { try setRights(0o500, on: #require(beside(blocked))) }
        let unreadable = item["unreadable"] as? Bool == true
        var all = zip(saved, try saved.map { try Data(contentsOf: $0) }).map { ($0, $1) }
        if unreadable { try setRights(0, on: sound) }
        let wordsStuck = item["wordsStuck"] as? Bool == true
        if wordsStuck { try setRights(0o500, on: history) }
        let stuck = item["requestStuck"] as? String
        let request = folder.appendingPathComponent("clips.delete-\(stuck.map { ids[$0]!.uuidString } ?? "")")
        if stuck != nil {
            try Data().write(to: request)
            try setRights(0o500, on: folder)
        }

        let action = item["action"] as! String
        func act() throws {
            switch action {
            case "delete": try writer.deleteNow(id: ids[item["delete"] as! String]!, journal: journal, clips: clips)
            case "expire": writer.deleteExpiredNow(retention: .month, now: now, protecting: [], journal: journal, clips: clips)
            default:
                try writer.deleteAllNow(clips: clips)
                if item["ended"] == nil { _ = clips.deleteAll() }
            }
        }
        try act()
        if wordsStuck { try setRights(0o700, on: history) }
        if item["ended"] != nil {
            (store, writer, clips) = open()
            writer.deleteExpiredNow(retention: .forever, now: now, protecting: [], journal: journal, clips: clips)
        }
        for clip in item["held"] as? [[String: Any]] ?? [] {
            #expect(save(clip, 0.9) == nil, "\(note): written after its conversation went")
            #expect(!files.fileExists(atPath: sound.appendingPathComponent(ids[clip["of"] as! String]!.uuidString).path), note)
        }
        var left = item["left"] as! [Int]
        for clip in item["during"] as? [[String: Any]] ?? [] {
            let url = try #require(save(clip, 0.8), note)
            left.append(all.count)
            all.append((url, try Data(contentsOf: url)))
        }
        func check(_ step: String, left: [Int], words: [String], warning: Bool) {
            #expect(clips.clips().map(\.path).sorted() == left.map { all[$0].0.path }.sorted(), "\(note): \(step)")
            for index in left { #expect((try? Data(contentsOf: all[index].0)) == all[index].1, "\(note): \(step), sound \(index)") }
            #expect(Set(store.listSummaries().map(\.id)) == Set(words.map { ids[$0]! }), "\(note): \(step), words")
            #expect(store.lastAutomaticExpiryFailed == warning, "\(note): \(step), warning")
            if let copy { #expect(!files.fileExists(atPath: copy.path), "\(note): \(step), copy") }
        }
        let words = item["words"] as! [String]
        let warning = item["warning"] as! Bool
        check("after it", left: unreadable ? [] : left, words: words, warning: warning)
        if item["waiting"] != nil {
            writer.saveNow(record(ids["B"]!, from: now - 1.5 * day, to: now - day, starred: false))
            check("once there is room", left: left, words: words, warning: false)
        }
        if wordsStuck {
            func sweep() { writer.deleteExpiredNow(retention: .forever, now: now, protecting: [], journal: journal, clips: clips) }
            if unreadable {
                try setRights(0o700, on: sound)
                sweep()
                check("with the clip folder back", left: left, words: words, warning: stuck != nil)
            }
            if let stuck {
                #expect(save(["of": stuck, "daysAgo": 0], 0.7) == nil, "\(note): the request would take it after a restart")
                try setRights(0o700, on: folder)
                #expect(save(["of": stuck, "daysAgo": 0], 0.7) != nil, note)
                sweep()
                #expect(!store.lastAutomaticExpiryFailed && !files.fileExists(atPath: request.path), note)
            }
            try act()
            check("done again", left: [1], words: ["B"], warning: false)
            return
        }
        guard blocked != nil || unreadable else { return }

        (store, writer, clips) = open()
        writer.deleteExpiredNow(retention: .forever, now: now, protecting: [], journal: journal, clips: clips)
        #expect(store.lastAutomaticExpiryFailed, "\(note): still blocked")
        try setRights(0o700, on: sound)
        writer.deleteExpiredNow(retention: .forever, now: now, protecting: [], journal: journal, clips: clips)
        check("with its rights back", left: left, words: words, warning: false)
        #expect(try files.contentsOfDirectory(atPath: sound.path).filter { $0.hasPrefix("deleted-") } == [], note)
        #expect(try Set(files.contentsOfDirectory(atPath: folder.path)).subtracting(["history", "clips", "journal.log"]) == [], note)
    }
}
