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
