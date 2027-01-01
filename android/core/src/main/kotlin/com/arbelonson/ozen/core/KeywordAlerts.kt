package com.arbelonson.ozen.core

import java.text.BreakIterator
import java.text.Normalizer
import java.util.Locale
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put

/**
 * One word or phrase the reader has asked to be alerted about: her own name,
 * a grandchild's name, "ambulans" ("ambulance"), "trufa" ("medicine"). Kept
 * as plain data (no matching logic here) so it can be stored as JSON and
 * edited from a simple list screen.
 */
data class KeywordAlert(
    val id: UUID = UUID.randomUUID(),
    var phrase: String,
    var isEnabled: Boolean = true,
) {
    fun toJson(): String = buildJsonObject {
        put("id", id.toString().uppercase(Locale.ROOT))
        put("phrase", phrase)
        put("isEnabled", isEnabled)
    }.toString()

    companion object {
        /**
         * Tolerant like the settings: an alert saved before the enable/disable
         * toggle existed has no `isEnabled` key at all, and that must not be
         * treated as "off" - it behaves like a freshly created alert, which
         * defaults to on.
         */
        fun fromJson(json: String): KeywordAlert {
            val container = Json.parseToJsonElement(json).jsonObject
            val id = container["id"]?.jsonPrimitive?.takeIf { it.isString }?.content?.let { UUID.fromString(it) }
                ?: throw IllegalArgumentException("a keyword alert needs an id")
            val phrase = container["phrase"]?.jsonPrimitive?.takeIf { it.isString }?.content
                ?: throw IllegalArgumentException("a keyword alert needs a phrase")
            val enabled = (container["isEnabled"] as? JsonPrimitive)?.takeIf { !it.isString }?.content?.toBooleanStrictOrNull()
            return KeywordAlert(id, phrase, enabled ?: true)
        }
    }
}

/**
 * One place a keyword was found in a caption: which alert fired, the alert's
 * own phrase (for display), the text as it actually appeared in the caption
 * (which may carry an attached prefix, e.g. "le-savta" - "to grandma"), and
 * the index of its first word within the caption's word list, used by
 * [KeywordAlertDeduplicator] to tell a repeated partial update from a
 * genuinely new occurrence.
 */
data class KeywordMatch(
    var alertID: UUID,
    var phrase: String,
    var matchedText: String,
    var wordIndex: Int,
)

private fun graphemesOf(text: String): List<String> {
    val iterator = BreakIterator.getCharacterInstance(Locale.ROOT)
    iterator.setText(text)
    val result = mutableListOf<String>()
    var start = iterator.first()
    var end = iterator.next()
    while (end != BreakIterator.DONE) {
        result.add(text.substring(start, end))
        start = end
        end = iterator.next()
    }
    return result
}

private fun isKeywordWhitespace(codePoint: Int): Boolean =
    codePoint in 0x09..0x0D || codePoint == 0x20 || codePoint == 0x85 || codePoint == 0xA0 || codePoint == 0x1680 ||
        codePoint in 0x2000..0x200A || codePoint == 0x2028 || codePoint == 0x2029 || codePoint == 0x202F ||
        codePoint == 0x205F || codePoint == 0x3000

private fun splitOnKeywordWhitespace(text: String): List<String> {
    val words = mutableListOf<String>()
    val current = StringBuilder()
    text.codePoints().forEach { codePoint ->
        if (isKeywordWhitespace(codePoint)) {
            if (current.isNotEmpty()) words.add(current.toString())
            current.setLength(0)
        } else {
            current.appendCodePoint(codePoint)
        }
    }
    if (current.isNotEmpty()) words.add(current.toString())
    return words
}

private fun isKeywordPunctuation(codePoint: Int): Boolean = when (Character.getType(codePoint).toByte()) {
    Character.CONNECTOR_PUNCTUATION, Character.DASH_PUNCTUATION, Character.START_PUNCTUATION,
    Character.END_PUNCTUATION, Character.INITIAL_QUOTE_PUNCTUATION, Character.FINAL_QUOTE_PUNCTUATION,
    Character.OTHER_PUNCTUATION,
    -> true
    else -> false
}

private fun isKeywordSymbol(codePoint: Int): Boolean = when (Character.getType(codePoint).toByte()) {
    Character.MATH_SYMBOL, Character.CURRENCY_SYMBOL, Character.MODIFIER_SYMBOL, Character.OTHER_SYMBOL -> true
    else -> false
}

private fun isKeywordVariationSelector(codePoint: Int): Boolean =
    codePoint in 0x180B..0x180D || codePoint == 0x180F || codePoint in 0xFE00..0xFE0F || codePoint in 0xE0100..0xE01EF

/**
 * This string with only the scalars [keep] takes. Inline and read in place,
 * so no scalar is boxed on its way to [keep]: a line with a direction mark
 * comes here whole at every word, and boxing each Hebrew letter made about
 * 10 KB per word on a line of a hundred words.
 */
private inline fun String.filteringScalars(keep: (Int) -> Boolean): String {
    val result = StringBuilder(length)
    var index = 0
    while (index < length) {
        val codePoint = codePointAt(index)
        if (keep(codePoint)) result.appendCodePoint(codePoint)
        index += Character.charCount(codePoint)
    }
    return result.toString()
}

/**
 * Hebrew-aware text normalization shared by the keyword matcher. Kept as a
 * namespace (no stored state) since every function here is a pure
 * transformation of a string.
 */
object HebrewText {
    /**
     * Hebrew niqqud (vowel points) and cantillation marks occupy the Unicode
     * block U+0591...U+05C7. Whisper and Apple's recognizer never emit them,
     * but a keyword phrase typed or pasted by the user might carry them, so
     * both sides of a comparison are stripped down to consonants first.
     *
     * The same block also holds four Hebrew punctuation marks that are not
     * vowels at all: Maqaf (U+05BE, the Hebrew hyphen), Paseq (U+05C0), Sof
     * Pasuq (U+05C3) and Nun Hafukha (U+05C6). Only the scalars in this block
     * that are a nonspacing mark (Unicode category Mn) are removed, so a word
     * joined by a Maqaf is left for [separatingJoiners] to turn into a space
     * rather than silently vanishing and fusing the two halves together.
     */
    fun stripNiqqud(text: String): String {
        // Most words have no vowel points, and each word of a line is
        // looked at again at every word said: those are kept as they are.
        if (text.none { it in '\u0591'..'\u05C7' || it in '\uFB1D'..'\uFB4E' }) return text
        return splittingPresentationForms(text).filteringScalars {
            !(it in 0x0591..0x05C7 && Character.getType(it) == Character.NON_SPACING_MARK.toInt())
        }
    }

    /**
     * A letter with its points written as one presentation-form character (a
     * shin with its dot, a dalet with a dagesh, as a PDF or a word processor
     * pastes them) becomes the letter and its points again, so [stripNiqqud]
     * can take the points off.
     */
    internal fun splittingPresentationForms(text: String): String {
        if (text.none { it in '\uFB1D'..'\uFB4E' }) return text
        val split = StringBuilder(text.length + 4)
        for (c in text) {
            if (c in '\uFB1D'..'\uFB4E') split.append(Normalizer.normalize(c.toString(), Normalizer.Form.NFD)) else split.append(c)
        }
        return split.toString()
    }

    private fun isHebrewLetter(c: Char): Boolean = c in '\u05D0'..'\u05EA'

    private fun ordinaryLetter(c: Char): Char = when (c) {
        'ך' -> 'כ'
        'ם' -> 'מ'
        'ן' -> 'נ'
        'ף' -> 'פ'
        'ץ' -> 'צ'
        else -> c
    }

    private fun finalLetter(c: Char): Char? = when (c) {
        'כ' -> 'ך'
        'מ' -> 'ם'
        'נ' -> 'ן'
        'פ' -> 'ף'
        'צ' -> 'ץ'
        else -> null
    }

    /**
     * Each Hebrew word with its letters in the form the spelling rule gives:
     * the final kaf, mem, nun, pe and tsadi only at the end of a word, the
     * ordinary ones everywhere else. A name typed with an ordinary letter at
     * its end, or a caption that writes one, is then the same string as the
     * proper spelling, while a longer word ("Dani" for "Dan") stays another
     * word. A letter standing alone is left as it is.
     */
    internal fun restoringFinalLetters(text: String): String {
        if (text.none { it in '\u05DA'..'\u05E6' }) return text
        var restored: CharArray? = null
        for (index in 1 until text.length) {
            val letter = text[index]
            if (letter !in '\u05DA'..'\u05E6' || !isHebrewLetter(text[index - 1])) continue
            val ordinary = ordinaryLetter(letter)
            val final = finalLetter(ordinary) ?: continue
            val continues = index + 1 < text.length && isHebrewLetter(text[index + 1])
            val proper = if (continues) ordinary else final
            if (proper != letter) (restored ?: text.toCharArray().also { restored = it })[index] = proper
        }
        return restored?.let { String(it) } ?: text
    }

    /**
     * Invisible marks that only steer which way text runs: the left-to-right
     * and right-to-left marks, the embeddings, overrides and isolates, and the
     * Arabic letter mark. ivrit.ai's Hebrew model, trained on subtitles,
     * starts some lines with one; glued to the first word, it made that word
     * a different string, so her name at the start of a line never raised its
     * alert.
     */
    internal fun isDirectionMark(codePoint: Int): Boolean =
        codePoint == 0x200E || codePoint == 0x200F || codePoint in 0x202A..0x202E || codePoint in 0x2066..0x2069 || codePoint == 0x061C

    /**
     * [text] without [isDirectionMark]s. Looked for one letter at a time,
     * with no set lookup boxing every letter: each word of a live line
     * brings the whole line here again.
     */
    fun removingDirectionMarks(text: String): String =
        if (hasDirectionMark(text)) text.filteringScalars { !isDirectionMark(it) } else text

    private fun hasDirectionMark(text: String): Boolean {
        var index = 0
        while (index < text.length) {
            val codePoint = text.codePointAt(index)
            if (isDirectionMark(codePoint)) return true
            index += Character.charCount(codePoint)
        }
        return false
    }

    /** Hyphen, Hebrew maqaf, hyphen variants, en and em dashes, slash. */
    internal val wordJoiners: Set<Int> = setOf('-'.code, 0x05BE, 0x2010, 0x2011, 0x2013, 0x2014, '/'.code)

    /** Whether [codePoint] is one of [wordJoiners], without boxing it. */
    internal fun isWordJoiner(codePoint: Int): Boolean = when (codePoint) {
        '-'.code, 0x05BE, 0x2010, 0x2011, 0x2013, 0x2014, '/'.code -> true
        else -> false
    }

    /**
     * Turns characters that join two words into spaces, so a hyphenated
     * "Tel-Aviv", the same with a maqaf in place of the hyphen, and a plain
     * "Tel Aviv" all split into the same two words. Must run before
     * [stripNiqqud]: the maqaf sits inside the niqqud block and would
     * otherwise vanish and glue the words together.
     */
    fun separatingJoiners(text: String): String {
        val result = StringBuilder(text.length)
        text.codePoints().forEach { result.appendCodePoint(if (isWordJoiner(it)) ' '.code else it) }
        return result.toString()
    }

    /**
     * The canonical form every keyword comparison is done in: niqqud gone,
     * punctuation and symbols gone, case folded, whitespace collapsed to
     * single spaces. Mirrors `WhisperResultFilter.normalize` with the added
     * niqqud pass Hebrew needs.
     *
     * Other invisible characters go too: a zero-width space, joiner or soft
     * hyphen pasted along with a name from a web page or a contact, and emoji
     * variation selectors, made the word a different string.
     *
     * The result is composed (NFC), so two spellings that Swift's string
     * comparison treats as equal compare equal here too.
     */
    fun normalize(text: String): String = restoringFinalLetters(typedSpelling(text))

    /**
     * [normalize] as the word was typed: the same folding, but each letter
     * keeps the form it was written in, so "ומ" is still a vav and a mem.
     */
    internal fun typedSpelling(text: String): String = foldAccents(normalizeKeepingAccents(text))

    /**
     * [normalize] without the accent folding: "si" and "sí" stay two strings,
     * for the vocabulary list where they are two recognizer hints.
     */
    internal fun normalizeKeepingAccents(text: String): String {
        val withoutNiqqud = stripNiqqud(separatingJoiners(removingDirectionMarks(text)))
        val stripped = withoutNiqqud.filteringScalars {
            !isKeywordPunctuation(it) && !isKeywordSymbol(it) &&
                Character.getType(it) != Character.FORMAT.toInt() && !isKeywordVariationSelector(it)
        }
        val joined = splitOnKeywordWhitespace(stripped.lowercase(Locale.ROOT).replace('ё', 'е')).joinToString(" ")
        return Normalizer.normalize(joined, Normalizer.Form.NFC)
    }

    /**
     * The letters a name is spelled two ways in, written as one: the Arabic alefs with hamza, madda or wasla as a plain alef,
     * a hamza on waw or ya as the plain letter, the Turkish dotless i as i, the Greek final sigma as the plain sigma,
     * [mergingEndings] also the alef maksura as ya and ta marbuta as ha. Shared by alert words and word fixes, as on the iPhone.
     */
    internal fun foldLetter(c: Char, mergingEndings: Boolean): Char = when {
        c == 'أ' || c == 'إ' || c == 'آ' || c == 'ٱ' -> 'ا'
        c == 'ؤ' -> 'و'
        c == 'ئ' -> 'ي'
        c == 'ı' -> 'i'
        c == 'ς' -> 'σ'
        c == 'ى' && mergingEndings -> 'ي'
        c == 'ة' && mergingEndings -> 'ه'
        else -> c
    }

    internal fun foldingLetters(text: String, mergingEndings: Boolean): String = String(CharArray(text.length) { foldLetter(text[it], mergingEndings) })

    /**
     * Drops accents, Arabic vowel marks and tatweel, and merges the Arabic
     * hamza-carrying alefs, alef maksura and ta marbuta with their plain
     * letters, so a name typed without them still matches the caption. The
     * breve on и (й) and the tilde on ñ are kept: those are different letters.
     */
    private fun foldAccents(text: String): String {
        val decomposed = Normalizer.normalize(text, Normalizer.Form.NFD)
        val out = StringBuilder(decomposed.length)
        var previous = 0
        for (c in decomposed) {
            val keep = when (c.code) {
                in 0x0300..0x036F -> (c.code == 0x0306 && previous == 'и'.code) || (c.code == 0x0303 && previous == 'n'.code)
                in 0x064B..0x065F, 0x0670, 0x0640 -> false
                else -> true
            }
            if (!keep) continue
            out.append(foldLetter(c, mergingEndings = true))
            previous = c.code
        }
        return Normalizer.normalize(out, Normalizer.Form.NFC)
    }

    /**
     * "على" ("on"), among the commonest words in Arabic, folds to "علي", the
     * name Ali, so an alert for Ali buzzed on nearly every sentence. Captions
     * write the word with its alef maqsura and the name with ya, so a caption
     * word spelled exactly like this keeps its alef maqsura and never matches
     * a saved word, however the name was typed.
     */
    internal val wordsKeptApartFromNames: Set<String> = setOf("على", "وعلى", "فعلى")

    /** [normalize] for one caption word, except [wordsKeptApartFromNames], which keep their alef maqsura. */
    internal fun normalizeCaptionWord(word: String): String {
        val normalized = normalize(word)
        if (!normalized.endsWith("ي")) return normalized
        val unfolded = normalizeKeepingAccents(word).filterNot { it.code in 0x064B..0x065F || it.code == 0x0670 || it.code == 0x0640 }
        return if (unfolded in wordsKeptApartFromNames) unfolded else normalized
    }

    /**
     * A saved phrase's words. In a phrase of several words "على" keeps its
     * alef maqsura, as [normalizeCaptionWord] keeps it in a caption, so
     * "على الباب" ("at the door") still finds itself; a lone "على" is the name
     * Ali typed with alef maqsura and folds as before.
     */
    internal fun phraseWords(phrase: String): List<String> {
        val folded = words(phrase)
        if (folded.size <= 1) return folded
        val kept = separatingJoiners(phrase).split(Regex("\\s+")).map { normalizeCaptionWord(it) }.filter { it.isNotEmpty() }
        return if (kept.size == folded.size) kept else folded
    }

    /**
     * A word typed only in another alphabet ("Sarah" or a Cyrillic name while
     * the captions come out in Hebrew letters, "Dana" or "דנה" while they are
     * in Arabic ones): its alert stays silent, so the screens that add one
     * say so. Only letters count: "Dana١" is still in other letters. Digits
     * alone are left alone. Captions in Latin letters or in
     * Chinese are left alone too: a name may come out there as typed.
     */
    fun isInOtherLetters(phrase: String, captionLanguage: String): Boolean {
        val letters = captionLetters.entries.firstOrNull { captionLanguage.startsWith(it.key, ignoreCase = true) }?.value ?: return false
        val hasTheirs = phrase.codePoints().anyMatch { point -> Character.isAlphabetic(point) && letters.any { point in it } }
        return !hasTheirs && phrase.codePoints().anyMatch { Character.isAlphabetic(it) }
    }

    private val cyrillic = listOf(0x0400..0x052F, 0x1C80..0x1C8F, 0x2DE0..0x2DFF, 0xA640..0xA69F)

    /** The alphabet each caption language is written in, for [isInOtherLetters]; the same blocks as OzenKit's. */
    private val captionLetters = mapOf(
        "he" to listOf(0x05D0..0x05F2, 0xFB1D..0xFB4F),
        "ar" to listOf(0x0600..0x06FF, 0x0750..0x077F, 0x0870..0x08FF, 0xFB50..0xFDFF, 0xFE70..0xFEFF),
        "ru" to cyrillic,
        "uk" to cyrillic,
        "am" to listOf(0x1200..0x139F, 0x2D80..0x2DDF, 0xAB00..0xAB2F),
        "hi" to listOf(0x0900..0x097F, 0xA8E0..0xA8FF),
    )

    /**
     * [normalize], split into individual words. Used for a phrase, where only
     * the resulting word list matters, not each word's position in the
     * original phrase text.
     */
    fun words(text: String): List<String> = normalize(text).split(" ").filter { it.isNotEmpty() }

    /**
     * How many [words] a line has, counted where it stands: the summary of a
     * thousand-line lecture made a normalised copy of every line only to
     * count them. Chinese is written without spaces, so each Han character is
     * a word, and in a line with any, what is left between them counts only
     * when it has a letter or a digit.
     */
    internal fun wordCount(text: String): Int {
        var han = 0
        var words = 0
        var spelled = 0
        var counted = false
        var hasLetter = false
        var index = 0
        while (index < text.length) {
            val codePoint = text.codePointAt(index)
            index += Character.charCount(codePoint)
            val isHan = codePoint in 0x3400..0x4DBF || codePoint in 0x4E00..0x9FFF || codePoint in 0x20000..0x323AF
            if (isHan) han++
            if (isHan || isWordJoiner(codePoint) || isKeywordWhitespace(codePoint)) {
                counted = false
                hasLetter = false
            } else if (staysInAWord(codePoint)) {
                if (!counted) words++
                counted = true
                if (!hasLetter && codePoint <= 0xFFFF && Character.isLetterOrDigit(codePoint)) {
                    spelled++
                    hasLetter = true
                }
            }
        }
        return if (han == 0) words else han + spelled
    }

    /** Whether [normalize] leaves anything of [codePoint] in a word. */
    private fun staysInAWord(codePoint: Int): Boolean = when {
        codePoint in 0x0300..0x036F || codePoint in 0x064B..0x065F || codePoint == 0x0670 || codePoint == 0x0640 -> false
        codePoint in 0x0591..0x05C7 && Character.getType(codePoint) == Character.NON_SPACING_MARK.toInt() -> false
        isDirectionMark(codePoint) || isKeywordVariationSelector(codePoint) -> false
        else -> !isKeywordPunctuation(codePoint) && !isKeywordSymbol(codePoint) && Character.getType(codePoint) != Character.FORMAT.toInt()
    }

    /**
     * Hebrew attaches single-letter prepositions and conjunctions directly to
     * the following word with no space - vav ("and"), he ("the"), bet
     * ("in/with"), lamed ("to"), mem ("from"), shin ("that"), kaf ("as") - and
     * these stack, e.g. "vichshe" ("and when"). This list is a heuristic tuned
     * for the prefixes that show up before names and everyday nouns in speech,
     * not a morphological analyzer: it will miss rarer stackings and, in
     * principle, could strip a letter that happens to start the word itself,
     * but that trade-off is the right one for an alert that must not stay
     * silent just because a caption said "le-savta" instead of "savta".
     *
     * Deliberately missing: bet, kaf and lamed swallowing the article, as in
     * "le-rofe" ("to the doctor"). Matching that against a phrase that starts
     * with he would also fire the name "Hila" on every "layla" ("night") and
     * "Hillel" on every "klal" ("rule"), so a phrase saved as "ha-rofe" ("the
     * doctor") catches "ha-rofe" and "she-ha-rofe" but not "le-rofe"; saved as
     * "rofe" ("doctor") it catches all of them.
     */
    val attachedPrefixes: Set<String> = setOf(
        "ו", "ה", "ב", "ל", "מ", "ש", "כ",
        "וה", "וב", "ול", "ומ", "וש", "וכ",
        "שה", "שב", "של", "שמ",
        "כש", "בה", "לה", "מה",
        "וכש", "ולכ", "ושה",
        // "when the", "and when the", "and from the", "that from the":
        // "kshe-ha-rofe amar" ("when the doctor said") is how a doctor's
        // visit gets retold.
        "כשה", "וכשה", "ומה", "שמה",
    )

    /**
     * Arabic glues "and", "so", "with", "to" and "like" onto the next word the
     * same way: "وجدتي" ("and my grandma"), "لجدتي" ("to my grandma"). The
     * Important words help promises these count. They are glued only onto a
     * stem written in Arabic letters, and only one of three letters or more:
     * a two-letter word hides inside too many others.
     */
    val arabicAttachedPrefixes: Set<String> = setOf(
        "و", "ف", "ب", "ل", "ك", "وب", "فب", "ول", "فل", "وك", "فك",
    )

    /**
     * The article, alone or behind those: "الطبيب" ("the doctor"), "للطبيب"
     * ("to the doctor", where the lam of "to" swallows the article's alef),
     * "وبالطبيب". A word saved with the article keeps it: "الطبيب" finds
     * "والطبيب" and "للطبيب" but not a bare "طبيب"; saved as "طبيب" it finds
     * them all.
     */
    val arabicArticlePrefixes: Set<String> = setOf(
        "ال", "لل", "وال", "فال", "بال", "كال", "وكال", "فكال", "ولل", "فلل", "وبال", "فبال",
    )

    /**
     * Arabic names that are everyday words too. A name never takes the
     * article, so with it the word is meant: "the age", "the light", "peace".
     * "To Ali" still alerts: being called matters more.
     */
    internal val arabicNamesThatAreWords: Set<String> = setOf(
        "علي", "عمر", "نور", "امل", "سلام", "صالح", "حسن", "جمال", "فرح", "ايمان", "كريم", "رحمه",
    )

    internal fun isArabicStem(stem: String): Boolean =
        stem.codePointCount(0, stem.length) >= 3 && stem.allScalars { it in 0x0620..0x064A || it in 0x0671..0x06D3 }

    /** Whether every scalar of this string passes [test], read in place rather than through a stream. */
    private inline fun String.allScalars(test: (Int) -> Boolean): Boolean {
        var index = 0
        while (index < length) {
            val codePoint = codePointAt(index)
            if (!test(codePoint)) return false
            index += Character.charCount(codePoint)
        }
        return true
    }

    /**
     * Whether [word] is [prefix] glued onto [stem], compared in place: each
     * word never read before is tried against every prefix for every saved
     * word, and gluing them first made a string for each.
     */
    private fun isGlued(word: String, prefix: String, stem: String): Boolean =
        word.length == prefix.length + stem.length && word.startsWith(prefix) && word.endsWith(stem)

    internal fun hasArabicPrefix(word: String, stem: String): Boolean {
        if (!isArabicStem(stem)) return false
        if (arabicAttachedPrefixes.any { isGlued(word, it, stem) }) return true
        if (stem !in arabicNamesThatAreWords && arabicArticlePrefixes.any { isGlued(word, it, stem) }) return true
        if (!stem.startsWith("ال")) return false
        val noun = stem.substring(2)
        return isArabicStem(noun) && listOf("لل", "ولل", "فلل").any { isGlued(word, it, noun) }
    }

    /**
     * True if [word] is [stem] on its own, or [stem] with one of the attached
     * prefixes glued to the front. Deliberately does not touch the end of the
     * word, so a suffix change ("savta'ot") is correctly left unmatched.
     */
    fun stripAttachedPrefix(word: String, stem: String): Boolean {
        if (word == stem) return true
        val everyday = everydayWordsNotNames[stem]
        if (everyday?.contains(word) == true) return false
        for (prefix in attachedPrefixes) {
            if (isGlued(word, prefix, stem)) {
                return everyday == null || (1 until prefix.length).none { word.substring(it) in everyday }
            }
        }
        return hasArabicPrefix(word, stem) || hasAmharicPrefix(word, stem)
    }

    // "To Gabi", "from Dina" and "in giving" also spell common words.
    // Require the rest of the saved phrase. Other forms can be different
    // names even with the same surname, such as Sagi and Guy.
    internal fun startsSavedPhrase(word: String, stem: String, single: Boolean): Boolean {
        if (single || word.length != stem.length + 1 || !word.endsWith(stem)) return false
        return when (word) {
            "\u05DC\u05D2\u05D1\u05D9", "\u05DE\u05D3\u05D9\u05E0\u05D4", "\u05D1\u05DE\u05EA\u05DF" -> true
            else -> false
        }
    }

    /**
     * Amharic glues "to", "in", "from" and "of" onto the next word the same
     * way: "ለአያት" ("to grandma"), "ከሐኪም" ("from the doctor"). The Important
     * words help promises these count. Only onto a stem of three Ethiopic
     * letters or more, for the same reason as Arabic.
     */
    val amharicAttachedPrefixes: Set<String> = setOf("ለ", "በ", "ከ", "የ")

    /**
     * The two endings an Amharic name or noun takes in a sentence: the object
     * marker "-ን" (as the one being called or seen) and "-ም" ("also").
     * Matched after the stem, alone or behind a prefix. A closed pair, so
     * "ሰላምታ" ("greeting") is never "ሰላም" ("peace").
     */
    val amharicAttachedSuffixes: Set<String> = setOf("ን", "ም")

    internal fun hasAmharicPrefix(word: String, stem: String): Boolean {
        if (!stem.allScalars { it in 0x1200..0x137F || it in 0x2D80..0x2DDF || it in 0xAB00..0xAB2F } || graphemesOf(stem).size < 3) return false
        for (prefix in amharicAttachedPrefixes + "") {
            for (suffix in amharicAttachedSuffixes + "") {
                if (prefix.isEmpty() && suffix.isEmpty()) continue
                if (word == prefix + stem + suffix) return true
            }
        }
        return false
    }

    /**
     * Languages whose speech elides a short article or preposition onto a name
     * with an apostrophe: French "l'Anne", "d'Olga", Italian "dell'Anna". The
     * apostrophe is dropped by normalize, which fused the two into "lanne".
     * Only these closed lists, and only in these caption languages: English
     * "c'mon" and "s'more" must not read as names.
     */
    val elidedWords: Map<String, Set<String>> = mapOf(
        "fr" to setOf("l", "d", "j", "m", "t", "s", "n", "c", "qu", "jusqu", "lorsqu", "puisqu"),
        "it" to setOf("l", "d", "c", "m", "t", "s", "v", "un", "dell", "all", "dall", "nell", "sull", "quell", "quest", "coll"),
    )

    private const val APOSTROPHES = "'\u2019\u02BC"

    /**
     * The part of [rawWord] after a listed elided word and its apostrophe
     * ("Anne" from "l'Anne"), or null when the word has none or the caption
     * language has no such list.
     */
    fun withoutElidedWord(rawWord: String, captionLanguage: String): String? {
        val listed = elidedWords.entries.firstOrNull { captionLanguage.startsWith(it.key, ignoreCase = true) }?.value ?: return null
        val mark = rawWord.withIndex().firstOrNull { it.index > 0 && it.value in APOSTROPHES }?.index ?: -1
        if (mark < 0 || normalize(rawWord.substring(0, mark)) !in listed) return null
        val rest = rawWord.substring(mark + 1)
        return rest.takeIf { normalize(it).isNotEmpty() }
    }

    /**
     * A name with "s" glued on ("Annes Haus"): German writes the genitive of a
     * name without an apostrophe. Only for German captions and a name of three
     * letters or more written in Latin letters. English writes it "Dana's",
     * which already matches, while a plain s there is a plural ("Jean" on
     * "jeans", "Bill" on "bills"); in French, Spanish or Portuguese "Dan" + s
     * is "dans" ("in"). A name like "Al" + s is German "als".
     */
    fun isLatinNameWithS(word: String, name: String, captionLanguage: String): Boolean {
        if (!captionLanguage.startsWith("de", ignoreCase = true) || graphemesOf(name).size < 3 || word != name + "s" || name.endsWith("s")) return false
        return name.codePoints().allMatch { it in 0x61..0x24F } && everydayWordsNotNames[name]?.contains(word) != true
    }

    /**
     * Short names that, with a prefix glued on, spell an everyday word far
     * more often than they mean the person: an alert for "Li" fired on every
     * "sheli" ("mine") and "bli" ("without"), "Ben" on every "lavan"
     * ("white"). Kept as a closed list per name, like [affectionateVariants],
     * so the prefix rule still finds "and Tal" or "to Dan" everywhere else.
     */
    val everydayWordsNotNames: Map<String, Set<String>> = mapOf(
        "לי" to setOf("שלי", "בלי", "כלי", "ולי"),
        "בן" to setOf("לבן", "הבן"),
        "טל" to setOf("בטל"),
        "חן" to setOf("לחן"),
        "גל" to setOf("הגל"),
        "\u05D9\u05DD" to setOf("\u05D4\u05D9\u05DD", "\u05DC\u05D9\u05DD", "\u05D1\u05D9\u05DD", "\u05DE\u05D9\u05DD", "\u05D5\u05DE\u05D9\u05DD", "\u05E9\u05DE\u05D9\u05DD", "\u05E9\u05D9\u05DD", "\u05D5\u05E9\u05D9\u05DD"),
        "גיל" to setOf("בגיל", "הגיל", "לגיל"),
        // Common names of her generation, and the words they hide in:
        // a job, kosher and the minister; a camp; the uncle; Sharon.
        "שרה" to setOf("משרה", "ומשרה", "כשרה", "השרה", "והשרה", "שהשרה"),
        "חנה" to setOf("מחנה", "ומחנה"),
        "דוד" to setOf("הדוד", "והדוד", "שהדוד", "כשהדוד"),
        "\u05E8\u05D5\u05DF" to setOf("\u05E9\u05E8\u05D5\u05DF", "\u05D5\u05E9\u05E8\u05D5\u05DF", "\u05DB\u05E9\u05E8\u05D5\u05DF", "\u05D5\u05DB\u05E9\u05E8\u05D5\u05DF"),
        // Found in real speech the home computer wrote: "pains of" (as in
        // headaches), "full", "buildings of"; and a name never takes "the".
        "אבי" to setOf("כאבי", "וכאבי"),
        "לאה" to setOf("מלאה", "ומלאה", "שמלאה", "הלאה", "והלאה"),
        "בר" to setOf("כבר", "וכבר", "שבר", "ושבר", "הבר"),
        "\u05D0\u05DC\u05D4" to setOf("\u05DB\u05D0\u05DC\u05D4", "\u05D5\u05DB\u05D0\u05DC\u05D4", "\u05D4\u05D0\u05DC\u05D4", "\u05D5\u05D4\u05D0\u05DC\u05D4", "\u05E9\u05D0\u05DC\u05D4", "\u05D5\u05E9\u05D0\u05DC\u05D4"),
        "\u05E9\u05D9" to setOf("\u05E9\u05E9\u05D9", "\u05D5\u05E9\u05E9\u05D9", "\u05DE\u05E9\u05D9", "\u05D5\u05DE\u05E9\u05D9"),
        "נתן" to setOf("שנתן", "כשנתן", "ושנתן"),
        "בני" to setOf("מבני", "ומבני"),
        "מרים" to setOf("המרים", "והמרים", "שהמרים"),
        "\u05D0\u05D5\u05E8" to setOf("\u05D4\u05D0\u05D5\u05E8", "\u05D1\u05D0\u05D5\u05E8", "\u05DC\u05D0\u05D5\u05E8", "\u05DE\u05D0\u05D5\u05E8"),
        "שיר" to setOf("השיר", "לשיר", "בשיר"),
        "אביב" to setOf("באביב", "האביב"),
        "אדם" to setOf("האדם", "והאדם", "לאדם", "באדם"),
        "שני" to setOf("השני", "ושני", "בשני"),
        "שחר" to setOf("בשחר", "השחר"),
        "נועם" to setOf("בנועם", "הנועם"),
        // A doctor's abbreviated title after the article spells the name
        // Hadar, which is said far more often than "the Dr.".
        "דר" to setOf("הדר", "והדר", "שהדר", "להדר", "בהדר", "מהדר", "כשהדר", "וכשהדר", "ושהדר", "שמהדר"),
        // Common names and the everyday words they hide in, from a list of
        // names crossed with how often each word is used: "about" and
        // "when" (Gabi, Asher), "state" (Dina), "my husband" (Ali),
        // "sixth" (Yishai), "orange" (Tom). Words the reader may well mean
        // by the name ("to Yaron") stay out.
        "\u05D2\u05D1\u05D9" to setOf("\u05DC\u05D2\u05D1\u05D9", "\u05D5\u05DC\u05D2\u05D1\u05D9", "\u05E9\u05DC\u05D2\u05D1\u05D9"),
        "\u05D3\u05D9\u05E0\u05D4" to setOf("\u05DE\u05D3\u05D9\u05E0\u05D4", "\u05D5\u05DE\u05D3\u05D9\u05E0\u05D4", "\u05E9\u05DE\u05D3\u05D9\u05E0\u05D4"),
        "\u05D0\u05E9\u05E8" to setOf("\u05DB\u05D0\u05E9\u05E8", "\u05D5\u05DB\u05D0\u05E9\u05E8", "\u05DE\u05D0\u05E9\u05E8", "\u05D5\u05DE\u05D0\u05E9\u05E8", "\u05E9\u05DE\u05D0\u05E9\u05E8", "\u05D1\u05D0\u05E9\u05E8", "\u05D5\u05D1\u05D0\u05E9\u05E8"),
        "\u05D7\u05D9\u05D9\u05DD" to setOf("\u05D4\u05D7\u05D9\u05D9\u05DD", "\u05D5\u05D4\u05D7\u05D9\u05D9\u05DD", "\u05E9\u05D4\u05D7\u05D9\u05D9\u05DD", "\u05DB\u05E9\u05D4\u05D7\u05D9\u05D9\u05DD", "\u05D1\u05D7\u05D9\u05D9\u05DD", "\u05D5\u05D1\u05D7\u05D9\u05D9\u05DD", "\u05E9\u05D1\u05D7\u05D9\u05D9\u05DD", "\u05DC\u05D7\u05D9\u05D9\u05DD", "\u05D5\u05DC\u05D7\u05D9\u05D9\u05DD", "\u05DE\u05D4\u05D7\u05D9\u05D9\u05DD"),
        "\u05DE\u05D9\u05DB\u05D4" to setOf("\u05E9\u05DE\u05D9\u05DB\u05D4", "\u05D5\u05E9\u05DE\u05D9\u05DB\u05D4"),
        "\u05D2\u05D3\u05D9" to setOf("\u05D1\u05D2\u05D3\u05D9", "\u05D5\u05D1\u05D2\u05D3\u05D9", "\u05E9\u05D1\u05D2\u05D3\u05D9"),
        "\u05E2\u05D3\u05D4" to setOf("\u05D5\u05E2\u05D3\u05D4", "\u05D4\u05E2\u05D3\u05D4", "\u05D5\u05D4\u05E2\u05D3\u05D4"),
        "\u05E6\u05D1\u05D9" to setOf("\u05DE\u05E6\u05D1\u05D9", "\u05D5\u05DE\u05E6\u05D1\u05D9"),
        "\u05E9\u05DE\u05D7\u05D4" to setOf("\u05D1\u05E9\u05DE\u05D7\u05D4", "\u05D5\u05D1\u05E9\u05DE\u05D7\u05D4", "\u05D4\u05E9\u05DE\u05D7\u05D4", "\u05D5\u05D4\u05E9\u05DE\u05D7\u05D4"),
        "\u05D5\u05E8\u05D3" to setOf("\u05D4\u05D5\u05E8\u05D3", "\u05D5\u05D4\u05D5\u05E8\u05D3", "\u05DE\u05D5\u05E8\u05D3", "\u05E9\u05D5\u05E8\u05D3"),
        "\u05E8\u05D6" to setOf("\u05D1\u05E8\u05D6", "\u05D5\u05D1\u05E8\u05D6"),
        "\u05DE\u05D5\u05E8" to setOf("\u05E9\u05DE\u05D5\u05E8", "\u05D5\u05E9\u05DE\u05D5\u05E8"),
        "\u05EA\u05D5\u05DD" to setOf("\u05D1\u05EA\u05D5\u05DD", "\u05D5\u05D1\u05EA\u05D5\u05DD", "\u05DB\u05EA\u05D5\u05DD", "\u05D5\u05DB\u05EA\u05D5\u05DD"),
        "\u05E8\u05D5\u05E0\u05D9" to setOf("\u05DB\u05E8\u05D5\u05E0\u05D9", "\u05D5\u05DB\u05E8\u05D5\u05E0\u05D9"),
        "\u05E8\u05D5\u05E0\u05D9\u05EA" to setOf("\u05DB\u05E8\u05D5\u05E0\u05D9\u05EA", "\u05D5\u05DB\u05E8\u05D5\u05E0\u05D9\u05EA"),
        "\u05E8\u05D9\u05E0\u05D4" to setOf("\u05DE\u05E8\u05D9\u05E0\u05D4", "\u05D5\u05DE\u05E8\u05D9\u05E0\u05D4"),
        "\u05E8\u05D5\u05EA" to setOf("\u05E9\u05E8\u05D5\u05EA", "\u05D5\u05E9\u05E8\u05D5\u05EA", "\u05DB\u05E9\u05E8\u05D5\u05EA", "\u05D5\u05DB\u05E9\u05E8\u05D5\u05EA"),
        "\u05E8\u05D5\u05EA\u05D9" to setOf("\u05E9\u05E8\u05D5\u05EA\u05D9", "\u05D5\u05E9\u05E8\u05D5\u05EA\u05D9"),
        "\u05E0\u05E2\u05D4" to setOf("\u05D4\u05E0\u05E2\u05D4", "\u05DE\u05E0\u05E2\u05D4"),
        "\u05DC\u05D9\u05D0\u05EA" to setOf("\u05DE\u05DC\u05D9\u05D0\u05EA"),
        "\u05D0\u05E4\u05E8\u05EA" to setOf("\u05DE\u05D0\u05E4\u05E8\u05EA"),
        "\u05D2\u05D9\u05D0" to setOf("\u05E9\u05D2\u05D9\u05D0", "\u05D5\u05E9\u05D2\u05D9\u05D0", "\u05D4\u05D2\u05D9\u05D0"),
        "\u05D2\u05D9\u05DC\u05D4" to setOf("\u05DE\u05D2\u05D9\u05DC\u05D4", "\u05D5\u05DE\u05D2\u05D9\u05DC\u05D4"),
        "\u05D3\u05DC\u05D9\u05D4" to setOf("\u05DE\u05D3\u05DC\u05D9\u05D4", "\u05D5\u05DE\u05D3\u05DC\u05D9\u05D4"),
        "\u05D7\u05D9\u05D4" to setOf("\u05E9\u05D7\u05D9\u05D4", "\u05D5\u05E9\u05D7\u05D9\u05D4", "\u05D4\u05D7\u05D9\u05D4", "\u05D5\u05D4\u05D7\u05D9\u05D4"),
        "\u05D8\u05D5\u05D1\u05D4" to setOf("\u05D4\u05D8\u05D5\u05D1\u05D4", "\u05D5\u05D4\u05D8\u05D5\u05D1\u05D4", "\u05DC\u05D8\u05D5\u05D1\u05D4", "\u05D5\u05DC\u05D8\u05D5\u05D1\u05D4"),
        "\u05D9\u05D4\u05D5\u05D3\u05D9\u05EA" to setOf("\u05D4\u05D9\u05D4\u05D5\u05D3\u05D9\u05EA", "\u05D5\u05D4\u05D9\u05D4\u05D5\u05D3\u05D9\u05EA"),
        "\u05D9\u05E4\u05D4" to setOf("\u05D4\u05D9\u05E4\u05D4", "\u05D5\u05D4\u05D9\u05E4\u05D4"),
        "\u05D9\u05E8\u05D3\u05DF" to setOf("\u05D4\u05D9\u05E8\u05D3\u05DF", "\u05D5\u05D4\u05D9\u05E8\u05D3\u05DF"),
        "\u05D9\u05E9\u05D9" to setOf("\u05E9\u05D9\u05E9\u05D9", "\u05D5\u05E9\u05D9\u05E9\u05D9", "\u05E9\u05DC\u05D9\u05E9\u05D9"),
        "\u05DE\u05EA\u05DF" to setOf("\u05D1\u05DE\u05EA\u05DF"),
        "\u05E0\u05EA\u05D9" to setOf("\u05E9\u05E0\u05EA\u05D9", "\u05D5\u05E9\u05E0\u05EA\u05D9"),
        "\u05E1\u05EA\u05D9\u05D5" to setOf("\u05D4\u05E1\u05EA\u05D9\u05D5", "\u05D5\u05D4\u05E1\u05EA\u05D9\u05D5", "\u05D1\u05E1\u05EA\u05D9\u05D5"),
        "\u05E2\u05D5\u05DE\u05E8" to setOf("\u05D4\u05E2\u05D5\u05DE\u05E8", "\u05D1\u05E2\u05D5\u05DE\u05E8"),
        "\u05E4\u05E8\u05D9" to setOf("\u05DB\u05E4\u05E8\u05D9", "\u05D5\u05DB\u05E4\u05E8\u05D9"),
        "\u05E6\u05D9\u05D5\u05DF" to setOf("\u05DC\u05E6\u05D9\u05D5\u05DF", "\u05D4\u05E6\u05D9\u05D5\u05DF", "\u05D5\u05D4\u05E6\u05D9\u05D5\u05DF"),
        "\u05E6\u05D9\u05DC\u05D4" to setOf("\u05D4\u05E6\u05D9\u05DC\u05D4", "\u05D5\u05D4\u05E6\u05D9\u05DC\u05D4", "\u05DE\u05E6\u05D9\u05DC\u05D4"),
        "\u05E7\u05E8\u05DF" to setOf("\u05E9\u05E7\u05E8\u05DF", "\u05D5\u05E9\u05E7\u05E8\u05DF", "\u05D4\u05E7\u05E8\u05DF", "\u05D5\u05D4\u05E7\u05E8\u05DF"),
        "\u05E8\u05DF" to setOf("\u05DE\u05E8\u05DF", "\u05E9\u05DE\u05E8\u05DF"),
        "\u05E8\u05DD" to setOf("\u05DB\u05E8\u05DD", "\u05D5\u05DB\u05E8\u05DD", "\u05D1\u05E8\u05DD"),
        "\u05E8\u05E4\u05D9" to setOf("\u05DE\u05E8\u05E4\u05D9"),
        "\u05E8\u05E2\u05E0\u05DF" to setOf("\u05DC\u05E8\u05E2\u05E0\u05DF", "\u05DE\u05E8\u05E2\u05E0\u05DF", "\u05D5\u05DE\u05E8\u05E2\u05E0\u05DF"),
        "\u05E9\u05E8\u05D5\u05DF" to setOf("\u05D4\u05E9\u05E8\u05D5\u05DF", "\u05DB\u05E9\u05E8\u05D5\u05DF", "\u05D5\u05DB\u05E9\u05E8\u05D5\u05DF"),
        "\u05EA\u05DE\u05D9" to setOf("\u05DB\u05EA\u05DE\u05D9", "\u05D5\u05DB\u05EA\u05DE\u05D9"),
        "\u05D1\u05E8\u05DB\u05D4" to setOf("\u05D4\u05D1\u05E8\u05DB\u05D4", "\u05D5\u05D4\u05D1\u05E8\u05DB\u05D4", "\u05D1\u05D1\u05E8\u05DB\u05D4", "\u05D5\u05D1\u05D1\u05E8\u05DB\u05D4"),
        "\u05DC\u05D9\u05DC\u05D9" to setOf("\u05E9\u05DC\u05D9\u05DC\u05D9", "\u05D5\u05E9\u05DC\u05D9\u05DC\u05D9"),
        "\u05DC\u05D9\u05D4" to setOf("\u05DB\u05DC\u05D9\u05D4", "\u05D5\u05DB\u05DC\u05D9\u05D4"),
        "\u05DE\u05D0\u05D9" to setOf("\u05D1\u05DE\u05D0\u05D9", "\u05D5\u05D1\u05DE\u05D0\u05D9", "\u05E9\u05DE\u05D0\u05D9", "\u05D5\u05E9\u05DE\u05D0\u05D9"),
        "\u05E0\u05D5\u05D9\u05D4" to setOf("\u05D1\u05E0\u05D5\u05D9\u05D4", "\u05D5\u05D1\u05E0\u05D5\u05D9\u05D4", "\u05E9\u05E0\u05D5\u05D9\u05D4"),
        "\u05E0\u05D5\u05D9" to setOf("\u05D1\u05E0\u05D5\u05D9", "\u05D5\u05D1\u05E0\u05D5\u05D9", "\u05DE\u05E0\u05D5\u05D9", "\u05D5\u05DE\u05E0\u05D5\u05D9", "\u05E9\u05E0\u05D5\u05D9"),
        "\u05E0\u05D5\u05E8\u05D4" to setOf("\u05DE\u05E0\u05D5\u05E8\u05D4", "\u05D5\u05DE\u05E0\u05D5\u05E8\u05D4"),
        "\u05E2\u05D5\u05D6" to setOf("\u05DE\u05E2\u05D5\u05D6"),
        "\u05E2\u05D9\u05D3\u05D5" to setOf("\u05D4\u05E2\u05D9\u05D3\u05D5", "\u05D5\u05D4\u05E2\u05D9\u05D3\u05D5"),
        "\u05E2\u05D9\u05D3\u05DF" to setOf("\u05D4\u05E2\u05D9\u05D3\u05DF", "\u05D1\u05E2\u05D9\u05D3\u05DF"),
        "\u05E6\u05D5\u05E8" to setOf("\u05DE\u05E6\u05D5\u05E8", "\u05D5\u05DE\u05E6\u05D5\u05E8"),
        "\u05E7\u05D9\u05DD" to setOf("\u05D4\u05E7\u05D9\u05DD", "\u05D5\u05D4\u05E7\u05D9\u05DD", "\u05E9\u05D4\u05E7\u05D9\u05DD", "\u05DC\u05D4\u05E7\u05D9\u05DD", "\u05DE\u05E7\u05D9\u05DD", "\u05D5\u05DE\u05E7\u05D9\u05DD", "\u05E9\u05E7\u05D9\u05DD"),
        "\u05DE\u05DC\u05DB\u05D4" to setOf("\u05DE\u05DE\u05DC\u05DB\u05D4", "\u05D5\u05DE\u05DE\u05DC\u05DB\u05D4", "\u05D4\u05DE\u05DC\u05DB\u05D4", "\u05D5\u05D4\u05DE\u05DC\u05DB\u05D4"),
        "\u05D0\u05D5\u05E8\u05D4" to setOf("\u05D5\u05DC\u05DB\u05D0\u05D5\u05E8\u05D4"),
        "\u05D0\u05DE\u05D9\u05EA\u05D9" to setOf("\u05D4\u05D0\u05DE\u05D9\u05EA\u05D9", "\u05D5\u05D4\u05D0\u05DE\u05D9\u05EA\u05D9"),
        "\u05D1\u05DC\u05D4" to setOf("\u05DE\u05D1\u05DC\u05D4", "\u05D5\u05DE\u05D1\u05DC\u05D4"),
        "\u05D3\u05D5\u05E8" to setOf("\u05DB\u05D3\u05D5\u05E8", "\u05D5\u05DB\u05D3\u05D5\u05E8", "\u05D4\u05D3\u05D5\u05E8", "\u05D5\u05D4\u05D3\u05D5\u05E8"),
        "\u05D3\u05D5\u05E8\u05D9" to setOf("\u05DB\u05D3\u05D5\u05E8\u05D9", "\u05D5\u05DB\u05D3\u05D5\u05E8\u05D9"),
        "\u05D4\u05D2\u05E8" to setOf("\u05DE\u05D4\u05D2\u05E8", "\u05D5\u05DE\u05D4\u05D2\u05E8"),
        "\u05D4\u05DC\u05DF" to setOf("\u05DC\u05D4\u05DC\u05DF", "\u05D5\u05DC\u05D4\u05DC\u05DF", "\u05E9\u05DC\u05D4\u05DC\u05DF"),
        "\u05D5\u05E8\u05D3\u05D4" to setOf("\u05D4\u05D5\u05E8\u05D3\u05D4", "\u05D5\u05D4\u05D5\u05E8\u05D3\u05D4", "\u05DC\u05D4\u05D5\u05E8\u05D3\u05D4"),
        "\u05D9\u05E2\u05E8\u05D4" to setOf("\u05E9\u05D9\u05E2\u05E8\u05D4", "\u05D5\u05E9\u05D9\u05E2\u05E8\u05D4"),
        "\u05DC\u05D1" to setOf("\u05DB\u05DC\u05D1", "\u05D5\u05DB\u05DC\u05D1", "\u05E9\u05DC\u05D1", "\u05D5\u05E9\u05DC\u05D1"),
        "\u05E1\u05D5\u05E4\u05D9" to setOf("\u05D4\u05E1\u05D5\u05E4\u05D9", "\u05D5\u05D4\u05E1\u05D5\u05E4\u05D9", "\u05D1\u05E1\u05D5\u05E4\u05D9"),
        "\u05E9\u05D0\u05D5\u05DC" to setOf("\u05DC\u05E9\u05D0\u05D5\u05DC", "\u05D5\u05DC\u05E9\u05D0\u05D5\u05DC"),
        "\u05E9\u05D5\u05DF" to setOf("\u05DC\u05E9\u05D5\u05DF", "\u05D5\u05DC\u05E9\u05D5\u05DF", "\u05E9\u05E9\u05D5\u05DF", "\u05E9\u05DE\u05E9\u05D5\u05DF"),
        "\u05E8\u05E0\u05D9" to setOf("\u05E9\u05DE\u05E8\u05E0\u05D9"),
        "\u05EA\u05E8\u05E6\u05D4" to setOf("\u05E9\u05EA\u05E8\u05E6\u05D4", "\u05D5\u05E9\u05EA\u05E8\u05E6\u05D4"),
        "\u05E2\u05DC\u05D9" to setOf("\u05D1\u05E2\u05DC\u05D9", "\u05D5\u05D1\u05E2\u05DC\u05D9", "\u05E9\u05D1\u05E2\u05DC\u05D9"),
        "\u05D7\u05E1\u05DF" to setOf("\u05DE\u05D7\u05E1\u05DF", "\u05D5\u05DE\u05D7\u05E1\u05DF"),
        "\u05E7\u05E8\u05D9\u05DF" to setOf("\u05DC\u05D4\u05E7\u05E8\u05D9\u05DF", "\u05DE\u05E7\u05E8\u05D9\u05DF"),
        // Arabic names hiding in everyday words: "actual" (so Ali), "at the
        // age of" (with Omar), "with hope", "in good (faith)"; and names that
        // start with the article's letters: "to despair" (Elias), "for the
        // important" (Ilham).
        "علي" to setOf("فعلي"),
        "عمر" to setOf("بعمر"),
        "امل" to setOf("بامل", "كامل", "وكامل"),
        "حسن" to setOf("بحسن"),
        "الياس" to setOf("للياس"),
        "الهام" to setOf("للهام"),
        // "Generous" (so Reem), "we have" (Dina), India (Hind), "her
        // mouth" (Maha).
        "ريم" to setOf("كريم", "وكريم", "فكريم"),
        "دينا" to setOf("لدينا", "ولدينا", "فلدينا"),
        "هند" to setOf("الهند", "والهند", "بالهند", "للهند"),
        "مها" to setOf("فمها"),
        // Russian and Ukrainian names whose case forms spell a common word:
        // "hello" on the phone (Alla), "when" (Kolya), "ago" and "that's why"
        // (Toma), "cute" and "dear" (Mila), "on the left" (Lev).
        "алла" to setOf("алло"),
        "коля" to setOf("коли"),
        "тома" to setOf("тому"),
        "мила" to setOf("мило", "милой"),
        "лев" to setOf("левом"),
        // "Need" (Nadya), "any" (Lyuba), "bones" (Kostya), "that's why"
        // (Tom), "data" (Dana), "people" (Lyuda), "has" (Maya).
        "надя" to setOf("надо"),
        "люба" to setOf("любой"),
        "костя" to setOf("костей"),
        "том" to setOf("тому"),
        "дана" to setOf("дано", "дані"),
        "женя" to setOf("жена", "жены", "жену", "женой"),
        "люда" to setOf("люди", "людей"),
        "леся" to setOf("леса", "лесу"),
        "нина" to setOf("нині"),
        "мая" to setOf("має", "маю"),
        "рада" to setOf("ради"),
        "ната" to setOf("нато"),
        "аня" to setOf("ані"),
    )

    /**
     * The Hebrew geresh, and the plain and typographic apostrophes a
     * transcript sometimes uses in its place, when they mark a diminutive
     * nickname ending glued straight onto a word with no space -
     * "savta'le" ("grandma," affectionately). [normalize] treats this the same
     * as any other punctuation and drops it, which would make it
     * indistinguishable from a genuine suffix change like "savta'ot"
     * ("grandmas") once every letter after the stem is kept; a diminutive
     * ending must instead be told apart by the marker actually being there in
     * the caption.
     */
    internal val diminutiveMarkers: Set<Int> = setOf(0x05F3, '\''.code, 0x2019)

    /**
     * [normalize], but cut at the first diminutive marker instead of dropping
     * it, so "savta'le" produces "savta" (the stem alone, with whatever
     * nickname ending followed the marker discarded) rather than the
     * un-tellable-apart "savtale". Empty when [word] carries no such marker at
     * all. The same ending is as often written with the mark after its lamed
     * ("savtal'e"), so a lamed right before a mark that only he follows also
     * gives the stem without it; the stem with it stays, for a name that ends
     * in lamed ("Michal'e").
     */
    internal fun diminutiveCores(word: String): List<String> {
        val scalars = word.codePoints().toArray()
        // A mark opening the word is a quote around it ('savta'le'), not the
        // one before a nickname ending.
        val markerIndex = (1 until scalars.size).firstOrNull { scalars[it] in diminutiveMarkers } ?: return emptyList()
        val core = normalize(String(scalars, 0, markerIndex))
        val ending = normalize(String(scalars, markerIndex + 1, scalars.size - markerIndex - 1))
        // "Don't" is no Don and "can't" no Can: that ending is never a nickname's.
        if (ending == "t" && core.endsWith("n")) return emptyList()
        val coreGraphemes = graphemesOf(core)
        if (ending != "ה" || coreGraphemes.size <= 2 || coreGraphemes.last() != "ל") return listOf(core)
        return listOf(core, normalize(coreGraphemes.dropLast(1).joinToString("")))
    }

    /**
     * A short, closed list of affectionate nicknames and alternate spellings
     * for the everyday address words a reader's alerts are mostly built from -
     * "savta" ("grandma") and "ima"/"ama" ("mom") - that do not decompose into
     * the stem plus a marked ending at all, so the geresh rule above cannot
     * catch them. Kept as an explicit word-to-word list, never a general
     * suffix or phonetic rule: a general rule would risk matching an
     * unrelated short configured word against some other short word that
     * happens to share an ending, which a fixed list tied to the specific
     * configured word cannot do.
     */
    val affectionateVariants: Map<String, Set<String>> = mapOf(
        "סבתא" to setOf("סבתוש", "סבתושה"),
        "אמא" to setOf("אימא"),
        "אימא" to setOf("אמא"),
    )

    /**
     * The plural, feminine and construct forms of the everyday words the app
     * suggests as alerts. Endings are otherwise never matched (see
     * [stripAttachedPrefix]), which left "did you take the medicines?" and
     * "the doctor (she) said" silent for alerts on "medicine" and "doctor". A
     * closed list for the same reason as [affectionateVariants]. A doctor's
     * title is also said and written both in full and as the abbreviation
     * (which normalizes to "dr"), so an alert on "Dr. Cohen" saved one way
     * stayed silent when the caption used the other. "على" inside a saved
     * phrase may be the name Ali typed with alef maqsura, so it also finds
     * "علي".
     */
    val otherForms: Map<String, Set<String>> = mapOf(
        "תרופה" to setOf("תרופות", "תרופת"),
        "רופא" to setOf("רופאה", "רופאים", "רופאות", "רופאת"),
        "דר" to setOf("דוקטור"),
        "דוקטור" to setOf("דר"),
        "على" to setOf("علي"),
    )

    internal fun containsHan(text: String): Boolean = containsScalar(text) { it in 0x4E00..0x9FFF || it in 0x3400..0x4DBF || it in 0x20000..0x323AF }

    internal fun containsHebrew(text: String): Boolean = containsScalar(text) { it in 0x0590..0x05FF || it in 0xFB1D..0xFB4F }

    /** Whether [text] has a scalar [matches] takes, asked without the stream of them that made 160 bytes each time. */
    private inline fun containsScalar(text: String, matches: (Int) -> Boolean): Boolean {
        var index = 0
        while (index < text.length) {
            val scalar = text.codePointAt(index)
            if (matches(scalar)) return true
            index += Character.charCount(scalar)
        }
        return false
    }

    /**
     * The app's own suggested everyday words, as said in each language it
     * offers them in. Only these get inflected endings matched; a name the
     * reader typed never does ("Dan" must not fire on "dance").
     */
    internal val inflectableOfferedWords: Set<String> by lazy {
        AlertSuggestions.words.flatMap { word ->
            UILanguage.entries.filter { it != UILanguage.Hebrew }.mapNotNull { language ->
                AlertSuggestions.meaning(word, language)?.let { normalize(it) }
            }
        }.toSet()
    }

    internal val spellingVariants: Map<String, Set<String>> = mapOf("mom" to setOf("mum", "mommy", "mummy"))

    private val vowels: Set<String> by lazy { graphemesOf("aeiouyаеёиоуыэюяіїєáéíóúàèìòùâêîôûäöüãõ").toSet() }

    /** "маме" for "мама", "medicines" for "medicine": the stem, less a final vowel, and at most two more letters. */
    internal fun isInflectedForm(word: String, phrase: String): Boolean {
        val phraseLetters = graphemesOf(phrase)
        if (phraseLetters.size < 4 || word == phrase || containsHebrew(phrase)) return false
        // Only exclude distinct words from the suggested word's ending rule.
        when (phrase) {
            "ліки" -> {
                if (word == "лікар") return false
                if (word == "ліками") return true
            }
            "abuela" -> if (word == "abuelo" || word == "abuelos") return false
            "medecin" -> if (word == "medecine" || word == "medecines") return false
        }
        val stem = if (phraseLetters.last() in vowels) phraseLetters.dropLast(1) else phraseLetters
        val wordLetters = graphemesOf(word)
        return wordLetters.size >= stem.size && wordLetters.subList(0, stem.size) == stem && wordLetters.size - stem.size <= 2
    }

    /**
     * The endings a Russian or Ukrainian name takes in a sentence: "Маше" ("to
     * Masha"), "Ивана" ("Ivan's"), and above all the Ukrainian vocative, the
     * form she is called by: "Оксано!", "Іване!", "Маріє!". A saved name stayed
     * silent on all of them. Grouped by how the name ends: its last vowel, soft
     * sign or й gives way to the ending; a name ending in a consonant keeps it.
     * A closed list, so "машина" ("car") is never "Маша".
     */
    internal val cyrillicNameEndings: List<Pair<Set<Char>, Set<String>>> = listOf(
        setOf('а', 'я') to setOf("а", "я", "ы", "и", "і", "ї", "е", "є", "у", "ю", "о", "ой", "ей", "ою", "ею", "єю"),
        setOf('ь', 'й') to setOf("я", "ю", "е", "и", "і", "ї", "ем", "єм", "єві"),
        setOf('о') to setOf("а", "у", "е", "ом", "ові"),
    )

    internal val consonantNameEndings: Set<String> = setOf("а", "у", "е", "і", "ом", "ові", "еві")

    internal fun isNameCaseForm(word: String, name: String): Boolean {
        if (word == name || name.length < 3 || !name.all { it.code in 0x0400..0x04FF }) return false
        if (everydayWordsNotNames[name]?.contains(word) == true) return false
        val last = name.last()
        val group = cyrillicNameEndings.firstOrNull { last in it.first }
        if (group != null) {
            val stem = name.dropLast(1)
            return stem.length >= 2 && group.second.any { word == stem + it }
        }
        if (last in "еиуыэюіїє") return false
        return consonantNameEndings.any { word == name + it }
    }

    /**
     * Small words that start a phrase far more often than they start a name:
     * "ten li or" ("give me light") must not read as the name "Lior".
     */
    internal val wordsThatTakeNoName: Set<String> = setOf("לי", "לו", "לה", "לך")

    internal val finalLetters: Map<String, String> = mapOf("ך" to "כ", "ם" to "מ", "ן" to "נ", "ף" to "פ", "ץ" to "צ")

    /**
     * Small words that follow a noun far more often than they finish a name:
     * "shir li" ("a song for me") must not read as "shirli".
     */
    internal val wordsThatNeverEndAName: Set<String> = setOf(
        "לי", "לו", "לה", "לך", "לנו", "לכם", "להם", "של", "את", "עם", "על", "אל", "כי", "גם", "זה", "זו", "לא",
        "\u05DE\u05D4", "\u05DE\u05D9", "\u05DB\u05DC",
    )

    /**
     * A word with each final letter written as its ordinary form, the shape
     * it takes inside a longer word: "ben" + "tzion" joined is "bentzion",
     * with the nun in its ordinary form.
     *
     * Each saved name folds every new word, or pair of words, on a line, so
     * a word whose characters are each one unit
     * ([Graphemes.splitsAtEveryUnit]), as caption words almost always are,
     * is folded a unit at a time: starting a character splitter for it made
     * about a kilobyte a word.
     */
    internal fun foldingFinalLetters(word: String): String {
        if (!Graphemes.splitsAtEveryUnit(word)) return graphemesOf(word).joinToString("") { finalLetters[it] ?: it }
        var folded: CharArray? = null
        for (index in word.indices) {
            val letter = word[index]
            if (letter !in '\u05DA'..'\u05E5') continue
            val ordinary = finalLetters[Graphemes.unit(letter)] ?: continue
            (folded ?: word.toCharArray().also { folded = it })[index] = ordinary[0]
        }
        return folded?.let { String(it) } ?: word
    }

    internal fun alternateForms(stem: String): Set<String> {
        val affectionate = affectionateVariants[stem] ?: return otherForms[stem] ?: emptySet()
        val other = otherForms[stem] ?: return affectionate
        return affectionate + other
    }

    /**
     * True if [normalizedWord] is a recognized affectionate form of [stem]:
     * [stem] itself, [rawWord] with a diminutive marker glued onto it (see
     * [diminutiveCores]), or one of [affectionateVariants]' fixed alternate
     * spellings/nicknames for [stem]. [rawWord] is the same caption word
     * before [normalize] stripped the marker that distinguishes a nickname
     * ending from a real suffix change.
     */
    fun isAffectionateVariant(rawWord: String, normalizedWord: String, stem: String): Boolean {
        if (normalizedWord == stem) return true
        if (diminutiveCores(rawWord).contains(stem)) return true
        return alternateForms(stem).contains(normalizedWord)
    }

    /**
     * [stripAttachedPrefix], extended to also accept an affectionate
     * diminutive or alternate-spelling form of [stem] - bare, or behind one of
     * the attached prepositions ("le-savta'le", "to grandma'le").
     */
    fun stripAttachedPrefixOrVariant(rawWord: String, normalizedWord: String, stem: String): Boolean {
        if (stripAttachedPrefix(normalizedWord, stem)) return true
        if (splittingPresentationForms(rawWord).any { it in '\u05DA'..'\u05E6' }) {
            val typed = typedSpelling(rawWord)
            if (typed != normalizedWord && stripAttachedPrefix(typed, stem)) return true
        }
        // A word with a mark in it can still be a listed nickname: the closing
        // quote of a quoted 'savtush' stopped it being looked up.
        if (diminutiveCores(rawWord).any { stripAttachedPrefix(it, stem) }) return true
        val variants = alternateForms(stem)
        return variants.contains(normalizedWord) || variants.any { stripAttachedPrefix(normalizedWord, it) }
    }
}

/**
 * Finds every place a caption mentions a keyword the reader cares about.
 * Multi-word phrases must match consecutively, whole caption words only (so
 * "Dan" never matches "Dana"), and the attached-prefix rule applies only to a
 * phrase's first word - a caption is far more likely to attach a prefix to the
 * word right after a preposition than in the middle of a fixed phrase. A
 * caption word that is standalone punctuation ("," set off by spaces on both
 * sides) does not break a phrase's consecutive words apart; a real word in
 * between still does. A word said as an affectionate nickname or alternate
 * spelling of a phrase's word still matches; see
 * [HebrewText.isAffectionateVariant].
 *
 * Keeps the words it has read (see `CaptionWord`), so, like the pipeline
 * that holds it, it is used from one thread at a time.
 */
data class KeywordAlertMatcher(var alerts: List<KeywordAlert>, val captionLanguage: String = "") {
    /**
     * The matches on a line still being written. A live pass that stops
     * mid-word ends on the model's ellipsis ("hatel..." on its way to
     * "hatelefon", the phone), and the stub can read as a name: over 6,602
     * live passes on broadcast speech it buzzed for "Tal" once, with nobody
     * called. The stub is left out until a later pass or the finished line
     * says the whole word; of the 16 names really said there, 15 buzzed on the
     * same pass as before and one 0.6 s later.
     */
    fun matchesInLiveText(text: String): List<KeywordMatch> {
        if (alerts.none { it.isEnabled }) return emptyList()
        // The words before the stub are read where they are on the line.
        val line = HebrewText.removingDirectionMarks(text)
        return matching(line, if (endsInCutOffWord(line)) endBeforeCutOffWord(line) else line.length)
    }

    /**
     * A saved phrase as matching reads it, worked out once rather than at
     * every word of every line.
     */
    private class Plan(phrase: String) {
        val words = HebrewText.phraseWords(phrase)
        val isSingleMona = words.singleOrNull() == "مني" && 'ى' in phrase
        val isHan = HebrewText.containsHan(phrase)
        val isInflectable = words.size == 1 && words[0] in HebrewText.inflectableOfferedWords
        val variants = if (isInflectable) HebrewText.spellingVariants[words[0]] ?: emptySet() else emptySet()
        val joined = HebrewText.foldingFinalLetters(words.joinToString(""))
        val gluesPairs = words.size == 1 && graphemesOf(joined).size >= 4
    }

    /**
     * One caption word, normalized once. A line still being written comes
     * again at every word with all of its words so far, and working out
     * every word again, for every alert, cost about a megabyte per word on a
     * line of a hundred Hebrew words with one name saved; a cheap phone's
     * garbage collector ran all the time someone talked without pausing.
     * Everything kept here follows from the word itself (and the matcher's
     * language), so keeping it changes no match.
     */
    private inner class CaptionWord(val raw: String) {
        val normalized = HebrewText.normalizeCaptionWord(raw)
        val trimmed = trimmingEdgePunctuation(raw)
        val blocksNameJoin = raw.lastOrNull { it !in "\"'”’»›)]}\u05F3\u05F4" }
            ?.let { it in ".!?\u2026,\u060C" } == true
        private val readings = HashMap<String, Reading>(2)

        fun readFor(phrase: String, plan: Plan): Reading = readings.getOrPut(phrase) { Reading(this, plan) }
    }

    /** A caption word as one saved phrase reads it: "l'Anne" is "Anne" for an alert on Anne. */
    private inner class Reading(word: CaptionWord, private val plan: Plan) {
        val raw: String
        val normalized: String

        init {
            val rest = if (word.normalized in plan.words) null else HebrewText.withoutElidedWord(word.raw, captionLanguage)
            raw = rest ?: word.raw
            normalized = if (rest == null) word.normalized else HebrewText.normalizeCaptionWord(rest)
        }

        val isWholeForm: Boolean = when {
            plan.isHan || plan.words.size != 1 -> false
            plan.isInflectable -> normalized in plan.variants || HebrewText.isInflectedForm(normalized, plan.words[0])
            else -> HebrewText.isNameCaseForm(normalized, plan.words[0]) || HebrewText.isLatinNameWithS(normalized, plan.words[0], captionLanguage)
        }

        // "From me" also follows "and" or "so". A full name or an
        // alert explicitly saved with ya still accepts either spelling.
        private val isFromMe: Boolean
            get() = (normalized == "مني" || normalized == "ومني" || normalized == "فمني") && 'ي' in raw

        val startsPhrase: Boolean = !plan.isHan && !(plan.isSingleMona && isFromMe) && (
            HebrewText.stripAttachedPrefixOrVariant(raw, normalized, plan.words[0]) ||
                HebrewText.startsSavedPhrase(normalized, plan.words[0], single = plan.words.size == 1)
            )

        val isJoinedPair: Boolean =
            !plan.isHan && plan.words.size == 2 && HebrewText.stripAttachedPrefix(HebrewText.foldingFinalLetters(normalized), plan.joined)

        private var continuing: Array<Boolean?>? = null

        fun continuesPhrase(offset: Int): Boolean {
            val known = continuing ?: arrayOfNulls<Boolean>(plan.words.size).also { continuing = it }
            return known[offset] ?: HebrewText.isAffectionateVariant(raw, normalized, plan.words[offset]).also { known[offset] = it }
        }

        /**
         * The next word this one was last glued to, as the string the answer
         * follows from: holding that word's reading instead kept a chain of
         * readings alive, word to word, past the words the matcher keeps.
         */
        private var gluedTo: String? = null
        private var gluesName = false

        fun gluesWith(next: Reading): Boolean {
            if (gluedTo != next.normalized) {
                gluesName = HebrewText.stripAttachedPrefix(HebrewText.foldingFinalLetters(normalized + next.normalized), plan.joined)
                gluedTo = next.normalized
            }
            return gluesName
        }
    }

    private val plans = HashMap<String, Plan>()
    private val knownWords = HashMap<String, CaptionWord>()
    private var lastCaption: List<CaptionWord> = emptyList()

    private fun planFor(phrase: String): Plan {
        plans[phrase]?.let { return it }
        if (plans.size >= KNOWN_PHRASES) plans.clear()
        return Plan(phrase).also { plans[phrase] = it }
    }

    /**
     * The words of [text], split at spaces, joiners and pauses, each the same
     * object as the last call's word at that place when it reads the same,
     * so the words a line already had cost nothing.
     */
    private fun captionWords(text: String, end: Int): List<CaptionWord> {
        val words = ArrayList<CaptionWord>(lastCaption.size + 1)
        var start = -1
        var index = 0
        while (index < end) {
            val codePoint = text.codePointAt(index)
            if (isBetweenWords(codePoint)) {
                if (start >= 0) words.add(captionWord(text, start, index, words.size))
                start = -1
            } else if (start < 0 || followsPause(text, index)) {
                if (start >= 0) words.add(captionWord(text, start, index, words.size))
                start = index
            }
            index += Character.charCount(codePoint)
        }
        if (start >= 0) words.add(captionWord(text, start, end, words.size))
        lastCaption = words
        return words
    }

    private fun captionWord(text: String, start: Int, end: Int, position: Int): CaptionWord {
        val before = lastCaption.getOrNull(position)
        if (before != null && before.raw.length == end - start && text.regionMatches(start, before.raw, 0, end - start)) return before
        val raw = text.substring(start, end)
        knownWords[raw]?.let { return it }
        if (knownWords.size >= KNOWN_WORDS) knownWords.clear()
        return CaptionWord(raw).also { knownWords[raw] = it }
    }

    /**
     * The matches in [text]. Direction marks are invisible and no part of a
     * word: one standing alone between the two halves of a split name was a
     * word of its own, and "savta" written as "sav", a mark and "ta" stayed
     * silent.
     */
    fun matches(text: String): List<KeywordMatch> {
        val line = HebrewText.removingDirectionMarks(text)
        return matching(line, line.length)
    }

    internal fun matchesAcrossCut(previous: String, text: String, live: Boolean): List<KeywordMatch> {
        if (alerts.none { it.isEnabled && HebrewText.phraseWords(it.phrase).size > 1 }) return emptyList()
        val line = HebrewText.removingDirectionMarks(previous)
        val caption = captionWords(line, line.length)
        val words = caption.takeLast(64)
        val left = words.joinToString(" ") { it.raw }
        val before = matches(left)
        val joined = "$left $text"
        val both = if (live) matchesInLiveText(joined) else matches(joined)
        // It must start on the left and need something from the right.
        return both.filter { it.wordIndex < words.size && it !in before && HebrewText.phraseWords(it.phrase).size > 1 }
            .map { it.copy(wordIndex = it.wordIndex + caption.size - words.size) }
    }

    /** The matches among the words of [text] before [end]. */
    private fun matching(text: String, end: Int): List<KeywordMatch> {
        if (alerts.none { it.isEnabled }) return emptyList()
        // Normalizing word-by-word (rather than normalizing the whole string
        // and re-splitting) keeps one entry per caption word, so a word's
        // index always means the same thing for its raw and normalized forms
        // even when a word is pure punctuation and normalizes to the empty
        // string.
        val caption = captionWords(text, end)
        if (caption.isEmpty()) return emptyList()

        val unordered = mutableListOf<Pair<KeywordMatch, Int>>()
        val repeatedInOneWord = HashSet<Int>()
        var sequence = 0
        for (alert in alerts) {
            if (!alert.isEnabled) continue
            val phrase = alert.phrase
            val plan = planFor(phrase)
            val phraseWords = plan.words
            // No skipping a line with fewer words than the phrase: a name
            // saved as two words can be the whole line written as one.
            if (phraseWords.isEmpty()) continue
            // "l'Anne" is the article and the name: for this alert the word
            // reads as the name, unless the saved phrase itself has the fused
            // spelling (a name like "D'Arcy"). See `Reading`.
            fun read(index: Int) = caption[index].readFor(phrase, plan)

            // Chinese captions have no spaces: a whole sentence is one
            // "word", so a saved word is looked for inside it.
            if (plan.isHan) {
                for ((text, wordIndex) in substringMatches(phraseWords.joinToString(" "), caption.indices.map { read(it).normalized })) {
                    unordered.add(KeywordMatch(alert.id, phrase, text, wordIndex) to sequence)
                    repeatedInOneWord.add(sequence)
                    sequence += 1
                }
                continue
            }

            if (phraseWords.size == 1) {
                for (index in caption.indices) {
                    if (!read(index).isWholeForm) continue
                    unordered.add(KeywordMatch(alert.id, phrase, caption[index].trimmed, index) to sequence)
                    sequence += 1
                }
            }

            for (start in caption.indices) {
                if (!read(start).startsPhrase) continue
                // A caption word that is pure punctuation ("," on its own,
                // surrounded by spaces) normalizes to the empty string; a
                // phrase's later words must still be found consecutively past
                // it, so it is skipped rather than treated as a real word that
                // breaks the phrase. A real filler word never normalizes to
                // empty, so it still blocks the match below.
                var cursor = start
                var isFullMatch = true
                for (offset in 1 until phraseWords.size) {
                    cursor += 1
                    while (cursor < caption.size && read(cursor).normalized.isEmpty()) cursor += 1
                    if (cursor >= caption.size || !read(cursor).continuesPhrase(offset)) {
                        isFullMatch = false
                        break
                    }
                }
                if (!isFullMatch) continue

                val matchedText = (start..cursor).map { caption[it].trimmed }.filter { it.isNotEmpty() }.joinToString(" ")
                unordered.add(KeywordMatch(alert.id, phrase, matchedText, start) to sequence)
                sequence += 1
            }

            // A two-part name is written both as one word and as two
            // ("bentzion", "ben tzion", "ben-tzion"): whichever way it was
            // saved, the caption may use the other.
            if (phraseWords.size == 2) {
                for (index in caption.indices) {
                    if (!read(index).isJoinedPair) continue
                    unordered.add(KeywordMatch(alert.id, phrase, caption[index].trimmed, index) to sequence)
                    sequence += 1
                }
            } else if (plan.gluesPairs) {
                // A pair is glued only when neither word was the name by
                // itself: "shel savta" (Grandma's) also glued into a
                // she-le-savta prefix chain, so one mention was two matches,
                // two notifications and two buzzes on a locked phone.
                val alone = unordered.filter { it.first.alertID == alert.id }.map { it.first.wordIndex }.toIntArray()
                for (index in 0 until caption.size - 1) {
                    if (index in alone || index + 1 in alone) continue
                    val word = read(index)
                    val next = read(index + 1)
                    if (word.normalized.isEmpty() || next.normalized.isEmpty()) continue
                    if (word.normalized in HebrewText.wordsThatTakeNoName) continue
                    if (next.normalized in HebrewText.wordsThatNeverEndAName) continue
                    if (caption[index].blocksNameJoin || !word.gluesWith(next)) continue
                    val matchedText = caption[index].trimmed + " " + caption[index + 1].trimmed
                    unordered.add(KeywordMatch(alert.id, phrase, matchedText, index) to sequence)
                    sequence += 1
                }
            }
        }

        // Matches are found alert-by-alert above, but callers want them in
        // caption order regardless of which alert fired; `sequence` breaks
        // ties deterministically for two alerts that match at the same word.
        // Two alerts that found exactly the same words at the same place are
        // one mention: a list holding both spellings of a two-part name (each
        // now matches the other) buzzed and notified twice for it.
        val seen = HashSet<String>()
        return unordered
            .sortedWith(compareBy({ it.first.wordIndex }, { it.second }))
            .filter { it.second in repeatedInOneWord || seen.add("${it.first.wordIndex} ${it.first.matchedText}") }
            .map { it.first }
    }

    companion object {
        private val commonSurnames = "王李张刘陈杨黄赵吴周徐孙马朱胡郭何高林罗郑梁谢宋唐许韩冯邓曹彭曾肖田董袁潘于蒋蔡余杜叶程苏魏吕丁任沈姚卢姜崔钟谭陆汪范金石廖贾夏韦付方白邹孟熊秦邱江尹薛闫段雷侯龙史陶黎贺顾毛郝龚邵万钱严覃武戴莫孔向汤".toSet()
        private val titleWords = setOf("老师", "医生", "大夫", "先生", "女士", "小姐", "阿姨", "叔叔", "同学", "师傅", "老板", "经理", "主任", "护士", "爷爷", "奶奶", "姐", "哥")
        private val longerWordPairs = setOf("明星")

        // A name inside a longer Chinese word or a different person's name is
        // not a call; a surname character only counts when it starts a run of
        // Chinese characters ("谢谢小明" keeps its match). A title word such as
        // 老师 is how people call "王老师", so it is exempt. The rule is identical on both phones; when unsure it matches.
        private fun isWholeChineseName(phrase: String, line: CharSequence, position: Int): Boolean {
            if (position > 0 && phrase !in titleWords && phrase.first() !in commonSurnames && line[position - 1] in commonSurnames &&
                (position == 1 || !HebrewText.containsHan(line[position - 2].toString()))
            ) return false
            val end = position + phrase.length
            if (end < line.length && "" + phrase.last() + line[end] in longerWordPairs) return false
            return true
        }

        private fun substringMatches(phrase: String, normalizedWords: List<String>): List<Pair<String, Int>> {
            val line = StringBuilder()
            val starts = mutableListOf<Pair<Int, Int>>()
            for ((index, word) in normalizedWords.withIndex()) {
                if (word.isEmpty()) continue
                if (line.isNotEmpty()) line.append(' ')
                starts.add(line.length to index)
                line.append(word)
            }
            val hits = mutableListOf<Pair<String, Int>>()
            if (phrase.isEmpty()) return hits
            var position = line.indexOf(phrase)
            while (position >= 0) {
                val whole = isWholeChineseName(phrase, line, position)
                if (whole) hits.add(phrase to (starts.lastOrNull { it.first <= position }?.second ?: 0))
                position = line.indexOf(phrase, position + if (whole) phrase.length else 1)
            }
            return hits
        }

        /** Caption words kept between calls; a line holds far fewer, and the rest are worked out again. */
        private const val KNOWN_WORDS = 512
        private const val KNOWN_PHRASES = 64

        /**
         * Whether the last word of [text], as [droppingCutOffWord] splits it,
         * ends in an ellipsis, read from the end of the line without
         * splitting all of it.
         */
        private fun endsInCutOffWord(text: String): Boolean {
            var index = text.length
            var dots = 0
            var inWord = false
            while (index > 0) {
                val codePoint = text.codePointBefore(index)
                index -= Character.charCount(codePoint)
                if (HebrewText.isDirectionMark(codePoint)) continue
                if (isBetweenWords(codePoint)) {
                    if (inWord) return false
                    continue
                }
                inWord = true
                if (codePoint == '…'.code) return dots == 0
                if (codePoint != '.'.code) return false
                dots += 1
                if (dots == 3) return true
            }
            return false
        }

        private fun isBetweenWords(codePoint: Int) = isKeywordWhitespace(codePoint) || HebrewText.isWordJoiner(codePoint)

        // Keep the pause on the first word. A comma between digits and
        // the single dots in an abbreviation belong to the original word.
        private fun followsPause(text: String, index: Int): Boolean {
            if (index == 0 || index == text.length) return false
            var start = index - 1
            when (text[start]) {
                ',', '\u060C', '\u2026' -> Unit
                '.' -> {
                    if (text[index] == '.') return false
                    while (start > 0 && text[start - 1] == '.') start--
                    if (index - start < 3) return false
                }
                else -> return false
            }
            if (!Character.isLetter(text.codePointAt(index))) return false
            while (start > 0) {
                val left = text.codePointBefore(start)
                when (Character.getType(left).toByte()) {
                    Character.NON_SPACING_MARK, Character.COMBINING_SPACING_MARK, Character.ENCLOSING_MARK ->
                        start -= Character.charCount(left)
                    else -> return Character.isLetter(left)
                }
            }
            return false
        }

        /**
         * Where the words [droppingCutOffWord] keeps end in [text], a line
         * with its direction marks taken out that [endsInCutOffWord]: the
         * start of the last word it drops, found from the end of the line.
         */
        private fun endBeforeCutOffWord(text: String): Int {
            var end = text.length
            while (true) {
                while (end > 0 && isBetweenWords(text.codePointBefore(end))) end -= Character.charCount(text.codePointBefore(end))
                if (end == 0) return 0
                var start = end
                while (start > 0 && !isBetweenWords(text.codePointBefore(start))) {
                    start -= Character.charCount(text.codePointBefore(start))
                    if (followsPause(text, start)) break
                }
                if (HebrewText.normalize(text.substring(start, end)).isNotEmpty()) return start
                end = start
            }
        }

        internal fun droppingCutOffWord(text: String): String {
            if (!endsInCutOffWord(text)) return text
            val line = HebrewText.removingDirectionMarks(text)
            val separated = buildString {
                for (index in line.indices) {
                    if (followsPause(line, index)) append(' ')
                    append(line[index])
                }
            }
            val words = splitOnKeywordWhitespace(HebrewText.separatingJoiners(separated)).toMutableList()
            val last = words.lastOrNull() ?: return text
            if (!(last.endsWith("...") || last.endsWith("…"))) return text
            while (words.isNotEmpty() && HebrewText.normalize(words.last()).isEmpty()) words.removeAt(words.lastIndex)
            if (words.isNotEmpty()) words.removeAt(words.lastIndex)
            return words.joinToString(" ")
        }

        /**
         * Strips only leading and trailing punctuation/symbol characters,
         * leaving case and niqqud untouched, so `matchedText` reads as the word
         * actually looked in the caption ("savta" out of "\"savta\"" or
         * "savta,") rather than the fully normalized comparison form.
         */
        private fun trimmingEdgePunctuation(word: String): String {
            val scalars = word.codePoints().toArray()
            fun isEdge(codePoint: Int) = isKeywordPunctuation(codePoint) || isKeywordSymbol(codePoint)
            var from = 0
            var to = scalars.size
            while (from < to && isEdge(scalars[from])) from++
            while (to > from && isEdge(scalars[to - 1])) to--
            return String(scalars, from, to - from)
        }
    }
}

/**
 * Suppresses repeat alerts on the same match as a caption's partial updates
 * keep arriving for one utterance ("today" -> "today grandma" -> "today
 * grandma ate"): without this, buzzing/highlighting would fire again on every
 * single token the engine emits for the same utterance instead of once when
 * the keyword first appears.
 *
 * Counted per word rather than keyed on its position: a later pass that drops
 * a filler word earlier in the sentence moves "savta" from the third word to
 * the second, and by position that read as a new mention, a second buzz for
 * one she already heard. The second "savta" in a line is still a second
 * mention.
 */
class KeywordAlertDeduplicator {
    /** For each utterance, how many mentions of each word were reported. */
    private val reportedByUtterance = HashMap<UUID, MutableMap<UUID, Int>>()

    /** Oldest-first order of tracked utterance ids, used only to know which one to evict once the cap is hit. */
    private val trackingOrder = ArrayList<UUID>()

    fun newMatches(utteranceID: UUID, matches: List<KeywordMatch>): List<KeywordMatch> {
        val reportedCounts = reportedByUtterance[utteranceID] ?: HashMap()
        val isNewUtterance = reportedByUtterance[utteranceID] == null

        val fresh = mutableListOf<KeywordMatch>()
        val seenThisPass = HashMap<UUID, Int>()
        for (match in matches.sortedBy { it.wordIndex }) {
            val ordinal = seenThisPass[match.alertID] ?: 0
            seenThisPass[match.alertID] = ordinal + 1
            if (ordinal >= (reportedCounts[match.alertID] ?: 0)) fresh.add(match)
        }
        for ((alertID, count) in seenThisPass) {
            reportedCounts[alertID] = maxOf(reportedCounts[alertID] ?: 0, count)
        }
        reportedByUtterance[utteranceID] = reportedCounts

        if (isNewUtterance) {
            trackingOrder.add(utteranceID)
            if (trackingOrder.size > maxTrackedUtterances) {
                val oldest = trackingOrder.removeAt(0)
                reportedByUtterance.remove(oldest)
            }
        }
        return fresh
    }

    fun forget(utteranceID: UUID) {
        reportedByUtterance.remove(utteranceID)
        trackingOrder.removeAll { it == utteranceID }
    }

    fun forgetAll() {
        reportedByUtterance.clear()
        trackingOrder.clear()
    }

    companion object {
        /**
         * How many utterances' worth of "already reported" state to keep. A
         * live-captioning session can run for hours, and nothing ever tells
         * this type an utterance is done with for good (an engine's "final"
         * marker can be missed) - without a cap this map would grow for the
         * whole conversation. Bounding it to recent utterances only re-fires an
         * alert for one that scrolled far out of view, which is a cosmetic
         * edge case, not a correctness one.
         */
        const val maxTrackedUtterances = 64
    }
}

/**
 * Whether a keyword said again should get her attention again.
 *
 * Her name is the most common keyword, and at a family dinner it is said over
 * and over. A buzz, the "said: ..." pill and a screen-reader announcement
 * every time would soon be switched off altogether. So each word gets her
 * attention at most once every [cooldownSeconds]; every line it is said in is
 * still highlighted with a bell, so nothing is lost scrolling back. Shorter
 * than the 30 seconds between notifications: someone repeating her name
 * because she didn't react is exactly when the buzz helps.
 */
class KeywordAttentionPolicy(var cooldownSeconds: Double = 15.0) {
    private val lastAttentionAt = HashMap<UUID, Double>()

    /** Whether this hit should buzz and show, recording it if so. */
    fun claimAttention(alertID: UUID, timestamp: Double): Boolean {
        // A clock set back must not silence her name for as long as it was set back.
        val last = lastAttentionAt[alertID]
        if (last != null && timestamp >= last && timestamp - last < cooldownSeconds) return false
        lastAttentionAt[alertID] = timestamp
        return true
    }

    override fun equals(other: Any?): Boolean =
        other is KeywordAttentionPolicy && cooldownSeconds == other.cooldownSeconds && lastAttentionAt == other.lastAttentionAt

    override fun hashCode(): Int = cooldownSeconds.hashCode() * 31 + lastAttentionAt.hashCode()
}
