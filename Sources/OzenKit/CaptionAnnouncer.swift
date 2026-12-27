import Foundation

/// What VoiceOver reads out, or sends to a braille display, as captions
/// come in.
///
/// Someone whose eyesight is failing as well as their hearing can follow a
/// conversation through VoiceOver: speech into hearing aids, or a braille
/// display under the fingers. The lines on screen can be read by moving to
/// them, but a live conversation needs new words to arrive by themselves.
///
/// Only finished lines are announced, since a line that is still changing
/// would be read five times over. Each is announced once, several finished
/// together go out as one announcement, and the speaker's name leads a
/// line when the speaker changes, the way the screen shows it. A line
/// that only grew after it was read out reads just its new words.
public struct CaptionAnnouncer: Sendable, Equatable {
    /// What each line said when it was last announced (or skipped),
    /// without a cut-off mark.
    private var announced: [UUID: String] = [:]
    private var lastSpeaker: String?
    /// The line announced (or skipped) last, for the quiet before the next.
    private var lastLine: TranscriptSegment?
    /// Where the next look starts (`scanStart`): lines before it were
    /// finished and handled, and nothing corrects a line that far back.
    private var scannedCount = 0
    private var firstOpenIndex: Int?
    /// Finished lines this close to the end are looked at again, for a
    /// correction that comes after a line was read out.
    static let recheckedLines = 8

    public init() {}

    public struct Piece: Equatable, Sendable {
        public let text: String
        public let isCaption: Bool
        /// The language a caption piece was heard in; nil for the app's own words.
        public var languageCode: String? = nil
    }

    /// The text to announce for lines finished since the last call, or nil
    /// when there is nothing new. `speakerName` returns nil for lines whose
    /// speaker shouldn't be named; `isUncertain` says which lines carry the
    /// screen's question mark.
    public mutating func announcement(
        for segments: [TranscriptSegment],
        speakerName: (TranscriptSegment) -> String?,
        isUncertain: (TranscriptSegment) -> Bool = { _ in false }
    ) -> String? {
        announcementPieces(for: segments, speakerName: speakerName, isUncertain: isUncertain)?.map(\.text).joined()
    }

    public mutating func announcementPieces(
        for segments: [TranscriptSegment],
        speakerName: (TranscriptSegment) -> String?,
        isUncertain: (TranscriptSegment) -> Bool = { _ in false }
    ) -> [Piece]? {
        forgetLinesNoLongerShown(segments)
        var parts: [[Piece]] = []
        let start = scanStart(in: segments)
        noteScanned(segments, from: start)
        for segment in segments[start...] where segment.isCommitted {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            // A line read out once is read again only if its words changed
            // afterwards (a slow engine correcting one of the last lines),
            // not when a dropped connection only marked it cut off.
            let words = Self.words(of: text)
            let before = announced[segment.id]
            guard before != words else { continue }
            announced[segment.id] = words
            guard !text.isEmpty else { continue }
            let name = speakerName(segment)
            // A line that only grew since it was read out (a slow engine
            // adding the rest of the sentence) reads just the new words, as
            // on Android: the name only if the speaker is new, no second
            // warning, and not the whole line again each time it grows.
            if let tail = Self.grownTail(before: before, now: words) {
                if !tail.isEmpty {
                    var part: [Piece] = []
                    if let name, name != lastSpeaker { part.append(Piece(text: "\(name): ", isCaption: false)) }
                    part.append(Piece(text: tail, isCaption: true, languageCode: segment.languageCode))
                    parts.append(part)
                }
                lastSpeaker = name
                lastLine = segment
                continue
            }
            // After a quiet stretch the name comes again, as on screen.
            var part: [Piece] = []
            if isUncertain(segment) { part.append(Piece(text: tr("ייתכן שלא נשמעה נכון. ", "May not have been heard correctly. "), isCaption: false)) }
            if let name, name != lastSpeaker || CaptionLayout.startsAfterQuiet(segment, previous: lastLine) {
                part.append(Piece(text: "\(name): ", isCaption: false))
            }
            part.append(Piece(text: text, isCaption: true, languageCode: segment.languageCode))
            parts.append(part)
            lastSpeaker = name
            lastLine = segment
        }
        if parts.isEmpty { return nil }
        return Array(parts.joined(separator: [Piece(text: "\n", isCaption: false)]))
    }

    /// Treats every line already there as read, so turning VoiceOver (or
    /// the setting) on mid-conversation doesn't read out the whole backlog.
    public mutating func skipLinesSoFar(_ segments: [TranscriptSegment]) {
        forgetLinesNoLongerShown(segments)
        let start = scanStart(in: segments)
        noteScanned(segments, from: start)
        for segment in segments[start...] where segment.isCommitted {
            announced[segment.id] = Self.words(of: segment.text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// The words a line gained since it was read out, when it only grew:
    /// the same words, then a space and more. Nil when an earlier word
    /// changed, or the last one only got longer ("pill" to "pills").
    private static func grownTail(before: String?, now: String) -> String? {
        guard let before, !before.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let old = Array(before.utf16), new = Array(now.utf16)
        guard new.starts(with: old) else { return nil }
        if new.count > old.count, !(Unicode.Scalar(new[old.count])?.properties.isWhitespace ?? false) { return nil }
        return String(decoding: new[old.count...], as: UTF16.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func words(of text: String) -> String {
        guard text.hasSuffix(CaptionStabilizer.cutOffMark) else { return text }
        return String(text.dropLast(CaptionStabilizer.cutOffMark.count)).trimmingCharacters(in: .whitespaces)
    }

    /// Only the lines that can have changed are looked at: those since the
    /// last look, the few before them, and any line that was still being
    /// written then. Called for every finished line of an evening's
    /// captions, a pass over the whole transcript each time grew with it.
    private func scanStart(in segments: [TranscriptSegment]) -> Int {
        var start = max(0, min(scannedCount, segments.count) - Self.recheckedLines)
        if let firstOpenIndex { start = min(start, firstOpenIndex) }
        return min(start, segments.count)
    }

    private mutating func noteScanned(_ segments: [TranscriptSegment], from start: Int) {
        scannedCount = segments.count
        // A provisionally-committed line (CaptionStabilizer's stale-commit
        // safety net guessing the engine is done) can still reopen and
        // change later, possibly after this line has scrolled out of the
        // recent-lines window otherwise kept below — it must stay pinned
        // in range the same way a genuinely open line does, or its eventual
        // correction is never picked up again to announce.
        firstOpenIndex = segments[start...].firstIndex { !$0.isCommitted || $0.isProvisionalCommit }
    }

    private mutating func forgetLinesNoLongerShown(_ segments: [TranscriptSegment]) {
        if segments.isEmpty || segments.count < scannedCount {
            scannedCount = 0
            firstOpenIndex = nil
        }
        if segments.isEmpty {
            announced = [:]
            lastSpeaker = nil
            lastLine = nil
        } else if announced.count > segments.count {
            let shown = Set(segments.map(\.id))
            announced = announced.filter { shown.contains($0.key) }
        }
    }
}
