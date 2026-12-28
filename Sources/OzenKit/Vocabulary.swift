import Foundation

/// Names and words the recognizers should expect. Family members' names
/// are the single biggest source of wrong captions in a home — "Avi"
/// becomes "aval" ("but"), "Ruti" becomes "Rotem" — and every engine
/// accepts hints: Apple's recognizer via `contextualStrings`, Whisper via
/// a text prompt the decoder is conditioned on before it hears any audio,
/// the home computer and each cloud service in its own way.
public enum VocabularyHints {
    public static let maximumTerms = 200
    public static let maximumTermLength = 40

    /// Trims, drops empties and duplicates (ignoring case and niqqud),
    /// clips over-long entries and caps the list, keeping first-seen order
    /// so the user's most important names stay at the front — the Whisper
    /// prompt has a token budget and is cut from the end.
    public static func normalized(_ terms: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in terms {
            let trimmed = cleaned(raw)
            guard !trimmed.isEmpty else { continue }
            let clipped = String(trimmed.prefix(maximumTermLength))
            let key = dedupKey(clipped)
            guard !key.isEmpty, !seen.contains(key) else { continue }
            seen.insert(key)
            result.append(clipped)
            if result.count == maximumTerms { break }
        }
        return result
    }

    /// The entry already on the list that `term` would duplicate, compared
    /// the way `normalized` compares, so the screen can say so instead of
    /// clearing the field as if the word had been added.
    public static func listedEntry(matching term: String, in terms: [String]) -> String? {
        let key = dedupKey(String(cleaned(term).prefix(maximumTermLength)))
        guard !key.isEmpty else { return nil }
        return terms.first { dedupKey($0) == key }
    }

    /// A comma or semicolon typed after a name, as in a written list, is
    /// the list's and not the name's: kept, the prompt read "Avi,, Ruti.".
    /// Whisper's control text ("<|endoftext|>") pasted into an entry would
    /// reach the home computer's prompt as a real control token.
    static func cleaned(_ term: String) -> String {
        WhisperResultFilter.stripSpecialTokens(term)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ",;\u{060C}")))
    }

    /// Case and niqqud don't make a different word, but a geresh does:
    /// צ׳יפס isn't ציפס, and stripping it as punctuation made the second
    /// impossible to add once the first was listed. A typed apostrophe or
    /// quote counts as the same mark, curled by Smart Punctuation or not.
    static func dedupKey(_ term: String) -> String {
        let marked = term
            .replacingOccurrences(of: "\u{05F3}", with: "\u{02B9}")
            .replacingOccurrences(of: "'", with: "\u{02B9}")
            .replacingOccurrences(of: "\u{2018}", with: "\u{02B9}")
            .replacingOccurrences(of: "\u{2019}", with: "\u{02B9}")
            .replacingOccurrences(of: "\u{05F4}", with: "\u{02BA}")
            .replacingOccurrences(of: "\"", with: "\u{02BA}")
            .replacingOccurrences(of: "\u{201C}", with: "\u{02BA}")
            .replacingOccurrences(of: "\u{201D}", with: "\u{02BA}")
        return HebrewText.normalizeKeepingAccents(marked).lowercased()
    }

    /// The terms to actually prime a recognizer with: the person's own
    /// vocabulary list, plus every currently enabled keyword alert's phrase
    /// that isn't on it already. A word saved only as an alert ("Grandma",
    /// "Ambulance") is at least as important to get right as one saved to
    /// the plain vocabulary list — missing it there is exactly the caption
    /// the alert exists to catch — so it should not need to be typed twice
    /// to help the recognizer spell it right. Alerts are appended after the
    /// vocabulary so a name the reader chose to list on purpose keeps
    /// priority if the combined list is over `maximumTerms`.
    public static func combining(vocabulary: [String], keywordAlerts: [KeywordAlert]) -> [String] {
        let alertPhrases = keywordAlerts.filter(\.isEnabled).map(\.phrase)
        return normalized(vocabulary + alertPhrases)
    }

    /// The text Whisper is primed with. A plain comma-separated list is
    /// what the model was trained to treat as "previous context": it
    /// biases spelling towards these forms without the model trying to
    /// transcribe the prompt itself.
    public static func whisperPrompt(_ terms: [String]) -> String {
        let cleaned = normalized(terms)
        guard !cleaned.isEmpty else { return "" }
        return cleaned.joined(separator: ", ") + "."
    }

    /// `whisperPrompt` with only the names from the top of the list whose
    /// prompt, as encoded with its leading space, fits `budget` tokens.
    /// Cut by tokens instead, a long list ended in half a name, in front of
    /// every line: with 21 Hebrew names, the first three letters of
    /// "Savta". The home computer cuts the same way (`front_terms`).
    public static func whisperPrompt(_ terms: [String], fittingIn budget: Int, tokens: (String) -> Int) -> String {
        var kept: [String] = []
        for term in normalized(terms) {
            guard tokens(" " + (kept + [term]).joined(separator: ", ") + ".") <= budget else { break }
            kept.append(term)
        }
        return kept.isEmpty ? "" : kept.joined(separator: ", ") + "."
    }
}

/// Whisper conditioned on a prompt sometimes "hears" the prompt itself in
/// a quiet window: the names list comes back as a caption ("Avi, Ruti,
/// Dani."), sometimes twice over. Real speech almost never lists several
/// of those names in exactly the order they were typed in, so a caption
/// made only of a run of consecutive list entries, or of several such runs
/// back to back, is treated as an echo. The list named from another name
/// onwards ("Dani, Avi, Ruti") is not: no run in it is long enough.
///
/// One name on its own is never an echo. Someone calling "Avi!" across
/// the room is exactly the caption the list exists to get right. A list
/// of one entry still comes back on silence, though, and that one entry
/// is usually an alert word, so `isWholePrompt` lets the filter drop it
/// when nothing else says it was really heard.
public struct PromptEchoDetector: Sendable, Equatable {
    /// Each term as normalized words, in list order.
    private let terms: [[String]]
    private let vocabularyWords: Set<String>

    public init(terms: [String]) {
        self.terms = VocabularyHints.normalized(terms)
            .map { HebrewText.words($0) }
            .filter { !$0.isEmpty }
        vocabularyWords = Set(self.terms.flatMap { $0 })
    }

    public var isEmpty: Bool { terms.isEmpty }

    /// How many consecutive list entries a caption must consist of to count
    /// as an echo: three, or the whole list when it's shorter than that.
    var minimumRun: Int { min(3, terms.count) }

    public func isEcho(_ text: String) -> Bool { entriesReadBack(text) != nil }

    /// How many list entries `text` names when it could be the prompt read
    /// back, nil when it can't be. "Dana, help!" is one of these too, for
    /// the list "Dana, help", so the filter looks at how sure the model was
    /// and how much voice there was before it drops the line
    /// (`WhisperResultFilter.isReadBack`).
    func entriesReadBack(_ text: String) -> Int? {
        guard terms.count >= 2 else { return nil }
        let words = HebrewText.words(text)
        guard !words.isEmpty, words.allSatisfy(vocabularyWords.contains) else { return nil }

        // The fewest entries with which a chain of runs, each an echo on
        // its own, can reach a word position from the start of the caption.
        var entries: [Int: Int] = [0: 0]
        for position in words.indices {
            guard let before = entries[position] else { continue }
            for (end, count) in runEnds(in: words, from: position) {
                entries[end] = min(entries[end] ?? .max, before + count)
            }
        }
        return entries[words.count]
    }

    /// Whether `text` is most likely the prompt read back when nothing says
    /// how sure the model was or how much voice it heard (a cloud service,
    /// or an engine that doesn't count it). Only three entries or more in a
    /// row, with the prompt's own marks: "Dana, help" may be somebody
    /// calling, and the prompt has no "!" or "?" to read back.
    func isLikelyReadBack(_ text: String) -> Bool {
        guard let entries = entriesReadBack(text) else { return false }
        return entries >= 3 && !Self.isCalledOut(text)
    }

    /// The prompt is names, commas and one full stop, and comes back that way.
    static func isCalledOut(_ text: String) -> Bool { text.contains(where: callingMarks.contains) }

    static let callingMarks: Set<Character> = ["!", "?", "\u{061F}", "\u{FF01}", "\u{FF1F}", "\u{00A1}", "\u{00BF}"]

    /// Whether `text` is the whole prompt of a one-entry list, the way it
    /// comes back on silence ("Savta." for the list "Savta"). Never an echo
    /// by itself (see above): the filter drops it only when the model was
    /// unsure of it or heard too little voice under it, as it does a lone
    /// "thank you".
    public func isWholePrompt(_ text: String) -> Bool {
        terms.count == 1 && HebrewText.words(text) == terms[0]
    }

    /// Where a run of at least `minimumRun` consecutive list entries that
    /// starts at word `position` can end, and how many entries it names.
    private func runEnds(in words: [String], from position: Int) -> [Int: Int] {
        var ends: [Int: Int] = [:]
        for start in terms.indices {
            var end = position
            var index = start
            // Two entries sharing a word (a name, and the same name with a
            // title) is exactly what naming or disambiguating two people
            // sounds like, not a list read back — a word already claimed by
            // an earlier entry in this run can't count toward a later one.
            var claimedWords = Set<String>()
            while index < terms.count, end < words.count {
                let term = terms[index]
                guard end + term.count <= words.count,
                      Array(words[end..<(end + term.count)]) == term,
                      term.allSatisfy({ !claimedWords.contains($0) })
                else { break }
                claimedWords.formUnion(term)
                end += term.count
                index += 1
                if index - start >= minimumRun {
                    ends[end] = min(ends[end] ?? .max, index - start)
                }
            }
        }
        return ends
    }
}
