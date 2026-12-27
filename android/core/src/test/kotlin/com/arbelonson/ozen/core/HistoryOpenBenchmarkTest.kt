package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals

class HistoryOpenBenchmarkTest {
    private val said = listOf(
        "היום נדבר על ההיסטוריה של הרפואה ועל בית המרקחת הראשון בעיר",
        "הרופא אמר לקחת שלושה כדורים פעמיים ביום אחרי האוכל",
        "A long lecture about the history of medicine and the pharmacy",
        "Come back at 10:30 on Sunday, room 214",
        "אז כמו שאמרתי קודם, זה לא תמיד היה ככה, ואף אחד לא חשב אחרת",
        "התור הבא ביום שלישי בשעה ארבע וחצי, הטלפון 050-1234567",
    )

    private fun record(lines: Int) = TranscriptSessionRecord(
        startedAt = 1_800_000_000.0,
        endedAt = 1_800_000_000.0 + lines * 3,
        engine = TranscriptionEngineKind.HomeServer,
        modelVariant = "home server",
        inputName = null,
        segments = (0 until lines).map {
            SavedSegment(UUID(7, it.toLong()), said[it % said.size], if (it % 7 < 4) "Dana" else "Yossi", it % 3, 1_800_000_000.0 + it * 3, true, confidence = 0.8f, languageCode = "he")
        },
    )

    private fun best(times: Int, work: () -> Unit): Double = (1..times).minOf {
        val before = System.nanoTime()
        work()
        (System.nanoTime() - before) / 1e6
    }

    @Test
    fun `the steps of opening a long conversation are timed into a file, with nothing asserted about the times`() {
        val report = StringBuilder()
        for (lines in listOf(1_000, 5_000)) {
            val record = record(lines)
            val json = record.toJson()
            val directory = kotlin.io.path.createTempDirectory("history-open").toFile()
            try {
                val store = TranscriptHistoryStore(directory)
                store.save(record)
                var loaded: TranscriptSessionRecord? = null
                var words = 0
                var numbered = 0
                val cold = listOf(
                    best(1) { loaded = store.loadThrowing(record.id) },
                    best(1) { words = ConversationStats.compute(record).totalWords },
                    best(1) { numbered = record.segments.count { NumberEmphasis.hasListableNumber(it.text, "he") } },
                )
                val warm = listOf(
                    best(200) { loaded = store.loadThrowing(record.id) },
                    best(200) { words = ConversationStats.compute(record).totalWords },
                    best(200) { numbered = record.segments.count { NumberEmphasis.hasListableNumber(it.text, "he") } },
                )
                assertEquals(lines, loaded?.segments?.size)
                assertEquals(record.segments, TranscriptSessionRecord.fromJson(json).segments)
                report.appendLine(
                    "$lines lines (words $words, numbered $numbered) ms, first run / best of 200: " +
                        "read %.0f / %.1f, summary %.0f / %.1f, numbers %.0f / %.1f".format(cold[0], warm[0], cold[1], warm[1], cold[2], warm[2]),
                )
            } finally {
                directory.deleteRecursively()
            }
        }
        File("build").mkdirs()
        File("build/history-open-timings.txt").writeText(report.toString())
        println(report)
    }
}
