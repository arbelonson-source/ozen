import Foundation
import Testing
@testable import OzenKit

@Suite("History subtitles shared cases")
struct HistorySubtitlesSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/history-subtitles.json")

    @Test("A decoder that accepts nonfinite end times still leaves a line safe to save",
          arguments: ["NaN", "Infinity", "-Infinity"])
    func nonfiniteRecordingEnd(_ token: String) throws {
        let decoder = JSONDecoder()
        decoder.nonConformingFloatDecodingStrategy = .convertFromString(
            positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN"
        )
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","text":"Hello","startTimestamp":1,"isCommitted":true,"recordingEndSeconds":"\#(token)"}"#
        let line = try decoder.decode(SavedSegment.self, from: Data(json.utf8))
        #expect(line.recordingEndSeconds == nil)
        let saved = try JSONEncoder().encode(line)
        #expect(try JSONDecoder().decode(SavedSegment.self, from: saved).text == "Hello")
    }

    @Test("History keeps recording end times, stops at the next line and limits gaps only when untimed")
    func recordingCueEnds() throws {
        let lines = [
            TranscribedLine(startSeconds: 0, endSeconds: 0, text: "No end"),
            TranscribedLine(startSeconds: 12.25, endSeconds: 24.75, text: "A long sentence before a pause"),
            TranscribedLine(startSeconds: 30, endSeconds: 45, text: "Overlapping speech"),
            TranscribedLine(startSeconds: 41, endSeconds: 42.25, text: "Short reply"),
            TranscribedLine(startSeconds: 50, endSeconds: 61.5, text: "A long final sentence"),
        ]
        let saved = FileTranscriptRecord.make(fileName: nil, lines: lines, finishedAt: 1_075, recordingSeconds: 75, modelVariant: nil)
        let record = try JSONDecoder().decode(TranscriptSessionRecord.self, from: JSONEncoder().encode(saved))
        #expect(FileTranscriptRecord.lines(of: record) == lines)
        var expected = lines
        expected[0].endSeconds = 7
        expected[2].endSeconds = 41
        #expect(HistorySubtitles.lines(of: record) == expected)
        #expect(HistorySubtitles.srt(record, languageCode: "en") == TranscriptFormats.srt(expected, languageCode: "en"))
    }

    @Test("every case in the shared table gives the same subtitles on this platform")
    func sharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let cases = table["cases"] as! [[String: Any]]
        for item in cases {
            let segments = (item["segments"] as! [[Any]]).map { parts in
                SavedSegment(id: UUID(), text: parts[1] as! String, speakerName: parts[2] as? String, speakerClusterID: nil, startTimestamp: (parts[0] as! NSNumber).doubleValue, isCommitted: true)
            }
            let record = TranscriptSessionRecord(
                startedAt: (item["startedAt"] as! NSNumber).doubleValue,
                endedAt: (item["endedAt"] as? NSNumber)?.doubleValue,
                engine: .appleSpeech,
                modelVariant: nil,
                inputName: nil,
                segments: segments
            )
            let actual = HistorySubtitles.srt(record, languageCode: item["language"] as! String)
            #expect(actual == item["expected"] as! String, "\(item["name"] as! String)")
        }
        #expect(cases.count >= 14)
    }
}
