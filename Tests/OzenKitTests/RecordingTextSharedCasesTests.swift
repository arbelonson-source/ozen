import Foundation
import Testing
@testable import OzenKit

@Suite("Recording text shared cases")
struct RecordingTextSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/recording-text.json")

    private static func table() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
    }

    private static func number(_ value: Any?) -> Double {
        (value as! NSNumber).doubleValue
    }

    private static func answer(_ row: [String: Any], _ key: String = "expected") -> Any? {
        #if canImport(Darwin)
        if let own = row["apple"] as? [String: Any], let value = own[key] { return value }
        #endif
        if let own = row["ios"] as? [String: Any], let value = own[key] { return value }
        return row[key]
    }

    @Test("a recording stays on its original day when the phone changes zones")
    func travel() throws {
        let rows = try Self.table()["travel"] as! [[String: Int]]
        #expect(rows.count == 2)
        for row in rows {
            let offset = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: 0))
            let finish = Double(row["localFinish"]! - offset)
            let record = FileTranscriptRecord.make(fileName: "Trip", lines: [.init(startSeconds: 0, endSeconds: 30, text: "Hello")], finishedAt: finish, recordingSeconds: 30, modelVariant: nil)
            let saved = record.utcOffsetSeconds(orPhone: { _ in offset + row["phoneShift"]! }, at: record.startedAt)
            #expect(CivilDate.localDay(of: record.startedAt, utcOffsetSeconds: saved) == row["expectedDay"])
        }
    }

    @Test("every recording becomes the same title, start and lines on this platform")
    func records() throws {
        let rows = try Self.table()["records"] as! [[String: Any]]
        #expect(rows.count > 20)
        for row in rows {
            let note = row["note"] as! String
            let lines = (row["lines"] as! [[Any]]).map { TranscribedLine(startSeconds: Self.number($0[0]), endSeconds: Self.number($0[1]), text: $0[2] as! String) }
            let record = FileTranscriptRecord.make(
                fileName: row["fileName"] as? String,
                lines: lines,
                finishedAt: Self.number(row["finishedAt"]),
                recordingSeconds: (row["recordingSeconds"] as? NSNumber)?.doubleValue,
                modelVariant: nil
            )
            #expect(record.title == Self.answer(row, "expectedTitle") as? String, "\(note): title")
            #expect(record.titleIsAutomatic == (Self.answer(row, "expectedAutomatic") as! Bool), "\(note): automatic")
            let start = Self.number(Self.answer(row, "expectedStart"))
            #expect(abs(record.startedAt - start) < 1e-6 && record.endedAt == Self.number(row["finishedAt"]), "\(note): start")
            let expected = Self.answer(row, "expectedSegments") as! [[Any]]
            #expect(record.segments.map(\.text) == expected.map { $0[1] as! String }, "\(note): text")
            #expect(zip(record.segments, expected).allSatisfy { abs($0.startTimestamp - (start + Self.number($1[0]))) < 1e-6 }, "\(note): offsets")
            let back = FileTranscriptRecord.lines(of: record)
            #expect(back.map(\.text) == expected.map { $0[1] as! String }, "\(note): lines back")
            for (line, want) in zip(back, expected) {
                let offset = Self.number(want[0])
                #expect(abs(line.startSeconds - offset) < 1e-6, "\(note): line start")
                #expect(line.endSeconds == lines.first { $0.startSeconds == offset }?.endSeconds, "\(note): line end")
            }
        }
    }

    @Test("every file name gives the same person name on this platform")
    func people() throws {
        let rows = try Self.table()["people"] as! [[String: Any]]
        #expect(rows.count > 20)
        for row in rows {
            let name = row["fileName"] as! String
            #expect(RecordingImport.personName(fromFileName: name) == Self.answer(row) as? String, "\(name.unicodeScalars.map(\.value))")
        }
    }

    @Test("every name is made into the same file name on this platform")
    func names() throws {
        let rows = try Self.table()["names"] as! [[String: Any]]
        #expect(rows.count > 30)
        for row in rows {
            let name = row["name"] as! String
            #expect(SharedFileName.make(from: name) == Self.answer(row) as! String, "\(name.unicodeScalars.map(\.value))")
        }
    }
}
