import Foundation

/// How a call's words flow on the simple call screen: like captions on TV,
/// in one size for the whole call, by whole lines, and without a break where
/// only the engine began a new row. The numbers and cases are shared with
/// Android (Tests/Fixtures/logic/call-words.json).
public enum CallWords {
    /// At least so many lines have room, so that a word stays long enough to
    /// be read. Fewer and larger ones for a person whose captions are drawn
    /// larger than `largeCaptions`, and with the phone sideways.
    public static let wholeLines = 9
    public static let wholeLinesLarge = 7
    public static let wholeLinesSideways = 5
    public static let largeCaptions = 45.0
    /// Smaller than this it isn't a screen of very large words any more, and
    /// on the smallest screens fewer lines have to do.
    public static let smallest = 30.0
    /// Between two paragraphs, in lines.
    public static let paragraphGap = 0.5
    public static let pauseSeconds = 1.5
    public static let spokenWordsPerSecond = 2.5
    /// After a finger pulled earlier words back.
    public static let returnsAfterSeconds = 5.0

    /// The one size of a call: the screen's largest, or smaller so that
    /// enough whole lines fit. It follows only from the room and from the
    /// person's own setting, never from the words.
    public static func size(largest: Double, room: Double, sideways: Bool, large: Bool, lineHeight: (Double) -> Double) -> Double {
        let lines = Double(sideways ? wholeLinesSideways : large ? wholeLinesLarge : wholeLines)
        var size = largest
        while size > smallest, lineHeight(size) * lines > room { size = max(smallest, size - 1) }
        return size
    }

    /// How many whole lines fit, counted from the newest one up. The
    /// paragraphs' numbers of lines, the oldest first.
    public static func linesShown(in room: Double, lineHeight: Double, paragraphs: [Int]) -> Int {
        shown(in: room, lineHeight: lineHeight, paragraphs: paragraphs).lines
    }

    /// The same, and the height those lines and the spaces between them take.
    public static func shown(in room: Double, lineHeight: Double, paragraphs: [Int]) -> (lines: Int, height: Double) {
        var shown = 0, height = 0.0
        for (above, lines) in paragraphs.reversed().enumerated() {
            let from = height + (above > 0 ? lineHeight * paragraphGap : 0)
            let fit = min(lines, max(0, Int((room + 0.5 - from) / lineHeight)))
            guard fit > 0 else { break }
            shown += fit
            height = from + Double(fit) * lineHeight
            guard fit == lines else { break }
        }
        return (shown, height)
    }
}

/// Puts the engine's rows together into paragraphs. A row that follows
/// without a pause goes on where the last one ended, so no word stands alone
/// because of a cut that nobody heard. What was decided when a row came
/// stays: the words never move because its times were corrected.
public struct CallParagraphs: Sendable {
    public struct Row: Equatable, Sendable {
        public let id: UUID
        public let text: String
        /// When its first and its latest words came.
        public let start: TimeInterval
        public let last: TimeInterval

        public init(id: UUID, text: String, start: TimeInterval, last: TimeInterval) {
            self.id = id
            self.text = text
            self.start = start
            self.last = last
        }
    }

    public struct Paragraph: Identifiable, Equatable, Sendable {
        /// Its first row's.
        public let id: UUID
        public let text: String
    }

    private var beginsParagraph: [UUID: Bool] = [:]

    public init() {}

    public mutating func join(_ rows: [Row]) -> [Paragraph] {
        var paragraphs: [Paragraph] = []
        var before: Row?
        for row in rows {
            let text = row.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let begins = before.map { before in beginsParagraph[row.id] ?? Self.isAfterAPause(row, before) } ?? true
            if before != nil { beginsParagraph[row.id] = begins }
            before = row
            if !begins, let last = paragraphs.popLast() {
                paragraphs.append(Paragraph(id: last.id, text: last.text + Self.space(between: last.text, and: text) + text))
            } else {
                paragraphs.append(Paragraph(id: row.id, text: text))
            }
        }
        return paragraphs
    }

    /// A row shows up only once some of it was said. An engine that gives
    /// whole sentences shows it when all of it was: that time was no silence.
    static func isAfterAPause(_ row: Row, _ before: Row) -> Bool {
        let words = ConversationStats.wordCount(row.text)
        let said = row.start == row.last ? words : min(words, 2)
        return row.start - before.last - Double(said) / CallWords.spokenWordsPerSecond >= CallWords.pauseSeconds
    }

    /// Chinese and Japanese are written without spaces.
    private static func space(between first: String, and second: String) -> String {
        guard let end = first.last, let start = second.first else { return "" }
        return isWrittenWithoutSpaces(end) && isWrittenWithoutSpaces(start) ? "" : " "
    }

    private static func isWrittenWithoutSpaces(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        return (0x3000...0x30FF).contains(value) || (0x3400...0x4DBF).contains(value) || (0x4E00...0x9FFF).contains(value)
            || (0xFF00...0xFFEF).contains(value) || (0x20000...0x323AF).contains(value)
    }
}
