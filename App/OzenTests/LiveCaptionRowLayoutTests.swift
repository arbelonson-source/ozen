import Testing
import SwiftUI
import UIKit
@testable import Ozen
@testable import OzenKit

@Suite("Reading and holding live caption rows")
@MainActor
struct LiveCaptionRowLayoutTests {
    private let narrowColumn: CGFloat = 320 - 2 * 20

    private func rowSize(
        _ text: String, language: String, size: Double, keyword: Bool = false, moreMarks: Bool = false, tappableMark: Bool = false
    ) -> @MainActor (CGFloat) -> CGSize {
        let line = TranscriptSegment(id: UUID(), text: text, isCommitted: true, speakerClusterID: nil, startTimestamp: 0, lastUpdateTimestamp: 1)
        let row = CaptionRow(
            segment: line, speakerName: nil, showsSpeakerLabel: false,
            display: DisplayPreferences(fontSize: size), theme: CaptionTheme(.dark),
            isKeywordHit: keyword, isStarred: moreMarks, isUncertain: moreMarks,
            languageCode: language,
            onAskToRepeat: tappableMark ? {} : nil
        )
        let host = UIHostingController(rootView: row.environment(\.dynamicTypeSize, .accessibility5))
        return { width in host.sizeThatFits(in: CGSize(width: width, height: .infinity)) }
    }

    @Test("adding Starred and Unclear to an important line leaves its words the same room at maximum size")
    func extraMarksDoNotRewrapWords() {
        for (language, word) in [("en", "Hello"), ("he", "שלום")] {
            let size = DisplayPreferences.maximumFontSize
            let text = Array(repeating: word, count: 6).joined(separator: " ")
            let bellSize = rowSize(text, language: language, size: size, keyword: true)
            // Find the first whole-point width where the bell row loses a line.
            // At that width even a little less room makes the words wrap again.
            var lower = narrowColumn
            var upper = 2 * narrowColumn
            let threshold = bellSize(lower).height - CGFloat(size) / 2
            while upper - lower > 1 {
                let middle = ((lower + upper) / 2).rounded(.down)
                if bellSize(middle).height < threshold {
                    upper = middle
                } else {
                    lower = middle
                }
            }
            let bell = bellSize(upper)
            #expect(bellSize(lower).height - bell.height >= CGFloat(size) / 2, "\(language) must wrap at \(lower) points")
            let plain = rowSize(text, language: language, size: size)(upper)
            let markedSize = rowSize(text, language: language, size: size, keyword: true, moreMarks: true)
            let marked = markedSize(upper)
            #expect(abs(markedSize(narrowColumn).width - narrowColumn) <= 0.5)
            #expect(abs(marked.width - upper) <= 0.5)
            #expect(marked.height >= 3 * CGFloat(size))
            let one = rowSize(word, language: language, size: size)(upper)
            let important = rowSize(word, language: language, size: size, keyword: true)(upper)
            let all = rowSize(word, language: language, size: size, keyword: true, moreMarks: true)(upper)
            let more = all.height - important.height
            #expect(important.height > one.height)
            #expect(marked.height <= plain.height + 12)
            #expect(abs(marked.height - bell.height) <= 1)
            #expect(abs(more) <= 1)
            #expect(abs(marked.height - plain.height - (all.height - one.height)) <= 1)
            #expect(markedSize(lower).height - marked.height >= CGFloat(size) / 2)
            #expect(abs(marked.height - bell.height - more) <= 1, "\(language) with all three marks: \(marked), with Important: \(bell)")
        }
    }

    @Test("an Unclear label that can be tapped takes no more room than one that can't, at every caption size")
    func tappableMarkTakesNoRoom() {
        for size in [DisplayPreferences.minimumFontSize, 34, DisplayPreferences.maximumFontSize] {
            for (language, text) in [("en", "Take two pills after dinner"), ("he", "שני כדורים אחרי ארוחת הערב")] {
                let plain = rowSize(text, language: language, size: size, moreMarks: true)(narrowColumn)
                let tappable = rowSize(text, language: language, size: size, moreMarks: true, tappableMark: true)(narrowColumn)
                #expect(abs(tappable.height - plain.height) <= 0.5, "\(language) at \(size)")
                #expect(abs(tappable.width - plain.width) <= 0.5, "\(language) at \(size)")
            }
        }
    }

    @Test("even one short word at the smallest chosen size has a full-width target for the hold menu")
    func shortLinesHaveRoomToHold() {
        let row = rowSize("כן", language: "he", size: DisplayPreferences.minimumFontSize)(narrowColumn)
        #expect(abs(row.width - narrowColumn) <= 0.5)
        #expect(row.height >= 44)
    }

    @Test func unclearSharesTheSpeakerRow() {
        let segment = TranscriptSegment(id: UUID(), text: "Hello", isCommitted: true, speakerClusterID: nil, startTimestamp: 0, lastUpdateTimestamp: 1)
        func height(_ uncertain: Bool, _ width: CGFloat) -> CGFloat {
            let row = CaptionRow(segment: segment, speakerName: "Dana", showsSpeakerLabel: true,
                                 display: DisplayPreferences(fontSize: 30), theme: CaptionTheme(.dark),
                                 isKeywordHit: false, isStarred: false, isUncertain: uncertain,
                                 languageCode: "en", onAskToRepeat: {})
            return UIHostingController(rootView: row.environment(\.dynamicTypeSize, .large))
                .sizeThatFits(in: CGSize(width: width, height: .infinity)).height
        }
        #expect(height(true, 350) - height(false, 350) <= 12)
        #expect(height(true, 100) > height(true, 350))
    }
}
