import Foundation

public enum HistorySubtitles {
    private static let longestCueSeconds = 7.0
    private static let lastCueSeconds = 3.0

    public static func lines(of record: TranscriptSessionRecord) -> [TranscribedLine] {
        let spoken = record.segments.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var starts: [Double] = []
        for segment in spoken {
            let previous = starts.last ?? 0
            let timed = segment.startTimestamp.isFinite && segment.startTimestamp > 0
            starts.append(timed ? max(segment.startTimestamp - record.startedAt, previous) : previous)
        }
        return spoken.indices.map { index in
            let start = starts[index]
            let recorded = spoken[index].recordingEndSeconds.flatMap { record.fromRecording && $0 > start ? $0 : nil }
            let next = index + 1 < starts.count ? starts[index + 1] : lastEnd(record, after: start, recorded: recorded)
            let end = min(max(next, start), recorded ?? (start + longestCueSeconds))
            return TranscribedLine(startSeconds: start, endSeconds: end, text: spoken[index].text, speaker: speaker(spoken[index]))
        }
    }

    public static func srt(_ record: TranscriptSessionRecord, languageCode: String) -> String {
        TranscriptFormats.srt(lines(of: record), languageCode: record.languageCode(orCurrent: languageCode))
    }

    private static func lastEnd(_ record: TranscriptSessionRecord, after start: Double, recorded: Double?) -> Double {
        guard let endedAt = record.endedAt, endedAt.isFinite, endedAt - record.startedAt > start else { return recorded ?? (start + lastCueSeconds) }
        return endedAt - record.startedAt
    }

    private static func speaker(_ segment: SavedSegment) -> String? {
        guard let name = segment.speakerName, !name.isEmpty, !TranscriptSessionSummary.isUnknownSpeakerLabel(name) else { return nil }
        return name
    }
}
