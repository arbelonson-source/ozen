import Foundation

extension HiddenVoice {
    private static let recentSeconds: TimeInterval = 20

    struct Readback: Sendable {
        let source: UUID
        let at: TimeInterval
    }

    // Only a measured reader repeating the last settled sentence can keep it recent.
    static func confirmedReadback(
        _ line: TranscriptSegment, of source: TranscriptSegment?, began: TimeInterval, now: TimeInterval, previous: Readback?
    ) -> Readback? {
        guard let source, source.isSettled, source.id != line.id else { return nil }
        let last = previous.flatMap { $0.source == source.id ? $0.at : nil } ?? source.lastUpdateTimestamp
        let start = began >= last ? began : now
        guard (0...recentSeconds).contains(start - last) else { return nil }
        let words = readbackWords(line.text)
        guard longEnoughToRepeat(words), words == readbackWords(source.text) else { return nil }
        return Readback(source: source.id, at: now)
    }

    static func isReadback(
        _ pending: TranscriptSegment, shown: [TranscriptSegment], now: TimeInterval, hasReaderEvidence: Bool = false
    ) -> Bool {
        matchesReadback(pending, shown: shown, now: now, allowingPrefix: false, hasReaderEvidence: hasReaderEvidence)
    }

    static func isPossiblePrefix(
        _ pending: TranscriptSegment, shown: [TranscriptSegment], now: TimeInterval, hasReaderEvidence: Bool = false
    ) -> Bool {
        matchesReadback(pending, shown: shown, now: now, allowingPrefix: true, hasReaderEvidence: hasReaderEvidence)
    }

    private static func matchesReadback(
        _ pending: TranscriptSegment, shown: [TranscriptSegment], now: TimeInterval, allowingPrefix: Bool, hasReaderEvidence: Bool
    ) -> Bool {
        guard !shown.isEmpty else { return false }
        let candidate = readbackWords(pending.text)
        guard let last = candidate.last, allowingPrefix || longEnoughToRepeat(candidate, hasReaderEvidence: hasReaderEvidence) else { return false }
        return shown.suffix(4).contains { line in
            let age = now - line.lastUpdateTimestamp
            guard line.isCommitted, line.id != pending.id, age >= 0, age <= recentSeconds else { return false }
            let words = readbackWords(line.text)
            guard allowingPrefix else { return words == candidate }
            guard words.count >= candidate.count, words.starts(with: candidate.dropLast()),
                  longEnoughToRepeat(words, hasReaderEvidence: hasReaderEvidence) else { return false }
            let whole = words[candidate.count - 1]
            return whole == last || (whole.starts(with: last) && whole.unicodeScalars.allSatisfy(isLetter))
        }
    }

    private static let enclosedAmount = try? NSRegularExpression(
        pattern: #"\(\p{Zs}*(\p{Sc}\p{Zs}*\p{Nd}+(?:[.,\u066B]\p{Nd}+)*)\p{Zs}*\)"#
    )

    private static func readbackWords(_ text: String) -> [Substring] {
        var plain = HebrewText.stripNiqqud(HebrewText.removingDirectionMarks(text))
        if plain.contains("("), let enclosedAmount {
            plain = enclosedAmount.stringByReplacingMatches(
                in: plain, range: NSRange(plain.startIndex..., in: plain), withTemplate: " -$1 "
            )
        }
        let scalars = Array(plain.lowercased().precomposedStringWithCanonicalMapping.unicodeScalars)
        let decimal: Set<Unicode.Scalar> = [".", ",", "\u{066B}"]
        func digit(_ index: Int) -> Bool {
            scalars.indices.contains(index) && scalars[index].properties.numericType == .decimal
        }
        func keep(_ index: Int, _ scalar: Unicode.Scalar) -> Bool {
            if !CharacterSet.punctuationCharacters.contains(scalar) { return true }
            if scalar == "%" || scalar == "\u{066A}" || scalar == "\u{2030}" { return true }
            if scalar == "*" || scalar == "#" { return digit(index - 1) || digit(index + 1) }
            if digit(index + 1), digit(index - 1) || decimal.contains(scalar) { return true }
            guard scalar == "-" else { return false }
            var next = index + 1
            while next < scalars.count, scalars[next].properties.isWhitespace { next += 1 }
            if next < scalars.count, scalars[next].properties.generalCategory == .currencySymbol {
                next += 1
                while next < scalars.count, scalars[next].properties.isWhitespace { next += 1 }
            }
            return digit(next) || (next < scalars.count && decimal.contains(scalars[next]) && digit(next + 1))
        }
        var normalized = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            normalized.append(keep(index, scalar) ? scalar : " ")
        }
        return String(normalized).split(whereSeparator: \.isWhitespace)
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }

    private static func longEnoughToRepeat(_ words: [Substring], hasReaderEvidence: Bool = false) -> Bool {
        if hasReaderEvidence, words.count == 1,
           words[0].unicodeScalars.allSatisfy({ $0.properties.generalCategory == .decimalNumber }) { return true }
        var letters = 0
        var han = 0
        var count = 0
        var distinct: Set<Substring> = []
        for word in words {
            var hasLetterOrDigit = false
            for scalar in word.unicodeScalars {
                if isLetter(scalar) {
                    if hasReaderEvidence { return true }
                    letters += 1
                    if HebrewText.containsHan(String(scalar)) { han += 1 }
                    hasLetterOrDigit = true
                } else if scalar.properties.generalCategory == .decimalNumber {
                    hasLetterOrDigit = true
                }
            }
            if hasLetterOrDigit {
                distinct.insert(word)
                count += 1
            }
            if han >= 12 || (letters >= 12 && count >= 4 && distinct.count >= 3) { return true }
        }
        return false
    }
}
