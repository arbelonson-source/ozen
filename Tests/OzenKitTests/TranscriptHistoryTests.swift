import Testing
@testable import OzenKit
import Foundation

@Suite("Transcript history persistence")
struct TranscriptHistoryTests {

    private func makeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ozen-history-\(UUID())")
    }

    private func segment(
        id: UUID = UUID(),
        text: String,
        speakerName: String? = nil,
        speakerClusterID: Int? = nil,
        startTimestamp: TimeInterval = 0,
        isCommitted: Bool = true
    ) -> SavedSegment {
        SavedSegment(
            id: id,
            text: text,
            speakerName: speakerName,
            speakerClusterID: speakerClusterID,
            startTimestamp: startTimestamp,
            isCommitted: isCommitted
        )
    }

    private func record(
        id: UUID = UUID(),
        startedAt: TimeInterval,
        endedAt: TimeInterval? = nil,
        segments: [SavedSegment]
    ) -> TranscriptSessionRecord {
        TranscriptSessionRecord(
            id: id,
            startedAt: startedAt,
            endedAt: endedAt,
            engine: .whisperKit,
            modelVariant: "small",
            inputName: "iPhone Microphone",
            segments: segments
        )
    }

    @Test("saving then loading a session returns exactly what was saved")
    func saveThenLoadRoundTrips() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        let original = record(startedAt: 100, endedAt: 200, segments: [segment(text: "שלום")])
        let saved = try store.save(original)
        #expect(saved == true)

        let loaded = store.load(id: original.id)
        #expect(loaded == original)
    }

    @Test("a conversation keeps the engine, model and microphone of its first save, whatever is in use when it is saved again")
    func sourceKeptAcrossSaves() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let id = UUID()
        let hello = segment(text: "שלום")
        _ = try store.save(TranscriptSessionRecord(id: id, startedAt: 100, endedAt: nil, engine: .appleSpeech, modelVariant: nil, inputName: "AirPods", segments: [hello]))
        _ = try store.save(TranscriptSessionRecord(id: id, startedAt: 100, endedAt: 300, engine: .whisperKit, modelVariant: "small", inputName: "iPhone Microphone", segments: [hello, segment(text: "מה נשמע")]))

        let loaded = try #require(store.load(id: id))
        #expect(loaded.engine == .appleSpeech)
        #expect(loaded.modelVariant == nil)
        #expect(loaded.inputName == "AirPods")
        #expect(loaded.segments.count == 2 && loaded.endedAt == 300)
        #expect(store.listSummaries().first?.engine == .appleSpeech)
    }

    @Test("an autosave of a conversation that can't be read right now writes nothing, so its name and source stay, and goes through once it can be read")
    func autosaveOfUnreadableConversationKeepsNameAndSource() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        let hello = segment(text: "שלום")
        var named = TranscriptSessionRecord(id: id, startedAt: 100, endedAt: nil, engine: .appleSpeech, modelVariant: nil, inputName: "AirPods", segments: [hello])
        named.title = "Dinner with Dana"
        try TranscriptHistoryStore(directoryURL: dir).save(named, updateSearchCaches: false)
        let url = dir.appendingPathComponent("\(id.uuidString).json")
        let saved = try Data(contentsOf: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }

        let store = TranscriptHistoryStore(directoryURL: dir)
        let autosave = TranscriptSessionRecord(
            id: id, startedAt: 100, endedAt: nil, engine: .whisperKit, modelVariant: "small", inputName: "iPhone Microphone",
            segments: [hello, segment(text: "מה נשמע")]
        )
        #expect(throws: (any Error).self) { try store.save(autosave) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        #expect(try Data(contentsOf: url) == saved)

        try store.save(autosave)
        let loaded = try #require(TranscriptHistoryStore(directoryURL: dir).load(id: id))
        #expect(loaded.title == "Dinner with Dana")
        #expect(loaded.engine == .appleSpeech)
        #expect(loaded.inputName == "AirPods")
        #expect(loaded.segments.count == 2)
    }

    @Test("a line whose confidence is not a number is saved without it, instead of the whole conversation failing to save")
    func nonFiniteConfidenceStillSaves() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        let odd = SavedSegment(id: UUID(), text: "הכדור בבוקר", speakerName: nil, speakerClusterID: nil, startTimestamp: 0, isCommitted: true, confidence: .nan)
        var changed = segment(text: "ובערב")
        changed.confidence = .infinity
        let original = record(startedAt: 100, endedAt: 200, segments: [odd, changed, segment(text: "שלום")])
        #expect(try store.save(original))

        let loaded = try #require(store.load(id: original.id))
        #expect(loaded.segments.map(\.text) == ["הכדור בבוקר", "ובערב", "שלום"])
        #expect(loaded.segments.allSatisfy { $0.confidence == nil })
    }

    @Test("renaming a voice rewrites every saved conversation that used the old name, and search finds the new one")
    func renameSpeakerAcrossHistory() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        let old = record(startedAt: 100, segments: [
            segment(text: "שלום", speakerName: "רותיי", startTimestamp: 100),
            segment(text: "מה נשמע", speakerName: "דני", startTimestamp: 105),
        ])
        let other = record(startedAt: 200, segments: [segment(text: "בוקר טוב", speakerName: "דני", startTimestamp: 200)])
        try store.save(old)
        try store.save(other)

        #expect(try store.renameSpeaker(from: "רותיי", to: "רותי") == 1)
        #expect(store.load(id: old.id)?.segments.map(\.speakerName) == ["רותי", "דני"])
        #expect(store.load(id: other.id) == other)
        #expect(store.search("רותי").map(\.id) == [old.id])
        #expect(store.search("רותיי").isEmpty)
        #expect(try store.renameSpeaker(from: "רותיי", to: "רותי") == 0)
    }

    @Test("a session with no segments is not written and reports it wasn't saved")
    func emptyRecordIsNotSaved() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        let empty = record(startedAt: 100, segments: [])
        let saved = try store.save(empty)
        #expect(saved == false)
        #expect(store.load(id: empty.id) == nil)
        #expect(store.listSummaries().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: dir.path))
    }

    @Test("saving the same session id again overwrites rather than duplicating it")
    func overwriteSameIdKeepsOneEntry() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        let id = UUID()
        try store.save(record(id: id, startedAt: 100, segments: [segment(text: "גרסה ראשונה")]))
        try store.save(record(id: id, startedAt: 100, segments: [segment(text: "גרסה שנייה")]))

        let summaries = store.listSummaries()
        #expect(summaries.count == 1)
        #expect(store.load(id: id)?.segments.first?.text == "גרסה שנייה")
    }

    @Test("listing summaries orders sessions newest-started first")
    func listingOrderIsNewestFirst() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        let oldest = record(startedAt: 100, segments: [segment(text: "ישן")])
        let middle = record(startedAt: 200, segments: [segment(text: "אמצע")])
        let newest = record(startedAt: 300, segments: [segment(text: "חדש")])
        try store.save(middle)
        try store.save(oldest)
        try store.save(newest)

        let order = store.listSummaries().map(\.startedAt)
        #expect(order == [300, 200, 100])
    }

    @Test("a corrupt file is skipped while other sessions still list correctly")
    func corruptFileIsSkipped() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        let good = record(startedAt: 100, segments: [segment(text: "תקין")])
        try store.save(good)
        try Data("not valid json".utf8).write(to: dir.appendingPathComponent("garbage.json"))

        let summaries = store.listSummaries()
        #expect(summaries.count == 1)
        #expect(summaries.first?.id == good.id)
    }

    @Test("a preview longer than 80 characters is truncated with an ellipsis")
    func previewTruncatesOverEightyCharacters() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        let longText = String(repeating: "א", count: 120)
        try store.save(record(startedAt: 100, segments: [segment(text: longText)]))

        let preview = store.listSummaries().first?.preview
        #expect(preview?.count == 81)
        #expect(preview?.hasSuffix("…") == true)
        #expect(preview == String(longText.prefix(80)) + "…")
    }

    @Test("a preview of 80 characters or fewer is not truncated")
    func previewUnderLimitIsUnchanged() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        let shortText = String(repeating: "ב", count: 80)
        try store.save(record(startedAt: 100, segments: [segment(text: shortText)]))

        let preview = store.listSummaries().first?.preview
        #expect(preview == shortText)
    }

    @Test("search doesn't find a conversation by its numbered or unknown speaker labels, and a delete leaves no older search file")
    func searchSkipsPlaceholderSpeakers() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let saved = record(startedAt: 100, segments: [
            segment(text: "שלום", speakerName: "דובר 2", startTimestamp: 100),
            segment(text: "מה נשמע", speakerName: "Unknown speaker", startTimestamp: 105),
            segment(text: "כן", speakerName: "רותי", startTimestamp: 110),
        ])
        try store.save(saved)
        #expect(store.search("2").isEmpty)
        #expect(store.search("דובר").isEmpty)
        #expect(store.search("unknown").isEmpty)
        #expect(store.search("רותי").map(\.id) == [saved.id])

        let older = ["v1", "v2"].map {
            dir.appendingPathComponent(TranscriptHistoryStore.summariesFolderName)
                .appendingPathComponent("\(saved.id.uuidString).search-\($0).txt")
        }
        for url in older { try Data("שלום".utf8).write(to: url) }
        try store.delete(id: saved.id)
        #expect(older.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
    }

    @Test("search is case-insensitive over segment text")
    func searchIsCaseInsensitive() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        try store.save(record(startedAt: 100, segments: [segment(text: "Hello Grandma")]))

        #expect(store.search("hello").count == 1)
        #expect(store.search("GRANDMA").count == 1)
        #expect(store.search("nonexistent").isEmpty)
    }

    @Test("a search of several words finds a conversation holding all of them, in any order, on any line or in a name")
    func searchMatchesEveryWord() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        try store.save(record(startedAt: 100, segments: [segment(text: "הרופא אמר"), segment(text: "שני כדורים ביום", speakerName: "דני")]))
        try store.save(record(startedAt: 200, segments: [segment(text: "כדורים של שוקולד")]))

        #expect(store.search("רופא כדורים").count == 1)
        #expect(store.search("כדורים   רופא").count == 1)
        #expect(store.search("דני רופא").count == 1)
        #expect(store.search("כדורים").count == 2)
        #expect(store.search("רופא שוקולד").isEmpty)
    }

    @Test("a search word typed with the article also finds it with another prefix or none, but a short name is not cut down")
    func searchLooksPastTheArticle() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        try store.save(record(startedAt: 100, segments: [segment(text: "צריך ללכת לרופא מחר")]))
        try store.save(record(startedAt: 200, segments: [segment(text: "רופא שיניים")]))
        try store.save(record(startedAt: 300, segments: [segment(text: "פרדס גדול")]))

        #expect(store.search("הרופא").count == 2)
        #expect(store.search("הרופא מחר").count == 1)
        #expect(store.search("הדס").isEmpty)

        let loaded = try #require(store.load(id: store.search("מחר")[0].id))
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: loaded, query: "הרופא") == loaded.segments.map(\.id))
    }

    @Test("a query typed with an attached preposition or conjunction also finds the bare word")
    func searchStripsAttachedPrefixesFromTheQuery() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        try store.save(record(startedAt: 100, segments: [segment(text: "הרופא אמר")]))
        try store.save(record(startedAt: 200, segments: [segment(text: "רופא שיניים")]))
        try store.save(record(startedAt: 300, segments: [segment(text: "שני כדורים ביום")]))

        // "to the doctor" and "and the doctor" both find a bare "doctor",
        // whether or not the saved text itself carries the article.
        #expect(store.search("לרופא").count == 2)
        #expect(store.search("והרופא").count == 2)
        // "and pills" finds a bare "pills" with no prefix at all.
        #expect(store.search("וכדורים").count == 1)
        // "for tomorrow" finds "tomorrow": a stem of three letters is kept.
        try store.save(record(startedAt: 400, segments: [segment(text: "נתראה מחר בבוקר")]))
        #expect(store.search("למחר").count == 1)
    }

    @Test("History keeps prefixed names and excludes unrelated words before and after caching")
    func historyNameCases() throws {
        struct Case: Decodable {
            let query: String
            let matches: [String]
            let misses: [String]
        }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/history-names.json")
        for item in try JSONDecoder().decode([Case].self, from: Data(contentsOf: file)) {
            let dir = makeTempDirectory()
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = TranscriptHistoryStore(directoryURL: dir)
            for (index, text) in (item.matches + item.misses).enumerated() {
                let saved = record(startedAt: Double(index + 1), segments: [segment(text: text)])
                try store.save(saved, updateSearchCaches: false)
            }
            for _ in 0..<2 {
                #expect(Set(store.search(item.query).map(\.preview)) == Set(item.matches), "\(item.query)")
            }
        }
    }

    @Test("shortening a Hebrew name never matches the middle or end of another word")
    func searchLimitsShortenedNames() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let unrelated = segment(text: "לילה, הרים ודברים")
        let name = segment(text: "מחר", speakerName: "מרים")
        let visit = record(startedAt: 100, segments: [unrelated, name])
        try store.save(visit)
        try store.save(record(startedAt: 200, segments: [unrelated]))

        #expect(store.search("הילה").isEmpty)
        #expect(store.search("מרים").map(\.id) == [visit.id])
        #expect(store.search("מרים").first?.preview == "מרים")
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: visit, query: "מרים") == [name.id])
        #expect(TranscriptHistoryStore.firstMatchingSegmentID(in: visit, query: "מרים") == name.id)
        #expect(store.search("דבר").count == 2)
    }

    @Test("a typed name leads the preview and jumps even when a shorter word came first")
    func historyNamesPreferTypedLine() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let lines = ["דוד", "לדוד הגיע", "דוד מחר", "לדוד שואל"].map { segment(text: $0) }
        let saved = record(startedAt: 100, segments: lines)
        try store.save(saved, updateSearchCaches: false)
        for _ in 0..<2 {
            #expect(store.search("לדוד").first?.preview == lines[1].text)
        }
        #expect(TranscriptHistoryStore.firstMatchingSegmentID(in: saved, query: "לדוד") == lines[1].id)
        let jumps = TranscriptHistoryStore.matchingSegmentIDs(in: saved, query: "לדוד")
        #expect(jumps == [lines[1].id, lines[3].id, lines[0].id, lines[2].id])
        #expect(store.search("לדוד מחר").first?.preview == lines[2].text)
        #expect(TranscriptHistoryStore.firstMatchingSegmentID(in: saved, query: "לדוד מחר") == lines[2].id)
    }

    @Test("a partial match prefers the typed name and skips automatic speaker numbers")
    func historyNamesPreferTypedPartial() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let lines = [segment(text: "דוד", speakerName: "Speaker 2"), segment(text: "לדוד הגיע"), segment(text: "מחר ב-2")]
        let saved = record(startedAt: 100, segments: lines)
        try store.save(saved)
        for (query, order) in [("לדוד מחר", [1, 2, 0]), ("2", [2])] {
            let ids = order.map { lines[$0].id }
            #expect(store.search(query).first?.preview == lines[order[0]].text)
            #expect(TranscriptHistoryStore.firstMatchingSegmentID(in: saved, query: query) == ids.first)
            #expect(TranscriptHistoryStore.matchingSegmentIDs(in: saved, query: query) == ids)
        }
    }

    @Test("a standalone word leads the preview and jumps ahead of longer and prefixed words")
    func historyNamesPreferStandaloneWord() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let lines = ["וְהרופא הגיע", "הרופאה הגיעה", "הָרוֹפֵא חזר", "הרופא כאן"].map { segment(text: $0) }
        let saved = record(startedAt: 100, segments: lines)
        try store.save(saved, updateSearchCaches: false)
        for _ in 0..<2 {
            #expect(store.search("הרופא").first?.preview == lines[2].text)
        }
        #expect(TranscriptHistoryStore.firstMatchingSegmentID(in: saved, query: "הרופא") == lines[2].id)
        let jumps = TranscriptHistoryStore.matchingSegmentIDs(in: saved, query: "הרופא")
        #expect(jumps == [lines[2].id, lines[3].id, lines[0].id, lines[1].id])
    }

    @Test("only a complete line with the typed words gets first rank")
    func historyNamesRankByBestLine() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        func save(_ at: Double, _ lines: String...) throws -> UUID {
            let saved = record(startedAt: at, segments: lines.map { segment(text: $0) })
            try store.save(saved, updateSearchCaches: false)
            return saved.id
        }
        let exact = try save(100, "מחר הרופא")
        let prefixed = try save(200, "והרופא מחר")
        let longer = try save(300, "הרופאה מחר")
        let split = try save(400, "הרופא", "מחר")
        let mixed = try save(500, "הרופא", "רופא מחר")
        for _ in 0..<2 {
            let hits = store.search("הרופא מחר")
            #expect(hits.map(\.id) == [exact, mixed, split, longer, prefixed])
            #expect(hits.first(where: { $0.id == mixed })?.preview == "רופא מחר")
        }
        let name = try save(600, "שלמה")
        let attached = try save(700, "מחכים לשלמה")
        #expect(store.search("שלמה").map(\.id) == [attached, name])
        let separate = try save(800, "医院")
        let joined = try save(900, "明天去医院")
        #expect(store.search("医院").map(\.id) == [joined, separate])
    }

    @Test("typed words on separate lines outrank newer variants without changing the best preview")
    func historyNamesRankSplitBeforeVariants() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let exact = record(startedAt: 100, segments: [segment(text: "הרופא לדוד")])
        let split = record(startedAt: 200, segments: [segment(text: "לדוד"), segment(text: "הרופא")])
        let mixed = record(startedAt: 86_500, segments: [segment(text: "הרופא"), segment(text: "לדוד רופא")])
        let variant = record(startedAt: 172_900, segments: [segment(text: "דוד רופא")])
        let prefixed = record(startedAt: 173_000, segments: [segment(text: "והרופא לדוד")])
        let expected = [exact, mixed, split, prefixed, variant]
        for saved in expected { try store.save(saved, updateSearchCaches: false) }

        let query = "לדוד הרופא"
        for _ in 0..<2 {
            let hits = store.search(query)
            #expect(hits.map(\.id) == expected.map(\.id))
            #expect(hits.first(where: { $0.id == mixed.id })?.preview == "לדוד רופא")
            let days = HistoryDays.grouped(hits, now: 173_100, preservingOrder: true) { _ in 0 }
            #expect(days.flatMap(\.sessions).map(\.id) == expected.map(\.id))
        }
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: mixed, query: query) == [mixed.segments[1].id])
        #expect(TranscriptHistoryStore.firstMatchingSegmentID(in: mixed, query: query) == mixed.segments[1].id)
    }

    @Test("a three-letter word still leads an attached prefix and a stripped stem stays whole")
    func historyNamesKeepShortWordFirst() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let plain = record(startedAt: 100, segments: [segment(text: "שלם")])
        let attached = record(startedAt: 200, segments: [segment(text: "ושלם")])
        let both = record(startedAt: 300, segments: [segment(text: "ושלם"), segment(text: "שלם")])
        for saved in [plain, attached, both] { try store.save(saved) }
        let hits = store.search("שלם")
        #expect(hits.map(\.id) == [both.id, plain.id, attached.id])
        #expect(hits.first?.preview == "שלם")
        #expect(TranscriptHistoryStore.firstMatchingSegmentID(in: both, query: "שלם") == both.segments[1].id)
        #expect(!TranscriptHistoryStore.SearchWord("ושלם").found(in: "בשלם"))
    }

    @Test("typed words rank ahead of a bare stem on the first search and with cached search text")
    func searchRanksTypedNamesFirst() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let older = record(startedAt: 100, segments: [segment(text: "לדוד הגיע")])
        let newer = record(startedAt: 86_500, segments: [segment(text: "הגיע לדוד")])
        let fallback = record(startedAt: 86_600, segments: [segment(text: "דוד הגיע?")])
        for saved in [older, newer, fallback] { try store.save(saved, updateSearchCaches: false) }

        for _ in 0..<2 {
            let hits = store.search("לדוד הגיע")
            #expect(hits.map(\.id) == [newer.id, older.id, fallback.id])
            let days = HistoryDays.grouped(hits, now: 86_700, preservingOrder: true) { _ in 0 }
            #expect(days.flatMap(\.sessions).map(\.id) == hits.map(\.id))
            #expect(Set(days.map(\.id)).count == 3)
        }
    }

    @Test("a word finds its plural and its 'of' form, and a plural finds the word, though the ending changes")
    func searchFindsNumberForms() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        // Lines as the home computer wrote them from broadcast speech.
        let medicines = record(startedAt: 100, segments: [segment(text: "לקחת את התרופות שלך?")])
        let dinner = record(startedAt: 200, segments: [segment(text: "אחרי ארוחת הערב")])
        let places = record(startedAt: 300, segments: [segment(text: "יש הרבה מקומות כאלה")])
        let medicine = record(startedAt: 400, segments: [segment(text: "הרופא נתן תרופה חדשה")])
        let child = record(startedAt: 500, segments: [segment(text: "הילד חזר מבית הספר")])
        let time = record(startedAt: 600, segments: [segment(text: "אין לי זמן עכשיו")])
        for saved in [medicines, dinner, places, medicine, child, time] {
            try store.save(saved)
        }

        #expect(Set(store.search("תרופה").map(\.id)) == [medicines.id, medicine.id])
        #expect(Set(store.search("תרופות").map(\.id)) == [medicines.id, medicine.id])
        #expect(store.search("ארוחה").map(\.id) == [dinner.id])
        #expect(store.search("מקום").map(\.id) == [places.id])
        #expect(store.search("ילדים").map(\.id) == [child.id])
        #expect(store.search("זמנים").map(\.id) == [time.id])
        #expect(store.search("התרופה").count == 2)
        #expect(TranscriptHistoryStore.SearchWord("ילדים").forms == ["ילדים", "ילד"])

        let loaded = try #require(store.load(id: medicines.id))
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: loaded, query: "תרופה") == loaded.segments.map(\.id))
        // A word of two letters is left alone: "ben" (son) is inside too many others.
        try store.save(record(startedAt: 700, segments: [segment(text: "שלושה בנים")]))
        #expect(store.search("בן").isEmpty)
        // One of three is not: "money" finds "the funds".
        try store.save(record(startedAt: 800, segments: [segment(text: "הכספים הגיעו")]))
        #expect(store.search("כסף").count == 1)
    }

    @Test("dictation punctuation and Hebrew quotes around a search query don't stop it matching")
    func searchIgnoresDictationPunctuation() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        try store.save(record(startedAt: 100, segments: [segment(text: "לקחת כדורים בבוקר")]))
        try store.save(record(startedAt: 200, segments: [segment(text: "ביקור אצל הרופא")]))

        #expect(store.search("כדורים?").count == 1)
        #expect(store.search("״רופא״").count == 1)
    }

    @Test("a number is found typed without the marks it was saved with: an amount, a phone number, a time")
    func searchFindsNumbersWithoutTheirMarks() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        try store.save(record(startedAt: 100, segments: [segment(text: "זה עולה 2,500 שקל")]))
        try store.save(record(startedAt: 200, segments: [segment(text: "תתקשרי אליו ל-050-1234567")]))
        try store.save(record(startedAt: 300, segments: [segment(text: "התור הוא בשעה 10:30")]))
        try store.save(record(startedAt: 400, segments: [segment(text: "5:30 בבוקר, לא לשכוח")]))

        #expect(store.search("530").count == 1)
        #expect(store.search("2500").count == 1)
        #expect(store.search("2,500").count == 1)
        #expect(store.search("0501234567").count == 1)
        #expect(store.search("050-1234567").count == 1)
        #expect(store.search("10:30").count == 1)
        #expect(store.search("1030").count == 1)
        #expect(store.search("2501").isEmpty)
    }

    @Test("a search result's preview shows the line that matched, not always the conversation's first line")
    func searchPreviewShowsTheMatchingLine() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        var segments = [segment(text: "בוקר טוב")]
        segments += (1...13).map { segment(text: "שורת מילוי מספר \($0)") }
        segments.append(segment(text: "לקחת כדור אחד בבוקר"))
        try store.save(record(startedAt: 100, segments: segments))

        let results = store.search("כדור")
        #expect(results.count == 1)
        #expect(results.first?.preview.contains("לקחת כדור אחד בבוקר") == true)
        #expect(results.first?.preview.contains("בוקר טוב") == false)

        // Listing without a query is unaffected: the cached line-1 preview
        // still reads the greeting.
        #expect(store.listSummaries().first?.preview == "בוקר טוב")
    }

    @Test("a search result's preview shows the matching line as it was said, its time, capitals and commas kept")
    func searchPreviewKeepsTheLineAsSaid() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        try store.save(record(startedAt: 100, segments: [segment(text: "Good morning"), segment(text: "The dentist moved it to Thursday, at 10:30.")]))

        // From the search text prepared on saving, then from the conversation read whole.
        #expect(store.search("dentist 1030").map(\.preview) == ["The dentist moved it to Thursday, at 10:30."])
        try FileManager.default.removeItem(at: dir.appendingPathComponent(TranscriptHistoryStore.summariesFolderName))
        #expect(store.search("dentist 1030").map(\.preview) == ["The dentist moved it to Thursday, at 10:30."])
    }

    @Test("a search that matches a speaker's name previews the name as written")
    func searchPreviewKeepsTheNameAsWritten() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        try store.save(record(startedAt: 100, segments: [segment(text: "How are you", speakerName: "Dr. Levi")]))

        #expect(store.search("levi").map(\.preview) == ["Dr. Levi"])
        try FileManager.default.removeItem(at: dir.appendingPathComponent(TranscriptHistoryStore.summariesFolderName))
        #expect(store.search("levi").map(\.preview) == ["Dr. Levi"])
    }

    @Test("search matches on speaker name even when the text doesn't contain the query")
    func searchMatchesSpeakerNames() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        try store.save(record(
            startedAt: 100,
            segments: [segment(text: "מה שלומך", speakerName: "סבתא")]
        ))

        #expect(store.search("סבתא").count == 1)
        #expect(store.search("סבא").isEmpty)
    }

    @Test("search ignores Hebrew niqqud on both sides of the comparison")
    func searchIsNiqqudInsensitive() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        try store.save(record(startedAt: 100, segments: [segment(text: "שָׁלוֹם")]))

        #expect(store.search("שלום").count == 1)
    }

    @Test("a Maqaf-joined word is found whether the query types it with a space or a plain hyphen")
    func searchAcrossMaqafJoinedWords() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        try store.save(record(startedAt: 100, segments: [segment(text: "ביקור בבית\u{05BE}חולים בתל\u{05BE}אביב")]))

        #expect(store.search("תל אביב").count == 1)
        #expect(store.search("בית חולים").count == 1)
        // The real regression: a query typed with a plain hyphen instead of
        // a space ("tel-aviv") used to fail, because the Maqaf in the saved
        // text was deleted outright rather than turned into a space, fusing
        // the two halves into one word the hyphenated query never matched.
        #expect(store.search("תל-אביב").count == 1)
    }

    @Test("an empty or whitespace-only search query returns every session")
    func emptySearchQueryReturnsAll() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        try store.save(record(startedAt: 100, segments: [segment(text: "אחד")]))
        try store.save(record(startedAt: 200, segments: [segment(text: "שתיים")]))

        #expect(store.search("").count == 2)
        #expect(store.search("   ").count == 2)
    }

    @Test("delete and deleteAll remove sessions, and deleting a missing id doesn't throw")
    func deleteAndDeleteAllRemoveSessions() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        let first = record(startedAt: 100, segments: [segment(text: "אחד")])
        let second = record(startedAt: 200, segments: [segment(text: "שתיים")])
        try store.save(first)
        try store.save(second)

        try store.delete(id: first.id)
        #expect(store.load(id: first.id) == nil)
        #expect(store.listSummaries().count == 1)

        try store.delete(id: UUID())

        try store.deleteAll()
        #expect(store.listSummaries().isEmpty)
    }

    @Test("delete all accepts a missing history folder but reports a blocked one")
    func deleteAllRequiresReadableHistoryFolder() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        try store.deleteAll()

        let blocker = Data("blocked".utf8)
        try blocker.write(to: dir)
        #expect(store.listSummaries().isEmpty)
        #expect(throws: (any Error).self) { try store.deleteAll() }
        #expect(try Data(contentsOf: dir) == blocker)
    }

    @Test("delete all accepts a history folder that can't exist because a file is in its parent's place")
    func deleteAllWithAFileInTheParentsPlace() throws {
        let parent = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: parent) }
        let blocker = Data("blocked".utf8)
        try blocker.write(to: parent)
        try TranscriptHistoryStore(directoryURL: parent.appendingPathComponent("history", isDirectory: true)).deleteAll()
        #expect(try Data(contentsOf: parent) == blocker)
    }

    @Test("delete all still deletes every conversation when the cache folder can't be removed")
    func deleteAllSurvivesAStuckCacheFolder() throws {
        let dir = makeTempDirectory()
        let summaries = dir.appendingPathComponent(TranscriptHistoryStore.summariesFolderName, isDirectory: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: summaries.path)
            try? FileManager.default.removeItem(at: dir)
        }
        let store = TranscriptHistoryStore(directoryURL: dir)
        try store.save(record(startedAt: 100, segments: [segment(text: "אחד")]))
        #expect(store.listSummaries().count == 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: summaries.path)

        try store.deleteAll()
        #expect(store.listSummaries().isEmpty)
    }

    @Test("launch retries refused temporary deletes without a retention sweep")
    func launchRetriesTemporaryDeletes() throws {
        let fm = FileManager.default
        let dir = makeTempDirectory()
        let summaries = dir.appendingPathComponent(TranscriptHistoryStore.summariesFolderName, isDirectory: true)
        defer {
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: summaries.path)
            try? fm.removeItem(at: dir)
        }
        let store = TranscriptHistoryStore(directoryURL: dir)
        try store.save(record(startedAt: 100, segments: [segment(text: "words")]))
        let old = [dir.appendingPathComponent(".dat.nosync1A.a1b2c3"),
                   summaries.appendingPathComponent(".dat.nosync1B.d4e5f6"),
                   summaries.appendingPathComponent("private-old.tmp")]
        let fresh = dir.appendingPathComponent(".dat.nosync1C.g7h8i9")
        let unrelated = dir.appendingPathComponent(".dat.nosync-other.tmp")
        for url in old + [unrelated] {
            try Data([1]).write(to: url)
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-300)], ofItemAtPath: url.path)
        }
        try Data([1]).write(to: fresh)
        try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: summaries.path)
        try store.deleteAll()
        try #require(fm.fileExists(atPath: old[1].path))
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: summaries.path)

        _ = TranscriptHistoryStore(directoryURL: dir)
        for url in old { #expect(!fm.fileExists(atPath: url.path)) }
        #expect(fm.fileExists(atPath: fresh.path))
        #expect(fm.fileExists(atPath: unrelated.path))
    }

    @Test("a summary made from a version read before the conversation was saved again is not kept as fresh")
    func staleListingSummaryIsDropped() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        var conversation = record(startedAt: 100, segments: [segment(text: "אחד")])
        try store.save(conversation)
        let url = dir.appendingPathComponent("\(conversation.id.uuidString).json")
        let readBefore = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        let oldSummary = TranscriptSessionSummary(summarizing: conversation)

        Thread.sleep(forTimeInterval: 0.02)
        conversation.segments.append(segment(text: "שתיים"))
        try store.save(conversation)
        store.writeSummary(oldSummary, forRecordFile: url, recordModifiedAt: readBefore)

        #expect(store.listSummaries().first?.segmentCount == 2)
    }

    @Test("exported text matches the exact expected line format")
    func exportTextFormatIsExact() {
        let withName = segment(text: "שלום", speakerName: "סבתא", startTimestamp: 3_661)
        let withoutName = segment(text: "מה נשמע", speakerName: nil, startTimestamp: 3_665)
        let session = record(startedAt: 3_661, segments: [withName, withoutName])

        let text = TranscriptHistoryStore.exportText(session)
        #expect(text == "שיחה מתאריך 01.01.1970\n\n[01:01:01] סבתא: שלום\n[01:01:05] מה נשמע")
    }

    private func threeConversationsNewestFirst() -> [TranscriptSessionRecord] {
        [
            record(startedAt: 176_400, segments: [segment(text: "טוב", startTimestamp: 176_400)]),
            record(startedAt: 90_000, segments: [segment(text: "מה נשמע", startTimestamp: 90_000)]),
            record(startedAt: 3_661, segments: [segment(text: "שלום", speakerName: "סבתא", startTimestamp: 3_661)]),
        ]
    }

    @Test("sharing everything has nothing to share without conversations")
    func exportAllTextIsNilWithoutRecords() {
        #expect(TranscriptHistoryStore.exportAllText([], utcOffsetAt: { _ in 0 }, marksUncertain: false) == nil)
    }

    @Test("sharing everything with one conversation is the heading and that conversation's own share text")
    func exportAllTextOfOneRecord() {
        let only = record(startedAt: 3_661, segments: [segment(text: "שלום", speakerName: "סבתא", startTimestamp: 3_661)])
        #expect(TranscriptHistoryStore.exportAllText([only], utcOffsetAt: { _ in 0 }, marksUncertain: false)
            == "כל השיחות מתוך אוזן\n\nשיחה מתאריך 01.01.1970\n\n[01:01:01] סבתא: שלום")
    }

    @Test("sharing everything writes the oldest conversation first, a rule between them and none after the last")
    func exportAllTextIsOldestFirstWithSeparators() {
        let rule = "\n\n──────────\n\n"
        let expected = "כל השיחות מתוך אוזן\n\n"
            + "שיחה מתאריך 01.01.1970\n\n[01:01:01] סבתא: שלום" + rule
            + "שיחה מתאריך 02.01.1970\n\n[01:00:00] מה נשמע" + rule
            + "שיחה מתאריך 03.01.1970\n\n[01:00:00] טוב"
        let records = threeConversationsNewestFirst()
        #expect(TranscriptHistoryStore.exportAllText(records, utcOffsetAt: { _ in 0 }, marksUncertain: false) == expected)
        #expect(TranscriptHistoryStore.exportAllText(records.reversed(), utcOffsetAt: { _ in 0 }, marksUncertain: false) == expected)
    }

    @Test("the file of everything holds exactly the text of everything, oldest first, ties in History's order")
    func exportAllFileMatchesTheText() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        for saved in threeConversationsNewestFirst() + [record(startedAt: 90_000, segments: [segment(text: "עוד אחת באותה שעה", startTimestamp: 90_000)])] {
            try store.save(saved)
        }
        let file = dir.appendingPathComponent("everything.txt")

        #expect(try store.writeExportAll(to: file, utcOffsetAt: { _ in 7_200 }, marksUncertain: true))

        let records = store.listSummaries().compactMap { store.load(id: $0.id) }
        let expected = try #require(TranscriptHistoryStore.exportAllText(records, utcOffsetAt: { _ in 7_200 }, marksUncertain: true))
        #expect(try Data(contentsOf: file) == Data(expected.utf8))
    }

    @Test("the export counts a damaged conversation even when History cannot list it")
    func exportCountsDamagedFile() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        try store.save(threeConversationsNewestFirst()[0])
        try Data("{}".utf8).write(to: dir.appendingPathComponent("\(UUID().uuidString).json"))
        let file = dir.appendingPathComponent("everything.txt")
        let result = try store.writeExportAllCounting(to: file, utcOffsetAt: { _ in 0 }, marksUncertain: false)
        #expect(result.skipped == 1)
        let notice = try #require(TranscriptHistoryStore.exportAllSkippedNotice(1))
        #expect(try String(contentsOf: file, encoding: .utf8).hasSuffix(notice))
    }

    @Test("the file of everything takes one conversation at a time: each is written before the next is loaded")
    func exportAllWritesOneConversationAtATime() throws {
        let records = threeConversationsNewestFirst()
        let summaries = records.map(TranscriptSessionSummary.init(summarizing:))
        var events: [String] = []
        let wrote = try TranscriptHistoryStore.writeExportAll(
            summaries,
            load: { id in
                events.append("load \(records.firstIndex { $0.id == id }!)")
                return records.first { $0.id == id }
            },
            utcOffsetAt: { _ in 0 },
            marksUncertain: false,
            write: { _ in events.append("write") }
        )
        #expect(wrote)
        #expect(events == ["load 2", "write", "write", "load 1", "write", "write", "load 0", "write", "write"])
    }

    @Test("with no conversation that can be read, the file of everything is not left behind")
    func exportAllWithNothingReadable() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("everything.txt")
        #expect(try !store.writeExportAll(to: file, utcOffsetAt: { _ in 0 }, marksUncertain: false))
        #expect(!FileManager.default.fileExists(atPath: file.path))
        let skipped = try TranscriptHistoryStore.writeExportAll(
            threeConversationsNewestFirst().map(TranscriptSessionSummary.init(summarizing:)),
            load: { _ in nil },
            utcOffsetAt: { _ in 0 },
            marksUncertain: false,
            write: { _ in Issue.record("wrote with nothing loaded") }
        )
        #expect(!skipped)
    }

    @Test("sharing everything marks the lines the screen was unsure of, unless the marks are turned off")
    func exportAllTextPassesUncertainMarkingThrough() {
        var unsure = segment(text: "שני כדורים בעשר וחצי", speakerName: "רופא", startTimestamp: 3_661)
        unsure.confidence = 0.7
        let session = record(startedAt: 3_661, segments: [unsure])
        #expect(TranscriptHistoryStore.exportAllText([session], utcOffsetAt: { _ in 0 }, marksUncertain: true)
            == "כל השיחות מתוך אוזן\n\nשיחה מתאריך 01.01.1970\n\n[01:01:01] ייתכן שלא נשמעה נכון. רופא: שני כדורים בעשר וחצי")
        #expect(TranscriptHistoryStore.exportAllText([session], utcOffsetAt: { _ in 0 }, marksUncertain: false)
            == "כל השיחות מתוך אוזן\n\nשיחה מתאריך 01.01.1970\n\n[01:01:01] רופא: שני כדורים בעשר וחצי")
    }

    @Test("the file of everything is named by today's date on the phone's clock, in the app's language")
    func exportAllFileNameUsesTheLocalDate() {
        Localization.$override.withValue(.hebrew) {
            #expect(TranscriptHistoryStore.exportAllFileName(now: 1_700_000_000, utcOffsetSeconds: 0) == "שיחות מתוך אוזן 2023-11-14.txt")
        }
        Localization.$override.withValue(.english) {
            #expect(TranscriptHistoryStore.exportAllFileName(now: 1_700_000_000, utcOffsetSeconds: 0) == "Conversations from Ozen 2023-11-14.txt")
            #expect(TranscriptHistoryStore.exportAllFileName(now: 1_700_000_000, utcOffsetSeconds: 10_800) == "Conversations from Ozen 2023-11-15.txt")
        }
    }

    @Test("shared text warns on a line the screen marked unsure, unless the marks are turned off")
    func exportTextWarnsOnUnsureLines() {
        var unsure = segment(text: "שני כדורים בעשר וחצי", speakerName: "רופא", startTimestamp: 3_661)
        unsure.confidence = 0.7
        var sure = segment(text: "ולחזור בעוד חודש", speakerName: nil, startTimestamp: 3_665)
        sure.confidence = 0.97
        let session = record(startedAt: 3_661, segments: [unsure, sure])
        let offset: (TimeInterval) -> Int = { _ in 0 }
        #expect(TranscriptHistoryStore.exportText(session, utcOffsetAt: offset, marksUncertain: true)
            == "שיחה מתאריך 01.01.1970\n\n[01:01:01] ייתכן שלא נשמעה נכון. רופא: שני כדורים בעשר וחצי\n[01:01:05] ולחזור בעוד חודש")
        #expect(TranscriptHistoryStore.exportText(session, utcOffsetAt: offset, marksUncertain: false)
            == "שיחה מתאריך 01.01.1970\n\n[01:01:01] רופא: שני כדורים בעשר וחצי\n[01:01:05] ולחזור בעוד חודש")
    }

    @Test("shared text drops 'Unknown speaker' in any language but keeps real and numbered names")
    func exportTextDropsUnknownSpeaker() {
        let session = record(startedAt: 3_661, segments: [
            segment(text: "שלום", speakerName: "סבתא", startTimestamp: 3_661),
            segment(text: "מה נשמע", speakerName: "דובר לא ידוע", startTimestamp: 3_662),
            segment(text: "טוב", speakerName: "Unknown speaker", startTimestamp: 3_663),
            segment(text: "יופי", speakerName: "דובר 2", startTimestamp: 3_664),
        ])
        #expect(TranscriptHistoryStore.exportText(session) == "שיחה מתאריך 01.01.1970\n\n[01:01:01] סבתא: שלום\n[01:01:02] מה נשמע\n[01:01:03] טוב\n[01:01:04] דובר 2: יופי")
    }

    @Test("shared text keeps each line's own clock time across daylight saving")
    func exportUsesOffsetAtEachTimestamp() throws {
        let israel = try #require(TimeZone(identifier: "Asia/Jerusalem"))
        let offset: (TimeInterval) -> Int = { israel.secondsFromGMT(for: Date(timeIntervalSince1970: $0)) }
        let summer = record(startedAt: 1_782_905_400, segments: [segment(text: "בקיץ", startTimestamp: 1_782_905_400)])
        let winter = record(startedAt: 1_768_476_600, segments: [segment(text: "בחורף", startTimestamp: 1_768_476_600)])

        #expect(TranscriptHistoryStore.exportText(summer, utcOffsetAt: offset).hasSuffix("[14:30:00] בקיץ"))
        #expect(TranscriptHistoryStore.exportText(winter, utcOffsetAt: offset).hasSuffix("[13:30:00] בחורף"))
    }

    @Test("the export heading and numbers block are in English when the app is")
    func exportTextEnglishHeading() {
        Localization.$override.withValue(.english) {
            let untitled = record(startedAt: 3_661, segments: [segment(text: "שלום", startTimestamp: 3_661)])
            #expect(TranscriptHistoryStore.exportText(untitled).hasPrefix("Conversation from 01.01.1970"))

            var segments = (0..<19).map { index in
                segment(text: "line", startTimestamp: 3_600 + TimeInterval(index))
            }
            segments[3] = segment(text: "10:30", speakerName: "doctor", startTimestamp: 3_603)
            segments.append(segment(text: "thanks", startTimestamp: 3_619))
            let long = TranscriptHistoryStore.exportText(record(startedAt: 3_600, segments: segments))
            #expect(long.contains("Numbers mentioned:"))
            #expect(long.contains("The conversation:"))
        }
    }

    @Test("a long conversation shared as text opens with its lines that had numbers; a short one doesn't")
    func exportTextNumbersBlock() {
        var segments = (0..<19).map { index in
            segment(text: "משפט רגיל", speakerName: nil, startTimestamp: 3_600 + TimeInterval(index))
        }
        segments[3] = segment(text: "התור ב-10:30", speakerName: "רופא", startTimestamp: 3_603)
        segments[7] = segment(text: "שלושה כדורים ביום", speakerName: nil, startTimestamp: 3_607)
        segments[9] = segment(text: "רק פעם אחת", speakerName: nil, startTimestamp: 3_609)

        let short = TranscriptHistoryStore.exportText(record(startedAt: 3_600, segments: segments))
        #expect(short.contains("מספרים שנאמרו") == false)

        segments.append(segment(text: "תודה", speakerName: nil, startTimestamp: 3_619))
        let long = TranscriptHistoryStore.exportText(record(startedAt: 3_600, segments: segments))
        #expect(long.hasPrefix("שיחה מתאריך 01.01.1970\n\nמספרים שנאמרו:\n[01:00:03] רופא: התור ב-10:30\n[01:00:07] שלושה כדורים ביום\n\nהשיחה:\n[01:00:00] משפט רגיל\n"))
        #expect(long.hasSuffix("[01:00:19] תודה"))
    }

    @Test("make(from:) drops empty-text segments and resolves speaker names")
    func makeFromDropsEmptySegmentsAndResolvesNames() {
        let keptID = UUID()
        let droppedID = UUID()
        let unnamedID = UUID()
        let live: [TranscriptSegment] = [
            TranscriptSegment(
                id: keptID,
                text: "שלום סבתא",
                isCommitted: true,
                speakerClusterID: 0,
                startTimestamp: 10,
                lastUpdateTimestamp: 10
            ),
            TranscriptSegment(
                id: droppedID,
                text: "   ",
                isCommitted: false,
                speakerClusterID: nil,
                startTimestamp: 20,
                lastUpdateTimestamp: 20
            ),
            TranscriptSegment(
                id: unnamedID,
                text: "מי זה",
                isCommitted: false,
                speakerClusterID: 3,
                startTimestamp: 30,
                lastUpdateTimestamp: 30
            ),
        ]

        let record = TranscriptSessionRecord.make(
            from: live,
            speakerName: { segment in
                switch segment.speakerClusterID {
                case 0: return "סבתא"
                default: return nil
                }
            },
            id: UUID(),
            startedAt: 5,
            endedAt: nil,
            engine: .appleSpeech,
            modelVariant: nil,
            inputName: nil
        )

        #expect(record.segments.map(\.id) == [keptID, unnamedID])
        #expect(record.segments.first?.speakerName == "סבתא")
        #expect(record.segments.last?.speakerName == nil)
        #expect(record.segments.last?.speakerClusterID == 3)
    }

    @Test("a record missing segments, modelVariant, inputName, and endedAt still decodes with defaults")
    func tolerantDecodingOfOlderRecord() throws {
        let json = """
        {"id":"1E2B4D2A-6C5F-4F1B-9C3E-000000000001","startedAt":100,"engine":"whisperKit"}
        """
        let decoded = try JSONDecoder().decode(TranscriptSessionRecord.self, from: Data(json.utf8))

        #expect(decoded.startedAt == 100)
        #expect(decoded.engine == .whisperKit)
        #expect(decoded.endedAt == nil)
        #expect(decoded.modelVariant == nil)
        #expect(decoded.inputName == nil)
        #expect(decoded.segments.isEmpty)
    }

    @Test("total size on disk is what the saved files take, not their folders, and zero once everything is deleted")
    func totalSizeOnDiskReflectsSavedFiles() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)

        #expect(store.totalSizeOnDisk() == 0)

        try store.save(record(startedAt: 100, segments: [segment(text: "בדיקה")]))
        #expect(store.totalSizeOnDisk() > 0)
        let saved = try FileManager.default.subpathsOfDirectory(atPath: dir.path).map { dir.appendingPathComponent($0).path }
        let fileBytes = try saved.reduce(Int64(0)) { sum, path in
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else { return sum }
            return sum + ((attributes[.size] as? NSNumber)?.int64Value ?? 0)
        }
        #expect(store.totalSizeOnDisk() == fileBytes)

        try store.deleteAll()
        #expect(store.totalSizeOnDisk() == 0)
    }

    @Test("export applies the caller's UTC offset so times read as local clock time")
    func exportUsesUTCOffset() {
        let record = TranscriptSessionRecord(
            startedAt: 0, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [SavedSegment(id: UUID(), text: "בוקר", speakerName: nil, speakerClusterID: nil, startTimestamp: 3_600, isCommitted: true)]
        )
        #expect(TranscriptHistoryStore.exportText(record) == "שיחה מתאריך 01.01.1970\n\n[01:00:00] בוקר")
        #expect(TranscriptHistoryStore.exportText(record, utcOffsetSeconds: 3 * 3_600) == "שיחה מתאריך 01.01.1970\n\n[04:00:00] בוקר")
        // West of Greenwich, a conversation that started at midnight UTC
        // was still on the previous day.
        #expect(TranscriptHistoryStore.exportText(record, utcOffsetSeconds: -2 * 3_600) == "שיחה מתאריך 31.12.1969\n\n[23:00:00] בוקר")
    }

    @Test("the summary lists the real names that took part, once each, without generic labels")
    func summarySpeakerNames() {
        func line(_ name: String?) -> SavedSegment {
            SavedSegment(id: UUID(), text: "שלום", speakerName: name, speakerClusterID: nil, startTimestamp: 0, isCommitted: true)
        }
        let names = TranscriptSessionSummary.realNames(in: [
            line("דובר 2"), line("רותי"), line(nil), line("אבי"), line("רותי"),
            line("דובר לא ידוע"), line("Speaker 3"), line("Unknown speaker"), line("דובר חדש"),
        ])
        #expect(names == ["רותי", "אבי", "דובר חדש"])
    }

    @Test("a placeholder saved while the app was in one language is still generic after switching to the other")
    func genericLabelSurvivesALanguageSwitch() {
        // SavedSegment.speakerName is a permanent snapshot: a session
        // recorded in Hebrew keeps "דובר לא ידוע" even after the app's
        // language later changes to English, at which point
        // EmbeddingClusterer.unknownSpeakerName itself evaluates to
        // "Unknown speaker" instead.
        Localization.$override.withValue(.english) {
            #expect(TranscriptSessionSummary.isGenericLabel("דובר לא ידוע"))
        }
        Localization.$override.withValue(.hebrew) {
            #expect(TranscriptSessionSummary.isGenericLabel("Unknown speaker"))
        }
    }

    @Test("placeholders saved in any of the app's languages stay generic; real names don't")
    func genericLabelsInEveryLanguage() {
        Localization.$override.withValue(.english) {
            for label in ["Unbekannter Sprecher", "未知说话人", "متحدث غير معروف", "Sprecher 3", "说话人 12", "Speaker 2"] {
                #expect(TranscriptSessionSummary.isGenericLabel(label), "\(label)")
            }
            for name in ["Dana", "Sprecher", "Speaker two", "דנה"] {
                #expect(!TranscriptSessionSummary.isGenericLabel(name), "\(name)")
            }
        }
        Localization.$override.withValue(.german) {
            #expect(TranscriptSessionSummary.isUnknownSpeakerLabel("דובר לא ידוע"))
            #expect(!TranscriptSessionSummary.isUnknownSpeakerLabel("Sprecher 3"))
        }
    }

    @Test("top speaker names rank by how many sessions they appeared in, ties broken alphabetically")
    func topSpeakerNamesRanking() {
        func summary(_ names: [String]) -> TranscriptSessionSummary {
            TranscriptSessionSummary(id: UUID(), startedAt: 0, endedAt: nil, segmentCount: 1, preview: "", engine: .whisperKit, speakerNames: names)
        }
        let names = TranscriptSessionSummary.topSpeakerNames(in: [
            summary(["רותי", "אבי"]),
            summary(["רותי"]),
            summary(["רותי", "דנה"]),
            summary(["דנה"]),
        ])
        #expect(names == ["רותי", "דנה", "אבי"])
    }

    @Test("top speaker names counts a name once per session, however many times it repeats in speakerNames")
    func topSpeakerNamesDedupesWithinSession() {
        func summary(_ names: [String]) -> TranscriptSessionSummary {
            TranscriptSessionSummary(id: UUID(), startedAt: 0, endedAt: nil, segmentCount: 1, preview: "", engine: .whisperKit, speakerNames: names)
        }
        // "רותי" repeats within one session but should still only count once
        // against that session, not three times.
        let names = TranscriptSessionSummary.topSpeakerNames(in: [summary(["רותי", "רותי", "אבי"]), summary(["אבי"])])
        #expect(names == ["אבי", "רותי"])
    }

    @Test("a chosen name stays through a search that finds none of their conversations, and goes once none is left at all")
    func speakerFilterKept() {
        func summary(_ names: [String]) -> TranscriptSessionSummary {
            TranscriptSessionSummary(id: UUID(), startedAt: 0, endedAt: nil, segmentCount: 1, preview: "", engine: .whisperKit, speakerNames: names)
        }
        let othersOnly = [summary(["אבי"]), summary(["דנה"])]
        #expect(TranscriptSessionSummary.speakerFilter("רותי", keptAfterLoading: othersOnly, everyConversation: false) == "רותי")
        #expect(TranscriptSessionSummary.speakerFilter("רותי", keptAfterLoading: othersOnly, everyConversation: true) == nil)
        #expect(TranscriptSessionSummary.speakerFilter("רותי", keptAfterLoading: [summary(["רותי"])], everyConversation: true) == "רותי")
        #expect(TranscriptSessionSummary.speakerFilter(nil, keptAfterLoading: othersOnly, everyConversation: true) == nil)
    }

    private func damagedRecord(_ store: TranscriptHistoryStore, in dir: URL, ids: [UUID]) throws -> (id: UUID, url: URL) {
        let saved = record(startedAt: 1_000, segments: [
            segment(id: ids[0], text: "one", speakerName: "Dana"),
            segment(id: ids[1], text: "two", speakerName: "Dana"),
            segment(id: ids[2], text: "three", speakerName: "Dana"),
        ])
        try store.save(saved)
        let url = dir.appendingPathComponent("\(saved.id.uuidString).json")
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var lines = try #require(object["segments"] as? [[String: Any]])
        lines[1].removeValue(forKey: "text")
        object["segments"] = lines
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        return (saved.id, url)
    }

    private func rawSegments(_ url: URL) throws -> [[String: Any]] {
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        return try #require(object["segments"] as? [[String: Any]])
    }

    @Test("renaming keeps a line the reader could not parse")
    func renameKeepsUnreadableLines() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let (id, url) = try damagedRecord(store, in: dir, ids: [UUID(), UUID(), UUID()])
        try store.rename(id: id, title: "Visit")
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(object["title"] as? String == "Visit")
        #expect(try rawSegments(url).count == 3)
    }

    @Test("starring keeps a line the reader could not parse")
    func toggleStarKeepsUnreadableLines() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let ids = [UUID(), UUID(), UUID()]
        let (id, url) = try damagedRecord(store, in: dir, ids: ids)
        let starred = try store.toggleStar(segmentID: ids[0], inSession: id)
        #expect(starred == true)
        let lines = try rawSegments(url)
        try #require(lines.count == 3)
        #expect(lines[0]["isStarred"] as? Bool == true)
        #expect(lines[1]["text"] == nil)
    }

    @Test("fixing a voice name keeps a line the reader could not parse")
    func renameSpeakerKeepsUnreadableLines() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let (_, url) = try damagedRecord(store, in: dir, ids: [UUID(), UUID(), UUID()])
        let changed = try store.renameSpeaker(from: "Dana", to: "Dani")
        #expect(changed == 1)
        let lines = try rawSegments(url)
        #expect(lines.count == 3)
        #expect(lines.map { $0["speakerName"] as? String } == ["Dani", "Dani", "Dani"])
    }

    @Test("renaming leaves a segments value that is not a list as it was")
    func renameLeavesNonListSegments() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let (id, url) = try damagedRecord(store, in: dir, ids: [UUID(), UUID(), UUID()])
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        object["segments"] = "future format"
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        try store.rename(id: id, title: "Visit")
        let after = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(after["segments"] as? String == "future format")
    }

    @Test("a voice name only on an unreadable line is still fixed")
    func renameSpeakerReachesNameOnUnreadableLine() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let (_, url) = try damagedRecord(store, in: dir, ids: [UUID(), UUID(), UUID()])
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var lines = try #require(object["segments"] as? [[String: Any]])
        lines[0]["speakerName"] = "Eli"
        lines[2]["speakerName"] = "Eli"
        lines[1]["speakerName"] = "Rina"
        object["segments"] = lines
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        _ = store.listSummaries()
        let changed = try store.renameSpeaker(from: "Rina", to: "Rinat")
        #expect(changed == 1)
        #expect(try rawSegments(url).map { $0["speakerName"] as? String } == ["Eli", "Rinat", "Eli"])
    }

    @Test("a stray entry in the line list does not block fixing a voice name or starring")
    func strayEntryDoesNotBlockEdits() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let ids = [UUID(), UUID(), UUID()]
        let (id, url) = try damagedRecord(store, in: dir, ids: ids)
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var entries = try #require(object["segments"] as? [Any])
        entries.append("stray")
        object["segments"] = entries
        try JSONSerialization.data(withJSONObject: object).write(to: url)
        let changed = try store.renameSpeaker(from: "Dana", to: "Dani")
        #expect(changed == 1)
        let starred = try store.toggleStar(segmentID: ids[0], inSession: id)
        #expect(starred == true)
        let after = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let kept = try #require(after["segments"] as? [Any])
        #expect(kept.count == 4)
        #expect(kept.last as? String == "stray")
        let first = try #require(kept.first as? [String: Any])
        #expect(first["speakerName"] as? String == "Dani")
        #expect(first["isStarred"] as? Bool == true)
    }
}

@Suite("Transcript history summary files")
struct TranscriptHistorySummaryCacheTests {
    private func makeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ozen-history-cache-\(UUID())")
    }

    private func record(id: UUID = UUID(), startedAt: TimeInterval, texts: [String]) -> TranscriptSessionRecord {
        TranscriptSessionRecord(
            id: id,
            startedAt: startedAt,
            endedAt: nil,
            engine: .whisperKit,
            modelVariant: "small",
            inputName: nil,
            segments: texts.map {
                SavedSegment(id: UUID(), text: $0, speakerName: nil, speakerClusterID: nil, startTimestamp: startedAt, isCommitted: true)
            }
        )
    }

    private func recordFile(_ dir: URL, _ id: UUID) -> URL {
        dir.appendingPathComponent("\(id.uuidString).json")
    }

    private func summaryFile(_ dir: URL, _ id: UUID) -> URL {
        dir.appendingPathComponent(TranscriptHistoryStore.summariesFolderName).appendingPathComponent("\(id.uuidString).json")
    }

    private func setModified(_ url: URL, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    @Test("the list comes from the summary file, without reading the full conversation")
    func listUsesSummary() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let saved = record(startedAt: 100, texts: ["שלום סבתא", "מה שלומך"])
        try store.save(saved)
        #expect(FileManager.default.fileExists(atPath: summaryFile(dir, saved.id).path))

        // Unreadable conversation, older than its summary: only a list that
        // trusts the summary can still show it.
        try Data("not json".utf8).write(to: recordFile(dir, saved.id))
        try setModified(recordFile(dir, saved.id), Date(timeIntervalSince1970: 1_000))

        let listed = store.listSummaries()
        #expect(listed.count == 1)
        #expect(listed.first?.preview == "שלום סבתא")
        #expect(listed.first?.segmentCount == 2)
    }

    @Test("a conversation saved by an older build, with no summary, is listed and gets one")
    func missingSummaryIsRebuilt() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let old = record(startedAt: 50, texts: ["ישן"])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(old).write(to: recordFile(dir, old.id))

        #expect(store.listSummaries().map(\.id) == [old.id])
        #expect(FileManager.default.fileExists(atPath: summaryFile(dir, old.id).path))
    }

    @Test("a save that skips the search caches writes no summary file, but the conversation still lists correctly")
    func saveWithoutCachesStillLists() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let saved = record(startedAt: 100, texts: ["שלום סבתא", "מה שלומך"])
        try store.save(saved, updateSearchCaches: false)

        #expect(!FileManager.default.fileExists(atPath: summaryFile(dir, saved.id).path))
        let listed = store.listSummaries()
        #expect(listed.count == 1)
        #expect(listed.first?.preview == "שלום סבתא")
        #expect(listed.first?.segmentCount == 2)
        // Listing rebuilds it, the way it does for any other missing cache.
        #expect(FileManager.default.fileExists(atPath: summaryFile(dir, saved.id).path))
    }

    @Test("a summary older than its conversation is rebuilt, not trusted")
    func staleSummaryIsRebuilt() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let id = UUID()
        try store.save(record(id: id, startedAt: 10, texts: ["אחת"]))

        // The conversation changed after its summary was written.
        try JSONEncoder().encode(record(id: id, startedAt: 10, texts: ["אחת", "שתיים", "שלוש"])).write(to: recordFile(dir, id))
        try setModified(summaryFile(dir, id), Date(timeIntervalSince1970: 1_000))
        try setModified(recordFile(dir, id), Date(timeIntervalSince1970: 2_000))

        #expect(store.listSummaries().first?.segmentCount == 3)
    }

    @Test("an unreadable summary is rebuilt from the conversation")
    func corruptSummaryIsRebuilt() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let saved = record(startedAt: 10, texts: ["טקסט"])
        try store.save(saved)
        try Data("{".utf8).write(to: summaryFile(dir, saved.id))

        #expect(store.listSummaries().first?.preview == "טקסט")
    }

    @Test("deleting a conversation removes its summary, so it can't reappear in the list")
    func deleteRemovesSummary() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let first = record(startedAt: 10, texts: ["א"])
        let second = record(startedAt: 20, texts: ["ב"])
        try store.save(first)
        try store.save(second)

        try store.delete(id: first.id)
        #expect(!FileManager.default.fileExists(atPath: summaryFile(dir, first.id).path))
        #expect(store.listSummaries().map(\.id) == [second.id])

        try store.deleteAll()
        #expect(store.listSummaries().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent(TranscriptHistoryStore.summariesFolderName).path))
        #expect(store.totalSizeOnDisk() == 0)
    }
}

@Suite("Transcript history search files")
struct TranscriptHistorySearchCacheTests {
    private func makeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ozen-history-search-\(UUID())")
    }

    private func record(id: UUID = UUID(), startedAt: TimeInterval = 10, lines: [(String, String?)]) -> TranscriptSessionRecord {
        TranscriptSessionRecord(
            id: id,
            startedAt: startedAt,
            endedAt: nil,
            engine: .whisperKit,
            modelVariant: nil,
            inputName: nil,
            segments: lines.map {
                SavedSegment(id: UUID(), text: $0.0, speakerName: $0.1, speakerClusterID: nil, startTimestamp: startedAt, isCommitted: true)
            }
        )
    }

    private func recordFile(_ dir: URL, _ id: UUID) -> URL {
        dir.appendingPathComponent("\(id.uuidString).json")
    }

    private func searchFile(_ dir: URL, _ id: UUID, version: Int = 8) -> URL {
        dir.appendingPathComponent(TranscriptHistoryStore.summariesFolderName).appendingPathComponent("\(id.uuidString).search-v\(version).txt")
    }

    @Test("a search file of the format before is removed once the new one is written")
    func olderSearchFileRemovedAfterRebuild() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let saved = record(lines: [("The dentist moved it to Thursday", nil)])
        try store.save(saved)
        let current = searchFile(dir, saved.id)
        try FileManager.default.removeItem(at: current)
        let previous = searchFile(dir, saved.id, version: 5)
        try Data("the dentist moved it to thursday".utf8).write(to: previous)

        #expect(store.search("dentist").map(\.id) == [saved.id])
        #expect(FileManager.default.fileExists(atPath: current.path))
        #expect(!FileManager.default.fileExists(atPath: previous.path))
    }

    @Test("a search file of the format before stays when the new one cannot be written")
    func olderSearchFileKeptWhenWriteFails() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let saved = record(lines: [("The dentist moved it to Thursday", nil)])
        try store.save(saved)
        let current = searchFile(dir, saved.id)
        try FileManager.default.removeItem(at: current)
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: false)
        let previous = searchFile(dir, saved.id, version: 5)
        try Data("the dentist moved it to thursday".utf8).write(to: previous)

        _ = store.search("dentist")
        #expect(FileManager.default.fileExists(atPath: previous.path))
    }

    @Test("deleting a conversation deletes its search words of the format before too")
    func deletingRemovesOlderSearchFiles() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let saved = record(lines: [("The dentist moved it to Thursday", nil)])
        try store.save(saved)
        let older = searchFile(dir, saved.id, version: 3)
        try Data("the dentist moved it to thursday".utf8).write(to: older)
        let previous = searchFile(dir, saved.id, version: 5)
        try Data("the dentist moved it to thursday".utf8).write(to: previous)

        try store.delete(id: saved.id)
        #expect(!FileManager.default.fileExists(atPath: older.path))
        #expect(!FileManager.default.fileExists(atPath: previous.path))
        #expect(!FileManager.default.fileExists(atPath: searchFile(dir, saved.id).path))
    }

    private func setModified(_ url: URL, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    @Test("search answers from the prepared text, without reading the conversation")
    func searchUsesPreparedText() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let saved = record(lines: [("הלכנו לשוק", "שרה")])
        try store.save(saved)
        #expect(FileManager.default.fileExists(atPath: searchFile(dir, saved.id).path))

        try Data("not json".utf8).write(to: recordFile(dir, saved.id))
        try setModified(recordFile(dir, saved.id), Date(timeIntervalSince1970: 1_000))

        #expect(store.search("שוק").map(\.id) == [saved.id])
        #expect(store.search("שרה").map(\.id) == [saved.id])
        #expect(store.search("ים").isEmpty)
    }

    @Test("search splits the as-said lines only for the conversations that match")
    func searchSplitsOnlyMatches() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        var needles: Set<UUID> = []
        for number in 0..<300 {
            var lines: [(String, String?)] = (0..<50).map { ("ordinary words number \(number) line \($0)", nil) }
            if number % 100 == 0 { lines[7] = ("the zebracrossing was busy", nil) }
            let saved = record(startedAt: TimeInterval(number), lines: lines)
            if number % 100 == 0 { needles.insert(saved.id) }
            try store.save(saved)
        }
        #expect(store.search("ordinary").count == 300)

        let splits = TranscriptHistoryStore.SplitCount()
        let found = TranscriptHistoryStore.PreparedSearch.$splits.withValue(splits) { store.search("zebracrossing") }

        #expect(Set(found.map(\.id)) == needles)
        #expect(splits.value == 3)
        #expect(found.allSatisfy { $0.preview.contains("zebracrossing") })
    }

    @Test("a save that skips the search caches writes no search-text file, but the conversation is still found")
    func saveWithoutCachesIsStillSearched() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let saved = record(lines: [("הלכנו לשוק", "שרה")])
        try store.save(saved, updateSearchCaches: false)

        #expect(!FileManager.default.fileExists(atPath: searchFile(dir, saved.id).path))
        #expect(store.search("שוק").map(\.id) == [saved.id])
        // The slow path it fell back to writes the file for next time.
        #expect(FileManager.default.fileExists(atPath: searchFile(dir, saved.id).path))
    }

    @Test("a conversation saved by an older build is searched in full and gets its text file")
    func olderConversationIsSearched() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let old = record(lines: [("שָׁלוֹם לכולם", nil)])
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(old).write(to: recordFile(dir, old.id))

        #expect(store.search("לכולם שלום").map(\.id) == [old.id])
        #expect(FileManager.default.fileExists(atPath: searchFile(dir, old.id).path))
        // And the file it wrote answers the next search the same way.
        #expect(store.search("שלום").map(\.id) == [old.id])
        #expect(store.search("להתראות").isEmpty)
    }

    @Test("a text file older than its conversation is not trusted")
    func staleTextIsRebuilt() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let id = UUID()
        try store.save(record(id: id, lines: [("בוקר", nil)]))

        try JSONEncoder().encode(record(id: id, lines: [("בוקר", nil), ("ערב", nil)])).write(to: recordFile(dir, id))
        try setModified(searchFile(dir, id), Date(timeIntervalSince1970: 1_000))
        try setModified(recordFile(dir, id), Date(timeIntervalSince1970: 2_000))

        #expect(store.search("ערב").map(\.id) == [id])
    }

    @Test("a word split across two caption lines does not count as found; two words on two lines do")
    func noMatchAcrossLines() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        try store.save(record(lines: [("אבא", nil), ("בית", nil)]))

        #expect(store.search("אבית").isEmpty)
        #expect(store.search("אבאבית").isEmpty)
        #expect(store.search("אבא\nבית").count == 1)
    }

    @Test("deleting a conversation removes its text file")
    func deleteRemovesText() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let saved = record(lines: [("משהו", nil)])
        try store.save(saved)
        try store.delete(id: saved.id)
        #expect(!FileManager.default.fileExists(atPath: searchFile(dir, saved.id).path))
    }
}

@Suite("Transcript history search matches inside a conversation")
struct TranscriptHistoryMatchingLinesTests {
    private func line(_ text: String, _ name: String? = nil) -> SavedSegment {
        SavedSegment(id: UUID(), text: text, speakerName: name, speakerClusterID: nil, startTimestamp: 0, isCommitted: true)
    }

    private func record(_ segments: [SavedSegment]) -> TranscriptSessionRecord {
        TranscriptSessionRecord(id: UUID(), startedAt: 0, endedAt: nil, engine: .whisperKit, modelVariant: nil, inputName: nil, segments: segments)
    }

    @Test("the lines a search found, in order, by words or by who said them")
    func matchingLines() {
        let lines = [
            line("הרופא אמר לקחת את התְּרוּפָה בבוקר", "דני"),
            line("טוב", "שרה"),
            line("ואת התרופה השנייה בערב", "דני"),
            line("Aspirin?", "רותי"),
        ]
        let conversation = record(lines)
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: conversation, query: " תרופה ") == [lines[0].id, lines[2].id])
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: conversation, query: "שרה") == [lines[1].id])
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: conversation, query: "ASPIRIN") == [lines[3].id])
    }

    @Test("Arabic search picks the lines holding the plain-typed word")
    func arabicMatchingLines() {
        let lines = [
            line("قال أحمد إن المَدْرَســة قريبة", "سارة"),
            line("حسنا", "سارة"),
            line("أين المدرسة؟", "منى"),
        ]
        let conversation = record(lines)
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: conversation, query: "احمد") == [lines[0].id])
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: conversation, query: "مدرسه") == [lines[0].id, lines[2].id])
    }

    @Test("with several words, the lines holding all of them; when no line does, the lines holding any")
    func matchingLinesForSeveralWords() {
        let lines = [
            line("הרופא אמר לקחת את התרופה בבוקר", "דני"),
            line("טוב", "שרה"),
            line("ואת התרופה השנייה בערב", "דני"),
        ]
        let conversation = record(lines)
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: conversation, query: "בבוקר תרופה") == [lines[0].id])
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: conversation, query: "דני ערב") == [lines[2].id])
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: conversation, query: "רופא ערב") == [lines[0].id, lines[2].id])
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: conversation, query: "רופא ים") == [lines[0].id])
    }

    @Test("an empty search, or one that matches nothing, finds no lines")
    func noLines() {
        let conversation = record([line("שלום")])
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: conversation, query: "  ").isEmpty)
        #expect(TranscriptHistoryStore.matchingSegmentIDs(in: conversation, query: "להתראות").isEmpty)
    }
}

@Suite("Transcript history starred lines")
struct TranscriptHistoryStarredTests {
    private func live(_ text: String) -> TranscriptSegment {
        TranscriptSegment(id: UUID(), text: text, isCommitted: true, speakerClusterID: nil, startTimestamp: 3_600, lastUpdateTimestamp: 3_600)
    }

    @Test("starred lines are saved as starred, counted in the summary, and marked in shared text")
    func starredRoundTrip() throws {
        let lines = [live("שלום"), live("לקחת כדור אחד בבוקר"), live("ביי")]
        let record = TranscriptSessionRecord.make(
            from: lines,
            speakerName: { _ in nil },
            id: UUID(),
            startedAt: 3_600,
            endedAt: nil,
            engine: .whisperKit,
            modelVariant: nil,
            inputName: nil,
            starred: [lines[1].id]
        )
        #expect(record.segments.map(\.isStarred) == [false, true, false])

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-stars-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        try store.save(record)
        #expect(store.load(id: record.id)?.segments.map(\.isStarred) == [false, true, false])
        #expect(store.listSummaries().first?.starredCount == 1)

        let text = TranscriptHistoryStore.exportText(record)
        #expect(text == "שיחה מתאריך 01.01.1970\n\n[01:00:00] שלום\n★ [01:00:00] לקחת כדור אחד בבוקר\n[01:00:00] ביי")
    }

    @Test("a line saved before stars existed loads as not starred")
    func olderLineDecodes() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","text":"ישן","startTimestamp":1,"isCommitted":true}"#
        let line = try JSONDecoder().decode(SavedSegment.self, from: Data(json.utf8))
        #expect(line.isStarred == false)
        #expect(line.speakerName == nil)
    }

    @Test("a summary file from before stars were counted is rebuilt")
    func oldSummaryRebuilt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-stars-cache-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let record = TranscriptSessionRecord(
            startedAt: 1, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [SavedSegment(id: UUID(), text: "חשוב", speakerName: nil, speakerClusterID: nil, startTimestamp: 1, isCommitted: true, isStarred: true)]
        )
        try store.save(record)
        // What a build with format 1 wrote: no starredCount at all.
        let summaryURL = dir.appendingPathComponent(TranscriptHistoryStore.summariesFolderName).appendingPathComponent("\(record.id.uuidString).json")
        let old = #"{"format":1,"summary":{"id":"\#(record.id.uuidString)","startedAt":1,"segmentCount":1,"preview":"חשוב","engine":"whisperKit","speakerNames":[]}}"#
        try Data(old.utf8).write(to: summaryURL)

        #expect(store.listSummaries().first?.starredCount == 1)
    }
}

@Suite("Transcript history starred lines across conversations")
struct TranscriptHistoryAllStarredTests {
    private func line(_ text: String, starred: Bool) -> SavedSegment {
        SavedSegment(id: UUID(), text: text, speakerName: nil, speakerClusterID: nil, startTimestamp: 0, isCommitted: true, isStarred: starred)
    }

    @Test("a starred recording line exports its time into the file, regardless of the local clock")
    func starredRecordingPosition() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-recording-star-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        var star = line("Hello", starred: true)
        star.startTimestamp = 4_062
        try store.save(TranscriptSessionRecord(startedAt: 4_000, engine: .whisperKit, modelVariant: nil, inputName: nil,
                                               segments: [star], fromRecording: true))
        let lines = store.starredLines()
        #expect(lines.first?.recordingPosition == 62)
        #expect(TranscriptHistoryStore.exportStarredText(lines, utcOffsetSeconds: 7_200).contains("[1:02] Hello"))
    }

    @Test("starred lines come newest conversation first, in spoken order, and unstarred conversations are left out")
    func allStarred() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-all-stars-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let morning = TranscriptSessionRecord(startedAt: 100, engine: .whisperKit, modelVariant: nil, inputName: nil,
                                              segments: [line("כדור בבוקר", starred: true), line("טוב", starred: false), line("ובערב שניים", starred: true)])
        let evening = TranscriptSessionRecord(startedAt: 900, engine: .whisperKit, modelVariant: nil, inputName: nil,
                                              segments: [line("התור ביום שלישי", starred: true)])
        let chat = TranscriptSessionRecord(startedAt: 500, engine: .whisperKit, modelVariant: nil, inputName: nil,
                                           segments: [line("מה נשמע", starred: false)])
        for record in [morning, evening, chat] { try store.save(record) }

        let starred = store.starredLines()
        #expect(starred.map(\.segment.text) == ["התור ביום שלישי", "כדור בבוקר", "ובערב שניים"])
        #expect(starred.map(\.sessionID) == [evening.id, morning.id, morning.id])
        #expect(starred.first?.sessionStartedAt == 900)
    }

    @Test("a starred line is judged unsure by the engine its conversation was recorded with")
    func starredUnsureByEngine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-unsure-stars-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        var doubtful = line("שני כדורים בעשר וחצי", starred: true)
        doubtful.confidence = 0.7
        var clear = line("ולחזור בעוד חודש", starred: true)
        clear.confidence = 0.97
        try store.save(TranscriptSessionRecord(startedAt: 900, engine: .homeServer, modelVariant: nil, inputName: nil, segments: [doubtful, clear]))
        try store.save(TranscriptSessionRecord(startedAt: 100, engine: .appleSpeech, modelVariant: nil, inputName: nil, segments: [doubtful]))

        let starred = store.starredLines()
        #expect(starred.map(\.engine) == [.homeServer, .homeServer, .appleSpeech])
        #expect(starred.map(\.isUncertain) == [true, false, false])
    }

    @Test("a starred line and shared text are judged by the model their conversation was recorded with")
    func unsureByModel() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-unsure-model-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        var noiseTrained = line("שני כדורים בעשר וחצי", starred: true)
        noiseTrained.confidence = 0.82
        var ivrit = line("שני כדורים בעשר וחצי", starred: true)
        ivrit.confidence = 0.82
        let a3Record = TranscriptSessionRecord(startedAt: 900, engine: .whisperKit, modelVariant: "ozen-turbo-hebrew-a3-8bit", inputName: nil, segments: [noiseTrained])
        try store.save(a3Record)
        try store.save(TranscriptSessionRecord(startedAt: 100, engine: .whisperKit, modelVariant: "ivrit-large-v3-turbo-8bit", inputName: nil, segments: [ivrit]))

        #expect(store.starredLines().map(\.isUncertain) == [true, false])
        #expect(TranscriptHistoryStore.exportText(a3Record, utcOffsetAt: { _ in 0 }, marksUncertain: true).contains("ייתכן שלא נשמעה נכון."))
    }

    @Test("a conversation that switched models judges each saved line by the model that wrote it; an older line by the conversation's")
    func unsureByLineScorer() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-unsure-line-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        let a3 = "ozen-turbo-hebrew-a3-8bit"
        var before = line("שני כדורים בעשר וחצי", starred: true)
        before.confidence = 0.82
        before.scoredBy = CaptionConfidence.Scorer(engine: .whisperKit, model: "ivrit-large-v3-turbo-8bit")
        var unstamped = line("שני כדורים בעשר וחצי", starred: true)
        unstamped.confidence = 0.82
        let record = TranscriptSessionRecord(startedAt: 900, engine: .whisperKit, modelVariant: a3, inputName: nil, segments: [before, unstamped])
        try store.save(record)

        let loaded = try #require(store.load(id: record.id))
        #expect(loaded.segments.map(\.scoredBy) == [before.scoredBy, nil])
        #expect(store.starredLines().map(\.isUncertain) == [false, true])
        let exported = TranscriptHistoryStore.exportText(loaded, utcOffsetAt: { _ in 0 }, marksUncertain: true)
        #expect(exported.components(separatedBy: "ייתכן שלא נשמעה נכון.").count == 2)
    }

    @Test("no stars anywhere gives an empty list")
    func none() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-no-stars-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptHistoryStore(directoryURL: dir)
        try store.save(TranscriptSessionRecord(startedAt: 1, engine: .whisperKit, modelVariant: nil, inputName: nil, segments: [line("שלום", starred: false)]))
        #expect(store.starredLines().isEmpty)
    }
}

@Suite("Transcript history sharing starred lines")
struct TranscriptHistoryStarredExportTests {
    // Two conversations of the same morning looked alike in Starred lines:
    // the heading never said the name either had been given.
    @Test("starred lines are grouped by conversation in the order they come, each with its name when it has one")
    func groupedWithNames() {
        let doctor = UUID()
        let shop = UUID()
        let unnamed = UUID()
        func line(_ session: UUID, _ at: TimeInterval, _ title: String?) -> StarredLine {
            StarredLine(sessionID: session, sessionStartedAt: at, segment: SavedSegment(id: UUID(), text: "שורה", speakerName: nil, speakerClusterID: nil, startTimestamp: at, isCommitted: true, isStarred: true), sessionTitle: title)
        }
        let lines = [line(doctor, 300, "אצל הרופא"), line(doctor, 300, "אצל הרופא"), line(shop, 200, "   "), line(unnamed, 100, nil), line(doctor, 300, "אצל הרופא")]
        let groups = StarredConversation.grouping(lines)
        #expect(groups.map(\.sessionID) == [doctor, shop, unnamed])
        #expect(groups.map(\.title) == ["אצל הרופא", nil, nil])
        #expect(groups.map(\.startedAt) == [300, 200, 100])
        #expect(groups[0].lines.map(\.id) == [lines[0].id, lines[1].id, lines[4].id])
        #expect(StarredConversation.grouping([]).isEmpty)
    }

    @Test("starred lines share as dated blocks with times and real names only")
    func exportFormat() {
        let first = UUID()
        let second = UUID()
        // 2026-09-14 09:05:00 UTC and 2025-02-28 23:30:00 UTC.
        let september: TimeInterval = 1_789_376_700
        let february: TimeInterval = 1_740_785_400
        let lines = [
            StarredLine(sessionID: first, sessionStartedAt: september, segment: SavedSegment(id: UUID(), text: "כדור בבוקר", speakerName: "ד״ר כהן", speakerClusterID: 0, startTimestamp: september, isCommitted: true, isStarred: true)),
            StarredLine(sessionID: first, sessionStartedAt: september, segment: SavedSegment(id: UUID(), text: "ושניים בערב", speakerName: "דובר 2", speakerClusterID: 1, startTimestamp: september + 65, isCommitted: true, isStarred: true)),
            StarredLine(sessionID: second, sessionStartedAt: february, segment: SavedSegment(id: UUID(), text: "התור ביום שלישי", speakerName: nil, speakerClusterID: nil, startTimestamp: february, isCommitted: true, isStarred: true)),
        ]
        let text = TranscriptHistoryStore.exportStarredText(lines)
        #expect(text == "14.09.2026\n[09:05:00] ד״ר כהן: כדור בבוקר\n[09:06:05] ושניים בערב\n\n28.02.2025\n[23:30:00] התור ביום שלישי")
    }

    @Test("a starred line the screen marked unsure says so when shared, unless the marks are turned off")
    func exportWarnsOnUnsure() {
        // 2026-09-14 09:05:00 UTC.
        let september: TimeInterval = 1_789_376_700
        var doubtful = SavedSegment(id: UUID(), text: "שני כדורים בעשר וחצי", speakerName: "ד״ר כהן", speakerClusterID: 0, startTimestamp: september, isCommitted: true, isStarred: true)
        doubtful.confidence = 0.7
        let lines = [StarredLine(sessionID: UUID(), sessionStartedAt: september, segment: doubtful, engine: .whisperKit)]
        let offset: (TimeInterval) -> Int = { _ in 0 }
        #expect(TranscriptHistoryStore.exportStarredText(lines, utcOffsetAt: offset, marksUncertain: true) == "14.09.2026\n[09:05:00] ייתכן שלא נשמעה נכון. ד״ר כהן: שני כדורים בעשר וחצי")
        #expect(TranscriptHistoryStore.exportStarredText(lines, utcOffsetAt: offset, marksUncertain: false) == "14.09.2026\n[09:05:00] ד״ר כהן: שני כדורים בעשר וחצי")
    }

    @Test("two named conversations on one day are headed by their names")
    func starredNamedSameDay() {
        let morning: TimeInterval = 1_789_376_700
        let line = { (session: UUID, title: String?, text: String, at: TimeInterval) in
            StarredLine(sessionID: session, sessionStartedAt: at, segment: SavedSegment(id: UUID(), text: text, speakerName: nil, speakerClusterID: nil, startTimestamp: at, isCommitted: true, isStarred: true), sessionTitle: title)
        }
        let text = TranscriptHistoryStore.exportStarredText([
            line(UUID(), "אצל הרופא", "כדור בבוקר", morning),
            line(UUID(), "עורך הדין", "לחתום עד חמישי", morning + 3_600),
            line(UUID(), nil, "להתקשר לבנק", morning + 7_200),
        ])
        #expect(text == "אצל הרופא, 14.09.2026\n[09:05:00] כדור בבוקר\n\nעורך הדין, 14.09.2026\n[10:05:00] לחתום עד חמישי\n\n14.09.2026\n[11:05:00] להתקשר לבנק")
    }

    @Test("the date follows the phone's time zone across midnight")
    func dateUsesOffset() {
        let lateUTC: TimeInterval = 1_740_785_400 // 2025-02-28 23:30 UTC
        let line = StarredLine(sessionID: UUID(), sessionStartedAt: lateUTC, segment: SavedSegment(id: UUID(), text: "א", speakerName: nil, speakerClusterID: nil, startTimestamp: lateUTC, isCommitted: true, isStarred: true))
        #expect(TranscriptHistoryStore.exportStarredText([line], utcOffsetSeconds: 2 * 3_600) == "01.03.2025\n[01:30:00] א")
        #expect(TranscriptHistoryStore.exportStarredText([]) == "")
        let leapDay: TimeInterval = 1_709_208_000 // 2024-02-29 12:00 UTC
        let leap = StarredLine(sessionID: UUID(), sessionStartedAt: leapDay, segment: SavedSegment(id: UUID(), text: "ב", speakerName: nil, speakerClusterID: nil, startTimestamp: leapDay, isCommitted: true, isStarred: true))
        #expect(TranscriptHistoryStore.exportStarredText([leap]) == "29.02.2024\n[12:00:00] ב")
    }

    @Test("a starred line opening with an English word gets a right-to-left mark when shared")
    func starredRightToLeft() {
        let line = StarredLine(sessionID: UUID(), sessionStartedAt: 0, segment: SavedSegment(id: UUID(), text: "OK, מחר", speakerName: nil, speakerClusterID: nil, startTimestamp: 0, isCommitted: true, isStarred: true))
        #expect(TranscriptHistoryStore.exportStarredText([line]) == "01.01.1970\n\u{200F}[00:00:00] OK, מחר")
    }

    @Test("a phone number or star code in shared text stays left to right in a Hebrew line")
    func sharedNumbersStayLeftToRight() {
        let text = "תתקשרי ל 050 123 4567 או *2700"
        let isolated = "תתקשרי ל \u{2066}050 123 4567\u{2069} או \u{2066}*2700\u{2069}"
        let saved = SavedSegment(id: UUID(), text: text, speakerName: nil, speakerClusterID: nil, startTimestamp: 0, isCommitted: true, isStarred: true)
        let session = TranscriptSessionRecord(id: UUID(), startedAt: 0, engine: .whisperKit, modelVariant: nil, inputName: nil, segments: [saved])
        #expect(TranscriptHistoryStore.exportText(session) == "שיחה מתאריך 01.01.1970\n\n★ [00:00:00] \(isolated)")

        let line = StarredLine(sessionID: session.id, sessionStartedAt: 0, segment: saved)
        #expect(TranscriptHistoryStore.exportStarredText([line]) == "01.01.1970\n[00:00:00] \(isolated)")
    }
}

@Suite("Transcript history conversation names")
struct TranscriptHistoryTitleTests {
    private func makeStore() -> (TranscriptHistoryStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-titles-\(UUID())")
        return (TranscriptHistoryStore(directoryURL: dir), dir)
    }

    private func record(id: UUID, lines: [String]) -> TranscriptSessionRecord {
        TranscriptSessionRecord(
            id: id, startedAt: 10, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: lines.map { SavedSegment(id: UUID(), text: $0, speakerName: nil, speakerClusterID: nil, startTimestamp: 10, isCommitted: true) }
        )
    }

    @Test("a named conversation shows its name in the list and is found by it")
    func renameAndSearch() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        try store.save(record(id: id, lines: ["שלום"]))

        try store.rename(id: id, title: "  ביקור אצל הרופא ")
        #expect(store.load(id: id)?.title == "ביקור אצל הרופא")
        #expect(store.listSummaries().first?.title == "ביקור אצל הרופא")
        #expect(store.search("רופא").map(\.id) == [id])
    }

    @Test("Arabic search ignores hamza forms, harakat, tatweel, alef maqsura and ta marbuta, in the search and in the saved lines")
    func arabicSpellingVariants() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        try store.save(record(id: id, lines: ["قال أحمد إن المَدْرَســة قريبة", "ذهب إلى المستشفى"]))
        #expect(store.search("احمد").map(\.id) == [id])
        #expect(store.search("أحمد").map(\.id) == [id])
        #expect(store.search("مدرسه").map(\.id) == [id])
        #expect(store.search("المدرسة").map(\.id) == [id])
        #expect(store.search("المستشفي").map(\.id) == [id])
        #expect(store.search("الي").map(\.id) == [id])
        #expect(store.search("سعيد").isEmpty)
    }

    @Test("without the prepared search files (a copy restored from a backup) a conversation is still found by its name, and they are made again")
    func nameFoundWithoutSearchFiles() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        try store.save(record(id: id, lines: ["שלום"]))
        try store.rename(id: id, title: "ביקור אצל הרופא")
        let prepared = dir.appendingPathComponent(TranscriptHistoryStore.summariesFolderName, isDirectory: true)
        try FileManager.default.removeItem(at: prepared)

        #expect(store.search("רופא").map(\.id) == [id])
        #expect(store.search("סבתא").isEmpty)
        let remade = try FileManager.default.contentsOfDirectory(atPath: prepared.path)
        #expect(remade.contains { $0.hasSuffix(".search-v8.txt") })
        #expect(store.search("רופא").map(\.id) == [id])
    }

    @Test("autosaving a live conversation keeps the name given to it meanwhile")
    func autosaveKeepsName() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        try store.save(record(id: id, lines: ["שלום"]))
        try store.rename(id: id, title: "ארוחת שישי")

        // The live transcript has grown and knows nothing about the name.
        try store.save(record(id: id, lines: ["שלום", "מה נשמע"]))

        #expect(store.load(id: id)?.title == "ארוחת שישי")
        #expect(store.load(id: id)?.segments.count == 2)
        #expect(store.listSummaries().first?.title == "ארוחת שישי")
        #expect(store.search("שישי").map(\.id) == [id])
    }

    @Test("two quick saves in a row, each skipping the caches, keep the name")
    func quickSavesKeepName() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        try store.save(record(id: id, lines: ["שלום"]))
        try store.rename(id: id, title: "ביקור אצל הרופא")

        // Leaving the screen, then going to the background: each is a
        // save that waits for the disk and leaves the summary behind.
        try store.save(record(id: id, lines: ["שלום", "מה נשמע"]), updateSearchCaches: false)
        try store.save(record(id: id, lines: ["שלום", "מה נשמע", "בסדר"]), updateSearchCaches: false)

        #expect(store.load(id: id)?.title == "ביקור אצל הרופא")
        #expect(store.load(id: id)?.segments.count == 3)
        #expect(store.listSummaries().first?.title == "ביקור אצל הרופא")
    }

    @Test("an empty name removes it, and a later autosave doesn't bring it back")
    func clearName() throws {
        let (store, dir) = makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = UUID()
        try store.save(record(id: id, lines: ["שלום"]))
        try store.rename(id: id, title: "זמני")
        try store.rename(id: id, title: "   ")
        try store.save(record(id: id, lines: ["שלום", "עוד"]))

        #expect(store.load(id: id)?.title == nil)
        #expect(store.listSummaries().first?.title == nil)
        #expect(store.search("זמני").isEmpty)
    }

    @Test("a conversation saved before names existed loads without one")
    func olderRecord() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","startedAt":1,"engine":"whisperKit","segments":[]}"#
        #expect(try JSONDecoder().decode(TranscriptSessionRecord.self, from: Data(json.utf8)).title == nil)
    }
}

@Suite("Transcript history sharing a named conversation")
struct TranscriptHistoryTitledExportTests {
    @Test("shared text starts with the conversation's name, if any, and its date")
    func titled() {
        // 14 September 2026, 07:30 in Israel (UTC+3).
        let startedAt: TimeInterval = 1_789_360_200
        let line = SavedSegment(id: UUID(), text: "כדור בבוקר", speakerName: nil, speakerClusterID: nil, startTimestamp: startedAt, isCommitted: true)
        var record = TranscriptSessionRecord(startedAt: startedAt, engine: .whisperKit, modelVariant: nil, inputName: nil, segments: [line])
        #expect(TranscriptHistoryStore.exportText(record, utcOffsetSeconds: 3 * 3_600) == "שיחה מתאריך 14.09.2026\n\n[07:30:00] כדור בבוקר")
        record.title = "ביקור אצל הרופא"
        #expect(TranscriptHistoryStore.exportText(record, utcOffsetSeconds: 3 * 3_600) == "ביקור אצל הרופא, 14.09.2026\n\n[07:30:00] כדור בבוקר")
        record.title = ""
        #expect(TranscriptHistoryStore.exportText(record, utcOffsetSeconds: 3 * 3_600) == "שיחה מתאריך 14.09.2026\n\n[07:30:00] כדור בבוקר")
        record.segments = []
        #expect(TranscriptHistoryStore.exportText(record, utcOffsetSeconds: 3 * 3_600) == "שיחה מתאריך 14.09.2026")
    }

    @Test("a shared line opening with an English word gets a right-to-left mark, Hebrew lines don't")
    func rightToLeftLines() {
        let english = SavedSegment(id: UUID(), text: "OK, נתראה מחר", speakerName: nil, speakerClusterID: nil, startTimestamp: 0, isCommitted: true)
        let named = SavedSegment(id: UUID(), text: "OK, נתראה מחר", speakerName: "דנה", speakerClusterID: nil, startTimestamp: 0, isCommitted: true)
        let record = TranscriptSessionRecord(startedAt: 0, engine: .whisperKit, modelVariant: nil, inputName: nil, segments: [english, named])
        #expect(TranscriptHistoryStore.exportText(record) == "שיחה מתאריך 01.01.1970\n\n\u{200F}[00:00:00] OK, נתראה מחר\n[00:00:00] דנה: OK, נתראה מחר")
    }

    @Test("a Hebrew name opening with an English word gets the mark too; an all-English name doesn't")
    func rightToLeftTitle() {
        var record = TranscriptSessionRecord(startedAt: 0, engine: .whisperKit, modelVariant: nil, inputName: nil, segments: [])
        record.title = "WhatsApp מהבנק"
        #expect(TranscriptHistoryStore.exportText(record) == "\u{200F}WhatsApp מהבנק, 01.01.1970")
        record.title = "Doctor"
        #expect(TranscriptHistoryStore.exportText(record) == "Doctor, 01.01.1970")
    }
}

@Suite("A conversation's length in the history list")
struct ConversationLengthTests {
    @Test("a conversation cut off when the app closed is as long as its last line, not unknown")
    func cutOffConversation() {
        let summary = TranscriptSessionSummary(id: UUID(), startedAt: 1_000, endedAt: nil, segmentCount: 3, preview: "", engine: .whisperKit, lastLineAt: 1_600)
        #expect(summary.durationSeconds == 600)
    }

    @Test("a closed conversation still ends where it was closed")
    func closedConversation() {
        let summary = TranscriptSessionSummary(id: UUID(), startedAt: 1_000, endedAt: 1_900, segmentCount: 3, preview: "", engine: .whisperKit, lastLineAt: 1_600)
        #expect(summary.durationSeconds == 900)
    }

    @Test("with no lines and no end there is still nothing to show")
    func nothingToMeasure() {
        let summary = TranscriptSessionSummary(id: UUID(), startedAt: 1_000, endedAt: nil, segmentCount: 0, preview: "", engine: .whisperKit)
        #expect(summary.durationSeconds == nil)
    }
}

@Suite("A saved conversation's details line")
struct TranscriptSourceLineTests {
    private func record(_ engine: TranscriptionEngineKind, model: String?, input: String? = "iPhone Microphone") -> TranscriptSessionRecord {
        TranscriptSessionRecord(startedAt: 0, engine: engine, modelVariant: model, inputName: input, segments: [])
    }

    @Test("names the model as the model screen does, not by its download id")
    func whisperModelByName() {
        #expect(record(.whisperKit, model: "ivrit-large-v3-turbo-8bit").sourceLine(in: .hebrew) == "\u{200F}Whisper (במכשיר) · טורבו עברית של ivrit.ai · iPhone Microphone")
        #expect(record(.whisperKit, model: "some-future-model").sourceLine(in: .english) == "Whisper (on device) · some-future-model · iPhone Microphone")
    }

    @Test("the home computer's placeholder model, which only repeated the engine in English, is left out")
    func homeServerOnce() {
        #expect(record(.homeServer, model: "home server").sourceLine(in: .hebrew) == "המחשב בבית · iPhone Microphone")
    }

    @Test("cloud models read as their service and Settings name them; missing parts are skipped")
    func cloudAndMissing() {
        #expect(record(.cloud, model: CloudSpeech.fastModel, input: nil).sourceLine(in: .english) == "Cloud transcription · OpenRouter · Gemini Flash Lite")
        #expect(record(.cloud, model: CloudSpeech.accurateModel, input: nil).sourceLine(in: .english) == "Cloud transcription · OpenRouter · Gemini Flash")
        #expect(record(.cloud, model: DeepgramSpeech.model, input: nil).sourceLine(in: .english) == "Cloud transcription · Deepgram · Nova-3")
        #expect(record(.cloud, model: SonioxSpeech.model, input: nil).sourceLine(in: .english) == "Cloud transcription · Soniox")
        #expect(record(.cloud, model: OpenAICompatibleSpeech.openAI.model, input: nil).sourceLine(in: .english) == "Cloud transcription · OpenAI")
        #expect(record(.cloud, model: OpenAICompatibleSpeech.groq.model, input: nil).sourceLine(in: .english) == "Cloud transcription · Groq · Whisper large-v3")
        #expect(record(.cloud, model: ElevenLabsSpeech.model, input: nil).sourceLine(in: .english) == "Cloud transcription · ElevenLabs · Scribe v2")
        #expect(record(.cloud, model: GeminiSpeech.model, input: nil).sourceLine(in: .english) == "Cloud transcription · Google Gemini · Transcribe")
        #expect(record(.cloud, model: SpeechmaticsSpeech.model, input: nil).sourceLine(in: .english) == "Cloud transcription · Speechmatics · Enhanced")
        #expect(record(.cloud, model: AssemblyAISpeech.model, input: nil).sourceLine(in: .english) == "Cloud transcription · AssemblyAI · Universal-3.6 Pro")
        #expect(record(.appleSpeech, model: nil, input: nil).sourceLine(in: .english) == "Apple’s speech recognition")
    }
}

@Suite("Transcript history keeps a conversation it cannot fully read")
struct TranscriptHistoryLenientReadTests {
    private func makeTempDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ozen-history-lenient-\(UUID())")
    }

    private func line(_ id: UUID, _ text: String) -> SavedSegment {
        SavedSegment(id: id, text: text, speakerName: "Dana", speakerClusterID: 1, startTimestamp: 1, isCommitted: true, confidence: 0.9)
    }

    private func savedConversation(in dir: URL, ids: [UUID]) throws -> (store: TranscriptHistoryStore, id: UUID, url: URL) {
        let store = TranscriptHistoryStore(directoryURL: dir)
        let saved = TranscriptSessionRecord(
            startedAt: 1_000,
            engine: .whisperKit,
            modelVariant: "small",
            inputName: "iPhone Microphone",
            segments: [line(ids[0], "alpha one"), line(ids[1], "bravo two"), line(ids[2], "charlie three")]
        )
        try store.save(saved)
        return (store, saved.id, dir.appendingPathComponent("\(saved.id.uuidString).json"))
    }

    private func edit(_ url: URL, _ change: (inout [String: Any], inout [[String: Any]]) -> Void) throws {
        var object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var lines = try #require(object["segments"] as? [[String: Any]])
        change(&object, &lines)
        object["segments"] = lines
        try JSONSerialization.data(withJSONObject: object).write(to: url)
    }

    @Test("a record with one bad line keeps the other lines and shows in History")
    func oneBadLineKeepsTheOthers() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ids = [UUID(), UUID(), UUID()]
        let (store, id, url) = try savedConversation(in: dir, ids: ids)
        try edit(url) { _, lines in lines[1].removeValue(forKey: "text") }
        let found = try #require(store.listSummaries().first { $0.id == id })
        #expect(found.segmentCount == 2)
        #expect(store.load(id: id)?.segments.map(\.id) == [ids[0], ids[2]])
    }

    @Test("a line with an unreadable optional value keeps its text")
    func damagedOptionalValueKeepsTheLine() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ids = [UUID(), UUID(), UUID()]
        let (store, id, url) = try savedConversation(in: dir, ids: ids)
        try edit(url) { _, lines in
            lines[0]["confidence"] = "high"
            lines[1]["speakerClusterID"] = "two"
            lines[2]["isStarred"] = "yes"
            lines[2]["speakerName"] = 7
        }
        let loaded = try #require(store.load(id: id))
        #expect(loaded.segments.map(\.text) == ["alpha one", "bravo two", "charlie three"])
        try #require(loaded.segments.count == 3)
        #expect(loaded.segments[0].confidence == nil)
        #expect(loaded.segments[1].speakerClusterID == nil)
        #expect(loaded.segments[2].isStarred == false)
        #expect(loaded.segments[2].speakerName == nil)
        #expect(loaded.segments[1].speakerName == "Dana")
    }

    @Test("a record with an engine this build does not know loads with a fallback")
    func unknownEngineFallsBack() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (store, id, url) = try savedConversation(in: dir, ids: [UUID(), UUID(), UUID()])
        try edit(url) { object, _ in object["engine"] = "quantumListener"; object["modelVariant"] = 5 }
        let loaded = try #require(store.load(id: id))
        #expect(loaded.engine == .whisperKit)
        #expect(loaded.segments.count == 3)
        #expect(store.listSummaries().contains { $0.id == id })
    }

    @Test("a line saved with an engine this build does not know keeps its text")
    func unknownScorerEngineKeepsTheLine() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (store, id, url) = try savedConversation(in: dir, ids: [UUID(), UUID(), UUID()])
        try edit(url) { _, lines in lines[0]["scoredBy"] = ["engine": "quantumListener", "model": "x"] }
        let loaded = try #require(store.load(id: id))
        try #require(loaded.segments.count == 3)
        #expect(loaded.segments[0].scoredBy == nil)
    }

    @Test("a file that is not JSON is skipped without hiding the others")
    func notJSONIsSkipped() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (store, id, _) = try savedConversation(in: dir, ids: [UUID(), UUID(), UUID()])
        try Data("{\"id\": \"truncat".utf8).write(to: dir.appendingPathComponent("\(UUID().uuidString).json"))
        #expect(store.listSummaries().map(\.id) == [id])
        #expect(store.search("alpha").map(\.id) == [id])
    }

    @Test("search finds text in a partly readable record")
    func searchFindsPartlyReadableRecord() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (store, id, url) = try savedConversation(in: dir, ids: [UUID(), UUID(), UUID()])
        try edit(url) { object, lines in
            object["engine"] = "quantumListener"
            lines[0].removeValue(forKey: "isCommitted")
            lines[1]["confidence"] = "high"
        }
        #expect(store.search("bravo").map(\.id) == [id])
        #expect(store.search("charlie").map(\.id) == [id])
        #expect(store.search("alpha").isEmpty)
    }

    @Test("renaming a partly readable record keeps every line it could not read")
    func renameKeepsUnreadableLines() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (store, id, url) = try savedConversation(in: dir, ids: [UUID(), UUID(), UUID()])
        try edit(url) { object, lines in
            object["engine"] = "quantumListener"
            lines[0]["confidence"] = "high"
            lines[1].removeValue(forKey: "isCommitted")
        }
        try store.rename(id: id, title: "Visit")
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let lines = try #require(object["segments"] as? [[String: Any]])
        #expect(object["engine"] as? String == "quantumListener")
        try #require(lines.count == 3)
        #expect(lines[0]["confidence"] as? String == "high")
        #expect(lines[1]["isCommitted"] == nil)
        #expect(store.listSummaries().first { $0.id == id }?.title == "Visit")
    }

    private func partlyUnreadable(_ url: URL) throws {
        try edit(url) { object, lines in
            object["engine"] = "quantumListener"
            lines[0]["confidence"] = "high"
            lines[1].removeValue(forKey: "isCommitted")
        }
    }

    @Test("caches written before damaged optional values were tolerated are not trusted")
    func oldCachesAreRebuilt() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (store, id, url) = try savedConversation(in: dir, ids: [UUID(), UUID(), UUID()])
        try edit(url) { _, lines in lines[0]["confidence"] = "high" }
        _ = store.listSummaries()
        let prepared = dir.appendingPathComponent(TranscriptHistoryStore.summariesFolderName)
        let summaryFile = prepared.appendingPathComponent("\(id.uuidString).json")
        var cached = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: summaryFile)) as? [String: Any])
        var summary = try #require(cached["summary"] as? [String: Any])
        summary["segmentCount"] = 2
        cached["summary"] = summary
        cached["format"] = 4
        try JSONSerialization.data(withJSONObject: cached).write(to: summaryFile)
        let oldSearch = prepared.appendingPathComponent("\(id.uuidString).search-v8.txt")
        try Data("bravo two\ncharlie three\nbravo two\ncharlie three".utf8).write(to: oldSearch)
        let later = Date().addingTimeInterval(60)
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: summaryFile.path)
        try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: oldSearch.path)

        #expect(store.listSummaries().first { $0.id == id }?.segmentCount == 3)
        #expect(store.search("alpha").map(\.id) == [id])
    }

    @Test("starring a partly readable record keeps every line it could not read")
    func toggleStarKeepsUnreadableLines() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ids = [UUID(), UUID(), UUID()]
        let (store, id, url) = try savedConversation(in: dir, ids: ids)
        try partlyUnreadable(url)
        #expect(try store.toggleStar(segmentID: ids[2], inSession: id) == true)
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let lines = try #require(object["segments"] as? [[String: Any]])
        #expect(object["engine"] as? String == "quantumListener")
        try #require(lines.count == 3)
        #expect(lines[0]["confidence"] as? String == "high")
        #expect(lines[1]["isCommitted"] == nil)
        #expect(lines[2]["isStarred"] as? Bool == true)
    }

    @Test("fixing a word in a partly readable record keeps every line it could not read")
    func replaceTextKeepsUnreadableLines() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ids = [UUID(), UUID(), UUID()]
        let (store, id, url) = try savedConversation(in: dir, ids: ids)
        try partlyUnreadable(url)
        try store.replaceText(segmentID: ids[2], inSession: id, with: "charlie fixed")
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let lines = try #require(object["segments"] as? [[String: Any]])
        #expect(object["engine"] as? String == "quantumListener")
        try #require(lines.count == 3)
        #expect(lines[0]["confidence"] as? String == "high")
        #expect(lines[1]["isCommitted"] == nil)
        #expect(lines[2]["text"] as? String == "charlie fixed")
    }

    @Test("fixing a word in a record that cannot be read now throws, so the fix stays queued, and works once it can be read")
    func replaceTextThrowsWhenUnreadable() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ids = [UUID(), UUID(), UUID()]
        let (store, id, url) = try savedConversation(in: dir, ids: ids)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path) }
        #expect(throws: (any Error).self) { try store.replaceText(segmentID: ids[2], inSession: id, with: "charlie fixed") }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try store.replaceText(segmentID: ids[2], inSession: id, with: "charlie fixed")
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let lines = try #require(object["segments"] as? [[String: Any]])
        #expect(lines[2]["text"] as? String == "charlie fixed")
    }

    @Test("fixing a voice name in a partly readable record keeps every line it could not read")
    func renameSpeakerKeepsUnreadableLines() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let (store, _, url) = try savedConversation(in: dir, ids: [UUID(), UUID(), UUID()])
        try partlyUnreadable(url)
        #expect(try store.renameSpeaker(from: "Dana", to: "Dani") == 1)
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let lines = try #require(object["segments"] as? [[String: Any]])
        #expect(object["engine"] as? String == "quantumListener")
        try #require(lines.count == 3)
        #expect(lines.map { $0["speakerName"] as? String } == ["Dani", "Dani", "Dani"])
        #expect(lines[0]["confidence"] as? String == "high")
        #expect(lines[1]["isCommitted"] == nil)
    }

    @Test("an autosave keeps the model and microphone of a conversation whose engine this build does not know")
    func autosaveKeepsSourceOfUnknownEngine() throws {
        let dir = makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let ids = [UUID(), UUID(), UUID()]
        let (_, id, url) = try savedConversation(in: dir, ids: ids)
        try edit(url) { object, _ in object["engine"] = "quantumListener" }
        let again = TranscriptSessionRecord(
            id: id, startedAt: 1_000, engine: .whisperKit, modelVariant: "large", inputName: "Headset",
            segments: [line(ids[0], "alpha one")]
        )
        try TranscriptHistoryStore(directoryURL: dir).save(again)
        let loaded = try #require(TranscriptHistoryStore(directoryURL: dir).load(id: id))
        #expect(loaded.modelVariant == "small")
        #expect(loaded.inputName == "iPhone Microphone")
    }
}
