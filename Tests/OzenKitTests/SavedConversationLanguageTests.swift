import Foundation
import Testing
@testable import OzenKit

@Suite("A saved conversation keeps the language it was spoken in")
struct SavedConversationLanguageTests {
    private func lines(_ texts: [String]) -> [SavedSegment] {
        texts.enumerated().map {
            SavedSegment(id: UUID(), text: $0.element, speakerName: nil, speakerClusterID: nil, startTimestamp: Double($0.offset), isCommitted: true)
        }
    }

    private func record(_ id: UUID = UUID(), language: String?, texts: [String] = ["Take three pills"]) -> TranscriptSessionRecord {
        TranscriptSessionRecord(
            id: id, startedAt: 100, endedAt: nil, engine: .whisperKit, modelVariant: "small", inputName: "mic",
            segments: lines(texts), languageCode: language
        )
    }

    private func withDirectory(_ body: (URL) throws -> Void) rethrows {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-reclang-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    private func jsonObject(of record: TranscriptSessionRecord) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(record)) as? [String: Any])
    }

    private func decode(_ object: [String: Any]) throws -> TranscriptSessionRecord {
        try JSONDecoder().decode(TranscriptSessionRecord.self, from: JSONSerialization.data(withJSONObject: object))
    }

    @Test("saving then loading keeps the language")
    func roundTrip() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let saved = record(language: "en")
            try store.save(saved)
            #expect(store.load(id: saved.id)?.languageCode == "en")
        }
    }

    @Test("a conversation made by the live session carries its language")
    func makeCarriesLanguage() {
        let made = TranscriptSessionRecord.make(
            from: [], speakerName: { _ in nil }, id: UUID(), startedAt: 1, endedAt: nil,
            engine: .whisperKit, modelVariant: nil, inputName: nil, languageCode: "en"
        )
        #expect(made.languageCode == "en")
    }

    @Test("an older file without the language loads, with none")
    func oldFileLoads() throws {
        var object = try jsonObject(of: record(language: "en"))
        object.removeValue(forKey: "languageCode")
        let loaded = try decode(object)
        #expect(loaded.languageCode == nil)
        #expect(loaded.segments.count == 1)
        #expect(loaded.languageCode(orCurrent: "he") == "he")
    }

    @Test("a damaged language reads as missing and the conversation stays")
    func damagedValueLoads() throws {
        var object = try jsonObject(of: record(language: "en"))
        object["languageCode"] = ["not", "text"]
        let loaded = try decode(object)
        #expect(loaded.languageCode == nil)
        #expect(loaded.segments.count == 1)
    }

    @Test("an empty or garbled language reads as missing and the conversation stays")
    func garbledValueLoads() throws {
        for bad in ["", "e n!", "english-language-code", "--", "en-", "-en"] {
            var object = try jsonObject(of: record(language: "en"))
            object["languageCode"] = bad
            let loaded = try decode(object)
            #expect(loaded.languageCode == nil, "value: \(bad)")
            #expect(loaded.segments.count == 1)
        }
    }

    @Test("the record's own language wins over the current one")
    func ownLanguageWins() {
        #expect(record(language: "en").languageCode(orCurrent: "he") == "en")
    }

    @Test("the export of an English conversation lists its numbers while the setting is Hebrew")
    func exportUsesOwnLanguage() {
        let texts = (0..<TranscriptHistoryStore.numbersBlockMinimumLines).map { $0 == 3 ? "Take three pills" : "Hello there \($0)" }
        let english = TranscriptHistoryStore.exportText(record(language: "en", texts: texts), utcOffsetAt: { _ in 0 }, currentLanguageCode: "he")
        let listed = english.components(separatedBy: "\n\n").first { $0.hasPrefix("Numbers mentioned:") || $0.hasPrefix("מספרים שנאמרו:") }
        #expect(listed?.contains("three pills") == true)
    }

    @Test("autosave keeps the first save's language")
    func autosaveKeepsFirstLanguage() throws {
        try withDirectory { dir in
            let id = UUID()
            let store = TranscriptHistoryStore(directoryURL: dir)
            try store.save(record(id, language: "en"))
            try store.save(record(id, language: "he"))
            #expect(store.load(id: id)?.languageCode == "en", "remembered path")
            let fresh = TranscriptHistoryStore(directoryURL: dir)
            try fresh.save(record(id, language: "he"))
            #expect(fresh.load(id: id)?.languageCode == "en", "file path")
        }
    }

    @Test("a conversation saved before the language existed stays without one")
    func oldConversationStaysWithout() throws {
        try withDirectory { dir in
            let id = UUID()
            try TranscriptHistoryStore(directoryURL: dir).save(record(id, language: nil))
            let fresh = TranscriptHistoryStore(directoryURL: dir)
            try fresh.save(record(id, language: "he"))
            #expect(fresh.load(id: id)?.languageCode == nil)
        }
    }

    @Test("rows and starred lines carry the language")
    func summaryAndStarred() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            var saved = record(language: "en")
            saved.segments[0].isStarred = true
            try store.save(saved)
            #expect(store.listSummaries().first?.languageCode == "en")
            #expect(store.starredLines().first?.languageCode == "en")
        }
    }

    private func mixed(_ texts: [String], lineLanguages: [Any?], starred: Set<Int> = []) throws -> TranscriptSessionRecord {
        var saved = record(language: "he", texts: texts)
        for index in starred { saved.segments[index].isStarred = true }
        var object = try jsonObject(of: saved)
        var entries = try #require(object["segments"] as? [[String: Any]])
        for (index, language) in lineLanguages.enumerated() {
            if let language { entries[index]["languageCode"] = language }
        }
        object["segments"] = entries
        return try decode(object)
    }

    private func savedLineLanguages(_ record: TranscriptSessionRecord) throws -> [String?] {
        let entries = try #require(try jsonObject(of: record)["segments"] as? [[String: Any]])
        return entries.map { $0["languageCode"] as? String }
    }

    @Test("a line's own language is kept through a load and a save")
    func lineLanguageRoundTrips() throws {
        let loaded = try mixed(["בוקר טוב", "Good morning"], lineLanguages: ["he", "en"])
        #expect(try savedLineLanguages(loaded) == ["he", "en"])
    }

    @Test("a record written before lines had a language loads and saves unchanged")
    func oldLinesStayWithout() throws {
        let loaded = try mixed(["Good morning"], lineLanguages: [nil], starred: [0])
        #expect(try savedLineLanguages(loaded) == [nil])
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            try store.save(loaded)
            #expect(store.starredLines().first?.languageCode(orCurrent: "en") == "he")
        }
    }

    @Test("a damaged line language reads as missing and the line stays")
    func damagedLineLanguage() throws {
        for bad: Any in ["", "e n!", 7, ["en"]] {
            let loaded = try mixed(["Good morning"], lineLanguages: [bad])
            #expect(loaded.segments.count == 1)
            #expect(try savedLineLanguages(loaded) == [nil])
        }
    }

    @Test("a starred line and the row's preview follow the line's own language")
    func starredAndPreviewFollowTheLine() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            try store.save(try mixed(["Good morning", "בוקר טוב"], lineLanguages: ["en", "he"], starred: [0]))
            #expect(store.starredLines().first?.languageCode(orCurrent: "he") == "en")
            #expect(store.listSummaries().first?.languageCode == "en")
        }
    }

    @Test("a search result's preview carries the language of the line it shows")
    func searchPreviewFollowsTheMatchedLine() throws {
        try withDirectory { dir in
            let store = TranscriptHistoryStore(directoryURL: dir)
            let saved = try mixed(["Good morning", "בשעה 10:30"], lineLanguages: ["en", "he"])
            try store.save(saved)
            for pass in ["prepared", "rebuilt"] {
                let found = store.search("1030").first
                #expect(found?.preview == "בשעה 10:30", "\(pass)")
                #expect(found?.languageCode == "he", "\(pass)")
                try FileManager.default.removeItem(at: dir.appendingPathComponent(TranscriptHistoryStore.summariesFolderName))
            }
            #expect(store.listSummaries().first?.languageCode == "en")
        }
    }

    @Test("the export lists numbers said in a line of another language")
    func exportFollowsTheLine() throws {
        let count = TranscriptHistoryStore.numbersBlockMinimumLines
        let texts = (0..<count).map { $0 == 3 ? "Take three pills" : "שלום לכולם" }
        let languages: [Any?] = (0..<count).map { $0 == 3 ? "en" : "he" }
        let text = TranscriptHistoryStore.exportText(try mixed(texts, lineLanguages: languages), utcOffsetAt: { _ in 0 }, currentLanguageCode: "he")
        let listed = text.components(separatedBy: "\n\n").first { $0.hasPrefix("Numbers mentioned:") || $0.hasPrefix("מספרים שנאמרו:") }
        #expect(listed?.contains("three pills") == true)
    }

    @Test("History reads each line in its own language, then the conversation's, then the setting's")
    func perLineFallback() throws {
        let loaded = try mixed(["Good morning", "10:30"], lineLanguages: ["en", nil])
        #expect(loaded.segments.map { loaded.languageCode(of: $0, orCurrent: "ar") } == ["en", "he"])
        let older = record(language: nil)
        #expect(older.languageCode(of: older.segments[0], orCurrent: "ar") == "ar")
    }
}
