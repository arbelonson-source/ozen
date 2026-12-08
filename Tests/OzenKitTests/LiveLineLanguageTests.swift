import Foundation
import Testing
@testable import OzenKit

@Suite("A caption line on screen keeps the language it was heard in")
struct LiveLineLanguageTests {
    private func line(_ text: String, heardIn language: String?) -> TranscriptSegment {
        var segment = TranscriptSegment(id: UUID(), text: text, isCommitted: true, speakerClusterID: nil, startTimestamp: 0, lastUpdateTimestamp: 0)
        segment.languageCode = language
        return segment
    }

    @Test("a line's own language wins over the setting, and a line without one follows the setting")
    func ownLanguageWins() {
        #expect(line("10:30", heardIn: "he").languageCode(orCurrent: "en") == "he")
        #expect(line("10:30", heardIn: nil).languageCode(orCurrent: "en") == "en")
    }

    @Test("each announced caption says the language it was heard in")
    func announcedPiecesCarryTheLineLanguage() {
        var announcer = CaptionAnnouncer()
        let pieces = announcer.announcementPieces(for: [line("10:30", heardIn: "he"), line("11:00", heardIn: "en")], speakerName: { _ in "Dana" })
        #expect(pieces?.filter(\.isCaption).map(\.languageCode) == ["he", "en"])
        #expect(pieces?.filter { !$0.isCaption }.allSatisfy { $0.languageCode == nil } == true)
    }

    @Test("the words a line gained are announced in the line's language too")
    func grownTailCarriesTheLineLanguage() {
        var announcer = CaptionAnnouncer()
        var said = line("ניפגש", heardIn: "he")
        _ = announcer.announcementPieces(for: [said], speakerName: { _ in nil })
        said.text = "ניפגש בשעה 10:30"
        let pieces = announcer.announcementPieces(for: [said], speakerName: { _ in nil })
        #expect(pieces?.map(\.languageCode) == ["he"])
    }

    @Test("a line on the lock screen is laid out in the language it was heard in")
    func lockScreenFollowsTheLineLanguage() {
        #expect(CaptionLayout.directed("10:30", languageCode: "he") != CaptionLayout.directed("10:30", languageCode: "en"))
        let segments = [line("10:30", heardIn: "he"), line("11:00", heardIn: nil)]
        let lines = LockScreenCaptions.lines(from: segments, languageCode: "en") { _ in nil }
        #expect(lines.map(\.text) == [CaptionLayout.directed("10:30", languageCode: "he"), CaptionLayout.directed("11:00", languageCode: "en")])
    }
}
