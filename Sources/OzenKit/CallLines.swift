import Foundation

/// The lines of one paragraph on the simple call screen. The words are
/// still being corrected while they are read, so a line that has moved up
/// stays as it is: a full stop that comes or goes changes nothing but
/// itself, and only a word that no longer has room in its line makes the
/// lines from there on wrap anew. The last line takes the new words.
///
/// The paragraph never gets shorter either. Lines a correction left over
/// stay free for the next words, so nothing moves down and up again.
/// Shared with Android (Tests/Fixtures/logic/call-words.json).
public struct CallLines: Equatable, Sendable {
    private struct Word: Equatable, Sendable {
        /// The word as it is compared: a comma or a capital changes nothing.
        let key: String
        let range: Range<String.Index>
    }

    public private(set) var text = ""
    public private(set) var lines: [String] = []
    private var words: [Word] = []
    /// Where each line begins.
    private var starts: [Int] = []

    public init() {}

    /// `fits` says whether some words have room in one line.
    public mutating func update(_ text: String, fits: (String) -> Bool) {
        guard text != self.text else { return }
        let new = Self.words(of: text, fits: fits), before = lines.count
        var kept = [0]
        if !starts.isEmpty {
            let origins = Self.origins(of: new, in: words)
            for start in starts.dropFirst() {
                let from = kept[kept.count - 1], next = (origins.lastIndex { $0.map { $0 < start } ?? false } ?? -1) + 1
                guard next > from, next < new.count, fits(Self.part(text, new[from..<next])) else { break }
                kept.append(next)
            }
        }
        (self.text, words) = (text, new)
        wrap(from: kept, fits: fits)
        lines = starts.indices.map { Self.part(text, words[starts[$0]..<($0 + 1 < starts.count ? starts[$0 + 1] : words.count)]) }
        lines += [String](repeating: "", count: max(0, before - lines.count))
    }

    /// Another paragraph begins under it, and takes one of its free lines.
    public mutating func finish() { if lines.last == "" { lines.removeLast() } }

    private mutating func wrap(from kept: [Int], fits: (String) -> Bool) {
        starts = words.isEmpty ? [] : kept
        guard var from = starts.last else { return }
        var end = from + 1
        while end < words.count {
            if !fits(Self.part(text, words[from...end])) {
                from = end
                starts.append(from)
            }
            end += 1
        }
    }

    private static func part(_ text: String, _ words: ArraySlice<Word>) -> String {
        guard let first = words.first, let last = words.last else { return "" }
        return String(text[first.range.lowerBound..<last.range.upperBound])
    }

    /// Only an ordinary space ends a word: a number and what it counts are
    /// held together by another one. Chinese and Japanese are written
    /// without spaces, and there every character can begin a line, but not a
    /// comma. A word that no line holds is cut.
    private static func words(of text: String, fits: (String) -> Bool) -> [Word] {
        var words: [Word] = []
        for run in text.split(whereSeparator: { $0 == " " || $0.isNewline }) {
            let first = words.count
            var from = run.startIndex
            func close(at end: String.Index) {
                if words.count > first, let last = words.popLast() {
                    while from < end, !(text[from].isLetter || text[from].isNumber) { from = text.index(after: from) }
                    words.append(Word(key: last.key, range: last.range.lowerBound..<from))
                }
                while from < end {
                    var cut = end
                    if !fits(String(text[from..<end])) {
                        cut = text.index(after: from)
                        while cut < end, fits(String(text[from...cut])) { cut = text.index(after: cut) }
                    }
                    words.append(Word(key: key(text[from..<cut]), range: from..<cut))
                    from = cut
                }
            }
            for index in run.indices where standsAlone(run[index]) {
                close(at: index)
                from = run.index(after: index)
                words.append(Word(key: String(run[index]), range: index..<from))
            }
            close(at: run.endIndex)
        }
        return words
    }

    private static func key(_ piece: Substring) -> String {
        let letters = piece.lowercased().filter { $0.isLetter || $0.isNumber }
        return letters.isEmpty ? String(piece) : letters
    }

    private static func standsAlone(_ character: Character) -> Bool {
        guard let value = character.unicodeScalars.first?.value else { return false }
        return (0x3040...0x30FF).contains(value) || (0x3400...0x4DBF).contains(value) || (0x4E00...0x9FFF).contains(value) || (0x20000...0x323AF).contains(value)
    }

    /// Where each word stood before the text was changed; nil for a new one.
    private static func origins(of new: [Word], in old: [Word]) -> [Int?] {
        let same = zip(new, old).prefix { $0.key == $1.key }.count
        if same == old.count || same == new.count { return new.indices.map { $0 < same ? $0 : nil } }
        var gone: Set<Int> = [], added: Set<Int> = []
        for change in new.map(\.key).difference(from: old.map(\.key)) {
            switch change {
            case .remove(let offset, _, _): gone.insert(offset)
            case .insert(let offset, _, _): added.insert(offset)
            }
        }
        var next = 0
        return new.indices.map { index in
            if added.contains(index) { return nil }
            while gone.contains(next) { next += 1 }
            defer { next += 1 }
            return next
        }
    }
}
