import Foundation

public struct HistoryDetailIndex: Sendable {
    private struct Voice: Hashable {
        let clusterID: Int?
        let name: String?
    }

    private let segments: [SavedSegment]
    private let positions: [UUID: Int]
    private let isSearch: Bool
    private var highlighted: Set<UUID>
    public let slots: SpeakerColorSlots
    public private(set) var matches: [UUID]
    public private(set) var numberLines: [SavedSegment] = []
    public private(set) var moreNumberLines = 0

    public init(segments: [SavedSegment] = [], matches: [UUID] = [], isSearch: Bool = false) {
        self.segments = segments
        self.matches = matches
        self.isSearch = isSearch
        highlighted = isSearch ? Set(matches) : []
        var indices: [UUID: Int] = [:]
        indices.reserveCapacity(segments.count)
        var seen = Set<Voice>()
        var voices: [SpeakerColorSlots.Speaker] = []
        for (index, segment) in segments.enumerated() {
            indices[segment.id] = index
            let voice = Voice(clusterID: segment.speakerClusterID, name: segment.speakerName)
            if seen.insert(voice).inserted, let speaker = SpeakerColorSlots.speaker(clusterID: voice.clusterID, name: voice.name) {
                voices.append(speaker)
            }
        }
        positions = indices
        slots = SpeakerColorSlots(voices)
    }

    public func updating(matches: [UUID], numberLineIDs: [UUID]) -> Self {
        var result = self
        result.matches = matches
        if isSearch {
            result.highlighted = Set(matches)
        } else {
            result.numberLines = numberLineIDs.prefix(12).compactMap { id in
                positions[id].map { segments[$0] }
            }
            result.moreNumberLines = numberLineIDs.count - result.numberLines.count
        }
        return result
    }

    public func previous(before id: UUID) -> SavedSegment? {
        guard let index = positions[id], index > 0 else { return nil }
        return segments[index - 1]
    }

    public func isMatch(_ id: UUID) -> Bool {
        highlighted.contains(id)
    }

    public func destination(from current: Int?, backwards: Bool) -> Int? {
        guard !matches.isEmpty else { return nil }
        guard let current, matches.indices.contains(current) else { return backwards ? matches.count - 1 : 0 }
        if backwards { return current == 0 ? matches.count - 1 : current - 1 }
        return (current + 1) % matches.count
    }
}
