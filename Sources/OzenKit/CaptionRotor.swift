import Foundation

/// The lines a VoiceOver rotor jumps between on the caption screen. A live
/// list grows at the end, so going back to what the doctor said was one
/// swipe for every line since.
public enum CaptionRotor {
    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let label: String
    }

    public static func starredLines(_ segments: some Sequence<TranscriptSegment>, starred: Set<UUID>) -> [Entry] {
        segments.filter { starred.contains($0.id) }.map { Entry(id: $0.id, label: $0.text) }
    }

    /// The line each speaker's turn begins with, by the same rule that puts
    /// their name above it on screen.
    public static func speakerTurns(_ segments: some Sequence<TranscriptSegment>, name: (TranscriptSegment) -> String) -> [Entry] {
        var entries: [Entry] = []
        var previous: TranscriptSegment?
        for segment in segments {
            if CaptionLayout.showsSpeakerLabel(for: segment, after: previous, name: name) {
                entries.append(Entry(id: segment.id, label: "\(name(segment)): \(segment.text)"))
            }
            previous = segment
        }
        return entries
    }
}
