package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.FileTime
import java.util.concurrent.atomic.AtomicInteger
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class LongLectureBudgetTest {
    private val lecture = LongLecture.load()
    private val record = lecture.record()

    private fun milliseconds(work: () -> Unit): Double {
        val before = System.nanoTime()
        work()
        return (System.nanoTime() - before) / 1e6
    }

    private fun bestOf(times: Int, work: () -> Unit): Double = (1..times).minOf { milliseconds(work) }

    private fun medianTimes(work: (TranscriptSessionRecord) -> Unit): Pair<Double, Double> {
        val quarter = lecture.record(500)
        repeat(2) {
            work(quarter)
            work(record)
        }

        // Give both timings 2,000 lines of work and alternate which goes first.
        val small = mutableListOf<Double>()
        val whole = mutableListOf<Double>()
        fun timeQuarter() { small += milliseconds { repeat(4) { work(quarter) } } / 4 }
        fun timeWhole() { whole += milliseconds { work(record) } }
        repeat(7) { round ->
            if (round % 2 == 0) {
                timeQuarter()
                timeWhole()
            } else {
                timeWhole()
                timeQuarter()
            }
        }
        return small.sorted()[3] to whole.sorted()[3]
    }

    private fun withStore(body: (TranscriptHistoryStore, File) -> Unit) {
        val directory = kotlin.io.path.createTempDirectory("long-lecture-budget").toFile()
        try {
            body(TranscriptHistoryStore(directory), directory)
        } finally {
            directory.deleteRecursively()
        }
    }

    private fun normalized(work: () -> Unit): Int {
        val count = AtomicInteger()
        TranscriptHistoryStore.normalizationCounter.set(count)
        try {
            work()
        } finally {
            TranscriptHistoryStore.normalizationCounter.remove()
        }
        return count.get()
    }

    @Test
    fun `the lecture is built the same as on the iPhone`() {
        assertEquals(lecture.expectedCharacters, record.segments.sumOf { it.text.length })
        assertEquals(lecture.expectedWords, record.segments.sumOf { it.text.split(' ').size })
        assertEquals(2_000, record.segments.size)
        assertEquals(2, record.segments.map { it.speakerName }.toSet().size)
        assertEquals(setOf("he", "en"), record.segments.map { it.languageCode }.toSet())
        assertTrue(record.segments.last().startTimestamp - record.startedAt in 10_790.0..10_800.0)
    }

    @Test
    fun `looking for a word inside the lecture normalizes each line once, and each voice's name once`() {
        for (word in listOf(lecture.nearEndWord, lecture.hebrewNearEndWord, lecture.absentWord, lecture.commonWord)) {
            val first = normalized { TranscriptHistoryStore.firstMatchingSegmentID(record, word) }
            val all = normalized { TranscriptHistoryStore.matchingSegmentIDs(record, word) }
            assertTrue(first <= record.segments.size + 3, "first match of $word normalized $first times")
            assertTrue(all <= record.segments.size + 3, "all matches of $word normalized $all times")
        }
    }

    @Test
    fun `listing History and searching it for a word near the end or one that is absent never read the lecture back`() {
        withStore { store, directory ->
            store.save(record)
            val file = directory.listFiles { it.extension == "json" }!!.single()
            file.writeText("not a conversation")
            Files.setLastModifiedTime(file.toPath(), FileTime.fromMillis(System.currentTimeMillis() - 3_600_000))
            assertEquals(2_000, store.listSummaries().single().segmentCount)
            assertEquals(1, store.search(lecture.nearEndWord).size)
            assertEquals(0, store.search(lecture.absentWord).size)
            for (word in listOf(lecture.nearEndWord, lecture.absentWord)) {
                val best = bestOf(5) { store.search(word) }
                assertTrue(best < BUDGET_LIST_MS, "searching for $word took $best ms")
            }
            assertTrue(bestOf(5) { store.listSummaries() } < BUDGET_LIST_MS)
        }
    }

    @Test
    fun `opening reads the file once and shows every line within its budget`() {
        withStore { store, _ ->
            store.save(record)
            var loaded: TranscriptSessionRecord? = null
            val best = bestOf(5) { loaded = store.loadThrowing(record.id) }
            assertEquals(record.segments, loaded?.segments)
            assertTrue(best < BUDGET_OPEN_MS, "opening took $best ms")
        }
    }

    @Test
    fun `the summary and the numbers take time in step with the lines and within their budget`() {
        val (small, whole) = medianTimes { part ->
            ConversationStats.compute(part)
            part.segments.count { NumberEmphasis.hasListableNumber(it.text, "he") }
        }
        assertTrue(whole < BUDGET_SUMMARY_MS, "the summary and numbers took $whole ms")
        assertTrue(whole < small * LINEAR_ALLOWANCE, "four times the lines took ${whole / small} times as long")
    }

    @Test
    fun `sharing as subtitles gives one cue per line, in step with the lines and within its budget`() {
        val (small, whole) = medianTimes { HistorySubtitles.srt(it, "he") }
        val srt = HistorySubtitles.srt(record, "he")
        assertEquals(record.segments.size, Regex("-->").findAll(srt).count())
        assertTrue(whole < BUDGET_SRT_MS, "building the subtitles took $whole ms")
        assertTrue(whole < small * LINEAR_ALLOWANCE, "four times the lines took ${whole / small} times as long")
    }

    @Test
    fun `the lecture opened, summarized and shared holds on to little memory`() {
        fun heapMb(): Double {
            repeat(3) { System.gc(); Thread.sleep(30) }
            val runtime = Runtime.getRuntime()
            return (runtime.totalMemory() - runtime.freeMemory()) / 1_048_576.0
        }
        withStore { store, _ ->
            store.save(record)
            val before = heapMb()
            val loaded = store.loadThrowing(record.id)!!
            val stats = ConversationStats.compute(loaded)
            val srt = HistorySubtitles.srt(loaded, "he")
            val held = heapMb() - before
            assertTrue(stats.totalWords > 0 && srt.isNotEmpty())
            assertTrue(held < BUDGET_MEMORY_MB, "the opened lecture holds $held MB")
        }
    }

    private companion object {
        const val BUDGET_LIST_MS = 100.0
        const val BUDGET_OPEN_MS = 400.0
        const val BUDGET_SUMMARY_MS = 300.0
        const val BUDGET_SRT_MS = 400.0
        const val BUDGET_MEMORY_MB = 32.0
        const val LINEAR_ALLOWANCE = 8.0
    }
}
