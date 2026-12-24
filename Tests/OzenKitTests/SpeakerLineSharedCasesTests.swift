import Foundation
import Testing
@testable import OzenKit

@Suite("Speaker line shared cases")
struct SpeakerLineSharedCasesTests {
    private static let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/logic/speaker-line.json")

    private static func bare(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { !["\u{200E}", "\u{200F}", "\u{2068}", "\u{2069}"].contains($0) }))
    }

    @Test("a name before a line keeps the line's own direction, as on Android")
    func sharedTable() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        let cases = table["cases"] as! [[String: Any]]
        for item in cases {
            let name = item["name"] as? String
            let text = item["text"] as! String
            let expected = item["expected"] as! String
            #expect(SpeakerLine.joined(name, text) == expected, "\(item["note"]!)")
            let spoken = name.map { $0.isEmpty ? Self.bare(text) : "\($0): \(Self.bare(text))" } ?? Self.bare(text)
            #expect(Self.bare(expected) == spoken, "\(item["note"]!)")
        }
        #expect(cases.count >= 25)
    }

    @Test("the parts the lock screen colours add up to the joined line")
    func parts() throws {
        let table = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.file)) as! [String: Any]
        for item in table["cases"] as! [[String: Any]] {
            let name = item["name"] as? String
            let text = item["text"] as! String
            let parts = SpeakerLine.parts(name, text)
            #expect(parts.mark + parts.name + parts.text == SpeakerLine.joined(name, text), "\(item["note"]!)")
            #expect(parts.name.isEmpty == (name ?? "").isEmpty, "\(item["note"]!)")
        }
    }

    @Test("the lock screen's newest line drawn alone takes the name above with its own direction")
    func lockScreenLabels() {
        let content = LockScreenCaptionContent(lines: [
            LockScreenCaptionLine(speaker: "סבתא", text: "\u{200F}מה שלומך?", isFinal: true),
            LockScreenCaptionLine(speaker: nil, text: "how did you sleep?", isFinal: true, sameSpeakerAsAbove: true),
            LockScreenCaptionLine(speaker: nil, text: "who is there", isFinal: true),
        ])
        #expect(content.speakerLabels == ["\u{200F}סבתא: ", "\u{200E}סבתא: ", nil])
    }

    @Test("a shared conversation, starred lines and subtitles keep an English line left to right after a Hebrew name")
    func uses() {
        let segment = SavedSegment(id: UUID(), text: "how did you sleep?", speakerName: "סבתא", speakerClusterID: nil, startTimestamp: 1, isCommitted: true)
        let record = TranscriptSessionRecord(startedAt: 0, engine: .whisperKit, modelVariant: nil, inputName: nil, segments: [segment])
        #expect(TranscriptHistoryStore.exportText(record).hasSuffix("\n\n\u{200E}[00:00:01] סבתא: how did you sleep?"))
        let starred = TranscriptHistoryStore.exportStarredText([StarredLine(sessionID: UUID(), sessionStartedAt: 0, segment: segment)], utcOffsetAt: { _ in 0 })
        #expect(starred.hasSuffix("\n\u{200E}[00:00:01] סבתא: how did you sleep?"))
        #expect(HistorySubtitles.srt(record, languageCode: "he").contains("\n\u{200E}סבתא: how did you sleep?\n"))
        let avi = SavedSegment(id: UUID(), text: "קח Acamol", speakerName: "Avi", speakerClusterID: nil, startTimestamp: 1, isCommitted: true)
        let hebrew = TranscriptSessionRecord(startedAt: 0, engine: .whisperKit, modelVariant: nil, inputName: nil, segments: [avi])
        #expect(HistorySubtitles.srt(hebrew, languageCode: "en").contains("\n\u{200F}Avi: קח Acamol\n"))
    }
}
