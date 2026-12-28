import Foundation

/// Where the numbers are in a caption line: the time of the appointment,
/// how many pills, a phone number, a price.
///
/// Missing a word of small talk costs little; missing the "3" in "three
/// times a day" is what she would have to ask about again, and what she
/// most needs to have right afterwards. So numbers stand out on screen:
/// written with digits ("10:30", "050-1234567", "20%") or in words, with
/// Hebrew's attached prefixes ("u-veshesh" — "and at six", "lishlosha" —
/// "to three").
public enum NumberEmphasis {
    /// The stretches of `text` that are numbers, in order. Each covers a
    /// whole word (with its prefix), or for digits, from the first digit
    /// to the last, with a percent sign right after; and the unit that
    /// follows, when one does ("3 kadurim" — "3 pills", "chatzi kadur" —
    /// "half a pill", "500 mg"), since the amount alone doesn't say what of.
    public static func ranges(in text: String, languageCode: String) -> [Range<String.Index>] {
        let language = UILanguage.match(languageTag: languageCode) ?? .hebrew
        if language == .chineseSimplified { return ChineseNumberEmphasis.ranges(in: text) }
        let words = self.words(in: text, decimalComma: NumberText.usesDecimalComma(language))
        let hebrew = hebrewRanges(in: text, words: words)
        guard let profile = NumberWordProfile.profile(for: languageCode) else { return hebrew }
        var merged: [Range<String.Index>] = []
        for range in (spelledRanges(in: text, words: words, profile: profile) + hebrew).sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = merged.last, range.lowerBound < last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    private static func hebrewRanges(in text: String, words: [Word]) -> [Range<String.Index>] {
        var result: [Range<String.Index>] = []
        var lastJoined = -1
        for (position, word) in words.enumerated() {
            guard position > lastJoined else { continue }
            guard let found = numberRange(of: word, at: position, in: words) else { continue }
            // "3 kadurim" ("3 pills"), "shloshet riv'ei ha-kos" ("three
            // quarters of the cup"): what the amount is of joins it, unless
            // punctuation ends a word first ("be-sha'a 10:30, kadurim" —
            // "at 10:30, pills").
            var end = found.upperBound
            var last = position
            var afterFraction = word.core.flatMap(numberReading).map { fractionWords.contains($0.number) } ?? false
            var endsWord = found.upperBound == word.text.endIndex && !isImmediatelyFollowedByComma(end, in: text)
            // Spoken numbers above ten are compound words: teens ("chamesh
            // esreh" — "fifteen"), tens and units ("esrim u-shlosha" —
            // "twenty-three"), and a following "va-chatzi" ("and a half") in
            // a time expression ("eser va-chatzi" — "half past ten"). Chain
            // every consecutive number word before looking for a unit, so
            // the whole compound stands out as one span instead of
            // fragmenting into disconnected pieces.
            while endsWord, last + 1 < words.count, let chained = chainedNumberRange(words[last + 1]) {
                last += 1
                end = chained.upperBound
                endsWord = end == words[last].text.endIndex && !isImmediatelyFollowedByComma(end, in: text)
            }
            while endsWord, last + 1 < words.count,
                  let joined = joinedWord(words[last + 1], allowingFraction: last == position, afterFraction: afterFraction) {
                last += 1
                end = joined.range.upperBound
                endsWord = end == words[last].text.endIndex && !isImmediatelyFollowedByComma(end, in: text)
                guard joined.isFraction else { break }
                afterFraction = true
            }
            result.append(found.lowerBound..<end)
            lastJoined = last
        }
        return result
    }

    /// A unit after an amount, with or without the article ("chatzi ha-kos"
    /// — "half the cup"), or right after a count, "riv'ei" ("quarters of"),
    /// which a unit may follow in turn. On its own "riv'ei" is no amount:
    /// "riv'ei ha-yare'ach" are the moon's quarters.
    private static func joinedWord(_ word: Word, allowingFraction: Bool, afterFraction: Bool) -> (range: Range<String.Index>, isFraction: Bool)? {
        // The shekel sign is a unit with no letters in it, so it has no
        // `core` at all: it needs its own check rather than the
        // letters-only `units` lookup below.
        if word.text == "₪" { return (word.text.startIndex..<word.text.endIndex, false) }
        guard let range = word.coreRange, let core = word.core else { return nil }
        if allowingFraction, fractionsOf.contains(core) { return (range, true) }
        // After a count "ha-yom" is "today" ("120/80 ha-yom"), as "ha-shavua"
        // is "this week": only a part of it is "the day" ("chatzi ha-yom").
        if thisPeriodWords.contains(core), !afterFraction { return nil }
        let withoutArticle = core.hasPrefix("ה") && core.count > 2 ? String(core.dropFirst()) : core
        guard units.contains(core) || units.contains(withoutArticle) || units.contains(core.lowercased()) else { return nil }
        return (range, false)
    }

    /// Whether `word` continues a compound number or time expression started
    /// by the word before it: another number word on its own ("esreh" in
    /// "chamesh esreh" — "fifteen"), or one with the "ו" ("and") conjunction
    /// ("u-shlosha", "va-chatzi"). Any other prefix ("ba-shlosha" — "at
    /// three") means a new, unrelated word, not a continuation.
    private static func chainedNumberRange(_ word: Word) -> Range<String.Index>? {
        guard let range = word.coreRange, let core = word.core, let reading = numberReading(of: core) else { return nil }
        guard reading.prefixes.isEmpty || reading.prefixes == "ו" else { return nil }
        return range
    }

    private static func numberRange(of word: Word, at position: Int, in words: [Word]) -> Range<String.Index>? {
        if let firstDigit = word.text.firstIndex(where: \.isNumber), let lastDigit = word.text.lastIndex(where: \.isNumber) {
            var end = word.text.index(after: lastDigit)
            if end < word.text.endIndex, gluedUnitSigns.contains(word.text[end]) {
                end = word.text.index(after: end)
            }
            return firstDigit..<end
        }
        if let coreRange = word.coreRange, let core = word.core, isOncePerPeriod(core, at: position, in: words) {
            return coreRange
        }
        guard let coreRange = word.coreRange, let core = word.core, let reading = numberReading(of: core) else { return nil }
        let previous = position > 0 ? words[position - 1].core : nil
        let following = words[(position + 1)...].prefix(3).compactMap(\.core)
        if let previous, onHandWords.contains(previous), onesWords.contains(reading.number) || twoWords.contains(reading.number) {
            // "mi-tzad echad ... mi-tzad sheni": "on the one hand ... on the other".
            return nil
        }
        if onesWords.contains(reading.number) {
            // "af echad" ("nobody") and "kol echad" ("everybody"), also after
            // "she-" ("she-kol echad" — "that everybody"), and "echad et
            // ha-sheni" ("each other", lit. "one to the other"): none of
            // them a count of one.
            if let previous, isNotACountBefore(previous) { return nil }
            if following.contains(where: otherOneWords.contains) { return nil }
            // "echad ha-rof'im" ("one of the doctors"): one of a group. After
            // an hour it is still the time ("be-sha'a achat ha-yeladim").
            if word.text.base[coreRange.upperBound...].first?.isWhitespace == true, position + 1 < words.count,
               let next = words[position + 1].core, isDefinitePlural(next),
               !(previous.map(isHour) ?? false) {
                return nil
            }
        }
        if twoWords.contains(reading.number) {
            // "ha-sheni" ("the other one" / "the second") is never a count of
            // two.
            if reading.prefixes.contains("ה") { return nil }
            // "lishnei" after "echad" is "to each other"; alone it's "to two"
            // or "on Monday".
            let earlier = words[max(0, position - 3)..<position].compactMap(\.core)
            if otherOneWords.contains(core), earlier.contains(where: onesWords.contains) { return nil }
        }
        return coreRange
    }

    /// "pa'am be-yom" ("once a day"), "pa'am be-shlosha yamim" ("once every
    /// three days"): how often a pill is taken, which "pa'amayim" ("twice")
    /// already stood out for. On its own "pa'am" is mostly another word:
    /// "af pa'am" ("never"), "od pa'am ba-boker" ("again in the morning"),
    /// "pa'am hayiti" ("I once was").
    private static func isOncePerPeriod(_ core: String, at position: Int, in words: [Word]) -> Bool {
        guard onceWords.contains(core), position + 1 < words.count, let next = words[position + 1].core,
              next.hasPrefix("ב"), next.count > 2
        else { return false }
        if position > 0, let previous = words[position - 1].core, notACountBefore.contains(previous) { return false }
        let period = String(next.dropFirst())
        return periodWords.contains(period) || numberWords.contains(period)
    }

    /// Whether a line is worth listing under "numbers said" in a saved
    /// conversation: it has digits, or a counting word beyond one and two.
    /// Those two are mostly idioms ("pa'am achat" — "once", "be-yom sheni" —
    /// "on Monday"); a list of every line with them in it would be most of
    /// the conversation.
    public static func hasListableNumber(_ text: String, languageCode: String) -> Bool {
        let language = UILanguage.match(languageTag: languageCode) ?? .hebrew
        if language == .chineseSimplified { return ChineseNumberEmphasis.hasListableNumber(text) }
        let words = self.words(in: text, decimalComma: NumberText.usesDecimalComma(language))
        if let profile = NumberWordProfile.profile(for: languageCode), spelledListable(text, words: words, profile: profile) { return true }
        return hebrewRanges(in: text, words: words).contains { range in
            let found = text[range]
            if found.contains(where: \.isNumber) { return true }
            // The number is the first word; a unit may follow it.
            let first = String(found.prefix(while: { !$0.isWhitespace }))
            // Only ever emphasized as "once a day" and the like.
            if onceWords.contains(first) { return true }
            // One or two alone is mostly an idiom ("only once", "Monday");
            // with more to it, it's a time or an amount ("eleven", "two pills").
            if found.contains(where: { $0.isWhitespace || $0 == "-" }) { return true }
            guard let reading = numberReading(of: first) else { return false }
            return !onesWords.contains(reading.number) && !twoWords.contains(reading.number)
        }
    }

    struct Word {
        let text: Substring
        /// The letters, without punctuation, quotes or direction marks.
        let coreRange: Range<String.Index>?
        /// Those letters without vowel points, as the word lists have them.
        let core: String?
    }

    private static func words(in text: String, decimalComma: Bool) -> [Word] {
        var words: [Word] = []
        var start: String.Index?
        var index = text.startIndex
        while true {
            let atEnd = index == text.endIndex
            if atEnd || separates(at: index, in: text, decimalComma: decimalComma) {
                if let wordStart = start {
                    let slice = text[wordStart..<index]
                    let first = slice.firstIndex(where: \.isLetter)
                    let last = slice.lastIndex(where: \.isLetter)
                    let core = first.flatMap { first in last.map { first..<slice.index(after: $0) } }
                    words.append(Word(text: slice, coreRange: core, core: core.map { HebrewText.stripNiqqud(String(slice[$0])) }))
                    start = nil
                }
            } else if start == nil {
                start = index
            }
            guard !atEnd else { break }
            index = text.index(after: index)
        }
        return words
    }

    /// Whitespace always ends a word. A hyphen, maqaf, dash or slash does
    /// too ("shlosha-asar" — "thirteen", "be-3" — "in 3"), except between two
    /// digits, where it is
    /// part of the number ("050-1234567", "3/4", "10:30-11:00").
    private static func separates(at index: String.Index, in text: String, decimalComma: Bool) -> Bool {
        let character = text[index]
        if character.isWhitespace { return true }
        if character == "," { return !isNumberComma(at: index, in: text, decimalComma: decimalComma) }
        guard isWordJoiner(character) else { return false }
        guard index > text.startIndex else { return true }
        let after = text.index(after: index)
        guard after < text.endIndex else { return true }
        return !(text[text.index(before: index)].isNumber && text[after].isNumber)
    }

    private static func isWordJoiner(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1 else { return false }
        return HebrewText.wordJoiners.contains(scalar)
    }

    /// A comma right after a number, once it's no longer part of the word
    /// itself (see `isNumberComma`), still ends it the way any
    /// other punctuation does: "be-sha'a 10:30, kadurim" ("at 10:30,
    /// pills") isn't "10:30" pills.
    static func isImmediatelyFollowedByComma(_ index: String.Index, in text: String) -> Bool {
        index < text.endIndex && text[index] == ","
    }

    /// Three digits after a comma form a thousands group. In languages with
    /// a decimal comma, keep one or two digits too, including short ranges
    /// like "2,5-3,5 mg". Lists and phone numbers stay separate.
    private static func isNumberComma(at index: String.Index, in text: String, decimalComma: Bool) -> Bool {
        guard index > text.startIndex, text[text.index(before: index)].isNumber else { return false }
        var cursor = text.index(after: index)
        var digitCount = 0
        while cursor < text.endIndex, text[cursor].isNumber, digitCount < 4 {
            digitCount += 1
            cursor = text.index(after: cursor)
        }
        if digitCount == 3 { return true }
        guard decimalComma, (1...2).contains(digitCount) else { return false }

        if let before = text[..<index].lastIndex(where: { !$0.isNumber }),
           before > text.startIndex, text[text.index(before: before)].isNumber {
            if text[before] == "," { return false }
            if isWordJoiner(text[before]), text[text.index(after: before)..<index].count > 2 { return false }
        }
        guard cursor < text.endIndex else { return true }
        let after = text.index(after: cursor)
        guard after < text.endIndex, text[after].isNumber else { return true }
        if text[cursor] == "," { return false }
        return !isWordJoiner(text[cursor]) || text[after...].prefix(3).prefix(while: \.isNumber).count <= 2
    }

    /// Signs meaning a unit that can be glued right onto the digits with
    /// no space: "20%", "150₪", "$500".
    static let gluedUnitSigns: Set<Character> = ["%", "₪", "$"]

    /// The number word inside `word` and the prefixes attached in front
    /// of it (at most two: vav + bet + "shesh" — "and" + "at" + "six"), or nil
    /// when it isn't one.
    static func numberReading(of word: String) -> (number: String, prefixes: String)? {
        if numberWords.contains(word) { return (word, "") }
        var rest = Substring(word)
        for _ in 0..<2 {
            guard let first = rest.first, prefixes.contains(first), rest.count > 2 else { return nil }
            rest = rest.dropFirst()
            if numberWords.contains(String(rest)) {
                return (String(rest), String(word.dropLast(rest.count)))
            }
        }
        return nil
    }

    static let prefixes: Set<Character> = ["ו", "ב", "ל", "מ", "ה", "ש", "כ"]

    /// What an amount is usually of, said right after it.
    static let units: Set<String> = [
        "כדור", "כדורים", "טיפה", "טיפות", "כפית", "כפיות", "זריקה", "זריקות",
        "כף", "כפות", "כוס", "כוסות", "יחידה", "יחידות",
        "מ״ג", "מ\"ג", "מג", "מיליגרם", "מ״ל", "מ\"ל", "מל", "מיליליטר", "ליטר", "סמ״ק", "סמ\"ק",
        "גרם", "קילו", "ק״ג", "מטר", "קילומטר",
        // A tablet, capsule, inhaler puff or dose — as often taken as a
        // "kadur" ("pill"), but doctors say these too.
        "טבליה", "טבליות", "קפסולה", "קפסולות", "שאיפה", "שאיפות", "מנה", "מנות",
        // Whisper Turbo regularly writes dosages in Latin letters
        // ("500 mg", "10 ml"); matched case-insensitively in `joinedWord`.
        "mg", "ml", "g", "kg", "cc", "cm",
        // A fever, read out in degrees.
        "מעלה", "מעלות",
        "שקל", "שקלים", "ש״ח", "ש\"ח", "שח", "דולר", "דולרים", "אחוז", "אחוזים",
        "שניות", "דקה", "דקות", "שעה", "שעות", "יום", "ימים", "שבוע", "שבועות", "חודש", "חודשים", "שנה", "שנים",
        "פעם", "פעמים",
    ]

    static let fractionsOf: Set<String> = ["רבעי"]
    static let fractionWords: Set<String> = ["חצי", "רבע", "שליש", "שלישים"]
    static let thisPeriodWords: Set<String> = ["היום", "השבוע", "החודש", "השנה"]

    static let onceWords: Set<String> = ["פעם", "ופעם"]
    static let periodWords: Set<String> = [
        "יום", "שבוע", "חודש", "שנה", "שעה", "יומיים", "שבועיים", "חודשיים", "שנתיים", "שעתיים",
    ]

    static let onesWords: Set<String> = ["אחד", "אחת"]
    static let twoWords: Set<String> = ["שני", "שתי"]
    static let notACountBefore: Set<String> = ["אף", "ואף", "באף", "לאף", "כל", "וכל", "לכל", "בכל", "מכל", "בבת"]
    static let onHandWords: Set<String> = ["מצד", "ומצד"]

    private static func isNotACountBefore(_ word: String) -> Bool {
        notACountBefore.contains(word) || ["ש", "וש", "כש"].contains { word.hasPrefix($0) && notACountBefore.contains(String(word.dropFirst($0.count))) }
    }

    private static func isDefinitePlural(_ word: String) -> Bool {
        word.hasPrefix("ה") && word.count >= 5 && (word.hasSuffix("ים") || word.hasSuffix("ות"))
    }

    private static func isHour(_ word: String) -> Bool {
        word == "שעה" || (word.count > 3 && word.dropFirst() == "שעה")
    }
    /// The second half of "each other": "echad le-sheni", "achat me-hashniya".
    static let otherOneWords: Set<String> = [
        "השני", "לשני", "מהשני", "בשני", "והשני",
        "השנייה", "לשנייה", "מהשנייה", "בשנייה",
        "השניה", "לשניה", "מהשניה", "בשניה",
    ]

    /// Counting words only. "shanim" (years), "shavua" (a week) and ordinals
    /// stay out, and so does anything that is mostly used as another word.
    static let numberWords: Set<String> = [
        "אפס",
        "אחד", "אחת",
        "שניים", "שתיים", "שתים", "שני", "שתי",
        "שלוש", "שלושה", "שלושת",
        "ארבע", "ארבעה", "ארבעת",
        "חמש", "חמישה", "חמשת",
        "שש", "שישה", "ששה", "ששת",
        "שבע", "שבעה", "שבעת",
        "שמונה", "שמונת",
        "תשע", "תשעה", "תשעת",
        "עשר", "עשרה", "עשרת",
        "עשרים", "שלושים", "ארבעים", "חמישים", "שישים", "שבעים", "שמונים", "תשעים",
        "מאה", "מאתיים", "מאות",
        "אלף", "אלפיים", "אלפים",
        "מיליון",
        "חצי", "רבע", "שליש", "שלישים",
        // Two by themselves, and never anything else: "twice", "two days",
        // "two weeks". The times a pill is taken and the wait for the next
        // appointment are said this way.
        "פעמיים", "שעתיים", "יומיים", "שבועיים", "חודשיים", "שנתיים",
    ]
}

extension NumberEmphasis {
    /// What gets one box where a theme boxes numbers: ranges that overlap, or
    /// have only spaces between them, are one number, like a phone number in
    /// groups.
    public static func boxRanges(_ ranges: [Range<String.Index>], in text: String) -> [Range<String.Index>] {
        var boxes: [Range<String.Index>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = boxes.last,
               range.lowerBound < last.upperBound
                || text[last.upperBound..<range.lowerBound].allSatisfy({ $0 == " " || $0 == "\u{00A0}" }) {
                boxes[boxes.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                boxes.append(range)
            }
        }
        return boxes
    }
}
