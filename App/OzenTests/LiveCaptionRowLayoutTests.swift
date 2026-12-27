import Testing
import SwiftUI
import UIKit
@testable import Ozen
@testable import OzenKit

@Suite("Reading and holding live caption rows")
@MainActor
struct LiveCaptionRowLayoutTests {
    private let narrowColumn: CGFloat = 320 - 2 * 20

    private func measure(_ text: String, language: String, size: Double, keyword: Bool = false, moreMarks: Bool = false, tappableMark: Bool = false) -> CGSize {
        let line = TranscriptSegment(id: UUID(), text: text, isCommitted: true, speakerClusterID: nil, startTimestamp: 0, lastUpdateTimestamp: 1)
        let row = CaptionRow(
            segment: line, speakerName: nil, showsSpeakerLabel: false,
            display: DisplayPreferences(fontSize: size), theme: CaptionTheme(.dark),
            isKeywordHit: keyword, isStarred: moreMarks, isUncertain: moreMarks,
            languageCode: language,
            onAskToRepeat: tappableMark ? {} : nil
        )
        let host = UIHostingController(rootView: row.environment(\.dynamicTypeSize, .accessibility5))
        return host.sizeThatFits(in: CGSize(width: narrowColumn, height: .infinity))
    }

    @Test("adding a star and a question mark to a keyword line leaves its words the same room at maximum size")
    func extraMarksDoNotRewrapWords() {
        for (language, word) in [("en", "Hello"), ("he", "שלום")] {
            let size = DisplayPreferences.maximumFontSize
            let text = Array(repeating: word, count: 3).joined(separator: "\n")
            let plain = measure(text, language: language, size: size)
            let bell = measure(text, language: language, size: size, keyword: true)
            let marked = measure(text, language: language, size: size, keyword: true, moreMarks: true)
            #expect(marked.width <= narrowColumn + 0.5)
            #expect(marked.height >= 3 * CGFloat(size))
            #expect(marked.height <= plain.height + 12)
            #expect(abs(marked.height - bell.height) <= 1, "\(language) with all three marks: \(marked), with the bell: \(bell)")
        }
    }

    @Test("a question mark that can be tapped takes no more room than one that can't, at every caption size")
    func tappableMarkTakesNoRoom() {
        for size in [DisplayPreferences.minimumFontSize, 34, DisplayPreferences.maximumFontSize] {
            for (language, text) in [("en", "Take two pills after dinner"), ("he", "שני כדורים אחרי ארוחת הערב")] {
                let plain = measure(text, language: language, size: size, moreMarks: true)
                let tappable = measure(text, language: language, size: size, moreMarks: true, tappableMark: true)
                #expect(abs(tappable.height - plain.height) <= 0.5, "\(language) at \(size)")
                #expect(abs(tappable.width - plain.width) <= 0.5, "\(language) at \(size)")
            }
        }
    }

    @Test("even one short word at the smallest chosen size has a full-width target for the hold menu")
    func shortLinesHaveRoomToHold() {
        let row = measure("כן", language: "he", size: DisplayPreferences.minimumFontSize)
        #expect(abs(row.width - narrowColumn) <= 0.5)
        #expect(row.height >= 44)
    }
}
