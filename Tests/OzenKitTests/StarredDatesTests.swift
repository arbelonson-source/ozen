import Foundation
import Testing
@testable import OzenKit

struct StarredDatesTests {
    private struct Case: Decodable {
        let seconds: [Double]
        let recording: Bool
        let expected: String
    }

    @Test func localMidnight() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/logic/starred-dates.json")
        let start = 1_798_840_740.0
        for item in try JSONDecoder().decode([Case].self, from: Data(contentsOf: file)) {
            let session = UUID()
            let lines = item.seconds.map { seconds in
                let segment = SavedSegment(id: UUID(), text: seconds == 0 ? "Before" : "I took it now",
                    speakerName: nil, speakerClusterID: nil, startTimestamp: start + seconds, isCommitted: true, isStarred: true)
                return StarredLine(sessionID: session, sessionStartedAt: start, segment: segment,
                    utcOffsetSeconds: 7200, timeZoneIdentifier: "Asia/Jerusalem", fromRecording: item.recording)
            }
            #expect(TranscriptHistoryStore.exportStarredText(lines) == item.expected)
        }
    }
}
