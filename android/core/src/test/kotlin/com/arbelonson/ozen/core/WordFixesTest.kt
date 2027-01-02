package com.arbelonson.ozen.core

import java.text.Normalizer
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals
import kotlin.test.assertNull

class WordFixesTest {
    private fun fix(heard: String, written: String) = WordFix(heard, written)
    private fun run(text: String, vararg fixes: WordFix) = WordFixes.apply(fixes.toList(), text)

    @Test fun aRefusalSaysWhyAddFixIsGreyAndIsNullExactlyWhenItCanAdd() {
        val none = emptyList<WordFix>()
        assertEquals(WordFixes.Refusal.SameWord, WordFixes.refusal(fix("nasa", "NASA"), none))
        assertEquals(WordFixes.Refusal.HeardWords, WordFixes.refusal(fix("one two three four five", "x"), none))
        assertEquals(WordFixes.Refusal.HeardWords, WordFixes.refusal(fix("ok, dana", "Dana"), none))
        assertEquals(WordFixes.Refusal.TooLong, WordFixes.refusal(fix("a".repeat(41), "b"), none))
        assertEquals(WordFixes.Refusal.Missing, WordFixes.refusal(fix("dana", "  "), none))
        val full = (1..WordFixes.MAXIMUM_FIXES).map { fix("word$it", "Word number $it") }
        assertEquals(WordFixes.Refusal.Full, WordFixes.refusal(fix("dana", "Dana Levi"), full))
        assertNull(WordFixes.refusal(fix("word7", "Seven"), full))
        assertNull(WordFixes.refusal(fix("dana", "Dana Levi"), none))
        val samples = listOf(fix("nasa", "NASA"), fix("a b c d e", "x"), fix("ok, dana", "Dana"), fix("dana", "Dana Levi"), fix("", "x"), fix("שלום", "שלום"), fix("מאיה", "מיה"))
        for (sample in samples) assertEquals(WordFixes.canAdd(sample, none), WordFixes.refusal(sample, none) == null, sample.toString())
    }

    @Test fun aRefusalNoteNamesTheRuleAndAnEmptyBoxNeedsNone() = Localization.withLanguage(UILanguage.English) {
        assertEquals("Up to 40 letters and spaces in each box.", WordFixes.refusalNote(WordFixes.Refusal.TooLong))
        assertEquals("In “Heard”: up to 4 words, with only spaces between them.", WordFixes.refusalNote(WordFixes.Refusal.HeardWords))
        assertEquals("The list is full. Delete a fix to add another.", WordFixes.refusalNote(WordFixes.Refusal.Full))
        assertNull(WordFixes.refusalNote(WordFixes.Refusal.Missing))
        assertNull(WordFixes.refusalNote(null))
    }

    // A conversation that couldn't be read just now said the line changed
    // or was gone, though the line was fine and trying again could help.
    @Test fun aFixThatWasNotSavedSaysWhyTheLineChangedOrTheConversationCouldNotBeReadJustNow() {
        Localization.withLanguage(UILanguage.English) {
            assertNull(WordFixResult.Saved.note)
            assertEquals("The line changed or is gone, so the fix was not saved.", WordFixResult.LineChanged.note)
            assertEquals("The conversation couldn’t be read just now, so the fix was not saved. Try again in a moment.", WordFixResult.Unreadable.note)
        }
        Localization.withLanguage(UILanguage.Hebrew) {
            assertEquals("לא היה אפשר לקרוא את השיחה כרגע, ולכן התיקון לא נשמר. אפשר לנסות שוב עוד רגע.", WordFixResult.Unreadable.note)
        }
    }

    @Test fun rule1WholeWordsIgnoringLatinCase() {
        val avi = fix("aval", "Avi")
        assertEquals("I saw Avi today", run("I saw aval today", avi))
        assertEquals("I saw Avi today", run("I saw Aval today", avi))
        assertEquals("is available", run("is available", avi))
    }

    @Test fun rule2PunctuationStays() {
        val avi = fix("aval", "Avi")
        assertEquals("Avi,", run("aval,", avi))
        assertEquals("(Avi)", run("(aval)", avi))
        assertEquals("Avi?", run("aval?", avi))
    }

    @Test fun rule3HebrewPrefixKept() {
        val f = fix("רותם", "רותי")
        assertEquals("ורותי באה", run("ורותם באה", f))
        assertEquals("לרותי", run("לרותם", f))
        assertEquals("שלרותי", run("שלרותם", f))
        assertEquals("רותי", run("רותם", f))
        assertEquals("גרותם", run("גרותם", f))
        assertEquals("ושלהרותם", run("ושלהרותם", f))
    }

    @Test fun aHebrewPrefixKeptBeforeLatinLettersOrANumberTakesAMaqaf() {
        val phone = fix("אייפון", "iPhone")
        assertEquals("קניתי ב\u05BEiPhone", run("קניתי באייפון", phone))
        assertEquals("ושב\u05BEiPhone", run("ושבאייפון", phone))
        assertEquals("iPhone חדש", run("אייפון חדש", phone))
        assertEquals("ב\u05BE7", run("בשבע", fix("שבע", "7")))
        assertEquals("ורותי", run("ורותם", fix("רותם", "רותי")))
    }

    @Test fun rule3PrefixNotAppliedToLatin() {
        assertEquals("lavi", run("lavi", fix("avi", "Avi")))
    }

    @Test fun rule4NiqqudIgnoredAndWrittenExact() {
        val f = fix("רותם", "רֻתִי")
        assertEquals("רֻתִי", run("רוּתָם", f))
        assertEquals("Avi", run("a", fix("a", "Avi")))
    }

    @Test fun rule5PhraseAcrossSingleSpaces() {
        val f = fix("bat sheva", "Batsheva")
        assertEquals("I met Batsheva.", run("I met Bat Sheva.", f))
        assertEquals("bat  sheva", run("bat  sheva", f))
        assertEquals("bat, sheva", run("bat, sheva", f))
    }

    @Test fun rule5PhraseLimitIsFourWords() {
        assertEquals("X", run("a b c d", fix("a b c d", "X")))
        assertEquals("a b c d e", run("a b c d e", fix("a b c d e", "X")))
    }

    @Test fun rule6LongerPhraseWins() {
        val fixes = arrayOf(fix("bat", "B"), fix("bat sheva", "Batsheva"))
        assertEquals("Batsheva ok", run("bat sheva ok", *fixes))
    }

    @Test fun rule6NoChaining() {
        assertEquals("b", run("a", fix("a", "b"), fix("b", "c")))
        assertEquals("b c", run("a b", fix("a", "b"), fix("b", "c")).let { it })
    }

    @Test fun fortyHindiLettersFitBothFieldsAndTheNextLetterIsRefused() {
        val heard = "कि".repeat(40)
        val written = "की".repeat(40)
        val change = fix(heard, written)
        assertNull(WordFixes.refusal(change, emptyList()))
        assertEquals(listOf(change), WordFixes.addingIfRoom(fix(" $heard ", " $written "), emptyList()))
        assertEquals(WordFixes.Refusal.TooLong, WordFixes.refusal(fix(heard + "कि", written), emptyList()))
        assertEquals(WordFixes.Refusal.TooLong, WordFixes.refusal(fix(heard, written + "की"), emptyList()))
    }

    @Test fun spacesAndLineBreaksStillCountBeforeNormalizingHeardWords() {
        val phrase = "कि".repeat(38) + "\nत"
        val change = fix(phrase, "one\ntwo")
        assertEquals(listOf(fix(phrase.replace('\n', ' '), change.written)), WordFixes.addingIfRoom(change, emptyList()))
        assertEquals(WordFixes.Refusal.TooLong, WordFixes.refusal(fix(phrase + "a", "word"), emptyList()))
        assertEquals(WordFixes.Refusal.HeardWords, WordFixes.refusal(fix("a\nb\nc\nd\ne", "word"), emptyList()))
    }

    @Test fun importedFixesKeepTheLastWholeCharacterAndSkipUnboundedMarks() {
        val heard = "a".repeat(39) + "कि"
        val written = "b".repeat(39) + "😀"
        val marks = "a" + "\u0301".repeat(10_000)
        val json = """{"wordFixes":[{"heard":"${heard}x","written":"${written}y"},{"heard":"other","written":"$marks"}]}"""
        val kept = AppSettings.fromJson(json).wordFixes
        assertEquals(listOf(fix(heard, written)), kept)
        assertEquals(WordFixes.Refusal.TooLong, WordFixes.refusal(fix(marks, "other"), emptyList()))
    }

    @Test fun rule7Normalized() {
        val out = WordFixes.normalized(
            listOf(
                fix("  aval ", " Avi "),
                fix("", "x"),
                fix("same", "SAME"),
                fix("AVAL", "Other"),
                fix("b".repeat(50), "c".repeat(50)),
            ),
        )
        assertEquals(listOf(fix("aval", "Avi"), fix("b".repeat(40), "c".repeat(40))), out)
    }

    @Test fun rule7SameIgnoringNiqqudDropped() {
        assertEquals(emptyList(), WordFixes.normalized(listOf(fix("רוּתם", "רותם"))))
    }

    @Test fun rule7MaximumHundred() {
        val many = (1..150).map { fix("w$it", "v$it") }
        val out = WordFixes.normalized(many)
        assertEquals(100, out.size)
        assertEquals(fix("w1", "v1"), out.first())
    }

    @Test fun rule8NoFixesLeavesTextAlone() {
        assertEquals("Hello  there", WordFixes.apply(emptyList(), "Hello  there"))
    }

    @Test
    fun tappingWordsBuildsAPhraseOfUpToFour() {
        var at: IntRange? = null
        at = WordFixes.tapped(at, 2)
        assertEquals(2..2, at)
        at = WordFixes.tapped(at, 3)
        assertEquals(2..3, at)
        at = WordFixes.tapped(at, 1)
        assertEquals(1..3, at)
        at = WordFixes.tapped(at, 0)
        assertEquals(0..3, at)
        assertEquals(5..5, WordFixes.tapped(at, 5))
        assertEquals(1..3, WordFixes.tapped(0..3, 0))
        assertEquals(null, WordFixes.tapped(2..2, 2))
        assertEquals(listOf("Hello", "wor'ld"), WordFixes.wordsOf("Hello, wor'ld!"))
    }

    @Test fun aWordToTapKeepsTheGereshThatEndsANameButNotThePunctuationAfterIt() {
        assertEquals(listOf("שלום", "ג׳ורג׳", "מה", "נשמע"), WordFixes.wordsOf("שלום ג׳ורג׳, מה נשמע?"))
        assertEquals(listOf("ג'ורג'", "בא"), WordFixes.wordsOf("ג'ורג' בא"))
        assertEquals(listOf("ג’ורג’", "בא"), WordFixes.wordsOf("ג’ורג’ בא"))
        assertEquals(listOf("ג׳וֹרְגְ׳", "בא"), WordFixes.wordsOf("ג׳וֹרְגְ׳ בא"))
        assertEquals(listOf("ג׳ורג׳"), WordFixes.wordsOf("\"ג׳ורג׳\"."))
        assertEquals(listOf("פרופ׳", "כהן"), WordFixes.wordsOf("פרופ׳ כהן"))
        assertEquals(listOf("ג׳ורג", "בא"), WordFixes.wordsOf("ג׳ורג בא"))
        assertEquals(listOf("james", "said"), WordFixes.wordsOf("‘james’ said"))
        assertEquals(listOf("James", "car"), WordFixes.wordsOf("James' car"))
    }

    @Test fun normalizedDropsBlankWrittenAndPhrasesApplyCannotUse() {
        assertEquals(emptyList(), WordFixes.normalized(listOf(fix("aval", "   "))))
        assertEquals(emptyList(), WordFixes.normalized(listOf(fix("a b c d e", "X"))))
        assertEquals(listOf(fix("a b c d", "X")), WordFixes.normalized(listOf(fix("a b c d", "X"))))
        assertEquals("a b", run("a b", fix("a", "")))
    }

    @Test fun selectionNeverReachesAcrossPunctuation() {
        val connected = { first: Int -> WordFixes.joinedBySpace("bat, sheva ok", first) }
        assertEquals(false, connected(0))
        assertEquals(true, connected(1))
        assertEquals(1..1, WordFixes.tapped(0..0, 1, connected))
        assertEquals(1..2, WordFixes.tapped(1..1, 2, connected))
    }

    @Test fun aNamesEndingGereshIsNoPunctuationBeforeTheNextHeardWordACommaAfterItIs() {
        for (geresh in listOf("׳", "'", "’")) {
            val name = "ג${geresh}ורג$geresh"
            assertNull(WordFixes.refusal(fix("$name בוש", "George Bush"), emptyList()), name)
        }
        assertEquals(WordFixes.Refusal.HeardWords, WordFixes.refusal(fix("ג׳ורג׳, בוש", "George Bush"), emptyList()))
        assertEquals(WordFixes.Refusal.HeardWords, WordFixes.refusal(fix("james' car", "the car"), emptyList()))
    }

    @Test fun aSelectionReachesPastANamesEndingGereshNotPastACommaAfterIt() {
        for (geresh in listOf("׳", "'", "’")) {
            val line = "ראיתי את ג${geresh}ורג$geresh בוש אתמול"
            val connected = { first: Int -> WordFixes.joinedBySpace(line, first) }
            assertEquals(true, connected(2), line)
            assertEquals(2..3, WordFixes.tapped(2..2, 3, connected), line)
            assertEquals(2..3, WordFixes.tapped(3..3, 2, connected), line)
        }
        assertEquals(false, WordFixes.joinedBySpace("ראיתי את ג׳ורג׳, בוש אתמול", 2))
        assertEquals(false, WordFixes.joinedBySpace("james' car", 0))
    }

    @Test fun aWordToTapLeavesOutTheClosingQuoteOfAQuotedHebrewWordAndKeepsANamesGereshBeforeIt() {
        assertEquals(listOf("שלום", "בא"), WordFixes.wordsOf("‘שלום’ בא"))
        assertEquals(listOf("שלום", "בא"), WordFixes.wordsOf("'שלום' בא"))
        assertEquals(listOf("אמרתי", "שלום", "לכולם"), WordFixes.wordsOf("אמרתי ‘שלום’ לכולם"))
        assertEquals(listOf("ג׳ורג׳", "בוש"), WordFixes.wordsOf("‘ג׳ורג׳ בוש’"))
        assertEquals(listOf("ג׳ורג׳", "בא"), WordFixes.wordsOf("‘ג׳ורג׳’ בא"))
        assertEquals(listOf("ג'ורג'", "בא"), WordFixes.wordsOf("'ג'ורג'' בא"))
        assertEquals(listOf("שלום", "ג’ורג’", "בא"), WordFixes.wordsOf("‘שלום’ ג’ורג’ בא"))
        assertEquals(listOf("hello", "ג’ורג’", "בא"), WordFixes.wordsOf("‘hello’ ג’ורג’ בא"))
        assertEquals(listOf("שלום", "ג'ורג'", "בא"), WordFixes.wordsOf("‘שלום ג'ורג' בא"))
        val shown = "אמרתי ‘שלום’ לכולם"
        val heard = WordFixes.wordsOf(shown)[1]
        assertEquals("אמרתי ‘Shalom’ לכולם", WordFixes.apply(listOf(fix(heard, "Shalom")), shown))
    }

    @Test fun aClosingQuoteKeepsAHeardPhraseFromGoingOnAndAQuotedPhraseStillJoins() {
        assertEquals(false, WordFixes.joinedBySpace("‘שלום’ בא", 0))
        assertEquals(false, WordFixes.joinedBySpace("'שלום' בא", 0))
        assertEquals(WordFixes.Refusal.HeardWords, WordFixes.refusal(fix("‘שלום’ בא", "Shalom ba"), emptyList()))
        val line = "ראיתי את ‘ג׳ורג׳ בוש’ אתמול"
        val connected = { first: Int -> WordFixes.joinedBySpace(line, first) }
        assertEquals(true, connected(2))
        assertEquals(false, connected(3))
        assertEquals(2..3, WordFixes.tapped(2..2, 3, connected))
        assertNull(WordFixes.refusal(fix("‘ג׳ורג׳ בוש’", "George Bush"), emptyList()))
        val picked = WordFixes.wordsOf(line).subList(2, 4).joinToString(" ")
        assertEquals("ג׳ורג׳ בוש", picked)
        assertEquals("ראיתי את ‘George Bush’ אתמול", WordFixes.apply(listOf(fix(picked, "George Bush")), line))
    }

    @Test fun aKatakanaNameIsFixedInsideAJapaneseLineWithNoSpacesButNotInsideALongerKatakanaWord() {
        val tom = fix("トム", "トモ")
        assertEquals("トモさんが来た", run("トムさんが来た", tom))
        assertEquals("昨日トモに会った", run("昨日トムに会った", tom))
        assertEquals("トモ・クルーズが来た", run("トム・クルーズが来た", tom))
        assertEquals("トムソンさんが来た", run("トムソンさんが来た", tom))
        assertEquals("アトムが好き", run("アトムが好き", tom))
        assertEquals("メアリーさんが来た", run("メアリーさんが来た", fix("メアリ", "マリ")))
        assertEquals("ジョンが来た", run("ジョンが来た", fix("ジ", "ジー")))
        assertEquals("ジャンとトムソン", run("ジョンとトムソン", fix("ジョン", "ジャン")))
    }

    @Test fun aHeardWordAllInHiraganaIsFixedOnlyAsAWholeWordSoParticlesAndVerbEndingsInAJapaneseLineAreUntouched() {
        assertEquals("トムは来た", run("トムは来た", fix("は", "わ")))
        assertEquals("トムが来た", run("トムが来た", fix("が", "か")))
        assertEquals("トムの本", run("トムの本", fix("の", "野")))
        assertEquals("高かった", run("高かった", fix("かった", "勝った")))
        assertEquals("サクラ が 咲いた", run("さくら が 咲いた", fix("さくら", "サクラ")))
        assertEquals("トモはトムソンの友達", run("トムはトムソンの友達", fix("トム", "トモ"), fix("は", "わ"), fix("の", "野")))
    }

    @Test fun aHeardWordOfKanjiAndKanaIsFixedInsideAJapaneseLineItsKatakanaKeptWhole() {
        assertEquals("昨日田仲さんが来た", run("昨日田中さんが来た", fix("田中さん", "田仲さん")))
        assertEquals("トモ君が来た", run("トム君が来た", fix("トム君", "トモ君")))
        assertEquals("アトム君が来た", run("アトム君が来た", fix("トム君", "トモ君")))
        assertEquals("トモさんが来た", run("トムさんが来た", fix("トムさん", "トモさん")))
        assertEquals("それはすごーいね", run("それはすごーいね", fix("すごーい", "すごい")))
    }

    @Test fun aJapaneseLineAKanaFixRewroteIsLeftAsItIsWhenTheSameFixRunsOnItAgain() {
        val cases = listOf(
            fix("トム", "トムさん") to "トムが来た",
            fix("トム", "トム・ハンクス") to "昨日トムに会った",
            fix("ジョン", "ジョン・スミス") to "ジョンが来た",
            fix("トム", "トム ハンクス") to "トムが来た",
            fix("トム", "山田 トム") to "トムが来た",
            fix("王", "王 医生") to "王来了",
        )
        for ((one, line) in cases) {
            val once = run(line, one)
            assertNotEquals(line, once, "${one.heard} on $line")
            assertEquals(once, run(once, one), "${one.heard} on $line")
        }
        assertEquals("トム ハンクス ハンクスソンが来た", run("トム ハンクスソンが来た", fix("トム", "トム ハンクス")))
    }

    @Test fun aDoubtfulWordInAJapaneseLineKeepsItsDoubtOnWhatAKanaFixWroteThere() {
        val tom = listOf(fix("トム", "トモ"))
        assertEquals(listOf("トモさんが来た"), WordFixes.applyToUncertain(tom, "トムさんが来た", listOf("トムさんが来た")))
        val heard = "今日は トムさんが来た"
        val shown = WordFixes.apply(tom, heard)
        val marked = UncertainWords.ranges(shown, WordFixes.applyToUncertain(tom, heard, listOf("トムさんが来た")))
        assertEquals(listOf("トモさんが来た"), marked.map { shown.substring(it.start, it.endExclusive) })
        assertEquals(listOf("トムソンさんが来た"), WordFixes.applyToUncertain(tom, "トムソンさんが来た", listOf("トムソンさんが来た")))
        assertEquals(listOf("トムは来た"), WordFixes.applyToUncertain(listOf(fix("は", "わ")), "トムは来た", listOf("トムは来た")))
    }

    @Test fun aHeardWordWithTheKanjiRepeatMarkOrWithClosingMarkOrZeroIsFixedInsideALineWithNoSpaces() {
        assertEquals("昨日笹木さんが来た", run("昨日佐々木さんが来た", fix("佐々木", "笹木")))
        assertEquals("昨日ササキさんが来た", run("昨日佐々木さんが来た", fix("佐々木さん", "ササキさん")))
        assertEquals("ときどき雨が降る", run("時々雨が降る", fix("時々", "ときどき")))
        assertEquals("多くの人びとが来た", run("多くの人々が来た", fix("人々", "人びと")))
        assertEquals("明日が締切です", run("明日が〆切です", fix("〆切", "締切")))
        assertEquals("我2026年去了", run("我二〇二六年去了", fix("二〇二六年", "2026年")))
        assertEquals("笹木", run("佐々木", fix("佐々木", "笹木")))
    }

    @Test fun theRepeatMarkAloneOrAtTheStartOfAHeardWordIsNeverFoundInsideAWordWhileAKanjiNextToItStillIs() {
        assertEquals("佐々木さんが来た", run("佐々木さんが来た", fix("々", "木")))
        assertEquals("部分々々で違う", run("部分々々で違う", fix("々々", "部分")))
        assertEquals("佐々木さんが来た", run("佐々木さんが来た", fix("々木", "樹")))
        assertEquals("佐々樹さんが来た", run("佐々木さんが来た", fix("木", "樹")))
        assertEquals("左々木さんが来た", run("佐々木さんが来た", fix("佐", "左")))
    }

    @Test fun aLineAFixWithTheRepeatMarkRewroteIsLeftAsItIsWhenTheSameFixRunsOnItAgain() {
        val cases = listOf(
            fix("佐々木", "佐々木さん") to "佐々木が来た",
            fix("佐々木", "佐々木 太郎") to "昨日佐々木に会った",
            fix("時々", "時々は") to "時々雨",
        )
        for ((one, line) in cases) {
            val once = run(line, one)
            assertNotEquals(line, once, "${one.heard} on $line")
            assertEquals(once, run(once, one), "${one.heard} on $line")
        }
    }

    @Test fun aDoubtfulWordInAJapaneseLineKeepsItsDoubtOnWhatAFixWithTheRepeatMarkWroteThere() {
        val sasaki = listOf(fix("佐々木", "笹木"))
        assertEquals(listOf("昨日笹木さんが来た"), WordFixes.applyToUncertain(sasaki, "昨日佐々木さんが来た", listOf("昨日佐々木さんが来た")))
        val heard = "今日は 佐々木さんが来た"
        val shown = WordFixes.apply(sasaki, heard)
        val marked = UncertainWords.ranges(shown, WordFixes.applyToUncertain(sasaki, heard, listOf("佐々木さんが来た")))
        assertEquals(listOf("笹木さんが来た"), marked.map { shown.substring(it.start, it.endExclusive) })
        assertEquals(listOf("佐々木さんが来た"), WordFixes.applyToUncertain(listOf(fix("々", "木")), "佐々木さんが来た", listOf("佐々木さんが来た")))
    }

    @Test fun reusableRuleHasNoPosition() {
        val rules = WordFixes.adding(WordFix("see", "sea", 1..1), emptyList())
        assertNull(rules.single().picked)
        assertEquals("sea, sea!", WordFixes.apply(rules, "see, see!"))
    }

    @Test fun tappedWords() {
        val file = java.io.File(System.getProperty("ozen.fixtures"), "logic/tapped-words.tsv")
        for (row in file.readLines()) {
            val (line, first, last, written, expected) = row.split('\t')
            val range = first.toInt()..last.toInt()
            val heard = WordFixes.wordsOf(line).slice(range).joinToString(" ")
            val fix = WordFix(heard, written, range)
            assertEquals(expected, WordFixes.applyingEdit(fix, line))
        }
    }

    @Test fun movedWords() {
        val file = java.io.File(System.getProperty("ozen.fixtures"), "logic/moved-words.tsv")
        for (row in file.readLines()) {
            val (line, edits, final, expected) = row.split('\t')
            checkEdits(line, edits, final, expected)
        }
    }

    @Test fun nestedEditsSeed20270102() {
        val rows = java.io.File(System.getProperty("ozen.fixtures"), "logic/nested-20270102.tsv").readLines()
        assertEquals(160, rows.size)
        for (row in rows) {
            val (line, edits, shown, reading, expected) = row.split('\t')
            checkEdits(line, edits, line, shown)
            checkEdits(line, edits, reading, expected)
        }
    }

    private fun checkEdits(line: String, edits: String, final: String, expected: String) {
        var shown = line
        val fixes = WordFixes.HandEdits(line)
        for (edit in edits.split(',')) {
            val (index, written) = edit.split(':')
            val bounds = index.split('-').map { it.toInt() }
            val range = bounds.first()..bounds.last()
            val fix = WordFix(WordFixes.wordsOf(shown).slice(range).joinToString(" "), written, range, shown)
            val next = WordFixes.applyingEdit(fix, shown)
            shown = fixes.correct(fix, shown)
            assertEquals(next, shown)
            assertEquals(shown, fixes.replay(line))
        }
        assertEquals(expected, fixes.replay(final), "$line / $edits / $final")
    }

    @Test fun restoredAccentOffsets() {
        checkEdits("métro 2", "1:50,0:bus,0:métro,1:70", "métro 2", "métro 70")
    }

    @Test fun earlierDose() {
        checkEdits("take 2 now", "1:5 mg,1:7", "take 5 mg now", "take 7 mg now")
    }

    @Test fun unrelatedTime() {
        checkEdits("take 2 now", "1:5 mg,1:7", "take 5 mg at 2 now", "take 5 mg at 2 now")
    }

    @Test fun overlappingContextsAndFreshStart() {
        val before = "a b c 2 d e f"
        val edits = WordFixes.HandEdits(before)
        val first = WordFix("2", "5", 3..3)
        assertEquals("a b c 5 d e f", edits.correct(first, before))
        edits.reading = "$before $before"
        assertEquals("a b c 5 d e f $before", edits.correct(first, edits.reading))
        assertEquals("a b c 3 d e f", edits.replay("a b c 3 d e f"))
        assertEquals("a b c 2 d e f g", edits.replay("a b c 2 d e f g"))
        assertEquals("x y z 5", edits.correct(first, "x y z 2"))
        assertEquals(before, edits.replay(before))
    }

    @Test fun randomContext() {
        var seed = 7147L
        fun draw(n: Int): Int {
            seed = (seed * 48271) % 2147483647
            return (seed % n).toInt()
        }
        val pool = listOf("métro", "métro", "בית", "ספר", "ride", "go")
        repeat(20000) {
            val w = List(6) { pool[draw(pool.size)] }
            val left = "😀 " + w[0] + "־" + w[1] + " " + w[2] + " ⁦"
            val right = "⁩ " + w[3] + " " + w[4] + " " + w[5] + "!"
            val original = left + "2" + right
            val fix = WordFix("2", "7", 3..3, original)
            val mode = draw(5)
            val prefix = if (mode == 0) "$original " else if (mode == 4) "" else "⚡ now "
            val heard = if (draw(2) == 0) "2" else "3"
            val before = prefix + left.uppercase() + if (mode == 1) "extra " else ""
            val after = (if (mode == 2) " extra" else "") + right
            val reading = before + heard + after
            val sides = w.map { Normalizer.normalize(it, Normalizer.Form.NFC) }
            // The same three words on both sides don't say which place is meant.
            val kept = mode >= 3 && heard == "2" && sides.take(3) != sides.drop(3)
            val expected = if (kept) before + "7" + after else reading
            assertEquals(expected, WordFixes.applyingEdit(fix, reading))
        }
    }

    @Test fun nestedAfterReadingChangedBeforeSave() {
        val edits = WordFixes.HandEdits("take 2 now")
        val shown = edits.correct(WordFix("2", "5 mg", 1..1), edits.reading)
        val second = WordFix("5", "7", 1..1, shown)
        edits.reading = "please take 2 now"
        val current = edits.replay(edits.reading)
        assertEquals("please take 7 mg now", edits.correct(second, current))
        assertEquals("please take 2 at 5 now", edits.replay("please take 2 at 5 now"))
    }

    @Test fun missingWordBeforeAndAfterSave() {
        val fix = WordFix("15", "50", 1..1, "take 15")
        assertEquals("take", WordFixes.applyingEdit(fix, "take"))
        assertEquals("please take 50", WordFixes.applyingEdit(fix, "please take 15"))
    }

    @Test fun longRevisedLine() {
        val words = (0 until 300).map { it.toString() }
        val fix = WordFix("150", "500", 150..150, words.joinToString(" "))
        val reading = "please " + words.dropLast(1).joinToString(" ")
        val expected = reading.replace(" 150 ", " 500 ")
        repeat(10) { assertEquals(expected, WordFixes.applyingEdit(fix, reading)) }
        val start = System.nanoTime()
        repeat(20) { assertEquals(expected, WordFixes.applyingEdit(fix, reading)) }
        println("context ms " + (System.nanoTime() - start) / 20e6)
    }
}
