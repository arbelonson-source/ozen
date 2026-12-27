import Foundation
import Testing
@testable import OzenKit

struct HistoryDetailIndexTests {
    private let lines = (0..<18).map { offset in
        SavedSegment(
            id: UUID(), text: "Meeting at \(offset):30", speakerName: offset % 2 == 0 ? "Dana" : "Noam",
            speakerClusterID: offset % 2, startTimestamp: Double(offset), isCommitted: true
        )
    }

    @Test("Saved rows keep each speaker's color and the line immediately before a turn")
    func neighborsAndColors() {
        let index = HistoryDetailIndex(segments: lines, matches: [], isSearch: false)
        #expect(index.slots == SpeakerColorSlots(lines.map { (clusterID: $0.speakerClusterID, name: $0.speakerName) }))
        #expect(index.previous(before: lines[0].id) == nil)
        #expect(index.previous(before: lines[17].id) == lines[16])
        #expect(index.previous(before: UUID()) == nil)
    }

    @Test("A voice named partway through keeps both its unnamed and named lines in first appearance order")
    func nameChangesWithinConversation() {
        var edited = lines
        edited[0].speakerName = "Unknown speaker"
        edited[1].speakerName = "Unknown speaker"
        edited[4].speakerName = "Dana Lee"
        edited[5].speakerClusterID = nil
        edited[5].speakerName = "Avery"
        let index = HistoryDetailIndex(segments: edited)
        let expected = SpeakerColorSlots(edited.map { (clusterID: $0.speakerClusterID, name: $0.speakerName) })
        #expect(index.slots == expected)
    }

    @Test("The later search results keep the first match, highlight the rest, and leave starred lines unhighlighted outside search")
    func searchHighlights() {
        let ids = [lines[2].id, lines[8].id, lines[10].id]
        let first = HistoryDetailIndex(segments: lines, matches: [ids[0]], isSearch: true)
        let all = first.updating(matches: ids, numberLineIDs: lines.map(\.id))
        #expect(first.isMatch(ids[0]))
        #expect(!first.isMatch(ids[1]))
        #expect(all.matches == ids)
        #expect(all.isMatch(ids[1]))
        #expect(!all.isMatch(lines[3].id))
        #expect(all.numberLines.isEmpty)
        let stars = HistoryDetailIndex(segments: lines, matches: ids, isSearch: false)
        #expect(!stars.isMatch(ids[0]))
    }

    @Test("The first twelve numbers retain their original line IDs and count the remaining lines")
    func numberPreview() {
        let first = HistoryDetailIndex(segments: lines, matches: [], isSearch: false)
        let ids = lines.dropFirst(3).map(\.id)
        let full = first.updating(matches: [], numberLineIDs: ids)
        #expect(full.numberLines == Array(lines[3..<15]))
        #expect(full.moreNumberLines == 3)
        let fewer = full.updating(matches: [], numberLineIDs: [lines[11].id])
        #expect(fewer.numberLines == [lines[11]])
        #expect(fewer.moreNumberLines == 0)
    }

    @Test("Forward and backward jumps wrap and start from opposite ends when no star is selected")
    func jumpInBothDirections() {
        let empty = HistoryDetailIndex()
        #expect(empty.destination(from: nil, backwards: false) == nil)
        let index = HistoryDetailIndex(segments: lines, matches: lines.prefix(3).map(\.id), isSearch: false)
        #expect(index.destination(from: nil, backwards: false) == 0)
        #expect(index.destination(from: nil, backwards: true) == 2)
        #expect(index.destination(from: 0, backwards: true) == 2)
        #expect(index.destination(from: 2, backwards: false) == 0)
        #expect(index.destination(from: 1, backwards: true) == 0)
        #expect(index.destination(from: 1, backwards: false) == 2)
        let single = index.updating(matches: [lines[4].id], numberLineIDs: [])
        #expect(single.destination(from: 2, backwards: false) == 0)
        #expect(single.destination(from: 0, backwards: true) == 0)
    }
}
