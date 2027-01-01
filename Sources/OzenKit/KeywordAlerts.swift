import Foundation

/// One word or phrase the reader has asked to be alerted about — her own
/// name, a grandchild's name, "ambulans" ("ambulance"), "trufa"
/// ("medicine"), "ochel" ("food"). Kept as plain data (no matching logic
/// here) so it can be stored in `AppSettings`-style JSON and edited from a
/// simple list screen.
public struct KeywordAlert: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var phrase: String
    public var isEnabled: Bool

    public init(id: UUID = UUID(), phrase: String, isEnabled: Bool = true) {
        self.id = id
        self.phrase = phrase
        self.isEnabled = isEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case id, phrase, isEnabled
    }

    /// Tolerant like `AppSettings`: an alert saved before the enable/
    /// disable toggle existed has no `isEnabled` key at all, and that must
    /// not be treated as "off" — it should behave exactly like a freshly
    /// created alert, which defaults to on.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        phrase = try container.decode(String.self, forKey: .phrase)
        isEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .isEnabled)) ?? true
    }
}

/// One place a keyword was found in a caption: which alert fired, the
/// alert's own phrase (for display, e.g. "your alert for 'savta'" —
/// "grandma"), the text as it actually appeared in the caption (which may
/// carry an attached prefix, e.g. "le-savta" — "to grandma"), and the index
/// of its first word within the caption's word list, used by
/// `KeywordAlertDeduplicator` to tell a repeated partial update from a
/// genuinely new occurrence.
public struct KeywordMatch: Sendable, Equatable {
    public var alertID: UUID
    public var phrase: String
    public var matchedText: String
    public var wordIndex: Int

    public init(alertID: UUID, phrase: String, matchedText: String, wordIndex: Int) {
        self.alertID = alertID
        self.phrase = phrase
        self.matchedText = matchedText
        self.wordIndex = wordIndex
    }
}

/// Hebrew-aware text normalization shared by the keyword matcher. Kept as
/// a namespace (no stored state) since every function here is a pure
/// transformation of a `String`.
public enum HebrewText {
    /// Hebrew niqqud (vowel points) and cantillation marks occupy this
    /// Unicode block (U+0591...U+05C7). Whisper and Apple's on-device
    /// recognizer never emit them, but a keyword phrase typed or pasted by
    /// the user might carry them, so both sides of a comparison are
    /// stripped down to consonants before anything else happens.
    ///
    /// The same block also holds four Hebrew *punctuation* marks that are
    /// not vowels at all: Maqaf (U+05BE, the Hebrew hyphen), Paseq
    /// (U+05C0), Sof Pasuq (U+05C3) and Nun Hafukha (U+05C6). Only the
    /// scalars in this block that are actually a nonspacing mark
    /// (Unicode general category Mn — the niqqud points and cantillation
    /// accents) are removed, so a word joined by a Maqaf is left for
    /// `separatingJoiners` to turn into a space rather than silently
    /// vanishing and fusing the two halves together.
    public static func stripNiqqud(_ text: String) -> String {
        let withoutNiqqud = splittingPresentationForms(text).unicodeScalars.filter { scalar in
            !((0x0591...0x05C7).contains(scalar.value) && scalar.properties.generalCategory == .nonspacingMark)
        }
        return String(String.UnicodeScalarView(withoutNiqqud))
    }

    /// A letter with its points written as one presentation-form character
    /// (a shin with its dot, a dalet with a dagesh, as a PDF or a word
    /// processor pastes them) becomes the letter and its points again, so
    /// `stripNiqqud` can take the points off.
    static func splittingPresentationForms(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { (0xFB1D...0xFB4E).contains($0.value) }) else { return text }
        var split = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            if (0xFB1D...0xFB4E).contains(scalar.value) {
                split.append(contentsOf: String(scalar).decomposedStringWithCanonicalMapping.unicodeScalars)
            } else {
                split.append(scalar)
            }
        }
        return String(split)
    }

    static let ordinaryToFinalLetter: [Unicode.Scalar: Unicode.Scalar] = ["כ": "ך", "מ": "ם", "נ": "ן", "פ": "ף", "צ": "ץ"]
    static let finalToOrdinaryLetter: [Unicode.Scalar: Unicode.Scalar] = ["ך": "כ", "ם": "מ", "ן": "נ", "ף": "פ", "ץ": "צ"]

    static func isHebrewLetter(_ scalar: Unicode.Scalar) -> Bool { (0x05D0...0x05EA).contains(scalar.value) }

    static func hasFinalLetterCandidate(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x05DA...0x05E6).contains($0.value) }
    }

    /// Each Hebrew word with its letters in the form the spelling rule gives:
    /// the final kaf, mem, nun, pe and tsadi only at the end of a word, the
    /// ordinary ones everywhere else. A name typed with an ordinary letter at
    /// its end, or a caption that writes one, is then the same string as the
    /// proper spelling, while a longer word ("Dani" for "Dan") stays another
    /// word. A letter standing alone is left as it is.
    static func restoringFinalLetters(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { (0x05DA...0x05E6).contains($0.value) }) else { return text }
        let scalars = Array(text.unicodeScalars)
        var restored = String.UnicodeScalarView()
        for (index, scalar) in scalars.enumerated() {
            let ordinary = finalToOrdinaryLetter[scalar] ?? scalar
            guard index > 0, isHebrewLetter(scalars[index - 1]), let final = ordinaryToFinalLetter[ordinary] else {
                restored.append(scalar)
                continue
            }
            let continues = index + 1 < scalars.count && isHebrewLetter(scalars[index + 1])
            restored.append(continues ? ordinary : final)
        }
        return String(restored)
    }

    /// Invisible marks that only steer which way text runs: the
    /// left-to-right and right-to-left marks, the embeddings, overrides and
    /// isolates, and the Arabic letter mark. ivrit.ai's Hebrew model, trained
    /// on subtitles, starts some lines with one; glued to the first word, it
    /// made that word a different string, so her name at the start of a
    /// line never raised its alert.
    static let directionMarks: Set<Unicode.Scalar> = [
        "\u{200E}", "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
        "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}", "\u{061C}",
    ]

    public static func removingDirectionMarks(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: directionMarks.contains) else { return text }
        return String(String.UnicodeScalarView(text.unicodeScalars.filter { !directionMarks.contains($0) }))
    }

    /// Hyphen, Hebrew maqaf, hyphen variants, en and em dashes, slash.
    static let wordJoiners: Set<Unicode.Scalar> = ["-", "\u{05BE}", "\u{2010}", "\u{2011}", "\u{2013}", "\u{2014}", "/"]

    /// Turns characters that join two words into spaces, so a hyphenated
    /// "Tel-Aviv", the same with a maqaf (the Hebrew dash) in place of the
    /// hyphen, and a plain "Tel Aviv" all split into the same two words. Must
    /// run before `stripNiqqud`: the maqaf sits inside the niqqud block and
    /// would otherwise vanish and glue the words together.
    public static func separatingJoiners(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { wordJoiners.contains($0) ? " " : $0 }))
    }

    /// The canonical form every keyword comparison is done in: niqqud
    /// gone, punctuation and symbols gone, case folded, whitespace
    /// collapsed to single spaces. Mirrors `WhisperResultFilter.normalize`
    /// with the added niqqud pass Hebrew needs.
    ///
    /// Other invisible characters go too: a zero-width space, joiner or
    /// soft hyphen pasted along with a name from a web page or a contact,
    /// and emoji variation selectors, made the word a different string.
    ///
    /// Accents fold away too, as on Android: most people type "Jose",
    /// "احمد" or "Алена", and the captions spell "José", "أحمد" and
    /// "Алёна", so the alert stayed silent all conversation.
    public static func normalize(_ text: String) -> String {
        restoringFinalLetters(typedSpelling(text))
    }

    /// `normalize` as the word was typed: the same folding, but each letter
    /// keeps the form it was written in, so "ומ" is still a vav and a mem.
    static func typedSpelling(_ text: String) -> String {
        foldingAccents(normalizeKeepingAccents(text))
    }

    /// `normalize` without the accent folding: "si" and "sí" stay two
    /// strings, for the vocabulary list where they are two recognizer hints.
    public static func normalizeKeepingAccents(_ text: String) -> String {
        let withoutNiqqud = stripNiqqud(separatingJoiners(removingDirectionMarks(text)))
        let stripped = withoutNiqqud.unicodeScalars.filter { scalar in
            !CharacterSet.punctuationCharacters.contains(scalar)
                && !CharacterSet.symbols.contains(scalar)
                && scalar.properties.generalCategory != .format
                && !scalar.properties.isVariationSelector
        }
        return String(String.UnicodeScalarView(stripped))
            .lowercased()
            .replacingOccurrences(of: "ё", with: "е")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .precomposedStringWithCanonicalMapping
    }

    /// Drops Latin and Cyrillic accents (except the breve of й and the
    /// tilde of ñ, which make other letters), Arabic vowel marks, tatweel
    /// and the hamza on its seat, and writes alef maqsura as ya and ta
    /// marbuta as ha: the spellings a person types and the captions write
    /// for the same name. Same table as Android's `foldAccents`.
    static func foldingAccents(_ text: String) -> String {
        var folded = String.UnicodeScalarView()
        var previous: Unicode.Scalar?
        for scalar in text.decomposedStringWithCanonicalMapping.unicodeScalars {
            let keep: Bool
            switch scalar.value {
            case 0x0300...0x036F: keep = (scalar == "\u{0306}" && previous == "и") || (scalar == "\u{0303}" && previous == "n")
            case 0x064B...0x065F, 0x0670, 0x0640: keep = false
            default: keep = true
            }
            guard keep else { continue }
            folded.append(foldedLetter(scalar, mergingEndings: true))
            previous = scalar
        }
        return String(folded).precomposedStringWithCanonicalMapping
    }

    /// The letters a name is spelled two ways in, written as one: the Arabic
    /// alefs with hamza, madda or wasla as a plain alef, a hamza on waw or ya as the
    /// plain letter, the Turkish dotless i as i, the Greek final sigma as the plain sigma,
    /// `mergingEndings` also the
    /// alef maqsura as ya and ta marbuta as ha. Shared by alert words and
    /// word fixes, as on Android.
    static func foldedLetter(_ scalar: Unicode.Scalar, mergingEndings: Bool) -> Unicode.Scalar {
        switch scalar {
        case "أ", "إ", "آ", "ٱ": return "ا"
        case "ؤ": return "و"
        case "ئ": return "ي"
        case "ı": return "i"
        case "ς": return "σ"
        case "ى" where mergingEndings: return "ي"
        case "ة" where mergingEndings: return "ه"
        default: return scalar
        }
    }

    static func foldingLetters(_ text: String, mergingEndings: Bool) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.map { foldedLetter($0, mergingEndings: mergingEndings) }))
    }

    /// "على" ("on"), among the commonest words in Arabic, folds to "علي",
    /// the name Ali, so an alert for Ali buzzed on nearly every sentence.
    /// Captions write the word with its alef maqsura and the name with ya,
    /// so a caption word spelled exactly like this keeps its alef maqsura
    /// and never matches a saved word, however the name was typed.
    static let wordsKeptApartFromNames: Set<String> = ["على", "وعلى", "فعلى"]

    /// `normalize` for one caption word, except the words in
    /// `wordsKeptApartFromNames`, which keep their alef maqsura.
    static func normalizeCaptionWord(_ word: String) -> String {
        let normalized = normalize(word)
        guard normalized.hasSuffix("ي") else { return normalized }
        let unfolded = String(String.UnicodeScalarView(normalizeKeepingAccents(word).unicodeScalars.filter {
            !(0x064B...0x065F).contains($0.value) && $0.value != 0x0670 && $0.value != 0x0640
        }))
        return wordsKeptApartFromNames.contains(unfolded) ? unfolded : normalized
    }

    /// A saved phrase's words. In a phrase of several words "على" keeps its
    /// alef maqsura, as `normalizeCaptionWord` keeps it in a caption, so
    /// "على الباب" ("at the door") still finds itself; a lone "على" is the
    /// name Ali typed with alef maqsura and folds as before.
    static func phraseWords(_ phrase: String) -> [String] {
        let folded = words(phrase)
        guard folded.count > 1 else { return folded }
        let kept = separatingJoiners(phrase).split(whereSeparator: { $0.isWhitespace })
            .map { normalizeCaptionWord(String($0)) }
            .filter { !$0.isEmpty }
        return kept.count == folded.count ? kept : folded
    }

    /// A word typed only in another alphabet ("Sarah" or "Саша" while the
    /// captions come out in Hebrew letters, "Dana" or "דנה" while they are
    /// in Arabic ones): its alert stays silent, so the screens that add one
    /// say so. Only letters count: "Dana١" is still in other letters. Digits
    /// alone are left alone. Captions in Latin letters or in
    /// Chinese are left alone too: a name may come out there as typed.
    public static func isInOtherLetters(_ phrase: String, captionLanguage: String) -> Bool {
        guard let letters = captionLetters.first(where: { captionLanguage.hasPrefix($0.language) })?.blocks else { return false }
        let scalars = phrase.unicodeScalars
        let hasTheirs = scalars.contains { scalar in scalar.properties.isAlphabetic && letters.contains { $0.contains(scalar.value) } }
        return !hasTheirs && scalars.contains { $0.properties.isAlphabetic }
    }

    private static let cyrillic: [ClosedRange<UInt32>] = [0x0400...0x052F, 0x1C80...0x1C8F, 0x2DE0...0x2DFF, 0xA640...0xA69F]

    /// The alphabet each caption language is written in, for
    /// `isInOtherLetters`; the same blocks as the Android core's.
    private static let captionLetters: [(language: String, blocks: [ClosedRange<UInt32>])] = [
        ("he", [0x05D0...0x05F2, 0xFB1D...0xFB4F]),
        ("ar", [0x0600...0x06FF, 0x0750...0x077F, 0x0870...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF]),
        ("ru", cyrillic),
        ("uk", cyrillic),
        ("am", [0x1200...0x139F, 0x2D80...0x2DDF, 0xAB00...0xAB2F]),
        ("hi", [0x0900...0x097F, 0xA8E0...0xA8FF]),
    ]

    /// `normalize`, split into individual words. Used for a phrase, where
    /// only the resulting word list matters — not each word's position in
    /// the original phrase text.
    public static func words(_ text: String) -> [String] {
        normalize(text).split(separator: " ").map(String.init)
    }

    /// Hebrew attaches single-letter prepositions and conjunctions directly to
    /// the following word with no space — vav ("and"), he ("the"), bet
    /// ("in/with"), lamed ("to"), mem ("from"), shin ("that"), kaf ("as") — and
    /// these stack, e.g. "vichshe" ("and when"). This list is a heuristic tuned
    /// for the prefixes that show up before names and everyday nouns in speech,
    /// not a morphological analyzer: it will miss rarer stackings and, in
    /// principle, could strip a letter that happens to start the word itself,
    /// but that trade-off is the right one for an alert that must not stay
    /// silent just because a caption said "le-savta" instead of "savta".
    ///
    /// Deliberately missing: bet, kaf and lamed swallowing the article, as in
    /// "le-rofe" ("to the doctor"). Matching that against a phrase that starts
    /// with he would also fire the name "Hila" on every "layla" ("night") and
    /// "Hillel" on every "klal" ("rule"), so a phrase saved as "ha-rofe" ("the
    /// doctor") catches "ha-rofe" and "she-ha-rofe" but not "le-rofe"; saved as
    /// "rofe" ("doctor") it catches all of them.
    public static let attachedPrefixes: Set<String> = [
        "ו", "ה", "ב", "ל", "מ", "ש", "כ",
        "וה", "וב", "ול", "ומ", "וש", "וכ",
        "שה", "שב", "של", "שמ",
        "כש", "בה", "לה", "מה",
        "וכש", "ולכ", "ושה",
        // "when the", "and when the", "and from the", "that from the":
        // "kshe-ha-rofe amar" ("when the doctor said") is how a doctor's
        // visit gets retold.
        "כשה", "וכשה", "ומה", "שמה",
    ]

    /// Arabic glues "and", "so", "with", "to" and "like" onto the next word
    /// the same way: "وجدتي" ("and my grandma"), "لجدتي" ("to my grandma").
    /// The Important words help promises these count. They are glued only
    /// onto a stem written in Arabic letters, and only one of three letters
    /// or more: a two-letter word hides inside too many others.
    public static let arabicAttachedPrefixes: Set<String> = [
        "و", "ف", "ب", "ل", "ك", "وب", "فب", "ول", "فل", "وك", "فك",
    ]

    /// The article, alone or behind those: "الطبيب" ("the doctor"),
    /// "للطبيب" ("to the doctor", where the lam of "to" swallows the
    /// article's alef), "وبالطبيب". A word saved with the article keeps it:
    /// "الطبيب" finds "والطبيب" and "للطبيب" but not a bare "طبيب"; saved
    /// as "طبيب" it finds them all.
    public static let arabicArticlePrefixes: Set<String> = [
        "ال", "لل", "وال", "فال", "بال", "كال", "وكال", "فكال", "ولل", "فلل", "وبال", "فبال",
    ]

    /// Arabic names that are everyday words too. A name never takes the
    /// article, so with it the word is meant: "the age", "the light",
    /// "peace". "To Ali" still alerts: being called matters more.
    static let arabicNamesThatAreWords: Set<String> = [
        "علي", "عمر", "نور", "امل", "سلام", "صالح", "حسن", "جمال", "فرح", "ايمان", "كريم", "رحمه",
    ]

    static func isArabicStem(_ stem: String) -> Bool {
        stem.unicodeScalars.count >= 3 && stem.unicodeScalars.allSatisfy { (0x0620...0x064A).contains($0.value) || (0x0671...0x06D3).contains($0.value) }
    }

    static func hasArabicPrefix(_ word: String, leaving stem: String) -> Bool {
        guard isArabicStem(stem) else { return false }
        if arabicAttachedPrefixes.contains(where: { word == $0 + stem }) { return true }
        if !arabicNamesThatAreWords.contains(stem), arabicArticlePrefixes.contains(where: { word == $0 + stem }) { return true }
        guard stem.hasPrefix("ال") else { return false }
        let noun = String(stem.dropFirst(2))
        return isArabicStem(noun) && ["لل", "ولل", "فلل"].contains { word == $0 + noun }
    }

    /// True if `word` is `stem` on its own, or `stem` with one of the
    /// attached prefixes glued to the front. Deliberately does not touch
    /// the end of the word, so a *suffix* change ("savta'ot") is correctly
    /// left unmatched.
    public static func stripAttachedPrefix(from word: String, leaving stem: String) -> Bool {
        if word == stem { return true }
        let everyday = everydayWordsNotNames[stem]
        if everyday?.contains(word) == true { return false }
        for prefix in attachedPrefixes where word == prefix + stem {
            guard let everyday else { return true }
            return !(1..<prefix.count).contains { everyday.contains(String(word.dropFirst($0))) }
        }
        return hasArabicPrefix(word, leaving: stem) || hasAmharicPrefix(word, leaving: stem)
    }

    // "To Gabi", "from Dina" and "in giving" also spell common words.
    // Require the rest of the saved phrase. Other forms can be different
    // names even with the same surname, such as Sagi and Guy.
    static func startsSavedPhrase(_ word: String, stem: String, wordCount: Int) -> Bool {
        guard wordCount > 1, word.count == stem.count + 1, word.hasSuffix(stem) else { return false }
        switch word {
        case "\u{05DC}\u{05D2}\u{05D1}\u{05D9}", "\u{05DE}\u{05D3}\u{05D9}\u{05E0}\u{05D4}",
             "\u{05D1}\u{05DE}\u{05EA}\u{05DF}": return true
        default: return false
        }
    }

    /// Amharic glues "to", "in", "from" and "of" onto the next word the same
    /// way: "ለአያት" ("to grandma"), "ከሐኪም" ("from the doctor"). The
    /// Important words help promises these count. Only onto a stem of three
    /// Ethiopic letters or more, for the same reason as Arabic.
    public static let amharicAttachedPrefixes: Set<String> = ["ለ", "በ", "ከ", "የ"]

    /// The two endings an Amharic name or noun takes in a sentence: the
    /// object marker "-ን" ("አበበን", "Abebe", as the one being called or seen)
    /// and "-ም" ("also"). Matched after the stem, alone or behind a prefix.
    /// A closed pair, so "ሰላምታ" ("greeting") is never "ሰላም" ("peace").
    public static let amharicAttachedSuffixes: Set<String> = ["ን", "ም"]

    static func hasAmharicPrefix(_ word: String, leaving stem: String) -> Bool {
        guard stem.count >= 3, stem.unicodeScalars.allSatisfy({ (0x1200...0x137F).contains($0.value) || (0x2D80...0x2DDF).contains($0.value) || (0xAB00...0xAB2F).contains($0.value) }) else { return false }
        for prefix in amharicAttachedPrefixes.union([""]) {
            for suffix in amharicAttachedSuffixes.union([""]) where !(prefix.isEmpty && suffix.isEmpty) && word == prefix + stem + suffix {
                return true
            }
        }
        return false
    }

    /// Languages whose speech elides a short article or preposition onto a
    /// name with an apostrophe: French "l'Anne", "d'Olga", Italian
    /// "dell'Anna". The apostrophe is dropped by `normalize`, which fused the
    /// two into "lanne". Only these closed lists, and only in these caption
    /// languages: English "c'mon" and "s'more" must not read as names.
    static let elidedWords: [String: Set<String>] = [
        "fr": ["l", "d", "j", "m", "t", "s", "n", "c", "qu", "jusqu", "lorsqu", "puisqu"],
        "it": ["l", "d", "c", "m", "t", "s", "v", "un", "dell", "all", "dall", "nell", "sull", "quell", "quest", "coll"],
    ]

    static let apostrophes: Set<Character> = ["'", "\u{2019}", "\u{02BC}"]

    /// The part of `rawWord` after a listed elided word and its apostrophe
    /// ("Anne" from "l'Anne"), or nil when the word has none or the caption
    /// language has no such list.
    static func withoutElidedWord(_ rawWord: String, captionLanguage: String) -> String? {
        guard let listed = elidedWords.first(where: { captionLanguage.lowercased().hasPrefix($0.key) })?.value,
              let mark = rawWord.indices.dropFirst().first(where: { apostrophes.contains(rawWord[$0]) }),
              listed.contains(normalize(String(rawWord[..<mark])))
        else { return nil }
        let rest = String(rawWord[rawWord.index(after: mark)...])
        return normalize(rest).isEmpty ? nil : rest
    }

    /// A name with "s" glued on ("Annes Haus"): German writes the genitive
    /// of a name without an apostrophe. Only for German captions and a name
    /// of three letters or more written in Latin letters. English writes it
    /// "Dana's", which already matches, while a plain s there is a plural
    /// ("Jean" on "jeans", "Bill" on "bills"); in French, Spanish or
    /// Portuguese "Dan" + s is "dans" ("in"). A name like "Al" + s is German
    /// "als".
    static func isLatinNameWithS(_ word: String, of name: String, captionLanguage: String) -> Bool {
        guard captionLanguage.lowercased().hasPrefix("de"), name.count >= 3, word == name + "s", !name.hasSuffix("s") else { return false }
        return name.unicodeScalars.allSatisfy { (0x61...0x24F).contains($0.value) } && everydayWordsNotNames[name]?.contains(word) != true
    }

    /// Short names that, with a prefix glued on, spell an everyday word far
    /// more often than they mean the person: an alert for "Li" fired on
    /// every "sheli" ("mine") and "bli" ("without"), "Ben" on every "lavan"
    /// ("white"). Kept as a closed list per name, like
    /// `affectionateVariants`, so the prefix rule still finds "and Tal" or
    /// "to Dan" everywhere else.
    public static let everydayWordsNotNames: [String: Set<String>] = [
        "לי": ["שלי", "בלי", "כלי", "ולי"],
        "בן": ["לבן", "הבן"],
        "טל": ["בטל"],
        "חן": ["לחן"],
        "גל": ["הגל"],
        "\u{05D9}\u{05DD}": ["\u{05D4}\u{05D9}\u{05DD}", "\u{05DC}\u{05D9}\u{05DD}", "\u{05D1}\u{05D9}\u{05DD}", "\u{05DE}\u{05D9}\u{05DD}", "\u{05D5}\u{05DE}\u{05D9}\u{05DD}", "\u{05E9}\u{05DE}\u{05D9}\u{05DD}", "\u{05E9}\u{05D9}\u{05DD}", "\u{05D5}\u{05E9}\u{05D9}\u{05DD}"],
        "גיל": ["בגיל", "הגיל", "לגיל"],
        // Common names of her generation, and the words they hide in:
        // a job, kosher and the minister; a camp; the uncle; Sharon.
        "שרה": ["משרה", "ומשרה", "כשרה", "השרה", "והשרה", "שהשרה"],
        "חנה": ["מחנה", "ומחנה"],
        "דוד": ["הדוד", "והדוד", "שהדוד", "כשהדוד"],
        "\u{05E8}\u{05D5}\u{05DF}": ["\u{05E9}\u{05E8}\u{05D5}\u{05DF}", "\u{05D5}\u{05E9}\u{05E8}\u{05D5}\u{05DF}", "\u{05DB}\u{05E9}\u{05E8}\u{05D5}\u{05DF}", "\u{05D5}\u{05DB}\u{05E9}\u{05E8}\u{05D5}\u{05DF}"],
        // Found in real speech the home computer wrote: "pains of" (as in
        // headaches), "full", "buildings of"; and a name never takes "the".
        "אבי": ["כאבי", "וכאבי"],
        "לאה": ["מלאה", "ומלאה", "שמלאה", "הלאה", "והלאה"],
        "בר": ["כבר", "וכבר", "שבר", "ושבר", "הבר"],
        "\u{05D0}\u{05DC}\u{05D4}": ["\u{05DB}\u{05D0}\u{05DC}\u{05D4}", "\u{05D5}\u{05DB}\u{05D0}\u{05DC}\u{05D4}", "\u{05D4}\u{05D0}\u{05DC}\u{05D4}", "\u{05D5}\u{05D4}\u{05D0}\u{05DC}\u{05D4}", "\u{05E9}\u{05D0}\u{05DC}\u{05D4}", "\u{05D5}\u{05E9}\u{05D0}\u{05DC}\u{05D4}"],
        "\u{05E9}\u{05D9}": ["\u{05E9}\u{05E9}\u{05D9}", "\u{05D5}\u{05E9}\u{05E9}\u{05D9}", "\u{05DE}\u{05E9}\u{05D9}", "\u{05D5}\u{05DE}\u{05E9}\u{05D9}"],
        "נתן": ["שנתן", "כשנתן", "ושנתן"],
        "בני": ["מבני", "ומבני"],
        "מרים": ["המרים", "והמרים", "שהמרים"],
        "\u{05D0}\u{05D5}\u{05E8}": ["\u{05D4}\u{05D0}\u{05D5}\u{05E8}", "\u{05D1}\u{05D0}\u{05D5}\u{05E8}", "\u{05DC}\u{05D0}\u{05D5}\u{05E8}", "\u{05DE}\u{05D0}\u{05D5}\u{05E8}"],
        "שיר": ["השיר", "לשיר", "בשיר"],
        "אביב": ["באביב", "האביב"],
        "אדם": ["האדם", "והאדם", "לאדם", "באדם"],
        "שני": ["השני", "ושני", "בשני"],
        "שחר": ["בשחר", "השחר"],
        "נועם": ["בנועם", "הנועם"],
        // A doctor's abbreviated title ("ד״ר") after the article spells the
        // name Hadar, which is said far more often than "the Dr.".
        "דר": ["הדר", "והדר", "שהדר", "להדר", "בהדר", "מהדר", "כשהדר", "וכשהדר", "ושהדר", "שמהדר"],
        // Common names and the everyday words they hide in, from a list of
        // names crossed with how often each word is used: "about" and
        // "when" (Gabi, Asher), "state" (Dina), "my husband" (Ali),
        // "sixth" (Yishai), "orange" (Tom). Words the reader may well mean
        // by the name ("to Yaron") stay out.
        "\u{05D2}\u{05D1}\u{05D9}": ["\u{05DC}\u{05D2}\u{05D1}\u{05D9}", "\u{05D5}\u{05DC}\u{05D2}\u{05D1}\u{05D9}", "\u{05E9}\u{05DC}\u{05D2}\u{05D1}\u{05D9}"],
        "\u{05D3}\u{05D9}\u{05E0}\u{05D4}": ["\u{05DE}\u{05D3}\u{05D9}\u{05E0}\u{05D4}", "\u{05D5}\u{05DE}\u{05D3}\u{05D9}\u{05E0}\u{05D4}", "\u{05E9}\u{05DE}\u{05D3}\u{05D9}\u{05E0}\u{05D4}"],
        "\u{05D0}\u{05E9}\u{05E8}": ["\u{05DB}\u{05D0}\u{05E9}\u{05E8}", "\u{05D5}\u{05DB}\u{05D0}\u{05E9}\u{05E8}", "\u{05DE}\u{05D0}\u{05E9}\u{05E8}", "\u{05D5}\u{05DE}\u{05D0}\u{05E9}\u{05E8}", "\u{05E9}\u{05DE}\u{05D0}\u{05E9}\u{05E8}", "\u{05D1}\u{05D0}\u{05E9}\u{05E8}", "\u{05D5}\u{05D1}\u{05D0}\u{05E9}\u{05E8}"],
        "\u{05D7}\u{05D9}\u{05D9}\u{05DD}": ["\u{05D4}\u{05D7}\u{05D9}\u{05D9}\u{05DD}", "\u{05D5}\u{05D4}\u{05D7}\u{05D9}\u{05D9}\u{05DD}", "\u{05E9}\u{05D4}\u{05D7}\u{05D9}\u{05D9}\u{05DD}", "\u{05DB}\u{05E9}\u{05D4}\u{05D7}\u{05D9}\u{05D9}\u{05DD}", "\u{05D1}\u{05D7}\u{05D9}\u{05D9}\u{05DD}", "\u{05D5}\u{05D1}\u{05D7}\u{05D9}\u{05D9}\u{05DD}", "\u{05E9}\u{05D1}\u{05D7}\u{05D9}\u{05D9}\u{05DD}", "\u{05DC}\u{05D7}\u{05D9}\u{05D9}\u{05DD}", "\u{05D5}\u{05DC}\u{05D7}\u{05D9}\u{05D9}\u{05DD}", "\u{05DE}\u{05D4}\u{05D7}\u{05D9}\u{05D9}\u{05DD}"],
        "\u{05DE}\u{05D9}\u{05DB}\u{05D4}": ["\u{05E9}\u{05DE}\u{05D9}\u{05DB}\u{05D4}", "\u{05D5}\u{05E9}\u{05DE}\u{05D9}\u{05DB}\u{05D4}"],
        "\u{05D2}\u{05D3}\u{05D9}": ["\u{05D1}\u{05D2}\u{05D3}\u{05D9}", "\u{05D5}\u{05D1}\u{05D2}\u{05D3}\u{05D9}", "\u{05E9}\u{05D1}\u{05D2}\u{05D3}\u{05D9}"],
        "\u{05E2}\u{05D3}\u{05D4}": ["\u{05D5}\u{05E2}\u{05D3}\u{05D4}", "\u{05D4}\u{05E2}\u{05D3}\u{05D4}", "\u{05D5}\u{05D4}\u{05E2}\u{05D3}\u{05D4}"],
        "\u{05E6}\u{05D1}\u{05D9}": ["\u{05DE}\u{05E6}\u{05D1}\u{05D9}", "\u{05D5}\u{05DE}\u{05E6}\u{05D1}\u{05D9}"],
        "\u{05E9}\u{05DE}\u{05D7}\u{05D4}": ["\u{05D1}\u{05E9}\u{05DE}\u{05D7}\u{05D4}", "\u{05D5}\u{05D1}\u{05E9}\u{05DE}\u{05D7}\u{05D4}", "\u{05D4}\u{05E9}\u{05DE}\u{05D7}\u{05D4}", "\u{05D5}\u{05D4}\u{05E9}\u{05DE}\u{05D7}\u{05D4}"],
        "\u{05D5}\u{05E8}\u{05D3}": ["\u{05D4}\u{05D5}\u{05E8}\u{05D3}", "\u{05D5}\u{05D4}\u{05D5}\u{05E8}\u{05D3}", "\u{05DE}\u{05D5}\u{05E8}\u{05D3}", "\u{05E9}\u{05D5}\u{05E8}\u{05D3}"],
        "\u{05E8}\u{05D6}": ["\u{05D1}\u{05E8}\u{05D6}", "\u{05D5}\u{05D1}\u{05E8}\u{05D6}"],
        "\u{05DE}\u{05D5}\u{05E8}": ["\u{05E9}\u{05DE}\u{05D5}\u{05E8}", "\u{05D5}\u{05E9}\u{05DE}\u{05D5}\u{05E8}"],
        "\u{05EA}\u{05D5}\u{05DD}": ["\u{05D1}\u{05EA}\u{05D5}\u{05DD}", "\u{05D5}\u{05D1}\u{05EA}\u{05D5}\u{05DD}", "\u{05DB}\u{05EA}\u{05D5}\u{05DD}", "\u{05D5}\u{05DB}\u{05EA}\u{05D5}\u{05DD}"],
        "\u{05E8}\u{05D5}\u{05E0}\u{05D9}": ["\u{05DB}\u{05E8}\u{05D5}\u{05E0}\u{05D9}", "\u{05D5}\u{05DB}\u{05E8}\u{05D5}\u{05E0}\u{05D9}"],
        "\u{05E8}\u{05D5}\u{05E0}\u{05D9}\u{05EA}": ["\u{05DB}\u{05E8}\u{05D5}\u{05E0}\u{05D9}\u{05EA}", "\u{05D5}\u{05DB}\u{05E8}\u{05D5}\u{05E0}\u{05D9}\u{05EA}"],
        "\u{05E8}\u{05D9}\u{05E0}\u{05D4}": ["\u{05DE}\u{05E8}\u{05D9}\u{05E0}\u{05D4}", "\u{05D5}\u{05DE}\u{05E8}\u{05D9}\u{05E0}\u{05D4}"],
        "\u{05E8}\u{05D5}\u{05EA}": ["\u{05E9}\u{05E8}\u{05D5}\u{05EA}", "\u{05D5}\u{05E9}\u{05E8}\u{05D5}\u{05EA}", "\u{05DB}\u{05E9}\u{05E8}\u{05D5}\u{05EA}", "\u{05D5}\u{05DB}\u{05E9}\u{05E8}\u{05D5}\u{05EA}"],
        "\u{05E8}\u{05D5}\u{05EA}\u{05D9}": ["\u{05E9}\u{05E8}\u{05D5}\u{05EA}\u{05D9}", "\u{05D5}\u{05E9}\u{05E8}\u{05D5}\u{05EA}\u{05D9}"],
        "\u{05E0}\u{05E2}\u{05D4}": ["\u{05D4}\u{05E0}\u{05E2}\u{05D4}", "\u{05DE}\u{05E0}\u{05E2}\u{05D4}"],
        "\u{05DC}\u{05D9}\u{05D0}\u{05EA}": ["\u{05DE}\u{05DC}\u{05D9}\u{05D0}\u{05EA}"],
        "\u{05D0}\u{05E4}\u{05E8}\u{05EA}": ["\u{05DE}\u{05D0}\u{05E4}\u{05E8}\u{05EA}"],
        "\u{05D2}\u{05D9}\u{05D0}": ["\u{05E9}\u{05D2}\u{05D9}\u{05D0}", "\u{05D5}\u{05E9}\u{05D2}\u{05D9}\u{05D0}", "\u{05D4}\u{05D2}\u{05D9}\u{05D0}"],
        "\u{05D2}\u{05D9}\u{05DC}\u{05D4}": ["\u{05DE}\u{05D2}\u{05D9}\u{05DC}\u{05D4}", "\u{05D5}\u{05DE}\u{05D2}\u{05D9}\u{05DC}\u{05D4}"],
        "\u{05D3}\u{05DC}\u{05D9}\u{05D4}": ["\u{05DE}\u{05D3}\u{05DC}\u{05D9}\u{05D4}", "\u{05D5}\u{05DE}\u{05D3}\u{05DC}\u{05D9}\u{05D4}"],
        "\u{05D7}\u{05D9}\u{05D4}": ["\u{05E9}\u{05D7}\u{05D9}\u{05D4}", "\u{05D5}\u{05E9}\u{05D7}\u{05D9}\u{05D4}", "\u{05D4}\u{05D7}\u{05D9}\u{05D4}", "\u{05D5}\u{05D4}\u{05D7}\u{05D9}\u{05D4}"],
        "\u{05D8}\u{05D5}\u{05D1}\u{05D4}": ["\u{05D4}\u{05D8}\u{05D5}\u{05D1}\u{05D4}", "\u{05D5}\u{05D4}\u{05D8}\u{05D5}\u{05D1}\u{05D4}", "\u{05DC}\u{05D8}\u{05D5}\u{05D1}\u{05D4}", "\u{05D5}\u{05DC}\u{05D8}\u{05D5}\u{05D1}\u{05D4}"],
        "\u{05D9}\u{05D4}\u{05D5}\u{05D3}\u{05D9}\u{05EA}": ["\u{05D4}\u{05D9}\u{05D4}\u{05D5}\u{05D3}\u{05D9}\u{05EA}", "\u{05D5}\u{05D4}\u{05D9}\u{05D4}\u{05D5}\u{05D3}\u{05D9}\u{05EA}"],
        "\u{05D9}\u{05E4}\u{05D4}": ["\u{05D4}\u{05D9}\u{05E4}\u{05D4}", "\u{05D5}\u{05D4}\u{05D9}\u{05E4}\u{05D4}"],
        "\u{05D9}\u{05E8}\u{05D3}\u{05DF}": ["\u{05D4}\u{05D9}\u{05E8}\u{05D3}\u{05DF}", "\u{05D5}\u{05D4}\u{05D9}\u{05E8}\u{05D3}\u{05DF}"],
        "\u{05D9}\u{05E9}\u{05D9}": ["\u{05E9}\u{05D9}\u{05E9}\u{05D9}", "\u{05D5}\u{05E9}\u{05D9}\u{05E9}\u{05D9}", "\u{05E9}\u{05DC}\u{05D9}\u{05E9}\u{05D9}"],
        "\u{05DE}\u{05EA}\u{05DF}": ["\u{05D1}\u{05DE}\u{05EA}\u{05DF}"],
        "\u{05E0}\u{05EA}\u{05D9}": ["\u{05E9}\u{05E0}\u{05EA}\u{05D9}", "\u{05D5}\u{05E9}\u{05E0}\u{05EA}\u{05D9}"],
        "\u{05E1}\u{05EA}\u{05D9}\u{05D5}": ["\u{05D4}\u{05E1}\u{05EA}\u{05D9}\u{05D5}", "\u{05D5}\u{05D4}\u{05E1}\u{05EA}\u{05D9}\u{05D5}", "\u{05D1}\u{05E1}\u{05EA}\u{05D9}\u{05D5}"],
        "\u{05E2}\u{05D5}\u{05DE}\u{05E8}": ["\u{05D4}\u{05E2}\u{05D5}\u{05DE}\u{05E8}", "\u{05D1}\u{05E2}\u{05D5}\u{05DE}\u{05E8}"],
        "\u{05E4}\u{05E8}\u{05D9}": ["\u{05DB}\u{05E4}\u{05E8}\u{05D9}", "\u{05D5}\u{05DB}\u{05E4}\u{05E8}\u{05D9}"],
        "\u{05E6}\u{05D9}\u{05D5}\u{05DF}": ["\u{05DC}\u{05E6}\u{05D9}\u{05D5}\u{05DF}", "\u{05D4}\u{05E6}\u{05D9}\u{05D5}\u{05DF}", "\u{05D5}\u{05D4}\u{05E6}\u{05D9}\u{05D5}\u{05DF}"],
        "\u{05E6}\u{05D9}\u{05DC}\u{05D4}": ["\u{05D4}\u{05E6}\u{05D9}\u{05DC}\u{05D4}", "\u{05D5}\u{05D4}\u{05E6}\u{05D9}\u{05DC}\u{05D4}", "\u{05DE}\u{05E6}\u{05D9}\u{05DC}\u{05D4}"],
        "\u{05E7}\u{05E8}\u{05DF}": ["\u{05E9}\u{05E7}\u{05E8}\u{05DF}", "\u{05D5}\u{05E9}\u{05E7}\u{05E8}\u{05DF}", "\u{05D4}\u{05E7}\u{05E8}\u{05DF}", "\u{05D5}\u{05D4}\u{05E7}\u{05E8}\u{05DF}"],
        "\u{05E8}\u{05DF}": ["\u{05DE}\u{05E8}\u{05DF}", "\u{05E9}\u{05DE}\u{05E8}\u{05DF}"],
        "\u{05E8}\u{05DD}": ["\u{05DB}\u{05E8}\u{05DD}", "\u{05D5}\u{05DB}\u{05E8}\u{05DD}", "\u{05D1}\u{05E8}\u{05DD}"],
        "\u{05E8}\u{05E4}\u{05D9}": ["\u{05DE}\u{05E8}\u{05E4}\u{05D9}"],
        "\u{05E8}\u{05E2}\u{05E0}\u{05DF}": ["\u{05DC}\u{05E8}\u{05E2}\u{05E0}\u{05DF}", "\u{05DE}\u{05E8}\u{05E2}\u{05E0}\u{05DF}", "\u{05D5}\u{05DE}\u{05E8}\u{05E2}\u{05E0}\u{05DF}"],
        "\u{05E9}\u{05E8}\u{05D5}\u{05DF}": ["\u{05D4}\u{05E9}\u{05E8}\u{05D5}\u{05DF}", "\u{05DB}\u{05E9}\u{05E8}\u{05D5}\u{05DF}", "\u{05D5}\u{05DB}\u{05E9}\u{05E8}\u{05D5}\u{05DF}"],
        "\u{05EA}\u{05DE}\u{05D9}": ["\u{05DB}\u{05EA}\u{05DE}\u{05D9}", "\u{05D5}\u{05DB}\u{05EA}\u{05DE}\u{05D9}"],
        "\u{05D1}\u{05E8}\u{05DB}\u{05D4}": ["\u{05D4}\u{05D1}\u{05E8}\u{05DB}\u{05D4}", "\u{05D5}\u{05D4}\u{05D1}\u{05E8}\u{05DB}\u{05D4}", "\u{05D1}\u{05D1}\u{05E8}\u{05DB}\u{05D4}", "\u{05D5}\u{05D1}\u{05D1}\u{05E8}\u{05DB}\u{05D4}"],
        "\u{05DC}\u{05D9}\u{05DC}\u{05D9}": ["\u{05E9}\u{05DC}\u{05D9}\u{05DC}\u{05D9}", "\u{05D5}\u{05E9}\u{05DC}\u{05D9}\u{05DC}\u{05D9}"],
        "\u{05DC}\u{05D9}\u{05D4}": ["\u{05DB}\u{05DC}\u{05D9}\u{05D4}", "\u{05D5}\u{05DB}\u{05DC}\u{05D9}\u{05D4}"],
        "\u{05DE}\u{05D0}\u{05D9}": ["\u{05D1}\u{05DE}\u{05D0}\u{05D9}", "\u{05D5}\u{05D1}\u{05DE}\u{05D0}\u{05D9}", "\u{05E9}\u{05DE}\u{05D0}\u{05D9}", "\u{05D5}\u{05E9}\u{05DE}\u{05D0}\u{05D9}"],
        "\u{05E0}\u{05D5}\u{05D9}\u{05D4}": ["\u{05D1}\u{05E0}\u{05D5}\u{05D9}\u{05D4}", "\u{05D5}\u{05D1}\u{05E0}\u{05D5}\u{05D9}\u{05D4}", "\u{05E9}\u{05E0}\u{05D5}\u{05D9}\u{05D4}"],
        "\u{05E0}\u{05D5}\u{05D9}": ["\u{05D1}\u{05E0}\u{05D5}\u{05D9}", "\u{05D5}\u{05D1}\u{05E0}\u{05D5}\u{05D9}", "\u{05DE}\u{05E0}\u{05D5}\u{05D9}", "\u{05D5}\u{05DE}\u{05E0}\u{05D5}\u{05D9}", "\u{05E9}\u{05E0}\u{05D5}\u{05D9}"],
        "\u{05E0}\u{05D5}\u{05E8}\u{05D4}": ["\u{05DE}\u{05E0}\u{05D5}\u{05E8}\u{05D4}", "\u{05D5}\u{05DE}\u{05E0}\u{05D5}\u{05E8}\u{05D4}"],
        "\u{05E2}\u{05D5}\u{05D6}": ["\u{05DE}\u{05E2}\u{05D5}\u{05D6}"],
        "\u{05E2}\u{05D9}\u{05D3}\u{05D5}": ["\u{05D4}\u{05E2}\u{05D9}\u{05D3}\u{05D5}", "\u{05D5}\u{05D4}\u{05E2}\u{05D9}\u{05D3}\u{05D5}"],
        "\u{05E2}\u{05D9}\u{05D3}\u{05DF}": ["\u{05D4}\u{05E2}\u{05D9}\u{05D3}\u{05DF}", "\u{05D1}\u{05E2}\u{05D9}\u{05D3}\u{05DF}"],
        "\u{05E6}\u{05D5}\u{05E8}": ["\u{05DE}\u{05E6}\u{05D5}\u{05E8}", "\u{05D5}\u{05DE}\u{05E6}\u{05D5}\u{05E8}"],
        "\u{05E7}\u{05D9}\u{05DD}": ["\u{05D4}\u{05E7}\u{05D9}\u{05DD}", "\u{05D5}\u{05D4}\u{05E7}\u{05D9}\u{05DD}", "\u{05E9}\u{05D4}\u{05E7}\u{05D9}\u{05DD}", "\u{05DC}\u{05D4}\u{05E7}\u{05D9}\u{05DD}", "\u{05DE}\u{05E7}\u{05D9}\u{05DD}", "\u{05D5}\u{05DE}\u{05E7}\u{05D9}\u{05DD}", "\u{05E9}\u{05E7}\u{05D9}\u{05DD}"],
        "\u{05DE}\u{05DC}\u{05DB}\u{05D4}": ["\u{05DE}\u{05DE}\u{05DC}\u{05DB}\u{05D4}", "\u{05D5}\u{05DE}\u{05DE}\u{05DC}\u{05DB}\u{05D4}", "\u{05D4}\u{05DE}\u{05DC}\u{05DB}\u{05D4}", "\u{05D5}\u{05D4}\u{05DE}\u{05DC}\u{05DB}\u{05D4}"],
        "\u{05D0}\u{05D5}\u{05E8}\u{05D4}": ["\u{05D5}\u{05DC}\u{05DB}\u{05D0}\u{05D5}\u{05E8}\u{05D4}"],
        "\u{05D0}\u{05DE}\u{05D9}\u{05EA}\u{05D9}": ["\u{05D4}\u{05D0}\u{05DE}\u{05D9}\u{05EA}\u{05D9}", "\u{05D5}\u{05D4}\u{05D0}\u{05DE}\u{05D9}\u{05EA}\u{05D9}"],
        "\u{05D1}\u{05DC}\u{05D4}": ["\u{05DE}\u{05D1}\u{05DC}\u{05D4}", "\u{05D5}\u{05DE}\u{05D1}\u{05DC}\u{05D4}"],
        "\u{05D3}\u{05D5}\u{05E8}": ["\u{05DB}\u{05D3}\u{05D5}\u{05E8}", "\u{05D5}\u{05DB}\u{05D3}\u{05D5}\u{05E8}", "\u{05D4}\u{05D3}\u{05D5}\u{05E8}", "\u{05D5}\u{05D4}\u{05D3}\u{05D5}\u{05E8}"],
        "\u{05D3}\u{05D5}\u{05E8}\u{05D9}": ["\u{05DB}\u{05D3}\u{05D5}\u{05E8}\u{05D9}", "\u{05D5}\u{05DB}\u{05D3}\u{05D5}\u{05E8}\u{05D9}"],
        "\u{05D4}\u{05D2}\u{05E8}": ["\u{05DE}\u{05D4}\u{05D2}\u{05E8}", "\u{05D5}\u{05DE}\u{05D4}\u{05D2}\u{05E8}"],
        "\u{05D4}\u{05DC}\u{05DF}": ["\u{05DC}\u{05D4}\u{05DC}\u{05DF}", "\u{05D5}\u{05DC}\u{05D4}\u{05DC}\u{05DF}", "\u{05E9}\u{05DC}\u{05D4}\u{05DC}\u{05DF}"],
        "\u{05D5}\u{05E8}\u{05D3}\u{05D4}": ["\u{05D4}\u{05D5}\u{05E8}\u{05D3}\u{05D4}", "\u{05D5}\u{05D4}\u{05D5}\u{05E8}\u{05D3}\u{05D4}", "\u{05DC}\u{05D4}\u{05D5}\u{05E8}\u{05D3}\u{05D4}"],
        "\u{05D9}\u{05E2}\u{05E8}\u{05D4}": ["\u{05E9}\u{05D9}\u{05E2}\u{05E8}\u{05D4}", "\u{05D5}\u{05E9}\u{05D9}\u{05E2}\u{05E8}\u{05D4}"],
        "\u{05DC}\u{05D1}": ["\u{05DB}\u{05DC}\u{05D1}", "\u{05D5}\u{05DB}\u{05DC}\u{05D1}", "\u{05E9}\u{05DC}\u{05D1}", "\u{05D5}\u{05E9}\u{05DC}\u{05D1}"],
        "\u{05E1}\u{05D5}\u{05E4}\u{05D9}": ["\u{05D4}\u{05E1}\u{05D5}\u{05E4}\u{05D9}", "\u{05D5}\u{05D4}\u{05E1}\u{05D5}\u{05E4}\u{05D9}", "\u{05D1}\u{05E1}\u{05D5}\u{05E4}\u{05D9}"],
        "\u{05E9}\u{05D0}\u{05D5}\u{05DC}": ["\u{05DC}\u{05E9}\u{05D0}\u{05D5}\u{05DC}", "\u{05D5}\u{05DC}\u{05E9}\u{05D0}\u{05D5}\u{05DC}"],
        "\u{05E9}\u{05D5}\u{05DF}": ["\u{05DC}\u{05E9}\u{05D5}\u{05DF}", "\u{05D5}\u{05DC}\u{05E9}\u{05D5}\u{05DF}", "\u{05E9}\u{05E9}\u{05D5}\u{05DF}", "\u{05E9}\u{05DE}\u{05E9}\u{05D5}\u{05DF}"],
        "\u{05E8}\u{05E0}\u{05D9}": ["\u{05E9}\u{05DE}\u{05E8}\u{05E0}\u{05D9}"],
        "\u{05EA}\u{05E8}\u{05E6}\u{05D4}": ["\u{05E9}\u{05EA}\u{05E8}\u{05E6}\u{05D4}", "\u{05D5}\u{05E9}\u{05EA}\u{05E8}\u{05E6}\u{05D4}"],
        "\u{05E2}\u{05DC}\u{05D9}": ["\u{05D1}\u{05E2}\u{05DC}\u{05D9}", "\u{05D5}\u{05D1}\u{05E2}\u{05DC}\u{05D9}", "\u{05E9}\u{05D1}\u{05E2}\u{05DC}\u{05D9}"],
        "\u{05D7}\u{05E1}\u{05DF}": ["\u{05DE}\u{05D7}\u{05E1}\u{05DF}", "\u{05D5}\u{05DE}\u{05D7}\u{05E1}\u{05DF}"],
        "\u{05E7}\u{05E8}\u{05D9}\u{05DF}": ["\u{05DC}\u{05D4}\u{05E7}\u{05E8}\u{05D9}\u{05DF}", "\u{05DE}\u{05E7}\u{05E8}\u{05D9}\u{05DF}"],
        // Arabic names hiding in everyday words: "actual" (so Ali), "at the
        // age of" (with Omar), "with hope", "in good (faith)"; and names that
        // start with the article's letters: "to despair" (Elias), "for the
        // important" (Ilham).
        "علي": ["فعلي"],
        "عمر": ["بعمر"],
        "امل": ["بامل", "كامل", "وكامل"],
        "حسن": ["بحسن"],
        "الياس": ["للياس"],
        "الهام": ["للهام"],
        // "Generous" (so Reem), "we have" (Dina), India (Hind), "her
        // mouth" (Maha).
        "ريم": ["كريم", "وكريم", "فكريم"],
        "دينا": ["لدينا", "ولدينا", "فلدينا"],
        "هند": ["الهند", "والهند", "بالهند", "للهند"],
        "مها": ["فمها"],
        // Russian and Ukrainian names whose case forms spell a common word:
        // "hello" on the phone (Alla), "when" (Kolya), "ago" and "that's
        // why" (Toma), "cute" and "dear" (Mila), "on the left" (Lev).
        "алла": ["алло"],
        "коля": ["коли"],
        "тома": ["тому"],
        "мила": ["мило", "милой"],
        "лев": ["левом"],
        // "Need" (Nadya), "any" (Lyuba), "bones" (Kostya), "that's why"
        // (Tom), "data" (Dana), "people" (Lyuda), "has" (Maya).
        "надя": ["надо"],
        "люба": ["любой"],
        "костя": ["костей"],
        "том": ["тому"],
        "дана": ["дано", "дані"],
        "женя": ["жена", "жены", "жену", "женой"],
        "люда": ["люди", "людей"],
        "леся": ["леса", "лесу"],
        "нина": ["нині"],
        "мая": ["має", "маю"],
        "рада": ["ради"],
        "ната": ["нато"],
        "аня": ["ані"],
    ]

    /// The Hebrew geresh, and the plain and typographic apostrophes a
    /// transcript sometimes uses in its place, when they mark a diminutive
    /// nickname ending glued straight onto a word with no space — "savta'le"
    /// ("grandma," affectionately), written "סבתא'לה". `normalize` treats
    /// this the same as any other punctuation and drops it, which would
    /// make "סבתא'לה" indistinguishable from a genuine suffix change like
    /// "סבתאות" ("grandmas") once every letter after the stem is kept; a
    /// diminutive ending must instead be told apart by the marker actually
    /// being there in the caption.
    static let diminutiveMarkers: Set<Unicode.Scalar> = ["\u{05F3}", "'", "\u{2019}"]

    /// `normalize`, but cut at the first diminutive marker instead of
    /// dropping it, so "סבתא'לה" produces "סבתא" (the stem alone, with
    /// whatever nickname ending followed the marker discarded) rather than
    /// the un-tellable-apart "סבתאלה". Empty when `word` carries no such
    /// marker at all. The same ending is as often written with the mark
    /// after its lamed ("סבתאל'ה"), so a lamed right before a mark that
    /// only "ה" follows also gives the stem without it; the stem with it
    /// stays, for a name that ends in lamed ("מיכל'ה").
    static func diminutiveCores(_ word: String) -> [String] {
        let scalars = word.unicodeScalars
        // A mark opening the word is a quote around it ('savta'le'), not
        // the one before a nickname ending.
        guard let markerIndex = scalars.indices.dropFirst().first(where: { diminutiveMarkers.contains(scalars[$0]) }) else {
            return []
        }
        let core = normalize(String(String.UnicodeScalarView(scalars[..<markerIndex])))
        let ending = normalize(String(String.UnicodeScalarView(scalars[scalars.index(after: markerIndex)...])))
        // "Don't" is no Don and "can't" no Can: that ending is never a nickname's.
        if ending == "t", core.hasSuffix("n") { return [] }
        guard ending == "ה", core.count > 2, core.hasSuffix("ל") else { return [core] }
        return [core, normalize(String(core.dropLast()))]
    }

    /// A short, closed list of affectionate nicknames and alternate
    /// spellings for the everyday address words a reader's alerts are
    /// mostly built from — "savta" ("grandma") and "ima"/"ama" ("mom") —
    /// that do not decompose into the stem plus a marked ending at all, so
    /// the geresh rule above cannot catch them. Kept as an explicit
    /// word-to-word list, never a general suffix or phonetic rule: a
    /// general rule would risk matching an unrelated short configured word
    /// (a name like "דן") against some other short word that happens to
    /// share an ending, which a fixed list tied to the specific
    /// configured word cannot do.
    public static let affectionateVariants: [String: Set<String>] = [
        "סבתא": ["סבתוש", "סבתושה"],
        "אמא": ["אימא"],
        "אימא": ["אמא"],
    ]

    /// The plural, feminine and construct forms of the everyday words the
    /// app suggests as alerts. Endings are otherwise never matched (see
    /// `stripAttachedPrefix`), which left "did you take the medicines?"
    /// and "the doctor (she) said" silent for alerts on "medicine" and
    /// "doctor". A closed list for the same reason as `affectionateVariants`.
    /// A doctor's title is also said and written both in full and as the
    /// abbreviation ("ד״ר", which normalizes to "דר"), so an alert on
    /// "Dr. Cohen" saved one way stayed silent when the caption used the
    /// other. "على" inside a saved phrase may be the name Ali typed with
    /// alef maqsura, so it also finds "علي".
    public static let otherForms: [String: Set<String>] = [
        "תרופה": ["תרופות", "תרופת"],
        "רופא": ["רופאה", "רופאים", "רופאות", "רופאת"],
        "דר": ["דוקטור"],
        "דוקטור": ["דר"],
        "على": ["علي"],
    ]

    static func containsHan(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) || (0x3400...0x4DBF).contains($0.value) || (0x20000...0x323AF).contains($0.value) }
    }

    static func containsHebrew(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0590...0x05FF).contains($0.value) || (0xFB1D...0xFB4F).contains($0.value) }
    }

    /// The app's own suggested everyday words, as said in each language it
    /// offers them in. Only these get inflected endings matched; a name the
    /// reader typed never does ("Dan" must not fire on "dance").
    static let inflectableOfferedWords: Set<String> = {
        var result = Set<String>()
        for word in AlertSuggestions.words {
            for language in UILanguage.allCases where language != .hebrew {
                if let meaning = AlertSuggestions.meaning(of: word, in: language) {
                    result.insert(normalize(meaning))
                }
            }
        }
        return result
    }()

    static let spellingVariants: [String: Set<String>] = ["mom": ["mum", "mommy", "mummy"]]

    static let vowels: Set<Character> = Set("aeiouyаеёиоуыэюяіїєáéíóúàèìòùâêîôûäöüãõ")

    static func isInflectedForm(_ word: String, of phrase: String) -> Bool {
        guard phrase.count >= 4, word != phrase, !containsHebrew(phrase) else { return false }
        // Keep exceptions to the loose ending rule local to the suggested
        // word. A similar ending on a personal name is not evidence against it.
        switch (phrase, word) {
        case ("ліки", "лікар"), ("abuela", "abuelo"), ("abuela", "abuelos"),
             ("medecin", "medecine"), ("medecin", "medecines"): return false
        case ("ліки", "ліками"): return true
        default: break
        }
        var stem = phrase
        if let last = stem.last, vowels.contains(last) { stem.removeLast() }
        return word.hasPrefix(stem) && word.count - stem.count <= 2
    }

    /// The endings a Russian or Ukrainian name takes in a sentence: "Маше"
    /// ("to Masha"), "Ивана" ("Ivan's"), and above all the Ukrainian
    /// vocative, the form she is called by: "Оксано!", "Іване!", "Маріє!".
    /// A saved name stayed silent on all of them. Grouped by how the name
    /// ends: its last vowel, soft sign or й gives way to the ending; a name
    /// ending in a consonant keeps it. A closed list, so "машина" ("car")
    /// is never "Маша".
    static let cyrillicNameEndings: [(drops: Set<Character>, endings: Set<String>)] = [
        (["а", "я"], ["а", "я", "ы", "и", "і", "ї", "е", "є", "у", "ю", "о", "ой", "ей", "ою", "ею", "єю"]),
        (["ь", "й"], ["я", "ю", "е", "и", "і", "ї", "ем", "єм", "єві"]),
        (["о"], ["а", "у", "е", "ом", "ові"]),
    ]

    static let consonantNameEndings: Set<String> = ["а", "у", "е", "і", "ом", "ові", "еві"]

    static func isNameCaseForm(_ word: String, of name: String) -> Bool {
        guard word != name, name.count >= 3, name.unicodeScalars.allSatisfy({ (0x0400...0x04FF).contains($0.value) }), let last = name.last else { return false }
        if everydayWordsNotNames[name]?.contains(word) == true { return false }
        if let group = cyrillicNameEndings.first(where: { $0.drops.contains(last) }) {
            let stem = String(name.dropLast())
            return stem.count >= 2 && group.endings.contains { word == stem + $0 }
        }
        guard !"еиуыэюіїє".contains(last) else { return false }
        return consonantNameEndings.contains { word == name + $0 }
    }

    static let wordsThatTakeNoName: Set<String> = ["לי", "לו", "לה", "לך"]

    static let finalLetters: [Character: Character] = ["ך": "כ", "ם": "מ", "ן": "נ", "ף": "פ", "ץ": "צ"]

    /// Small words that follow a noun far more often than they finish a
    /// name: "שיר לי" ("a song for me") must not read as "שירלי".
    static let wordsThatNeverEndAName: Set<String> = [
        "לי", "לו", "לה", "לך", "לנו", "לכם", "להם", "של", "את", "עם", "על", "אל", "כי", "גם", "זה", "זו", "לא",
        "\u{05DE}\u{05D4}", "\u{05DE}\u{05D9}", "\u{05DB}\u{05DC}",
    ]

    /// A word with each final letter written as its ordinary form, the
    /// shape it takes inside a longer word: "בן" + "ציון" joined is
    /// "בנציון", not "בןציון".
    static func foldingFinalLetters(_ word: String) -> String {
        String(word.map { finalLetters[$0] ?? $0 })
    }

    static func alternateForms(of stem: String) -> Set<String> {
        (affectionateVariants[stem] ?? []).union(otherForms[stem] ?? [])
    }

    /// True if `normalizedWord` is a recognized affectionate form of
    /// `stem`: `stem` itself, `rawWord` with a diminutive marker glued onto
    /// it (see `diminutiveCores`), or one of `affectionateVariants`' fixed
    /// alternate spellings/nicknames for `stem`. `rawWord` is the same
    /// caption word before `normalize` stripped the marker that
    /// distinguishes a nickname ending from a real suffix change.
    public static func isAffectionateVariant(rawWord: String, normalizedWord: String, of stem: String) -> Bool {
        if normalizedWord == stem { return true }
        if diminutiveCores(rawWord).contains(stem) { return true }
        return alternateForms(of: stem).contains(normalizedWord)
    }

    /// `stripAttachedPrefix`, extended to also accept an affectionate
    /// diminutive or alternate-spelling form of `stem` — bare, or behind
    /// one of the attached prepositions ("le-savta'le", "to grandma'le").
    public static func stripAttachedPrefixOrVariant(rawWord: String, normalizedWord: String, leaving stem: String) -> Bool {
        if stripAttachedPrefix(from: normalizedWord, leaving: stem) { return true }
        if hasFinalLetterCandidate(splittingPresentationForms(rawWord)) {
            let typed = typedSpelling(rawWord)
            if typed != normalizedWord, stripAttachedPrefix(from: typed, leaving: stem) { return true }
        }
        // A word with a mark in it can still be a listed nickname: the
        // closing quote of a quoted 'savtush' stopped it being looked up.
        if diminutiveCores(rawWord).contains(where: { stripAttachedPrefix(from: $0, leaving: stem) }) { return true }
        let variants = alternateForms(of: stem)
        return variants.contains(normalizedWord)
            || variants.contains { stripAttachedPrefix(from: normalizedWord, leaving: $0) }
    }
}

/// Finds every place a caption mentions a keyword the reader cares about.
/// Multi-word phrases must match consecutively, whole caption words only
/// (so "Dan" never matches "Dana"), and the attached-prefix rule applies
/// only to a phrase's first word — a caption is far more likely to attach
/// a prefix to the word right after a preposition than in the middle of a
/// fixed phrase. A caption word that is standalone punctuation ("," set
/// off by spaces on both sides) does not break a phrase's consecutive
/// words apart; a real word in between still does. A word said as an
/// affectionate nickname or alternate spelling of a phrase's word ("סבתא'לה",
/// "סבתוש" or "אימא" for "סבתא"/"אמא") still matches; see
/// `HebrewText.isAffectionateVariant`.
public struct KeywordAlertMatcher: Sendable, Equatable {
    public var alerts: [KeywordAlert]
    /// The caption language (for example "fr-FR"), which decides the
    /// language-specific forms a name takes; empty when unknown.
    public var captionLanguage: String

    public init(alerts: [KeywordAlert], captionLanguage: String = "") {
        self.alerts = alerts
        self.captionLanguage = captionLanguage
    }

    /// The matches on a line still being written. A live pass that stops
    /// mid-word ends on the model's ellipsis ("הטל..." on its way to
    /// "הטלפון", the phone), and the stub can read as a name: over 6,602
    /// live passes on broadcast speech it buzzed for "טל" once, with
    /// nobody called. The stub is left out until a later pass or the
    /// finished line says the whole word; of the 16 names really said
    /// there, 15 buzzed on the same pass as before and one 0.6 s later.
    public func matches(inLiveText text: String) -> [KeywordMatch] {
        guard hasEnabledAlert else { return [] }
        return matches(in: Self.droppingCutOffWord(text))
    }

    /// With no alert switched on nothing can match, and the line being
    /// written, which comes again at every word, isn't taken apart at all.
    private var hasEnabledAlert: Bool { alerts.contains(where: \.isEnabled) }

    // Keep a pause on the word before it. Only letters on both sides
    // make a break, leaving numbers and single dots in abbreviations alone.
    fileprivate static func followsPause(_ text: String, at index: String.Index) -> Bool {
        guard index > text.startIndex else { return false }
        var start = text.index(before: index)
        switch text[start] {
        case ",", "\u{060C}", "…": break
        case ".":
            guard text[index] != "." else { return false }
            while start > text.startIndex && text[text.index(before: start)] == "." {
                text.formIndex(before: &start)
            }
            guard text.distance(from: start, to: index) >= 3 else { return false }
        default: return false
        }
        return start > text.startIndex && text[text.index(before: start)].isLetter && text[index].isLetter
    }

    private static func captionWords(_ text: String) -> [Substring] {
        let line = HebrewText.separatingJoiners(HebrewText.removingDirectionMarks(text))
        var words: [Substring] = []
        for raw in line.split(whereSeparator: \.isWhitespace) {
            var start = raw.startIndex
            for index in raw.indices.dropFirst() where followsPause(line, at: index) {
                words.append(line[start..<index])
                start = index
            }
            words.append(line[start..<raw.endIndex])
        }
        return words
    }

    static func droppingCutOffWord(_ text: String) -> String {
        var words = captionWords(text)
        guard let last = words.last, last.hasSuffix("...") || last.hasSuffix("…") else { return text }
        while let word = words.last, HebrewText.normalize(String(word)).isEmpty { words.removeLast() }
        if !words.isEmpty { words.removeLast() }
        return words.joined(separator: " ")
    }

    /// Direction marks are invisible and no part of a word: one standing
    /// alone between the two halves of a split name was a word of its own,
    /// and "savta" written as "sav", a mark and "ta" stayed silent.
    public func matches(in text: String) -> [KeywordMatch] {
        guard hasEnabledAlert else { return [] }
        let captionRaw = Self.captionWords(text)
        var plans: [ExactText: Plan] = [:]
        return matching(captionRaw.map { CaptionWord(raw: String($0)) }) { phrase in
            if let plan = plans[ExactText(phrase)] { return plan }
            let plan = Plan(phrase: phrase)
            plans[ExactText(phrase)] = plan
            return plan
        }
    }

    func matchesAcrossCut(from previous: String, to text: String, live: Bool) -> [KeywordMatch] {
        guard alerts.contains(where: { $0.isEnabled && HebrewText.phraseWords($0.phrase).count > 1 }) else { return [] }
        let caption = Self.captionWords(previous)
        let words = caption.suffix(64)
        let left = words.joined(separator: " ")
        let before = matches(in: left)
        let joined = left + " " + text
        let both = live ? matches(inLiveText: joined) : matches(in: joined)
        // It must start on the left and need something from the right.
        return both.compactMap { hit in
            guard hit.wordIndex < words.count, !before.contains(hit), HebrewText.phraseWords(hit.phrase).count > 1 else { return nil }
            var moved = hit
            moved.wordIndex += caption.count - words.count
            return moved
        }
    }

    /// A saved phrase as matching reads it, worked out once per phrase.
    final class Plan {
        let words: [String]
        let isSingleMona: Bool
        let isHan: Bool
        let isInflectable: Bool
        let variants: Set<String>
        let joined: String
        let gluesPairs: Bool

        init(phrase: String) {
            words = HebrewText.phraseWords(phrase)
            isSingleMona = words.count == 1 && words[0] == "مني" && phrase.unicodeScalars.contains("ى")
            isHan = HebrewText.containsHan(phrase)
            isInflectable = words.count == 1 && HebrewText.inflectableOfferedWords.contains(words[0])
            variants = isInflectable ? HebrewText.spellingVariants[words[0]] ?? [] : []
            joined = HebrewText.foldingFinalLetters(words.joined())
            gluesPairs = words.count == 1 && joined.count >= 4
        }
    }

    /// One caption word, normalized once. Everything kept here follows
    /// from the word itself (and, in `Reading`, the saved phrase and the
    /// caption language), so a word kept from the pass before
    /// (`KeywordAlertReader`) matches exactly as one worked out anew.
    final class CaptionWord {
        let raw: String
        let normalized: String
        let trimmed: String
        let blocksNameJoin: Bool
        /// Read with `HebrewText.normalize`, as `droppingCutOffWord` reads
        /// the words after a cut-off one.
        private(set) lazy var isBlank: Bool = HebrewText.normalize(raw).isEmpty
        private var readings: [String: Reading] = [:]

        init(raw: String) {
            self.raw = raw
            normalized = HebrewText.normalizeCaptionWord(raw)
            trimmed = KeywordAlertMatcher.trimmingEdgePunctuation(raw)
            let last = raw.last { !"\"'”’»›)]}\u{05F3}\u{05F4}".contains($0) }
            blocksNameJoin = last.map { ".!?\u{2026},\u{060C}".contains($0) } ?? false
        }

        func reading(for phrase: String, _ plan: Plan, language: String) -> Reading {
            if let known = readings[phrase] { return known }
            let made = Reading(self, plan, language: language)
            readings[phrase] = made
            return made
        }
    }

    /// A caption word as one saved phrase reads it: "l'Anne" is the
    /// article and the name, so for an alert on Anne the word reads as the
    /// name, unless the saved phrase itself has the fused spelling (a name
    /// like "D'Arcy").
    final class Reading {
        let raw: String
        let normalized: String
        private let plan: Plan
        private let language: String
        private var continuing: [Bool?]
        private var gluedTo: String?
        private var gluesName = false

        init(_ word: CaptionWord, _ plan: Plan, language: String) {
            let rest = plan.words.contains(word.normalized) ? nil : HebrewText.withoutElidedWord(word.raw, captionLanguage: language)
            raw = rest ?? word.raw
            normalized = rest.map(HebrewText.normalizeCaptionWord) ?? word.normalized
            self.plan = plan
            self.language = language
            continuing = Array(repeating: nil, count: plan.words.count)
        }

        /// The whole word is the one saved word, inflected or in one of
        /// its name forms.
        private(set) lazy var isWholeForm: Bool = plan.isInflectable
            ? plan.variants.contains(normalized) || HebrewText.isInflectedForm(normalized, of: plan.words[0])
            : HebrewText.isNameCaseForm(normalized, of: plan.words[0])
                || HebrewText.isLatinNameWithS(normalized, of: plan.words[0], captionLanguage: language)

        // "From me" also follows "and" or "so". A full name or an
        // alert explicitly saved with ya still accepts either spelling.
        private var isFromMe: Bool {
            (normalized == "مني" || normalized == "ومني" || normalized == "فمني") && raw.unicodeScalars.contains("ي")
        }

        private(set) lazy var startsPhrase: Bool = !(plan.isSingleMona && isFromMe) && (
            HebrewText.stripAttachedPrefixOrVariant(rawWord: raw, normalizedWord: normalized, leaving: plan.words[0])
                || HebrewText.startsSavedPhrase(normalized, stem: plan.words[0], wordCount: plan.words.count)
        )

        private(set) lazy var isJoinedPair: Bool =
            HebrewText.stripAttachedPrefix(from: HebrewText.foldingFinalLetters(normalized), leaving: plan.joined)

        func continuesPhrase(_ offset: Int) -> Bool {
            if let known = continuing[offset] { return known }
            let found = HebrewText.isAffectionateVariant(rawWord: raw, normalizedWord: normalized, of: plan.words[offset])
            continuing[offset] = found
            return found
        }

        /// Kept for the word after it by that word's text, not the word
        /// itself, so kept words don't hold on to one another.
        func gluesWith(_ next: Reading) -> Bool {
            if let gluedTo, gluedTo.utf8.elementsEqual(next.normalized.utf8) { return gluesName }
            gluesName = HebrewText.stripAttachedPrefix(
                from: HebrewText.foldingFinalLetters(normalized + next.normalized), leaving: plan.joined
            )
            gluedTo = next.normalized
            return gluesName
        }
    }

    /// The matches among `caption`, the line's words split at spaces and
    /// word joiners or pauses, with direction marks taken out.
    func matching(_ caption: [CaptionWord], plan planFor: (String) -> Plan) -> [KeywordMatch] {
        // One entry per caption word, even one of pure punctuation that
        // normalizes to the empty string, so a word's index always means
        // the same thing for its raw and normalized forms.
        guard !caption.isEmpty else { return [] }

        var unordered: [(match: KeywordMatch, sequence: Int)] = []
        var repeatedInOneWord = Set<Int>()
        var sequence = 0
        for alert in alerts where alert.isEnabled {
            let plan = planFor(alert.phrase)
            let phraseWords = plan.words
            // No skipping a line with fewer words than the phrase: a name
            // saved as two words can be the whole line written as one.
            guard !phraseWords.isEmpty else { continue }
            func read(_ index: Int) -> Reading {
                caption[index].reading(for: alert.phrase, plan, language: captionLanguage)
            }

            if plan.isHan {
                for hit in Self.substringMatches(of: phraseWords.joined(separator: " "), in: caption.indices.map { read($0).normalized }) {
                    let match = KeywordMatch(alertID: alert.id, phrase: alert.phrase, matchedText: hit.text, wordIndex: hit.wordIndex)
                    unordered.append((match, sequence))
                    repeatedInOneWord.insert(sequence)
                    sequence += 1
                }
                continue
            }

            if phraseWords.count == 1 {
                for index in caption.indices where read(index).isWholeForm {
                    let match = KeywordMatch(alertID: alert.id, phrase: alert.phrase, matchedText: caption[index].trimmed, wordIndex: index)
                    unordered.append((match, sequence))
                    sequence += 1
                }
            }

            for start in caption.indices {
                guard read(start).startsPhrase else { continue }
                // A caption word that is pure punctuation ("," on its own,
                // surrounded by spaces) normalizes to the empty string; a
                // phrase's later words must still be found consecutively
                // past it, so it is skipped rather than treated as a real
                // word that breaks the phrase. A real filler word never
                // normalizes to empty, so it still blocks the match below.
                var cursor = start
                var isFullMatch = true
                for offset in 1..<phraseWords.count {
                    cursor += 1
                    while cursor < caption.count && read(cursor).normalized.isEmpty {
                        cursor += 1
                    }
                    guard cursor < caption.count, read(cursor).continuesPhrase(offset) else {
                        isFullMatch = false
                        break
                    }
                }
                guard isFullMatch else { continue }

                let matchedText = caption[start...cursor].map(\.trimmed).filter { !$0.isEmpty }.joined(separator: " ")
                let match = KeywordMatch(alertID: alert.id, phrase: alert.phrase, matchedText: matchedText, wordIndex: start)
                unordered.append((match, sequence))
                sequence += 1
            }

            // A two-part name is written both as one word and as two
            // ("בנציון", "בן ציון", "בן-ציון"): whichever way it was saved,
            // the caption may use the other.
            if phraseWords.count == 2 {
                for index in caption.indices where read(index).isJoinedPair {
                    let match = KeywordMatch(alertID: alert.id, phrase: alert.phrase, matchedText: caption[index].trimmed, wordIndex: index)
                    unordered.append((match, sequence))
                    sequence += 1
                }
            } else if plan.gluesPairs {
                // A pair is glued only when neither word was the name by
                // itself: "shel savta" (Grandma's) also glued into a
                // she-le-savta prefix chain, so one mention was two matches,
                // two notifications and two buzzes on a locked phone.
                let alone = Set(unordered.filter { $0.0.alertID == alert.id }.map { $0.0.wordIndex })
                for index in caption.indices.dropLast() where !alone.contains(index) && !alone.contains(index + 1) {
                    let word = read(index)
                    let next = read(index + 1)
                    guard !word.normalized.isEmpty, !next.normalized.isEmpty,
                          !HebrewText.wordsThatTakeNoName.contains(word.normalized),
                          !HebrewText.wordsThatNeverEndAName.contains(next.normalized),
                          !caption[index].blocksNameJoin,
                          word.gluesWith(next) else { continue }
                    let matchedText = caption[index].trimmed + " " + caption[index + 1].trimmed
                    let match = KeywordMatch(alertID: alert.id, phrase: alert.phrase, matchedText: matchedText, wordIndex: index)
                    unordered.append((match, sequence))
                    sequence += 1
                }
            }
        }

        // Matches are found alert-by-alert above, but callers want them in
        // caption order regardless of which alert fired; `sequence` breaks
        // ties deterministically for two alerts that match at the same
        // word (rather than relying on `sorted` being a stable sort).
        // Two alerts that found exactly the same words at the same place
        // are one mention: a list holding both spellings of a two-part name
        // (each now matches the other) buzzed and notified twice for it.
        var seen = Set<String>()
        return unordered
            .sorted { $0.match.wordIndex != $1.match.wordIndex ? $0.match.wordIndex < $1.match.wordIndex : $0.sequence < $1.sequence }
            .filter { repeatedInOneWord.contains($0.sequence) || seen.insert("\($0.match.wordIndex) \($0.match.matchedText)").inserted }
            .map(\.match)
    }

    private static let commonSurnames = Set("王李张刘陈杨黄赵吴周徐孙马朱胡郭何高林罗郑梁谢宋唐许韩冯邓曹彭曾肖田董袁潘于蒋蔡余杜叶程苏魏吕丁任沈姚卢姜崔钟谭陆汪范金石廖贾夏韦付方白邹孟熊秦邱江尹薛闫段雷侯龙史陶黎贺顾毛郝龚邵万钱严覃武戴莫孔向汤")
    private static let titleWords: Set<String> = ["老师", "医生", "大夫", "先生", "女士", "小姐", "阿姨", "叔叔", "同学", "师傅", "老板", "经理", "主任", "护士", "爷爷", "奶奶", "姐", "哥"]
    private static let longerWordPairs: Set<String> = ["明星"]

    // A name inside a longer Chinese word or a different person's name is not
    // a call; a surname character only counts when it starts a run of Chinese
    // characters ("谢谢小明" keeps its match). The rule is identical on both phones; when unsure it matches.
    private static func containsHan(_ character: Character) -> Bool { HebrewText.containsHan(String(character)) }

    private static func isWholeChineseName(_ target: [Character], in line: [Character], at position: Int) -> Bool {
        if position > 0, let first = target.first, !titleWords.contains(String(target)), !commonSurnames.contains(first), commonSurnames.contains(line[position - 1]),
           position == 1 || !containsHan(line[position - 2]) {
            return false
        }
        let end = position + target.count
        if end < line.count, let last = target.last, longerWordPairs.contains(String([last, line[end]])) {
            return false
        }
        return true
    }

    private static func substringMatches(of phrase: String, in normalizedWords: [String]) -> [(text: String, wordIndex: Int)] {
        var line: [Character] = []
        var starts: [(offset: Int, index: Int)] = []
        for (index, word) in normalizedWords.enumerated() where !word.isEmpty {
            if !line.isEmpty { line.append(" ") }
            starts.append((line.count, index))
            line.append(contentsOf: word)
        }
        let target = Array(phrase)
        var hits: [(text: String, wordIndex: Int)] = []
        var position = 0
        while !target.isEmpty, position + target.count <= line.count {
            if Array(line[position..<position + target.count]) == target,
               isWholeChineseName(target, in: line, at: position) {
                hits.append((phrase, starts.last { $0.offset <= position }?.index ?? 0))
                position += target.count
            } else {
                position += 1
            }
        }
        return hits
    }

    /// Strips only leading and trailing punctuation/symbol characters, leaving
    /// case and niqqud untouched, so `matchedText` reads as the word actually
    /// looked in the caption ("savta" out of "\"savta\"" or "savta,") rather
    /// than the fully normalized comparison form.
    private static func trimmingEdgePunctuation(_ word: String) -> String {
        var scalars = Array(word.unicodeScalars)
        func isEdgeCharacter(_ scalar: Unicode.Scalar) -> Bool {
            CharacterSet.punctuationCharacters.contains(scalar) || CharacterSet.symbols.contains(scalar)
        }
        while let first = scalars.first, isEdgeCharacter(first) {
            scalars.removeFirst()
        }
        while let last = scalars.last, isEdgeCharacter(last) {
            scalars.removeLast()
        }
        return String(String.UnicodeScalarView(scalars))
    }
}

/// `KeywordAlertMatcher` for the line being written, keeping the words it
/// has read. The engine sends that line again with every new word, and
/// working out every word again, for every alert, made a word cost more
/// the longer the line: about 390 KB on a line of a hundred Hebrew words
/// with one name saved. A word at the same place as on the pass before,
/// or read recently, is taken as it was, so only the new word is read.
/// Everything kept follows from the word, the saved phrase and the
/// caption language, so it finds exactly what the matcher finds; lines it
/// can't split in place the same way the matcher does go to the matcher.
/// Not for use from more than one thread at a time.
final class KeywordAlertReader {
    /// Words kept between passes; a line holds far fewer.
    static let keptWords = 512

    private var language: String?
    private var plans: [ExactText: KeywordAlertMatcher.Plan] = [:]
    private var known: [ExactText: KeywordAlertMatcher.CaptionWord] = [:]
    private var lastCaption: [KeywordAlertMatcher.CaptionWord] = []

    /// `matcher.matches(in:)`.
    func matches(in text: String, with matcher: KeywordAlertMatcher) -> [KeywordMatch] {
        guard matcher.alerts.contains(where: \.isEnabled) else { return [] }
        guard let words = words(of: text, language: matcher.captionLanguage) else { return matcher.matches(in: text) }
        return matcher.matching(words, plan: plan)
    }

    /// `matcher.matches(inLiveText:)`: a live pass that ends in a cut-off
    /// word leaves it out, as `KeywordAlertMatcher.droppingCutOffWord`
    /// does.
    func matches(inLiveText text: String, with matcher: KeywordAlertMatcher) -> [KeywordMatch] {
        guard matcher.alerts.contains(where: \.isEnabled) else { return [] }
        guard var words = words(of: text, language: matcher.captionLanguage) else { return matcher.matches(inLiveText: text) }
        if let last = words.last, last.raw.hasSuffix("...") || last.raw.hasSuffix("…") {
            while let word = words.last, word.isBlank { words.removeLast() }
            if !words.isEmpty { words.removeLast() }
            // The matcher joins the words it keeps with spaces and splits
            // them again; a word that would join the space next to it
            // into one character goes there to come out the same.
            guard words.allSatisfy(Self.standsApart) else { return matcher.matches(inLiveText: text) }
        }
        return matcher.matching(words, plan: plan)
    }

    private func plan(_ phrase: String) -> KeywordAlertMatcher.Plan {
        if let known = plans[ExactText(phrase)] { return known }
        if plans.count >= Self.keptWords { plans = [:] }
        let made = KeywordAlertMatcher.Plan(phrase: phrase)
        plans[ExactText(phrase)] = made
        return made
    }

    /// The words of `text` as `KeywordAlertMatcher.matches(in:)` splits
    /// them, each the same object as the pass before's word at that place
    /// when it reads the same. The matcher splits the line into characters
    /// after taking direction marks out and turning word joiners into
    /// spaces; a joiner is a character of its own as a space is, so the
    /// line's own characters are the same, and a character that starts
    /// with a space or a joiner is between words. Nil for a line with a
    /// direction mark, or with a joiner inside a character, which the
    /// matcher then reads.
    private func words(of text: String, language: String) -> [KeywordAlertMatcher.CaptionWord]? {
        if language != self.language {
            self.language = language
            known = [:]
            lastCaption = []
        }
        for scalar in text.unicodeScalars where HebrewText.directionMarks.contains(scalar) { return nil }
        var words: [KeywordAlertMatcher.CaptionWord] = []
        words.reserveCapacity(lastCaption.count + 1)
        var start: String.Index?
        var index = text.startIndex
        while index < text.endIndex {
            let next = text.index(after: index)
            let scalars = text.unicodeScalars[index..<next]
            if Self.separates(scalars.first!) {
                if let from = start { words.append(word(text, from..<index, at: words.count)) }
                start = nil
            } else {
                for scalar in scalars.dropFirst() where HebrewText.wordJoiners.contains(scalar) { return nil }
                if let from = start, KeywordAlertMatcher.followsPause(text, at: index) {
                    words.append(word(text, from..<index, at: words.count))
                    start = index
                } else if start == nil {
                    start = index
                }
            }
            index = next
        }
        if let from = start { words.append(word(text, from..<text.endIndex, at: words.count)) }
        lastCaption = words
        return words
    }

    private func word(_ text: String, _ range: Range<String.Index>, at position: Int) -> KeywordAlertMatcher.CaptionWord {
        if position < lastCaption.count, lastCaption[position].raw.utf8.elementsEqual(text.utf8[range]) {
            return lastCaption[position]
        }
        let key = ExactText(String(text[range]))
        if let kept = known[key] { return kept }
        if known.count >= Self.keptWords { known = [:] }
        let made = KeywordAlertMatcher.CaptionWord(raw: key.text)
        known[key] = made
        return made
    }

    private static func separates(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.isWhitespace || HebrewText.wordJoiners.contains(scalar)
    }

    /// A word that starts with a letter a space before it would take in,
    /// or ends with one that takes in the space after it, is read by the
    /// matcher: those are marks, the few letters that join as marks do,
    /// zero-width joiners, emoji modifiers and tags, and the signs written
    /// before a number or a letter (Prepend).
    private static func standsApart(_ word: KeywordAlertMatcher.CaptionWord) -> Bool {
        guard let first = word.raw.unicodeScalars.first, let last = word.raw.unicodeScalars.last else { return true }
        switch first.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark: return false
        default: break
        }
        switch first.value {
        case 0x0E33, 0x0EB3, 0x200C, 0x200D, 0xFF9E, 0xFF9F, 0x1F3FB...0x1F3FF, 0xE0020...0xE007F: return false
        default: break
        }
        switch last.value {
        case 0x0600...0x0605, 0x06DD, 0x070F, 0x0890, 0x0891, 0x08E2, 0x0D4E, 0x11000...0x11FFF: return false
        default: return true
        }
    }
}

/// A string as a dictionary key that tells apart two ways of writing the
/// same letters (an accent as one character or as two), which `String`'s
/// own equality takes as one: a word kept under one would hand out the
/// other's spelling.
struct ExactText: Hashable {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    static func == (lhs: ExactText, rhs: ExactText) -> Bool {
        lhs.text.utf8.elementsEqual(rhs.text.utf8)
    }

    func hash(into hasher: inout Hasher) {
        for byte in text.utf8 { hasher.combine(byte) }
    }
}

/// Suppresses repeat alerts on the same match as a caption's partial
/// updates keep arriving for one utterance ("hayom" → "hayom savta" →
/// "hayom savta achla" — "today" → "today grandma" → "today grandma ate"):
/// without this, buzzing/highlighting would fire again on every single
/// token the engine emits for the same utterance instead of once when the
/// keyword first appears.
///
/// Counted per word rather than keyed on its position: a later pass that
/// drops a filler word earlier in the sentence moves "savta" from the
/// third word to the second, and by position that read as a new mention,
/// a second buzz for one she already heard. The second "savta" in a line
/// is still a second mention.
public struct KeywordAlertDeduplicator: Sendable {

    /// How many utterances' worth of "already reported" state to keep.
    /// A live-captioning session can run for hours, and nothing ever tells
    /// this type an utterance is done with for good (an engine's "final"
    /// marker can be missed, see `CaptionStabilizer`) — without a cap this
    /// dictionary would grow for the whole conversation. Bounding it to
    /// recent utterances only re-fires an alert for one that scrolled far
    /// out of view, which is a cosmetic edge case, not a correctness one.
    public static let maxTrackedUtterances = 64

    /// For each utterance, how many mentions of each word were reported.
    private var reportedByUtterance: [UUID: [UUID: Int]] = [:]
    /// Oldest-first order of tracked utterance ids, used only to know
    /// which one to evict once the cap is hit.
    private var trackingOrder: [UUID] = []

    public init() {}

    @discardableResult
    public mutating func newMatches(utteranceID: UUID, matches: [KeywordMatch]) -> [KeywordMatch] {
        var reportedCounts = reportedByUtterance[utteranceID] ?? [:]
        let isNewUtterance = reportedByUtterance[utteranceID] == nil

        var fresh: [KeywordMatch] = []
        var seenThisPass: [UUID: Int] = [:]
        for match in matches.sorted(by: { $0.wordIndex < $1.wordIndex }) {
            let ordinal = seenThisPass[match.alertID, default: 0]
            seenThisPass[match.alertID] = ordinal + 1
            if ordinal >= reportedCounts[match.alertID, default: 0] {
                fresh.append(match)
            }
        }
        for (alertID, count) in seenThisPass {
            reportedCounts[alertID] = max(reportedCounts[alertID, default: 0], count)
        }
        reportedByUtterance[utteranceID] = reportedCounts

        if isNewUtterance {
            trackingOrder.append(utteranceID)
            if trackingOrder.count > Self.maxTrackedUtterances {
                let oldest = trackingOrder.removeFirst()
                reportedByUtterance.removeValue(forKey: oldest)
            }
        }
        return fresh
    }

    public mutating func forget(utteranceID: UUID) {
        reportedByUtterance.removeValue(forKey: utteranceID)
        trackingOrder.removeAll { $0 == utteranceID }
    }

    public mutating func forgetAll() {
        reportedByUtterance.removeAll()
        trackingOrder.removeAll()
    }
}

/// Whether a keyword said again should get her attention again.
///
/// Her name is the most common keyword, and at a family dinner it is said
/// over and over. A buzz, the "ne'emar: ..." ("said: ...") pill and a
/// VoiceOver announcement every time would soon be switched off altogether.
/// So each word gets her attention at most once every `cooldownSeconds`;
/// every line it is said in is still highlighted with a bell, so nothing is
/// lost scrolling back. Shorter than the 30 seconds between notifications:
/// someone repeating her name because she didn't react is exactly when the
/// buzz helps.
public struct KeywordAttentionPolicy: Sendable, Equatable {
    public var cooldownSeconds: TimeInterval
    private var lastAttentionAt: [UUID: TimeInterval] = [:]

    public init(cooldownSeconds: TimeInterval = 15) {
        self.cooldownSeconds = cooldownSeconds
    }

    /// Whether this hit should buzz and show, recording it if so.
    public mutating func claimAttention(for hit: KeywordHit) -> Bool {
        let alertID = hit.match.alertID
        // See `SoundEventPolicy.evaluate`: a clock set back must not
        // silence her name for as long as it was set back.
        if let last = lastAttentionAt[alertID], hit.timestamp >= last, hit.timestamp - last < cooldownSeconds {
            return false
        }
        lastAttentionAt[alertID] = hit.timestamp
        return true
    }
}
