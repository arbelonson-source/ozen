import Foundation

/// Shapes a caption line's text for reading at large sizes.
///
/// One utterance can hold up to half a minute of someone talking, which at
/// 30 to 60 points is a wall of text where the eye loses its place. Breaking
/// it into short paragraphs at sentence ends gives the reader somewhere to
/// rest and find the newest words. Short lines are left alone, and nothing
/// is ever dropped or reordered: only a space after sentence-ending
/// punctuation can become a line break.
public enum CaptionLayout {
    /// Sentences are gathered until a paragraph would pass this length.
    public static let paragraphCharacters = 90

    /// The widest column of text on a tablet, in points; the Android app uses the same number of dp.
    public static let tabletMaxWidth: Double = 800

    public static func readableText(_ text: String, paragraphCharacters: Int = CaptionLayout.paragraphCharacters) -> String {
        let sentences = splitSentences(text)
        guard sentences.count > 1, text.count > paragraphCharacters else { return text }

        var paragraphs: [String] = []
        var current = ""
        for sentence in sentences {
            if current.isEmpty {
                current = sentence
            } else if current.count + 1 + sentence.count <= paragraphCharacters {
                current += " " + sentence
            } else {
                paragraphs.append(current)
                current = sentence
            }
        }
        if !current.isEmpty { paragraphs.append(current) }
        return paragraphs.joined(separator: "\n")
    }

    /// `readableText`, ready to draw: in a right-to-left language each
    /// paragraph with a right-to-left letter in it starts with an invisible
    /// right-to-left mark.
    ///
    /// A paragraph takes its reading direction from its first letter. "OK, az
    /// nitra'e machar" ("OK, see you tomorrow") starts with a Latin one, so it
    /// was laid out left to right, and read from the right it came out as "az
    /// nitra'e machar" followed by "OK": the words in the wrong order. Same for
    /// a line that opens with a name like "WhatsApp". The mark makes Hebrew the
    /// paragraph's direction whatever word comes first. For display only:
    /// copied and shared text gets only the number isolates (copiedText),
    /// and spoken text stays as recognized.
    public static func displayText(_ text: String, languageCode: String) -> String {
        directed(keepingNumbersTogether(readableText(text), languageCode: languageCode), languageCode: languageCode)
    }

    /// A phone number, a dose, or an amount and what it counts ("3
    /// pills") drawn on a line must not wrap in the middle: their spaces
    /// become no-break spaces, a phone number's hyphens non-breaking
    /// hyphens. A longer run of number words still wraps at its spaces:
    /// held as one, it would not fit a line at the largest text size.
    /// For display only; the digits are the same.
    static func keepingNumbersTogether(_ text: String, languageCode: String) -> String {
        var joined = Set<String.Index>()
        var hyphens = Set<String.Index>()
        for match in PhoneNumbers.matches(in: text) {
            for index in text[match.range].indices {
                if text[index] == " " { joined.insert(index) }
                if text[index] == "-" { hyphens.insert(index) }
            }
        }
        for range in codeRanges(text) {
            joined.formUnion(text[range].indices.filter { text[$0] == " " })
        }
        for range in NumberEmphasis.ranges(in: text, languageCode: languageCode) {
            let spaces = text[range].indices.filter { text[$0] == " " }
            if spaces.count == 1 { joined.formUnion(spaces) }
        }
        var result = ""
        for index in text.indices {
            result.append(joined.contains(index) ? noBreakSpace : hyphens.contains(index) ? nonBreakingHyphen : text[index])
        }
        let whole = NSRange(result.startIndex..., in: result)
        return doseSpace?.stringByReplacingMatches(in: result, range: whole, withTemplate: String(noBreakSpace)) ?? result
    }

    private static let noBreakSpace: Character = "\u{00A0}"
    private static let nonBreakingHyphen: Character = "\u{2011}"

    private static let doseSpace = try? NSRegularExpression(
        pattern: #"(?<=\d) (?=(?:מיליגרם|מיליליטר|מ״ג|מ״ל|גרם|ליטר|mg|ml)(?![\p{L}]))"#
    )

    /// The marks alone, without breaking the text into paragraphs: for a
    /// one- or two-line preview.
    public static func directed(_ text: String, languageCode: String) -> String {
        guard isRightToLeft(languageCode: languageCode) else { return text }
        return isolatingNumbers(text)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { paragraph in
                // English said to her has no Hebrew to read from the right:
                // forced right to left, "how did you sleep?" was drawn
                // "?how did you sleep", its question mark at the start.
                hasOnlyLeftToRightLetters(paragraph)
                    ? String(paragraph)
                    : rightToLeftMark + anchorTrailingPunctuation(String(paragraph))
            }
            .joined(separator: "\n")
    }

    /// Whether `text` has letters and none of them is a right-to-left one.
    /// A line of only digits and punctuation has none, and stays right to
    /// left like the Hebrew around it.
    static func hasOnlyLeftToRightLetters<S: StringProtocol>(_ text: S) -> Bool {
        var hasLetter = false
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            if isRightToLeftLetter(scalar) { return false }
            hasLetter = true
        }
        return hasLetter
    }

    static let rightToLeftMark = "\u{200F}"

    /// A line copied to paste into a chat: the words as recognized, with
    /// its phone numbers, grouped codes and star codes isolated, as in a shared
    /// conversation, so a Hebrew chat doesn't turn "050 123 4567" around.
    public static func copiedText(_ text: String) -> String {
        marked(isolatingNumbers(text))
    }

    /// `text` with a right-to-left mark in front when it opens with a
    /// left-to-right letter but holds a right-to-left one ("OK, see you
    /// tomorrow" in Hebrew). Text with no right-to-left letter is left as
    /// it is: a mark would turn an English line around.
    static func marked(_ text: String) -> String {
        guard opensLeftToRight(text), text.unicodeScalars.contains(where: { $0.properties.isAlphabetic && isRightToLeftLetter($0) }) else { return text }
        return rightToLeftMark + text
    }

    /// A number is read left to right inside Hebrew too, but the spaces,
    /// "*" and "+" in "050 123 4567", "*2700" or "+972-3-1234567" have no
    /// direction of their own, and a right-to-left line drew them "4567
    /// 123 050", "2700*" and "972-3-1234567+" (checked with fribidi).
    /// Each phone number, grouped code and star code is kept whole, left to right, in an
    /// isolate: invisible, and the digits and what they dial are the same.
    static func isolatingNumbers(_ text: String) -> String {
        let whole = NSRange(text.startIndex..., in: text)
        let stars = (starCode?.matches(in: text, range: whole) ?? []).compactMap { Range($0.range, in: text) }
        let ranges = (PhoneNumbers.matches(in: text).map(\.range) + stars + codeRanges(text)).sorted { $0.lowerBound < $1.lowerBound }
        guard !ranges.isEmpty else { return text }
        var result = ""
        var rest = text.startIndex
        for range in ranges where range.lowerBound >= rest {
            result += text[rest..<range.lowerBound] + "\u{2066}" + text[range] + "\u{2069}"
            rest = range.upperBound
        }
        return result + text[rest...]
    }

    private static let groupedCode = try? NSRegularExpression(
        pattern: #"(?<![\p{L}\d])(?:\u05D4?\u05E7\u05D5\u05D3|(?:\u0627\u0644)?\u0631\u0645\u0632|(?i:code|pin)):?\p{Zs}+(\d{2}(?:\p{Zs}+\d{2}){1,3})(?![\p{L}\d]|[\p{Zs}.,/-]+\d)"#
    )

    private static func codeRanges(_ text: String) -> [Range<String.Index>] {
        let whole = NSRange(text.startIndex..., in: text)
        return (groupedCode?.matches(in: text, range: whole) ?? []).compactMap { Range($0.range(at: 1), in: text) }
    }

    private static let starCode = try? NSRegularExpression(pattern: #"(?<![\d*])\*\d{2,6}(?!\d)"#)

    /// Neutral punctuation ending a right-to-left paragraph (UAX #9) takes
    /// its direction from the run before it. After a Latin word or a
    /// digit ("WhatsApp.", "Acamol!") that resolves left to right, so the
    /// mark visually jumps to the wrong side of those characters instead
    /// of staying at the line's true end. A trailing mark, flanking the
    /// punctuation with right-to-left context on both sides, anchors it
    /// where it belongs.
    private static func anchorTrailingPunctuation(_ line: String) -> String {
        let neutralEnders: Set<Character> = [".", "!", "?", ")", ":"]
        guard let last = line.last, neutralEnders.contains(last) else { return line }
        var beforeMarks = line.endIndex
        while beforeMarks > line.startIndex, neutralEnders.contains(line[line.index(before: beforeMarks)]) {
            beforeMarks = line.index(before: beforeMarks)
        }
        guard beforeMarks > line.startIndex else { return line }
        let character = line[line.index(before: beforeMarks)]
        guard character.isLetter || character.isNumber,
              let scalar = character.unicodeScalars.first, !isRightToLeftLetter(scalar)
        else { return line }
        return line + rightToLeftMark
    }

    /// Whether `text` would be laid out left to right on its own: its first
    /// letter (skipping digits, spaces and punctuation, which have no
    /// direction of their own) isn't a right-to-left one.
    static func opensLeftToRight(_ text: String) -> Bool {
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            return !isRightToLeftLetter(scalar)
        }
        return false
    }

    static func isRightToLeftLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF: return true
        default: return false
        }
    }

    /// Whether a caption line reads from the right: one with a
    /// right-to-left letter does, one with only left-to-right letters
    /// doesn't, and one with no letters at all (a time, a number) follows
    /// the spoken language.
    public static func readsRightToLeft(_ text: String, languageCode: String) -> Bool {
        if text.unicodeScalars.contains(where: isRightToLeftLetter) { return true }
        if hasOnlyLeftToRightLetters(text) { return false }
        return isRightToLeft(languageCode: languageCode)
    }

    static func isRightToLeft(languageCode: String) -> Bool {
        let base = languageCode.split(separator: "-").first.map { String($0).lowercased() } ?? ""
        return ["he", "iw", "yi", "ar", "fa", "ur"].contains(base)
    }

    /// Splits after ".", "?", "!" or "…" (and any closing quote or bracket
    /// right after it) when whitespace follows. "3.5" and "d\"r" ("doctor",
    /// using a gershayim instead of a period) never split, because no space
    /// follows the dot or the gershayim.
    static func splitSentences(_ text: String) -> [String] {
        let enders: Set<Character> = [".", "?", "!", "…"]
        let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "״", "׳"]
        var sentences: [String] = []
        var current = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            current.append(character)
            var next = text.index(after: index)
            if enders.contains(character) {
                while next < text.endIndex, enders.contains(text[next]) || closers.contains(text[next]) {
                    current.append(text[next])
                    next = text.index(after: next)
                }
                if next < text.endIndex, text[next].isWhitespace {
                    let trimmed = current.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty { sentences.append(trimmed) }
                    current = ""
                    while next < text.endIndex, text[next].isWhitespace {
                        next = text.index(after: next)
                    }
                }
            }
            index = next
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { sentences.append(tail) }
        return sentences
    }
}

extension CaptionLayout {
    /// How many of the newest lines the caption screen draws. A phone left
    /// listening on the nightstand for days collects thousands, and every
    /// word arriving made the screen go over all of them again. Nobody
    /// scrolls back through hundreds of lines on the live screen; older
    /// ones are in the saved conversations.
    public static let onScreenLineLimit = 300

    /// Up to this many lines the caption screen builds every line at once.
    /// A lazy list left the last lines unbuilt after the jump to the end
    /// when each line ran taller than the screen (largest text on an
    /// iPhone SE with a warning up): a blank screen between the warning
    /// and the bar.
    public static let wholeTranscriptLineLimit = 40

    public static func drawsEveryLineAtOnce(lineCount: Int) -> Bool {
        lineCount <= wholeTranscriptLineLimit
    }

    /// Whether the content offset moved up between two observations. Any step counts,
    /// however small: slow scrolling arrives as many tiny steps, and
    /// dropping each one below a tolerance lost the whole scroll.
    public static func movedUp(oldOffset: Double, newOffset: Double) -> Bool {
        newOffset < oldOffset
    }

    /// Whether any part of something at `top`...`bottom`, in the scroll
    /// view's own coordinates, is inside the view. Before the view is
    /// measured nothing is.
    public static func isOnScreen(top: Double, bottom: Double, viewportHeight: Double) -> Bool {
        viewportHeight > 0 && bottom > 0 && top < viewportHeight
    }

    /// Where the lines drawn on the caption screen start.
    public static func firstOnScreenIndex(lineCount: Int) -> Int {
        max(0, lineCount - onScreenLineLimit)
    }

    /// Where the drawn lines start while she reads back, `held` being
    /// where they started when she scrolled up (nil at the newest line).
    /// Each new line used to take the top one away, and what she was
    /// reading moved up a row with every line said. Held, nothing above
    /// her moves; once twice the limit are drawn, the oldest go again.
    public static func firstOnScreenIndex(lineCount: Int, heldAt held: Int?) -> Int {
        let usual = firstOnScreenIndex(lineCount: lineCount)
        guard let held else { return usual }
        return max(min(held, usual), lineCount - 2 * onScreenLineLimit)
    }

    /// Whether VoiceOver moving onto a line means she is reading back: any
    /// line but the newest. VoiceOver and Switch Control scroll for her, and
    /// only a finger's scroll used to stop the captions following, so the
    /// next word pulled the screen back down, away from the line she wanted
    /// to act on, and the lazy list could drop it from under the cursor.
    public static func readsBack(focusedLineID: UUID?, newestLineID: UUID?) -> Bool {
        guard let focusedLineID else { return false }
        return focusedLineID != newestLineID
    }

    /// A new caption can leave VoiceOver on the line that was newest when
    /// focus arrived. Only moving focus again changes what the reader chose.
    public struct ReadingFocus: Sendable {
        private var focusedAtEnd: UUID?

        public init() {}

        public mutating func moved(to lineID: UUID?, newestLineID: UUID?) {
            focusedAtEnd = lineID == newestLineID ? lineID : nil
        }

        public func followsGrowth(pinned: Bool, readerScrolled: Bool, focusedLineID: UUID?, newestLineID: UUID) -> Bool {
            guard pinned, !readerScrolled else { return false }
            return focusedLineID == focusedAtEnd || !CaptionLayout.readsBack(focusedLineID: focusedLineID, newestLineID: newestLineID)
        }
    }
}

extension CaptionLayout {
    /// Whether a line shows its speaker's name above it.
    ///
    /// Like a chat, the name appears when the speaker changes, not on every
    /// line: a run of lines by one person reads as one block and leaves more of
    /// the screen for words. A line with no identified speaker shows no label
    /// at all rather than "dover lo yadu'a" ("unknown speaker") on every row.
    public static func showsSpeakerLabel(for segment: TranscriptSegment, after previous: TranscriptSegment?) -> Bool {
        guard let cluster = segment.speakerClusterID else { return false }
        // After a quiet stretch the time is drawn between the lines, and
        // the name heads the new run again.
        return previous?.speakerClusterID != cluster || startsAfterQuiet(segment, previous: previous)
    }

    /// The same, with `name` giving the name each line shows. Someone
    /// recorded several times has one voice per recording, and her lines
    /// move between them: compared by voice, her name headed almost every
    /// line.
    public static func showsSpeakerLabel(for segment: TranscriptSegment, after previous: TranscriptSegment?, name: (TranscriptSegment) -> String) -> Bool {
        guard showsSpeakerLabel(for: segment, after: previous) else { return false }
        guard let previous, previous.speakerClusterID != nil, !startsAfterQuiet(segment, previous: previous) else { return true }
        return name(previous) != name(segment)
    }

    /// A quiet stretch this long between two lines puts the later line's
    /// clock time between them, so a sentence from half an hour ago isn't
    /// read as the one before the words just said.
    public static let quietGapSeconds: TimeInterval = 5 * 60

    /// Whether `segment` began `quietGapSeconds` or more after `previous`
    /// last changed.
    public static func startsAfterQuiet(_ segment: TranscriptSegment, previous: TranscriptSegment?) -> Bool {
        guard let previous else { return false }
        return segment.startTimestamp - previous.lastUpdateTimestamp >= quietGapSeconds
    }
}

extension CaptionLayout {
    /// The same rule for a saved conversation, where each line carries the
    /// name it had when it was saved. An unknown-speaker name counts as no
    /// name, so it isn't repeated down the page.
    public static func showsSpeakerLabel(for segment: SavedSegment, after previous: SavedSegment?) -> Bool {
        guard let name = labelName(segment) else { return false }
        return previous.flatMap(labelName) != name || startsAfterQuiet(for: segment, previous: previous)
    }

    /// The saved-history version of `startsAfterQuiet(_:previous:)`: a
    /// `SavedSegment` only ever kept its start time, not the live segment's
    /// last-update time, so the gap is measured between the two start times.
    public static func startsAfterQuiet(for segment: SavedSegment, previous: SavedSegment?) -> Bool {
        guard let previous else { return false }
        return segment.startTimestamp - previous.startTimestamp >= quietGapSeconds
    }

    private static func labelName(_ segment: SavedSegment) -> String? {
        guard let name = segment.speakerName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty,
              !TranscriptSessionSummary.isUnknownSpeakerLabel(name)
        else { return nil }
        return name
    }
}

extension CaptionLayout {
    /// The lines of a saved conversation that carry a clock time: the first
    /// one, then the first line at least `interval` after the last time
    /// shown. Enough to answer "when did the doctor say that" without a
    /// timestamp cluttering every line.
    public static func timeMarkedLineIDs(in segments: [SavedSegment], interval: TimeInterval = 300) -> Set<UUID> {
        var marked = Set<UUID>()
        var lastShown: TimeInterval?
        for segment in segments {
            if let last = lastShown, segment.startTimestamp - last < interval { continue }
            marked.insert(segment.id)
            lastShown = segment.startTimestamp
        }
        return marked
    }
}
