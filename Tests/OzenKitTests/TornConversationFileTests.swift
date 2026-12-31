import Foundation
import Testing
@testable import OzenKit

@Suite("A saved conversation file cut off mid-write")
struct TornConversationFileTests {
    private let id = UUID(uuidString: "BBBBBBBB-0000-4000-8000-000000000031")!
    private let first = "{\"id\":\"AAAAAAAA-0000-4000-8000-000000000001\",\"text\":\"first\",\"startTimestamp\":1,\"isCommitted\":true}"
    private let second = "{\"id\":\"AAAAAAAA-0000-4000-8000-000000000002\",\"text\":\"second\",\"startTimestamp\":2,\"isCommitted\":true}"

    private func store(_ file: Data) throws -> (TranscriptHistoryStore, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ozen-torn-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try file.write(to: dir.appendingPathComponent("\(id.uuidString).json"))
        return (TranscriptHistoryStore(directoryURL: dir), dir)
    }

    private func head() -> String { "{\"id\":\"\(id.uuidString)\",\"startedAt\":1000,\"engine\":\"whisperKit\",\"segments\":[" }

    private let temporary = TemporaryFolder("ozen-torn-writer")

    private func line(_ text: String, at time: TimeInterval) -> SavedSegment {
        SavedSegment(id: UUID(), text: text, speakerName: nil, speakerClusterID: nil, startTimestamp: time, isCommitted: true)
    }

    private func expectRecovery(_ expected: TranscriptSessionRecord, at url: URL, cuttingLine index: Int, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let data = try Data(contentsOf: url)
        let whole = try JSONDecoder().decode(TranscriptSessionRecord.self, from: data)
        #expect(whole == expected, sourceLocation: sourceLocation)
        let text = expected.segments[index].text
        let span = try #require(data.range(of: Data(text.utf8), options: .backwards))
        let cut = Data(data.prefix(span.lowerBound + span.count / 2))
        let (reopened, folder) = try store(cut)
        defer { try? FileManager.default.removeItem(at: folder) }
        var prefix = expected
        prefix.segments.removeSubrange(index...)
        let recovered = try #require(reopened.load(id: id), sourceLocation: sourceLocation)
        #expect(recovered == prefix, sourceLocation: sourceLocation)
        #expect(try Data(contentsOf: folder.appendingPathComponent("\(id.uuidString).json")) == cut, sourceLocation: sourceLocation)
    }

    @Test("a cut in a real autosave keeps its exact start and complete lines, including after an incremental append")
    func autosaveAndAppendKeepHeader() throws {
        let history = TranscriptHistoryStore(directoryURL: temporary.url)
        let writer = TranscriptHistoryWriter(store: history)
        let url = temporary.url.appendingPathComponent("\(id.uuidString).json")
        let lines = (0..<600).map { line("Complete line \($0) with some words", at: 1010 + Double($0)) }
        var record = TranscriptSessionRecord(
            id: id, startedAt: 1000.25, engine: .whisperKit, modelVariant: "small", inputName: "Mic",
            segments: lines + [line("First incomplete line", at: 1700)], title: #"A "segments":[] example"#,
            languageCode: "en", utcOffsetSeconds: 7200, timeZoneIdentifier: "Asia/Jerusalem"
        )
        writer.saveInBackground(record)
        writer.waitUntilIdle()
        try expectRecovery(record, at: url, cuttingLine: lines.count / 2)
        let encoded = history.linesEncoded
        let written = history.conversationBytesWritten
        #expect(written > TranscriptHistoryStore.patchFloor)

        record.segments.append(line("Second incomplete line", at: 1701))
        writer.saveInBackground(record)
        writer.waitUntilIdle()
        #expect(history.linesEncoded == encoded + 1)
        #expect(history.conversationBytesWritten - written < TranscriptHistoryStore.patchFloor)
        try expectRecovery(record, at: url, cuttingLine: record.segments.count - 1)
    }

    @Test("renaming, starring and correcting a saved recording preserve its original start before the first word")
    func editsKeepHeaderAndUnknownFields() throws {
        let history = TranscriptHistoryStore(directoryURL: temporary.url)
        let writer = TranscriptHistoryWriter(store: history)
        let url = temporary.url.appendingPathComponent("\(id.uuidString).json")
        let initial = line("First line", at: 1020)
        var record = TranscriptSessionRecord(
            id: id, startedAt: 1000.25, endedAt: 1100, engine: .whisperKit, modelVariant: nil, inputName: nil,
            segments: [initial, line("Last line in progress", at: 1050)], title: "Original", titleIsAutomatic: true,
            languageCode: "en", fromRecording: true, cutShort: true, utcOffsetSeconds: 3600
        )
        writer.saveNow(record)
        var previous = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        previous["future"] = ["segments": ["preserve me"]]
        var rows = try #require(previous["segments"] as? [[String: Any]])
        rows[0]["futureDetail"] = "keep this too"
        previous["segments"] = rows
        try JSONSerialization.data(withJSONObject: previous, options: .sortedKeys).write(to: url)

        #expect(writer.renameNow(id: id, title: "Renamed"))
        record.title = "Renamed"
        record.titleIsAutomatic = false
        try expectRecovery(record, at: url, cuttingLine: 1)
        #expect(writer.toggleStarNow(sessionID: id, segmentID: initial.id, to: true) == true)
        record.segments[0].isStarred = true
        try expectRecovery(record, at: url, cuttingLine: 1)
        writer.replaceTextNow(sessionID: id, segmentID: initial.id, text: "Corrected")
        record.segments[0].text = "Corrected"
        try expectRecovery(record, at: url, cuttingLine: 1)
        let edited = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect((edited["future"] as? [String: [String]])?["segments"] == ["preserve me"])
        let editedRows = try #require(edited["segments"] as? [[String: Any]])
        #expect(editedRows.first?["futureDetail"] as? String == "keep this too")
    }

    @Test("a cut before the start time in an older sorted file keeps complete lines through an edit")
    func legacySortedFile() throws {
        let bytes = Data(#"{"engine":"whisperKit","id":"\#(id)","segments":[\#(first),\#(second),{"id":"AAA"#.utf8)
        let (store, dir) = try store(bytes)
        defer { try? FileManager.default.removeItem(at: dir) }
        let record = try #require(store.load(id: id))
        #expect(record.startedAt == 1)
        #expect(record.segments.map(\.text) == ["first", "second"])
        #expect(store.listSummaries().first?.startedAt == 1)
        try store.rename(id: id, title: "Recovered")
        let saved = try Data(contentsOf: dir.appendingPathComponent("\(id).json"))
        let edited = try JSONDecoder().decode(TranscriptSessionRecord.self, from: saved)
        #expect(edited.startedAt == 1)
        #expect(edited.segments == record.segments)
    }

    @Test("a cut in the middle of a multi-byte character keeps the lines before it")
    func cutInsideACharacter() throws {
        var bytes = Data((head() + first + "," + second + ",{\"id\":\"AAAAAAAA-0000-4000-8000-000000000003\",\"text\":\"").utf8)
        bytes.append(contentsOf: Array("👍".utf8).prefix(2))
        let (store, dir) = try store(bytes)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(store.load(id: id)?.segments.map(\.text) == ["first", "second"])
        #expect(store.listSummaries().count == 1)
    }

    @Test("starring a line of a cut-off file keeps the whole lines and writes a complete file")
    func starringHealsTheFile() throws {
        let (store, dir) = try store(Data((head() + first + "," + second + ",{\"id\":\"AAAAAA").utf8))
        defer { try? FileManager.default.removeItem(at: dir) }
        let line = UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000002")!
        #expect(try store.toggleStar(segmentID: line, inSession: id, to: true) == true)
        let written = try Data(contentsOf: dir.appendingPathComponent("\(id.uuidString).json"))
        let record = try JSONDecoder().decode(TranscriptSessionRecord.self, from: written)
        #expect(record.segments.map(\.text) == ["first", "second"])
        #expect(record.segments.filter(\.isStarred).map(\.text) == ["second"])
    }

    @Test("a file that is whole but not a conversation is not recovered")
    func wholeButDamaged() throws {
        let (store, dir) = try store(Data("{\"startedAt\":1000,\"segments\":[\(first)]}".utf8))
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(store.load(id: id) == nil)
        #expect(store.listSummaries().isEmpty)
    }

    @Test("a file with no whole line yet recovers nothing")
    func noWholeLine() {
        #expect(TornConversationFile.recovered(from: Data((head() + "{\"id\":\"AAAA").utf8)) == nil)
        #expect(TornConversationFile.recovered(from: Data("[1,2".utf8)) == nil)
        #expect(TornConversationFile.recovered(from: Data()) == nil)
    }

    @Test("brackets and quotes inside a line's text do not move the cut")
    func bracketsInText() throws {
        let tricky = "{\"id\":\"AAAAAAAA-0000-4000-8000-000000000009\",\"text\":\"a } ] , \\\" { [ b\",\"startTimestamp\":1,\"isCommitted\":true}"
        let (store, dir) = try store(Data((head() + tricky + ",{\"id\":\"AAAA").utf8))
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(store.load(id: id)?.segments.map(\.text) == ["a } ] , \" { [ b"])
    }
}
