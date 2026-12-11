package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class WholeWordsTextTest {
    @Test
    fun aLineEndingInsideASpacedWordSplitsIt() {
        assertTrue(splitsAWord("Rauchmelder erkannt", 6))
        assertTrue(splitsAWord("Дымовой датчик", 4))
    }

    @Test
    fun aLineEndingAtASpaceOrAHyphenDoesNotSplitAWord() {
        assertFalse(splitsAWord("Rauchmelder erkannt", 11))
        assertFalse(splitsAWord("Rauchmelder erkannt", 12))
        assertFalse(splitsAWord("Rauch-melder", 6))
        assertFalse(splitsAWord("Rauchmelder", 0))
        assertFalse(splitsAWord("Rauchmelder", 11))
    }

    @Test
    fun chineseWrapsBetweenAnyTwoCharactersWithoutSplittingAWord() {
        val text = "检测到烟雾报警器的声音，请立即检查附近是否有火源并确认安全"
        for (end in 1 until text.length) assertFalse(splitsAWord(text, end), "at $end")
    }

    @Test
    fun japaneseThaiAndKhmerWrapBetweenAnyTwoCharactersToo() {
        for (text in listOf("煙探知器の音を検出しました。すぐに確認してください", "ตรวจพบเสียงสัญญาณเตือนควัน", "ភ្នែកភ្លើងបានរកឃើញ")) {
            for (end in 1 until text.length) assertFalse(splitsAWord(text, end), "$text at $end")
        }
    }

    @Test
    fun aLatinWordNextToChineseIsNotSplitByTheChineseSide() {
        assertFalse(splitsAWord("电池 Battery 电量低", 12))
        assertTrue(splitsAWord("电池 Battery 电量低", 7))
    }

    @Test
    fun anAstralHanCharacterIsNotSplitEither() {
        val text = "𠀋𠀌𠀍"
        assertFalse(splitsAWord(text, 2))
        assertFalse(splitsAWord(text, 4))
    }
}
