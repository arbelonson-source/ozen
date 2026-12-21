package com.arbelonson.ozen

import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.LongLecture
import com.arbelonson.ozen.core.UILanguage
import java.time.ZoneId
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class LongLectureLinesTest {
    private val lecture = LongLecture.load()
    private val zone = ZoneId.of("Asia/Jerusalem")

    private fun bestOf(times: Int, work: () -> Unit): Double = (1..times).minOf {
        val before = System.nanoTime()
        work()
        (System.nanoTime() - before) / 1e6
    }

    private fun heapMb(): Double {
        repeat(3) { System.gc(); Thread.sleep(30) }
        val runtime = Runtime.getRuntime()
        return (runtime.totalMemory() - runtime.freeMemory()) / 1_048_576.0
    }

    @Test
    fun `the end of the lecture is reached by preparing the lines shown there, not the two thousand before them`() = Localization.withLanguage(UILanguage.English) {
        val record = lecture.record()
        val lines = SavedLine.of(record, zone, languageCode = "he") as LinesPreparedWhenShown
        assertEquals(0, lines.preparedCount)
        for (index in record.segments.size - 30 until record.segments.size) lines[index]
        assertEquals(30, lines.preparedCount)
        assertEquals(record.segments.last().id, lines[record.segments.size - 1].id)
    }

    @Test
    fun `preparing every line of the lecture takes time in step with the lines and within its budget`() = Localization.withLanguage(UILanguage.English) {
        fun work(count: Int): Double {
            val record = lecture.record(count)
            return bestOf(7) { SavedLine.prepareAhead(SavedLine.of(record, zone, languageCode = "he")) { true } }
        }
        work(500)
        val small = work(500)
        val whole = work(2_000)
        assertTrue(whole < BUDGET_PREPARE_MS, "preparing every line took $whole ms")
        assertTrue(whole < small * LINEAR_ALLOWANCE, "four times the lines took ${whole / small} times as long")
    }

    @Test
    fun `the lecture's prepared lines hold on to little memory`() = Localization.withLanguage(UILanguage.English) {
        val record = lecture.record()
        val before = heapMb()
        val lines = SavedLine.of(record, zone, languageCode = "he")
        SavedLine.prepareAhead(lines) { true }
        val held = heapMb() - before
        assertEquals(record.segments.size, lines.size)
        assertTrue(held < BUDGET_MEMORY_MB, "the prepared lines hold $held MB")
    }

    private companion object {
        const val BUDGET_PREPARE_MS = 800.0
        const val BUDGET_MEMORY_MB = 32.0
        const val LINEAR_ALLOWANCE = 8.0
    }
}
