import SwiftUI
import Testing
import UIKit
@testable import Ozen
import OzenKit

@Suite("Reading saved captions")
@MainActor
struct HistoryLineLayoutTests {
    @Test("Search and starred positions are spoken exactly once", arguments: UILanguage.allCases)
    func spokenPosition(_ language: UILanguage) {
        Localization.$override.withValue(language) {
            let args = ["17", "932"]
            for title in [
                tr("התוצאה הבאה (%1 מתוך %2)", "Next match (%1 of %2)", args: ["17", "932"]),
                tr("השורה המסומנת הבאה (%1 מתוך %2)", "Next starred (%1 of %2)", args: ["17", "932"])
            ] {
                let spoken = HistoryDetailView.spokenNextMatch(title)
                #expect(spoken.localizedCaseInsensitiveContains(tr("הבא", "Next")))
                for number in args { #expect(spoken.components(separatedBy: number).count == 2) }
            }
        }
    }

    private let column = CGSize(width: 224, height: CGFloat.infinity)
    private let slots = SpeakerColorSlots([.named("Reception")])

    private func line(_ text: String, starred: Bool = false) -> SavedSegment {
        SavedSegment(id: UUID(), text: text, speakerName: "Reception", speakerClusterID: 1,
                     startTimestamp: 0, isCommitted: true, isStarred: starred)
    }

    @Test("Adjacent stars and search results keep the first speaker label and changes of turn", arguments: [true, false])
    func speakerLabelsAtJumps(searching: Bool) {
        var lines = [line("Hello"), line("Yes"), line("Tuesday"), line("At noon"), line("Thanks"), line("One more thing")]
        lines[4].speakerName = "Alex"
        lines[5].speakerName = "Alex"
        lines[5].startTimestamp = CaptionLayout.quietGapSeconds
        if searching {
            lines[1].isStarred = true
        } else {
            for i in 2..<lines.count { lines[i].isStarred = true }
        }
        let index = HistoryDetailIndex(segments: lines, matches: lines.dropFirst(2).map(\.id), isSearch: searching)
        let labels = lines.map { HistoryDetailView.showsSpeaker(for: $0, in: index) }
        #expect(labels == [true, searching, true, false, true, true])
    }

    @Test("After a correction removes the selected result, Next visits the first result left")
    func removedSearchResult() {
        let lines = [line("Gate one"), line("Gate two"), line("Gate three")]
        let all = lines.map(\.id)
        let left = Array(all.prefix(2))
        let index = HistoryDetailIndex(segments: lines, matches: left, isSearch: true)
        let selection = HistoryDetailView.position(of: 2, from: all, in: left)
        #expect(selection == nil)
        #expect(HistoryDetailView.position(of: selection, from: left, in: left) == nil)
        #expect(index.destination(from: selection, backwards: false) == 0)
        #expect(index.destination(from: selection, backwards: true) == 1)
        #expect(index.destination(from: 0, backwards: false) == 1)
    }

    @Test("A jump to a numbered star moves the counter and the next jump wraps from there")
    func numberJumpContinuesFromItsStar() {
        let numbers = [line("8:00", starred: true), line("9:00"), line("10:00", starred: true), line("11:00", starred: true)]
        let stars = numbers.filter(\.isStarred).map(\.id)
        let index = HistoryDetailIndex(segments: numbers, matches: stars)
        let selected = HistoryDetailView.starPosition(afterJumpTo: numbers[3].id, in: stars, from: 0)
        #expect(selected == 2)
        #expect(index.destination(from: selected, backwards: false) == 0)
        #expect(index.destination(from: selected, backwards: true) == 1)
        #expect(HistoryDetailView.starPosition(afterJumpTo: numbers[2].id, in: stars, from: nil) == 1)
        #expect(HistoryDetailView.starPosition(afterJumpTo: numbers[1].id, in: stars, from: selected) == 2)
        #expect(HistoryDetailView.starPosition(afterJumpTo: numbers[1].id, in: stars, from: nil) == nil)
    }

    @Test("Numbers mentioned keeps the appointment time even when it comes after four lines")
    func lateNumberStillFits() {
        for (language, phrase) in [("en", "Next visit"), ("he", "הביקור הבא")] {
            func measure(_ text: String) -> CGSize {
                let label = NumberLineLabel(segment: line(text), isUncertain: false, languageCode: language, slots: slots)
                let host = UIHostingController(rootView: label.environment(\.dynamicTypeSize, .large))
                return host.sizeThatFits(in: column)
            }
            let lead = Array(repeating: phrase, count: 4).joined(separator: "\n")
            let full = measure(lead + "\n" + phrase + "\n10:30")
            #expect(full.width <= column.width + 0.5)
            #expect(full.height >= measure(lead).height + 30)
        }
    }

    @Test("The clock, speaker and marks share a row when possible and wrap above the caption at large sizes")
    func metadataAdaptsWithoutNarrowingTheWords() {
        func measure(_ text: String, marked: Bool, size: DynamicTypeSize) -> CGSize {
            let row = SavedLineContent(
                segment: line(text, starred: marked), slots: slots, time: "10:30", showsSpeaker: true,
                isUncertain: marked, languageCode: "en", lineSize: 48, emphasizeNumbers: false
            )
            let host = UIHostingController(rootView: row.environment(\.dynamicTypeSize, size))
            return host.sizeThatFits(in: column)
        }
        let short = measure("Hi", marked: true, size: .accessibility5)
        let regular = measure("Hi", marked: true, size: .large)
        #expect(short.height >= regular.height + 40)
        let text = Array(repeating: "Meeting", count: 4).joined(separator: " ")
        let marked = measure(text, marked: true, size: .accessibility5)
        let plain = measure(text, marked: false, size: .accessibility5)
        let plainShort = measure("Hi", marked: false, size: .accessibility5)
        #expect(marked.width <= column.width + 0.5)
        #expect(marked.height >= short.height + 120)
        #expect(abs((marked.height - short.height) - (plain.height - plainShort.height)) <= 1)
    }

    @Test("A one-word caption still has a full-width target for the hold menu")
    func shortCaptionCanBeHeld() {
        let row = SavedLineContent(
            segment: line("כן"), slots: slots, time: nil, showsSpeaker: false, isUncertain: false,
            languageCode: "he", lineSize: 17, emphasizeNumbers: false
        )
        let host = UIHostingController(rootView: row.environment(\.dynamicTypeSize, .large))
        let size = host.sizeThatFits(in: column)
        #expect(abs(size.width - column.width) <= 0.5)
        #expect(size.height >= 44)
    }
}
