import Foundation

public enum CaptionRotor {
    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let label: String
    }

    public static func starredLines(_ segments: some Sequence<TranscriptSegment>, starred: Set<UUID>) -> [Entry] {
        segments.filter { starred.contains($0.id) }.map { Entry(id: $0.id, label: $0.text) }
    }

    public static func speakerTurns(_ segments: some Sequence<TranscriptSegment>, after preceding: TranscriptSegment? = nil, name: (TranscriptSegment) -> String) -> [Entry] {
        var entries: [Entry] = []
        var previous = preceding
        for segment in segments {
            if CaptionLayout.showsSpeakerLabel(for: segment, after: previous, name: name) {
                entries.append(Entry(id: segment.id, label: "\(name(segment)): \(segment.text)"))
            }
            previous = segment
        }
        return entries
    }
}
