package com.arbelonson.ozen.core

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.attribute.FileTime
import java.nio.file.attribute.PosixFilePermissions
import java.util.TimeZone
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFails
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private fun <T> withHistoryDirectory(prefix: String, body: (File) -> T): T {
    val directory = File(System.getProperty("java.io.tmpdir"), "$prefix-${UUID.randomUUID()}")
    try {
        return body(directory)
    } finally {
        val summaries = File(directory, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME)
        if (summaries.exists()) Files.setPosixFilePermissions(summaries.toPath(), PosixFilePermissions.fromString("rwx------"))
        directory.deleteRecursively()
    }
}

private fun uuidString(id: UUID): String = id.toString().uppercase()

private fun setModified(file: File, seconds: Long) {
    Files.setLastModifiedTime(file.toPath(), FileTime.fromMillis(seconds * 1_000))
}

class TranscriptHistoryTest {
    private fun segment(
        id: UUID = UUID.randomUUID(),
        text: String,
        speakerName: String? = null,
        speakerClusterID: Int? = null,
        startTimestamp: Double = 0.0,
        isCommitted: Boolean = true,
    ) = SavedSegment(
        id = id,
        text = text,
        speakerName = speakerName,
        speakerClusterID = speakerClusterID,
        startTimestamp = startTimestamp,
        isCommitted = isCommitted,
    )

    private fun record(
        id: UUID = UUID.randomUUID(),
        startedAt: Double,
        endedAt: Double? = null,
        segments: List<SavedSegment>,
    ) = TranscriptSessionRecord(
        id = id,
        startedAt = startedAt,
        endedAt = endedAt,
        engine = TranscriptionEngineKind.WhisperKit,
        modelVariant = "small",
        inputName = "iPhone Microphone",
        segments = segments,
    )

    @Test
    fun `saving then loading a session returns exactly what was saved`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            val original = record(startedAt = 100.0, endedAt = 200.0, segments = listOf(segment(text = "שלום")))
            val saved = store.save(original)
            assertEquals(true, saved)

            val loaded = store.load(original.id)
            assertEquals(original, loaded)
        }
    }

    @Test
    fun `a conversation keeps the engine, model and microphone of its first save, whatever is in use when it is saved again`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            val id = UUID.randomUUID()
            val hello = segment(text = "שלום")
            store.save(TranscriptSessionRecord(id = id, startedAt = 100.0, endedAt = null, engine = TranscriptionEngineKind.AppleSpeech, modelVariant = null, inputName = "AirPods", segments = listOf(hello)))
            store.save(
                TranscriptSessionRecord(
                    id = id, startedAt = 100.0, endedAt = 300.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = "small",
                    inputName = "iPhone Microphone", segments = listOf(hello, segment(text = "מה נשמע")),
                ),
            )

            val loaded = assertNotNull(store.load(id))
            assertEquals(TranscriptionEngineKind.AppleSpeech, loaded.engine)
            assertNull(loaded.modelVariant)
            assertEquals("AirPods", loaded.inputName)
            assertTrue(loaded.segments.size == 2 && loaded.endedAt == 300.0)
            assertEquals(TranscriptionEngineKind.AppleSpeech, store.listSummaries().firstOrNull()?.engine)
        }
    }

    @Test
    fun `an autosave of a conversation that can't be read right now writes nothing, so its name and source stay, and goes through once it can be read`() {
        withHistoryDirectory("ozen-history-unreadable") { dir ->
            val id = UUID.randomUUID()
            val hello = segment(text = "שלום")
            val named = TranscriptSessionRecord(
                id = id, startedAt = 100.0, engine = TranscriptionEngineKind.AppleSpeech, modelVariant = null,
                inputName = "AirPods", segments = listOf(hello), title = "Dinner with Dana",
            )
            TranscriptHistoryStore(dir).save(named, updateSearchCaches = false)
            val file = File(dir, "${uuidString(id)}.json")
            val saved = file.readBytes()
            Files.setPosixFilePermissions(file.toPath(), PosixFilePermissions.fromString("---------"))
            try {
                val store = TranscriptHistoryStore(dir)
                val autosave = TranscriptSessionRecord(
                    id = id, startedAt = 100.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = "small",
                    inputName = "iPhone Microphone", segments = listOf(hello, segment(text = "מה נשמע")),
                )
                assertFails { store.save(autosave) }
                Files.setPosixFilePermissions(file.toPath(), PosixFilePermissions.fromString("rw-------"))
                assertContentEquals(saved, file.readBytes())

                store.save(autosave)
            } finally {
                Files.setPosixFilePermissions(file.toPath(), PosixFilePermissions.fromString("rw-------"))
            }
            val loaded = assertNotNull(TranscriptHistoryStore(dir).load(id))
            assertEquals("Dinner with Dana", loaded.title)
            assertEquals(TranscriptionEngineKind.AppleSpeech, loaded.engine)
            assertEquals("AirPods", loaded.inputName)
            assertEquals(2, loaded.segments.size)
        }
    }

    @Test
    fun `a line whose confidence is not a number is saved without it, instead of the whole conversation failing to save`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            val odd = SavedSegment(id = UUID.randomUUID(), text = "הכדור בבוקר", speakerName = null, speakerClusterID = null, startTimestamp = 0.0, isCommitted = true, confidence = Float.NaN)
            val changed = segment(text = "ובערב").copy(confidence = Float.POSITIVE_INFINITY)
            val original = record(startedAt = 100.0, endedAt = 200.0, segments = listOf(odd, changed, segment(text = "שלום")))
            assertTrue(store.save(original))

            val loaded = assertNotNull(store.load(original.id))
            assertEquals(listOf("הכדור בבוקר", "ובערב", "שלום"), loaded.segments.map { it.text })
            assertTrue(loaded.segments.all { it.confidence == null })
        }
    }

    @Test
    fun `renaming a voice rewrites every saved conversation that used the old name, and search finds the new one`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            val old = record(
                startedAt = 100.0,
                segments = listOf(
                    segment(text = "שלום", speakerName = "רותיי", startTimestamp = 100.0),
                    segment(text = "מה נשמע", speakerName = "דני", startTimestamp = 105.0),
                ),
            )
            val other = record(startedAt = 200.0, segments = listOf(segment(text = "בוקר טוב", speakerName = "דני", startTimestamp = 200.0)))
            store.save(old)
            store.save(other)

            assertEquals(1, store.renameSpeaker(from = "רותיי", to = "רותי"))
            assertEquals(listOf<String?>("רותי", "דני"), store.load(old.id)?.segments?.map { it.speakerName })
            assertEquals(other, store.load(other.id))
            assertEquals(listOf(old.id), store.search("רותי").map { it.id })
            assertTrue(store.search("רותיי").isEmpty())
            assertEquals(0, store.renameSpeaker(from = "רותיי", to = "רותי"))
        }
    }

    @Test
    fun `a session with no segments is not written and reports it wasn't saved`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            val empty = record(startedAt = 100.0, segments = emptyList())
            val saved = store.save(empty)
            assertEquals(false, saved)
            assertNull(store.load(empty.id))
            assertTrue(store.listSummaries().isEmpty())
            assertFalse(dir.exists())
        }
    }

    @Test
    fun `saving the same session id again overwrites rather than duplicating it`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            val id = UUID.randomUUID()
            store.save(record(id = id, startedAt = 100.0, segments = listOf(segment(text = "גרסה ראשונה"))))
            store.save(record(id = id, startedAt = 100.0, segments = listOf(segment(text = "גרסה שנייה"))))

            val summaries = store.listSummaries()
            assertEquals(1, summaries.size)
            assertEquals("גרסה שנייה", store.load(id)?.segments?.firstOrNull()?.text)
        }
    }

    @Test
    fun `listing summaries orders sessions newest-started first`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            val oldest = record(startedAt = 100.0, segments = listOf(segment(text = "ישן")))
            val middle = record(startedAt = 200.0, segments = listOf(segment(text = "אמצע")))
            val newest = record(startedAt = 300.0, segments = listOf(segment(text = "חדש")))
            store.save(middle)
            store.save(oldest)
            store.save(newest)

            val order = store.listSummaries().map { it.startedAt }
            assertEquals(listOf(300.0, 200.0, 100.0), order)
        }
    }

    @Test
    fun `a corrupt file is skipped while other sessions still list correctly`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            val good = record(startedAt = 100.0, segments = listOf(segment(text = "תקין")))
            store.save(good)
            File(dir, "garbage.json").writeText("not valid json")

            val summaries = store.listSummaries()
            assertEquals(1, summaries.size)
            assertEquals(good.id, summaries.firstOrNull()?.id)
        }
    }

    @Test
    fun `a preview longer than 80 characters is truncated with an ellipsis`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            val longText = "א".repeat(120)
            store.save(record(startedAt = 100.0, segments = listOf(segment(text = longText))))

            val preview = store.listSummaries().firstOrNull()?.preview
            assertEquals(81, preview?.length)
            assertEquals(true, preview?.endsWith("…"))
            assertEquals(longText.take(80) + "…", preview)
        }
    }

    @Test
    fun `a preview of 80 characters or fewer is not truncated`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            val shortText = "ב".repeat(80)
            store.save(record(startedAt = 100.0, segments = listOf(segment(text = shortText))))

            val preview = store.listSummaries().firstOrNull()?.preview
            assertEquals(shortText, preview)
        }
    }

    @Test
    fun `search doesn't find a conversation by its numbered or unknown speaker labels, and a delete leaves no older search file`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            val saved = record(
                startedAt = 100.0,
                segments = listOf(
                    segment(text = "שלום", speakerName = "דובר 2", startTimestamp = 100.0),
                    segment(text = "מה נשמע", speakerName = "Unknown speaker", startTimestamp = 105.0),
                    segment(text = "כן", speakerName = "רותי", startTimestamp = 110.0),
                ),
            )
            store.save(saved)
            assertTrue(store.search("2").isEmpty())
            assertTrue(store.search("דובר").isEmpty())
            assertTrue(store.search("unknown").isEmpty())
            assertEquals(listOf(saved.id), store.search("רותי").map { it.id })

            val older = listOf("v1", "v2").map {
                File(File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME), "${uuidString(saved.id)}.search-$it.txt")
            }
            for (file in older) file.writeText("שלום")
            store.delete(saved.id)
            assertTrue(older.all { !it.exists() })
        }
    }

    @Test
    fun `search splits the as-said lines only for the conversations that match`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            val needles = mutableListOf<UUID>()
            for (n in 0 until 2000) {
                val lines = (0 until 50).map { segment(text = "ordinary words number $n line $it") }.toMutableList()
                if (n % 700 == 0) lines[7] = segment(text = "the zebracrossing was busy")
                val saved = record(startedAt = n.toDouble(), segments = lines)
                if (n % 700 == 0) needles += saved.id
                store.save(saved)
            }
            assertEquals(2000, store.search("ordinary").size)
            TranscriptHistoryStore.saidSplitCount.set(0)

            val found = store.search("zebracrossing")

            assertEquals(needles.toSet(), found.map { it.id }.toSet())
            assertEquals(3, found.size)
            assertEquals(3, TranscriptHistoryStore.saidSplitCount.get())
            assertTrue(found.all { it.preview.contains("zebracrossing") })
        }
    }

    @Test
    fun `search is case-insensitive over segment text`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "Hello Grandma"))))

            assertEquals(1, store.search("hello").size)
            assertEquals(1, store.search("GRANDMA").size)
            assertTrue(store.search("nonexistent").isEmpty())
        }
    }

    @Test
    fun `a search of several words finds a conversation holding all of them, in any order, on any line or in a name`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "הרופא אמר"), segment(text = "שני כדורים ביום", speakerName = "דני"))))
            store.save(record(startedAt = 200.0, segments = listOf(segment(text = "כדורים של שוקולד"))))

            assertEquals(1, store.search("רופא כדורים").size)
            assertEquals(1, store.search("כדורים   רופא").size)
            assertEquals(1, store.search("דני רופא").size)
            assertEquals(2, store.search("כדורים").size)
            assertTrue(store.search("רופא שוקולד").isEmpty())
        }
    }

    @Test
    fun historyNameCases() {
        val file = File(System.getProperty("ozen.fixtures"), "logic/history-names.json")
        for (row in Json.parseToJsonElement(file.readText()).jsonArray) {
            val item = row.jsonObject
            val query = item.getValue("query").jsonPrimitive.content
            val matches = item.getValue("matches").jsonArray.map { it.jsonPrimitive.content }
            val misses = item.getValue("misses").jsonArray.map { it.jsonPrimitive.content }
            withHistoryDirectory("ozen-history") { dir ->
                val store = TranscriptHistoryStore(dir)
                for ((index, text) in (matches + misses).withIndex()) {
                    val saved = record(startedAt = index + 1.0, segments = listOf(segment(text = text)))
                    assertTrue(store.save(saved, updateSearchCaches = false))
                }
                repeat(2) {
                    assertEquals(matches.toSet(), store.search(query).map { it.preview }.toSet(), query)
                }
            }
        }
    }

    @Test
    fun historyNamesSkipShortenedFormsInsideWordsInSearchAndLineJumps() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            val noise = segment(text = "הרים דברים לילה מצלמה למהר")
            val names = segment(text = "הילה הגיעה עם שלמה", speakerName = "מרים")
            val saved = record(startedAt = 100.0, segments = listOf(noise, names))
            store.save(saved)
            store.save(record(startedAt = 200.0, segments = listOf(noise)))
            for (query in listOf("מרים", "הילה", "שלמה")) {
                val match = store.search(query).single()
                assertEquals(saved.id, match.id, query)
                assertEquals(if (query == "מרים") "מרים" else names.text, match.preview, query)
                assertEquals(listOf(names.id), TranscriptHistoryStore.matchingSegmentIDs(saved, query), query)
                assertEquals(names.id, TranscriptHistoryStore.firstMatchingSegmentID(saved, query), query)
            }
        }
    }

    @Test
    fun historyNamesPreferTypedLine() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            val lines = listOf("דוד", "לדוד הגיע", "דוד מחר", "לדוד שואל").map { segment(text = it) }
            val saved = record(startedAt = 100.0, segments = lines)
            store.save(saved, updateSearchCaches = false)
            repeat(2) {
                assertEquals(lines[1].text, store.search("לדוד").single().preview)
            }
            assertEquals(lines[1].id, TranscriptHistoryStore.firstMatchingSegmentID(saved, "לדוד"))
            val jumps = TranscriptHistoryStore.matchingSegmentIDs(saved, "לדוד")
            assertEquals(listOf(lines[1].id, lines[3].id, lines[0].id, lines[2].id), jumps)
            assertEquals(lines[2].text, store.search("לדוד מחר").single().preview)
            assertEquals(lines[2].id, TranscriptHistoryStore.firstMatchingSegmentID(saved, "לדוד מחר"))
        }
    }

    @Test
    fun historyNamesPreferTypedPartial() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            val lines = listOf(segment(text = "דוד", speakerName = "Speaker 2"), segment(text = "לדוד הגיע"), segment(text = "מחר ב-2"))
            val saved = record(startedAt = 100.0, segments = lines)
            store.save(saved)
            for ((query, order) in listOf("לדוד מחר" to listOf(1, 2, 0), "2" to listOf(2))) {
                val ids = order.map { lines[it].id }
                assertEquals(lines[order.first()].text, store.search(query).single().preview)
                assertEquals(ids.first(), TranscriptHistoryStore.firstMatchingSegmentID(saved, query))
                assertEquals(ids, TranscriptHistoryStore.matchingSegmentIDs(saved, query))
            }
        }
    }

    @Test
    fun historyNamesPreferStandaloneWord() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            val lines = listOf("וְהרופא הגיע", "הרופאה הגיעה", "הָרוֹפֵא חזר", "הרופא כאן").map { segment(text = it) }
            val saved = record(startedAt = 100.0, segments = lines)
            store.save(saved, updateSearchCaches = false)
            repeat(2) {
                assertEquals(lines[2].text, store.search("הרופא").single().preview)
            }
            assertEquals(lines[2].id, TranscriptHistoryStore.firstMatchingSegmentID(saved, "הרופא"))
            val jumps = TranscriptHistoryStore.matchingSegmentIDs(saved, "הרופא")
            assertEquals(listOf(lines[2].id, lines[3].id, lines[0].id, lines[1].id), jumps)
        }
    }

    @Test
    fun historyNamesRankByBestLine() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            fun save(at: Double, vararg lines: String): UUID {
                val saved = record(startedAt = at, segments = lines.map { segment(text = it) })
                store.save(saved, updateSearchCaches = false)
                setModified(File(dir, "${uuidString(saved.id)}.json"), 1_000)
                return saved.id
            }
            val exact = save(100.0, "מחר הרופא")
            val prefixed = save(200.0, "והרופא מחר")
            val longer = save(300.0, "הרופאה מחר")
            val split = save(400.0, "הרופא", "מחר")
            val mixed = save(500.0, "הרופא", "רופא מחר")
            repeat(2) {
                val hits = store.search("הרופא מחר")
                assertEquals(listOf(exact, mixed, split, longer, prefixed), hits.map { it.id })
                assertEquals("רופא מחר", hits[1].preview)
            }
            val separate = save(800.0, "医院")
            val joined = save(900.0, "明天去医院")
            assertEquals(listOf(joined, separate), store.search("医院").map { it.id })
        }
    }

    @Test
    fun historyNamesRankSplitBeforeVariants() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            val exact = record(startedAt = 100.0, segments = listOf(segment(text = "הרופא לדוד")))
            val split = record(startedAt = 200.0, segments = listOf(segment(text = "לדוד"), segment(text = "הרופא")))
            val mixed = record(startedAt = 86_500.0, segments = listOf(segment(text = "הרופא"), segment(text = "לדוד רופא")))
            val variant = record(startedAt = 172_900.0, segments = listOf(segment(text = "דוד רופא")))
            val prefixed = record(startedAt = 173_000.0, segments = listOf(segment(text = "והרופא לדוד")))
            val expected = listOf(exact, mixed, split, prefixed, variant)
            for (saved in expected) {
                store.save(saved, updateSearchCaches = false)
                setModified(File(dir, "${uuidString(saved.id)}.json"), 1_000)
            }
            val query = "לדוד הרופא"
            repeat(2) {
                val hits = store.search(query)
                assertEquals(expected.map { it.id }, hits.map { it.id })
                assertEquals("לדוד רופא", hits.first { it.id == mixed.id }.preview)
                val days = HistoryDays.grouped(hits, now = 173_100.0) { 0 }
                assertEquals(expected.map { it.id }, days.flatMap { day -> day.sessions.map { it.id } })
            }
            assertEquals(listOf(mixed.segments[1].id), TranscriptHistoryStore.matchingSegmentIDs(mixed, query))
            assertEquals(mixed.segments[1].id, TranscriptHistoryStore.firstMatchingSegmentID(mixed, query))
        }
    }

    @Test
    fun historyNamesKeepShortWordFirst() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            val plain = record(startedAt = 100.0, segments = listOf(segment(text = "שלם")))
            val attached = record(startedAt = 200.0, segments = listOf(segment(text = "ושלם")))
            val both = record(startedAt = 300.0, segments = listOf(segment(text = "ושלם"), segment(text = "שלם")))
            for (saved in listOf(plain, attached, both)) store.save(saved)
            val hits = store.search("שלם")
            assertEquals(listOf(both.id, plain.id, attached.id), hits.map { it.id })
            assertEquals("שלם", hits.first().preview)
            assertEquals(both.segments[1].id, TranscriptHistoryStore.firstMatchingSegmentID(both, "שלם"))
            assertFalse(TranscriptHistoryStore.SearchWord("ושלם").found("בשלם"))
        }
    }

    @Test
    fun historyNamesRankLiteralMatchesBeforeWholeWordFallbacksAcrossDays() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            fun save(at: Double, line: String): UUID {
                val saved = record(startedAt = at, segments = listOf(segment(text = line)))
                store.save(saved, updateSearchCaches = false)
                setModified(File(dir, "${uuidString(saved.id)}.json"), 1_000)
                return saved.id
            }
            val older = save(100.0, "לדוד הגיע")
            val newer = save(86_500.0, "מחכים ולדוד")
            val sameDay = save(86_600.0, "דודים, דוד?")
            val newest = save(172_900.0, "דוד")
            val expected = listOf(newer, older, newest, sameDay)
            repeat(2) {
                val found = store.search("לדוד")
                assertEquals(expected, found.map { it.id })
                val days = HistoryDays.grouped(found, now = 172_950.0) { 0 }
                assertEquals(expected, days.flatMap { day -> day.sessions.map { it.id } })
                assertEquals(days.size, days.map { it.id }.distinct().size)
            }
            assertEquals(listOf(newest, sameDay, newer, older), store.listSummaries().map { it.id })
        }
    }

    @Test
    fun historyNamesKeepOrdinarySubstringsAndRecognizedPrefixes() {
        fun matches(query: String, line: String) = TranscriptHistoryStore.SearchWord(query).found(line)
        assertTrue(matches("board", "boarding"))
        assertFalse(matches("בbus", "buses"))
        assertTrue(matches("בbus", "the bus stops"))
        assertTrue(matches("בbus", "בbuses"))
        assertTrue(matches("bus", "buses"))
        assertTrue(matches("ילה", "לילה"))
        assertTrue(matches("למחר", "מחר"))
        assertTrue(matches("הרופא", "לרופא"))
        assertTrue(matches("לרופא", "והרופא"))
        assertFalse(matches("הרופא", "פרופא"))
        assertFalse(matches("הרופא", "לרופאים"))
    }

    @Test
    fun `a search word typed with the article also finds it with another prefix or none, but a short name is not cut down`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "צריך ללכת לרופא מחר"))))
            store.save(record(startedAt = 200.0, segments = listOf(segment(text = "רופא שיניים"))))
            store.save(record(startedAt = 300.0, segments = listOf(segment(text = "פרדס גדול"))))

            assertEquals(2, store.search("הרופא").size)
            assertEquals(1, store.search("הרופא מחר").size)
            assertTrue(store.search("הדס").isEmpty())

            val loaded = assertNotNull(store.load(store.search("מחר")[0].id))
            assertEquals(loaded.segments.map { it.id }, TranscriptHistoryStore.matchingSegmentIDs(loaded, query = "הרופא"))
        }
    }

    @Test
    fun `a query typed with an attached preposition or conjunction also finds the bare word`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "הרופא אמר"))))
            store.save(record(startedAt = 200.0, segments = listOf(segment(text = "רופא שיניים"))))
            store.save(record(startedAt = 300.0, segments = listOf(segment(text = "שני כדורים ביום"))))

            // "to the doctor" and "and the doctor" both find a bare "doctor",
            // whether or not the saved text itself carries the article.
            assertEquals(2, store.search("לרופא").size)
            assertEquals(2, store.search("והרופא").size)
            // "and pills" finds a bare "pills" with no prefix at all.
            assertEquals(1, store.search("וכדורים").size)
            // "for tomorrow" finds "tomorrow": a stem of three letters is kept.
            store.save(record(startedAt = 400.0, segments = listOf(segment(text = "נתראה מחר בבוקר"))))
            assertEquals(1, store.search("למחר").size)
        }
    }

    @Test
    fun `a word finds its plural and its 'of' form, and a plural finds the word, though the ending changes`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            // Lines as the home computer wrote them from broadcast speech.
            val medicines = record(startedAt = 100.0, segments = listOf(segment(text = "לקחת את התרופות שלך?")))
            val dinner = record(startedAt = 200.0, segments = listOf(segment(text = "אחרי ארוחת הערב")))
            val places = record(startedAt = 300.0, segments = listOf(segment(text = "יש הרבה מקומות כאלה")))
            val medicine = record(startedAt = 400.0, segments = listOf(segment(text = "הרופא נתן תרופה חדשה")))
            val child = record(startedAt = 500.0, segments = listOf(segment(text = "הילד חזר מבית הספר")))
            val time = record(startedAt = 600.0, segments = listOf(segment(text = "אין לי זמן עכשיו")))
            for (saved in listOf(medicines, dinner, places, medicine, child, time)) {
                store.save(saved)
            }

            assertEquals(setOf(medicines.id, medicine.id), store.search("תרופה").map { it.id }.toSet())
            assertEquals(setOf(medicines.id, medicine.id), store.search("תרופות").map { it.id }.toSet())
            assertEquals(listOf(dinner.id), store.search("ארוחה").map { it.id })
            assertEquals(listOf(places.id), store.search("מקום").map { it.id })
            assertEquals(listOf(child.id), store.search("ילדים").map { it.id })
            assertEquals(listOf(time.id), store.search("זמנים").map { it.id })
            assertEquals(2, store.search("התרופה").size)
            assertEquals(listOf("ילדים", "ילד"), TranscriptHistoryStore.SearchWord("ילדים").forms)

            val loaded = assertNotNull(store.load(medicines.id))
            assertEquals(loaded.segments.map { it.id }, TranscriptHistoryStore.matchingSegmentIDs(loaded, query = "תרופה"))
            // A word of two letters is left alone: "ben" (son) is inside too many others.
            store.save(record(startedAt = 700.0, segments = listOf(segment(text = "שלושה בנים"))))
            assertTrue(store.search("בן").isEmpty())
            // One of three is not: "money" finds "the funds".
            store.save(record(startedAt = 800.0, segments = listOf(segment(text = "הכספים הגיעו"))))
            assertEquals(1, store.search("כסף").size)
        }
    }

    @Test
    fun `dictation punctuation and Hebrew quotes around a search query don't stop it matching`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "לקחת כדורים בבוקר"))))
            store.save(record(startedAt = 200.0, segments = listOf(segment(text = "ביקור אצל הרופא"))))

            assertEquals(1, store.search("כדורים?").size)
            assertEquals(1, store.search("״רופא״").size)
        }
    }

    @Test
    fun `a number is found typed without the marks it was saved with - an amount, a phone number, a time`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "זה עולה 2,500 שקל"))))
            store.save(record(startedAt = 200.0, segments = listOf(segment(text = "תתקשרי אליו ל-050-1234567"))))
            store.save(record(startedAt = 300.0, segments = listOf(segment(text = "התור הוא בשעה 10:30"))))
            store.save(record(startedAt = 400.0, segments = listOf(segment(text = "5:30 בבוקר, לא לשכוח"))))

            assertEquals(1, store.search("530").size)
            assertEquals(1, store.search("2500").size)
            assertEquals(1, store.search("2,500").size)
            assertEquals(1, store.search("0501234567").size)
            assertEquals(1, store.search("050-1234567").size)
            assertEquals(1, store.search("10:30").size)
            assertEquals(1, store.search("1030").size)
            assertTrue(store.search("2501").isEmpty())
        }
    }

    @Test
    fun `a search result's preview shows the line that matched, not always the conversation's first line`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            val segments = mutableListOf(segment(text = "בוקר טוב"))
            segments += (1..13).map { segment(text = "שורת מילוי מספר $it") }
            segments.add(segment(text = "לקחת כדור אחד בבוקר"))
            store.save(record(startedAt = 100.0, segments = segments))

            val results = store.search("כדור")
            assertEquals(1, results.size)
            assertEquals(true, results.firstOrNull()?.preview?.contains("לקחת כדור אחד בבוקר"))
            assertEquals(false, results.firstOrNull()?.preview?.contains("בוקר טוב"))

            // Listing without a query is unaffected: the cached line-1 preview
            // still reads the greeting.
            assertEquals("בוקר טוב", store.listSummaries().firstOrNull()?.preview)
        }
    }

    @Test
    fun `a search result's preview shows the matching line as it was said, its time, capitals and commas kept`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "Good morning"), segment(text = "The dentist moved it to Thursday, at 10:30."))))

            // From the search text prepared on saving, then from the conversation read whole.
            assertEquals("The dentist moved it to Thursday, at 10:30.", store.search("dentist 1030").single().preview)
            File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME).deleteRecursively()
            assertEquals("The dentist moved it to Thursday, at 10:30.", store.search("dentist 1030").single().preview)
        }
    }

    @Test
    fun `a search that matches a speaker's name previews the name as written`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "How are you", speakerName = "Dr. Levi"))))

            assertEquals("Dr. Levi", store.search("levi").single().preview)
            File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME).deleteRecursively()
            assertEquals("Dr. Levi", store.search("levi").single().preview)
        }
    }

    @Test
    fun `search matches on speaker name even when the text doesn't contain the query`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "מה שלומך", speakerName = "סבתא"))))

            assertEquals(1, store.search("סבתא").size)
            assertTrue(store.search("סבא").isEmpty())
        }
    }

    @Test
    fun `search ignores Hebrew niqqud on both sides of the comparison`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "שָׁלוֹם"))))

            assertEquals(1, store.search("שלום").size)
        }
    }

    @Test
    fun `a Maqaf-joined word is found whether the query types it with a space or a plain hyphen`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "ביקור בבית־חולים בתל־אביב"))))

            assertEquals(1, store.search("תל אביב").size)
            assertEquals(1, store.search("בית חולים").size)
            // The real regression: a query typed with a plain hyphen instead of
            // a space ("tel-aviv") used to fail, because the Maqaf in the saved
            // text was deleted outright rather than turned into a space, fusing
            // the two halves into one word the hyphenated query never matched.
            assertEquals(1, store.search("תל-אביב").size)
        }
    }

    @Test
    fun `an empty or whitespace-only search query returns every session`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "אחד"))))
            store.save(record(startedAt = 200.0, segments = listOf(segment(text = "שתיים"))))

            assertEquals(2, store.search("").size)
            assertEquals(2, store.search("   ").size)
        }
    }

    @Test
    fun `delete and deleteAll remove sessions, and deleting a missing id doesn't throw`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            val first = record(startedAt = 100.0, segments = listOf(segment(text = "אחד")))
            val second = record(startedAt = 200.0, segments = listOf(segment(text = "שתיים")))
            store.save(first)
            store.save(second)

            store.delete(first.id)
            assertNull(store.load(first.id))
            assertEquals(1, store.listSummaries().size)

            store.delete(UUID.randomUUID())

            store.deleteAll()
            assertTrue(store.listSummaries().isEmpty())
        }
    }

    @Test
    fun deleteAllRequiresReadableHistoryFolder() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            store.deleteAll()

            dir.writeText("blocked")
            assertTrue(store.listSummaries().isEmpty())
            assertFailsWith<IOException> { store.deleteAll() }
            assertEquals("blocked", dir.readText())
        }
    }

    @Test
    fun deleteAllWithAFileInTheParentsPlace() {
        withHistoryDirectory("ozen-history") { parent ->
            parent.writeText("blocked")
            TranscriptHistoryStore(File(parent, "history")).deleteAll()
            assertEquals("blocked", parent.readText())
        }
    }

    @Test
    fun `delete all also removes the copy a save cut short left beside the conversations`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "the words she asked to delete"))))
            val leftover = Files.createTempFile(dir.toPath(), "private-", ".tmp").toFile()
            leftover.writeText("""{"segments":[{"text":"the words she asked to delete"}]}""")

            store.deleteAll()
            assertFalse(leftover.exists(), "a save the system cut short left her words behind after delete all")
            assertEquals(0L, store.totalSizeOnDisk())
        }
    }

    private fun strays(dir: File): Triple<File, File, File> {
        val summaries = File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME).also { it.mkdirs() }
        val oldRecord = File(dir, "private-old.tmp").also { it.writeText("words") }
        val oldSummary = File(summaries, "private-old.tmp").also { it.writeText("words") }
        val fresh = File(dir, "private-fresh.tmp").also { it.writeText("words") }
        val fiveMinutesAgo = System.currentTimeMillis() - 300_000
        oldRecord.setLastModified(fiveMinutesAgo)
        oldSummary.setLastModified(fiveMinutesAgo)
        return Triple(oldRecord, oldSummary, fresh)
    }

    @Test
    fun `launch retries refused temporary deletes without a retention sweep`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            val (oldRecord, oldSummary, fresh) = strays(dir)
            val summaries = oldSummary.parentFile!!
            try {
                assertTrue(dir.setWritable(false, false))
                assertTrue(summaries.setWritable(false, false))
                store.deleteAll()
                assertTrue(oldRecord.exists() && oldSummary.exists())
            } finally {
                summaries.setWritable(true)
                dir.setWritable(true)
            }

            TranscriptHistoryStore(dir)
            assertFalse(oldRecord.exists(), "launch left a temporary conversation copy")
            assertFalse(oldSummary.exists(), "launch left a temporary cache copy")
            assertTrue(fresh.exists(), "a write in flight must survive")
        }
    }

    @Test
    fun `a store opened without its sweep leaves the folder alone until its owner sweeps it`() {
        withHistoryDirectory("ozen-history") { dir ->
            val (oldRecord, oldSummary, fresh) = strays(dir)

            val store = TranscriptHistoryStore(dir, sweepsOnOpen = false)
            assertTrue(oldRecord.exists() && oldSummary.exists(), "opening the store read and swept its folder")

            store.sweepStrayTemporaries()
            assertFalse(oldRecord.exists(), "the sweep left a temporary conversation copy")
            assertFalse(oldSummary.exists(), "the sweep left a temporary cache copy")
            assertTrue(fresh.exists(), "a write in flight must survive")
        }
    }

    @Test
    fun `a store opened without its sweep sweeps before its first save, edit or listing`() {
        val firstUses: List<Pair<String, (TranscriptHistoryStore, UUID) -> Unit>> = listOf(
            "save" to { store, _ -> store.save(record(startedAt = 1.0, segments = listOf(segment(text = "hello")))) },
            "rename" to { store, id -> store.rename(id, "Kitchen") },
            "listing" to { store, _ -> store.listSummaries() },
        )
        for ((use, firstUse) in firstUses) {
            withHistoryDirectory("ozen-history") { dir ->
                val earlier = record(startedAt = 1.0, segments = listOf(segment(text = "earlier")))
                TranscriptHistoryStore(dir).save(earlier)
                val (oldRecord, oldSummary, fresh) = strays(dir)

                firstUse(TranscriptHistoryStore(dir, sweepsOnOpen = false), earlier.id)
                assertFalse(oldRecord.exists(), "the first $use left a temporary conversation copy")
                assertFalse(oldSummary.exists(), "the first $use left a temporary cache copy")
                assertTrue(fresh.exists(), "a write in flight must survive the first $use")
            }
        }
    }

    @Test
    fun `a deferred sweep never deletes the copy a save is about to move into place`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir, sweepsOnOpen = false)
            val saved = record(startedAt = 1.0, segments = listOf(segment(text = "still being written")))
            val copyWritten = CountDownLatch(1)
            val swept = CountDownLatch(1)
            var saveFailure: Throwable? = null
            var saving: Thread? = null
            store.whileSaving = { temporary ->
                temporary.setLastModified(System.currentTimeMillis() - 300_000)
                copyWritten.countDown()
                swept.await(1, TimeUnit.SECONDS)
            }
            store.beforeTemporarySweep = {
                saving = thread { saveFailure = runCatching { store.save(saved) }.exceptionOrNull() }
                copyWritten.await(1, TimeUnit.SECONDS)
            }

            store.sweepStrayTemporaries()
            swept.countDown()
            saving!!.join(10_000)
            assertNull(saveFailure, "the sweep deleted the copy the save was moving into place")
            assertEquals(listOf("still being written"), store.load(saved.id)?.segments?.map { it.text })
        }
    }

    @Test
    fun `retention sweep removes old stray temporaries but keeps a fresh one`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            val (oldRecord, oldSummary, fresh) = strays(dir)

            store.deleteConversations(inactiveBefore = 0.0)
            assertFalse(oldRecord.exists(), "old stray left in the conversations folder")
            assertFalse(oldSummary.exists(), "old stray left in the summaries folder")
            assertTrue(fresh.exists(), "a write in flight must survive")
        }
    }

    @Test
    fun `deleting one conversation removes old stray temporaries but keeps a fresh one`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            val saved = record(startedAt = 100.0, segments = listOf(segment(text = "words")))
            store.save(saved)
            val (oldRecord, oldSummary, fresh) = strays(dir)

            store.delete(saved.id)
            assertFalse(oldRecord.exists(), "old stray left in the conversations folder")
            assertFalse(oldSummary.exists(), "old stray left in the summaries folder")
            assertTrue(fresh.exists(), "a write in flight must survive")
        }
    }

    @Test
    fun `delete all still deletes every conversation when the cache folder can't be removed`() {
        withHistoryDirectory("ozen-history") { dir ->
            val summaries = File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME)
            val store = TranscriptHistoryStore(dir)
            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "אחד"))))
            assertEquals(1, store.listSummaries().size)
            Files.setPosixFilePermissions(summaries.toPath(), PosixFilePermissions.fromString("r-x------"))

            store.deleteAll()
            assertTrue(store.listSummaries().isEmpty())
        }
    }

    @Test
    fun `a summary made from a version read before the conversation was saved again is not kept as fresh`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            var conversation = record(startedAt = 100.0, segments = listOf(segment(text = "אחד")))
            store.save(conversation)
            val file = File(dir, "${uuidString(conversation.id)}.json")
            val readBefore = TranscriptHistoryStore.modificationDate(file)
            val oldSummary = TranscriptSessionSummary.summarizing(conversation)

            Thread.sleep(20)
            conversation = conversation.copy(segments = conversation.segments + segment(text = "שתיים"))
            store.save(conversation)
            store.writeSummary(oldSummary, file, readBefore)

            assertEquals(2, store.listSummaries().firstOrNull()?.segmentCount)
        }
    }

    @Test
    fun `a conversation's file time keeps its milliseconds`() {
        withHistoryDirectory("ozen-history") { dir ->
            assertTrue(dir.mkdirs())
            val file = File(dir, "a.json").apply { writeText("{}") }
            assertTrue(file.setLastModified(1_700_000_000_123L))
            assertEquals(1_700_000_000_123L, TranscriptHistoryStore.modificationDate(file)?.toMillis())
        }
    }

    @Test
    fun `a summary stamped in the same instant as a newer save of its conversation is not trusted`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            val conversation = record(startedAt = 100.0, segments = listOf(segment(text = "אחד")))
            store.save(conversation)
            val file = File(dir, "${uuidString(conversation.id)}.json")
            val summary = File(File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME), file.name)

            store.save(conversation.copy(segments = conversation.segments + segment(text = "שתיים")), updateSearchCaches = false)
            // A phone's file clock ticks every few milliseconds, so a save
            // right after the summary can carry the very same time.
            assertTrue(file.setLastModified(summary.lastModified()))

            assertEquals(2, store.listSummaries().firstOrNull()?.segmentCount)
        }
    }

    @Test
    fun `exported text matches the exact expected line format`() {
        val withName = segment(text = "שלום", speakerName = "סבתא", startTimestamp = 3_661.0)
        val withoutName = segment(text = "מה נשמע", speakerName = null, startTimestamp = 3_665.0)
        val session = record(startedAt = 3_661.0, segments = listOf(withName, withoutName))

        val text = TranscriptHistoryStore.exportText(session)
        assertEquals("שיחה מתאריך 01.01.1970\n\n[01:01:01] סבתא: שלום\n[01:01:05] מה נשמע", text)
    }

    private fun threeConversationsNewestFirst() = listOf(
        record(startedAt = 176_400.0, segments = listOf(segment(text = "טוב", startTimestamp = 176_400.0))),
        record(startedAt = 90_000.0, segments = listOf(segment(text = "מה נשמע", startTimestamp = 90_000.0))),
        record(startedAt = 3_661.0, segments = listOf(segment(text = "שלום", speakerName = "סבתא", startTimestamp = 3_661.0))),
    )

    @Test
    fun `sharing everything has nothing to share without conversations`() {
        assertNull(TranscriptHistoryStore.exportAllText(emptyList(), utcOffsetAt = { 0 }, marksUncertain = false))
    }

    @Test
    fun `sharing everything with one conversation is the heading and that conversation's own share text`() {
        val only = record(startedAt = 3_661.0, segments = listOf(segment(text = "שלום", speakerName = "סבתא", startTimestamp = 3_661.0)))
        assertEquals(
            "כל השיחות מתוך אוזן\n\nשיחה מתאריך 01.01.1970\n\n[01:01:01] סבתא: שלום",
            TranscriptHistoryStore.exportAllText(listOf(only), utcOffsetAt = { 0 }, marksUncertain = false),
        )
    }

    @Test
    fun `sharing everything writes the oldest conversation first, a rule between them and none after the last`() {
        val rule = "\n\n──────────\n\n"
        val expected = "כל השיחות מתוך אוזן\n\n" +
            "שיחה מתאריך 01.01.1970\n\n[01:01:01] סבתא: שלום" + rule +
            "שיחה מתאריך 02.01.1970\n\n[01:00:00] מה נשמע" + rule +
            "שיחה מתאריך 03.01.1970\n\n[01:00:00] טוב"
        val records = threeConversationsNewestFirst()
        assertEquals(expected, TranscriptHistoryStore.exportAllText(records, utcOffsetAt = { 0 }, marksUncertain = false))
        assertEquals(expected, TranscriptHistoryStore.exportAllText(records.reversed(), utcOffsetAt = { 0 }, marksUncertain = false))
    }

    @Test
    fun `sharing everything marks the lines the screen was unsure of, unless the marks are turned off`() {
        val unsure = segment(text = "שני כדורים בעשר וחצי", speakerName = "רופא", startTimestamp = 3_661.0).copy(confidence = 0.7f)
        val session = record(startedAt = 3_661.0, segments = listOf(unsure))
        assertEquals(
            "כל השיחות מתוך אוזן\n\nשיחה מתאריך 01.01.1970\n\n[01:01:01] ייתכן שלא נשמעה נכון. רופא: שני כדורים בעשר וחצי",
            TranscriptHistoryStore.exportAllText(listOf(session), utcOffsetAt = { 0 }, marksUncertain = true),
        )
        assertEquals(
            "כל השיחות מתוך אוזן\n\nשיחה מתאריך 01.01.1970\n\n[01:01:01] רופא: שני כדורים בעשר וחצי",
            TranscriptHistoryStore.exportAllText(listOf(session), utcOffsetAt = { 0 }, marksUncertain = false),
        )
    }

    @Test
    fun `the file of everything is named by today's date on the phone's clock, in the app's language`() {
        Localization.withLanguage(UILanguage.Hebrew) {
            assertEquals("שיחות מתוך אוזן 2023-11-14.txt", TranscriptHistoryStore.exportAllFileName(now = 1_700_000_000.0, utcOffsetSeconds = 0))
        }
        Localization.withLanguage(UILanguage.English) {
            assertEquals("Conversations from Ozen 2023-11-14.txt", TranscriptHistoryStore.exportAllFileName(now = 1_700_000_000.0, utcOffsetSeconds = 0))
            assertEquals("Conversations from Ozen 2023-11-15.txt", TranscriptHistoryStore.exportAllFileName(now = 1_700_000_000.0, utcOffsetSeconds = 10_800))
        }
    }

    @Test
    fun `shared text warns on a line the screen marked unsure, unless the marks are turned off`() {
        val unsure = segment(text = "שני כדורים בעשר וחצי", speakerName = "רופא", startTimestamp = 3_661.0).copy(confidence = 0.7f)
        val sure = segment(text = "ולחזור בעוד חודש", speakerName = null, startTimestamp = 3_665.0).copy(confidence = 0.97f)
        val session = record(startedAt = 3_661.0, segments = listOf(unsure, sure))
        val offset: (Double) -> Int = { 0 }
        assertEquals(
            "שיחה מתאריך 01.01.1970\n\n[01:01:01] ייתכן שלא נשמעה נכון. רופא: שני כדורים בעשר וחצי\n[01:01:05] ולחזור בעוד חודש",
            TranscriptHistoryStore.exportText(session, utcOffsetAt = offset, marksUncertain = true),
        )
        assertEquals(
            "שיחה מתאריך 01.01.1970\n\n[01:01:01] רופא: שני כדורים בעשר וחצי\n[01:01:05] ולחזור בעוד חודש",
            TranscriptHistoryStore.exportText(session, utcOffsetAt = offset, marksUncertain = false),
        )
    }

    @Test
    fun `shared text drops 'Unknown speaker' in any language but keeps real and numbered names`() {
        val session = record(
            startedAt = 3_661.0,
            segments = listOf(
                segment(text = "שלום", speakerName = "סבתא", startTimestamp = 3_661.0),
                segment(text = "מה נשמע", speakerName = "דובר לא ידוע", startTimestamp = 3_662.0),
                segment(text = "טוב", speakerName = "Unknown speaker", startTimestamp = 3_663.0),
                segment(text = "יופי", speakerName = "דובר 2", startTimestamp = 3_664.0),
            ),
        )
        assertEquals(
            "שיחה מתאריך 01.01.1970\n\n[01:01:01] סבתא: שלום\n[01:01:02] מה נשמע\n[01:01:03] טוב\n[01:01:04] דובר 2: יופי",
            TranscriptHistoryStore.exportText(session),
        )
    }

    @Test
    fun `shared text keeps each line's own clock time across daylight saving`() {
        val israel = TimeZone.getTimeZone("Asia/Jerusalem")
        val offset: (Double) -> Int = { israel.getOffset((it * 1_000).toLong()) / 1_000 }
        val summer = record(startedAt = 1_782_905_400.0, segments = listOf(segment(text = "בקיץ", startTimestamp = 1_782_905_400.0)))
        val winter = record(startedAt = 1_768_476_600.0, segments = listOf(segment(text = "בחורף", startTimestamp = 1_768_476_600.0)))

        assertTrue(TranscriptHistoryStore.exportText(summer, utcOffsetAt = offset).endsWith("[14:30:00] בקיץ"))
        assertTrue(TranscriptHistoryStore.exportText(winter, utcOffsetAt = offset).endsWith("[13:30:00] בחורף"))
    }

    @Test
    fun `the export heading and numbers block are in English when the app is`() {
        Localization.withLanguage(UILanguage.English) {
            val untitled = record(startedAt = 3_661.0, segments = listOf(segment(text = "שלום", startTimestamp = 3_661.0)))
            assertTrue(TranscriptHistoryStore.exportText(untitled).startsWith("Conversation from 01.01.1970"))

            val segments = (0 until 19).map { index -> segment(text = "line", startTimestamp = 3_600.0 + index) }.toMutableList()
            segments[3] = segment(text = "10:30", speakerName = "doctor", startTimestamp = 3_603.0)
            segments.add(segment(text = "thanks", startTimestamp = 3_619.0))
            val long = TranscriptHistoryStore.exportText(record(startedAt = 3_600.0, segments = segments))
            assertTrue(long.contains("Numbers mentioned:"))
            assertTrue(long.contains("The conversation:"))
        }
    }

    @Test
    fun `a long conversation shared as text opens with its lines that had numbers, a short one doesn't`() {
        val segments = (0 until 19).map { index ->
            segment(text = "משפט רגיל", speakerName = null, startTimestamp = 3_600.0 + index)
        }.toMutableList()
        segments[3] = segment(text = "התור ב-10:30", speakerName = "רופא", startTimestamp = 3_603.0)
        segments[7] = segment(text = "שלושה כדורים ביום", speakerName = null, startTimestamp = 3_607.0)
        segments[9] = segment(text = "רק פעם אחת", speakerName = null, startTimestamp = 3_609.0)

        val short = TranscriptHistoryStore.exportText(record(startedAt = 3_600.0, segments = segments.toList()))
        assertEquals(false, short.contains("מספרים שנאמרו"))

        segments.add(segment(text = "תודה", speakerName = null, startTimestamp = 3_619.0))
        val long = TranscriptHistoryStore.exportText(record(startedAt = 3_600.0, segments = segments.toList()))
        assertTrue(long.startsWith("שיחה מתאריך 01.01.1970\n\nמספרים שנאמרו:\n[01:00:03] רופא: התור ב-10:30\n[01:00:07] שלושה כדורים ביום\n\nהשיחה:\n[01:00:00] משפט רגיל\n"))
        assertTrue(long.endsWith("[01:00:19] תודה"))
    }

    @Test
    fun `make(from) drops empty-text segments and resolves speaker names`() {
        val keptID = UUID.randomUUID()
        val droppedID = UUID.randomUUID()
        val unnamedID = UUID.randomUUID()
        val live = listOf(
            TranscriptSegment(id = keptID, text = "שלום סבתא", isCommitted = true, speakerClusterID = 0, startTimestamp = 10.0, lastUpdateTimestamp = 10.0),
            TranscriptSegment(id = droppedID, text = "   ", isCommitted = false, speakerClusterID = null, startTimestamp = 20.0, lastUpdateTimestamp = 20.0),
            TranscriptSegment(id = unnamedID, text = "מי זה", isCommitted = false, speakerClusterID = 3, startTimestamp = 30.0, lastUpdateTimestamp = 30.0),
        )

        val record = TranscriptSessionRecord.make(
            from = live,
            speakerName = { segment ->
                when (segment.speakerClusterID) {
                    0 -> "סבתא"
                    else -> null
                }
            },
            id = UUID.randomUUID(),
            startedAt = 5.0,
            endedAt = null,
            engine = TranscriptionEngineKind.AppleSpeech,
            modelVariant = null,
            inputName = null,
        )

        assertEquals(listOf(keptID, unnamedID), record.segments.map { it.id })
        assertEquals("סבתא", record.segments.firstOrNull()?.speakerName)
        assertNull(record.segments.lastOrNull()?.speakerName)
        assertEquals(3, record.segments.lastOrNull()?.speakerClusterID)
    }

    @Test
    fun `a record missing segments, modelVariant, inputName, and endedAt still decodes with defaults`() {
        val json = """{"id":"1E2B4D2A-6C5F-4F1B-9C3E-000000000001","startedAt":100,"engine":"whisperKit"}"""
        val decoded = TranscriptSessionRecord.fromJson(json)

        assertEquals(100.0, decoded.startedAt)
        assertEquals(TranscriptionEngineKind.WhisperKit, decoded.engine)
        assertNull(decoded.endedAt)
        assertNull(decoded.modelVariant)
        assertNull(decoded.inputName)
        assertTrue(decoded.segments.isEmpty())
    }

    @Test
    fun `total size on disk is what the saved files take, not their folders, and zero once everything is deleted`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)

            assertEquals(0L, store.totalSizeOnDisk())

            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "בדיקה"))))
            assertTrue(store.totalSizeOnDisk() > 0)
            val fileBytes = dir.walkTopDown().filter { it.isFile }.sumOf { it.length() }
            assertEquals(fileBytes, store.totalSizeOnDisk())

            store.deleteAll()
            assertEquals(0L, store.totalSizeOnDisk())
        }
    }

    @Test
    fun `counting what is saved goes past a conversation deleted or replaced while it counts, as the iPhone's does`() {
        withHistoryDirectory("ozen-history") { dir ->
            val store = TranscriptHistoryStore(dir)
            store.save(record(startedAt = 100.0, segments = listOf(segment(text = "kept"))))
            val churning = AtomicBoolean(true)
            val churn = thread {
                var round = 0
                while (churning.get()) {
                    val files = (0 until 50).map { File(dir, "${UUID(0, (round * 50 + it).toLong())}.json") }
                    files.forEach { it.writeText("{}") }
                    files.forEach { it.delete() }
                    round += 1
                }
            }
            try {
                val deadline = System.nanoTime() + 1_500_000_000L
                var counts = 0
                while (System.nanoTime() < deadline) {
                    val failure = runCatching { store.totalSizeOnDisk() }.exceptionOrNull()
                    assertNull(failure, "count $counts failed: $failure")
                    counts += 1
                }
            } finally {
                churning.set(false)
                churn.join()
            }
        }
    }

    @Test
    fun `export applies the caller's UTC offset so times read as local clock time`() {
        val record = TranscriptSessionRecord(
            startedAt = 0.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
            segments = listOf(SavedSegment(id = UUID.randomUUID(), text = "בוקר", speakerName = null, speakerClusterID = null, startTimestamp = 3_600.0, isCommitted = true)),
        )
        assertEquals("שיחה מתאריך 01.01.1970\n\n[01:00:00] בוקר", TranscriptHistoryStore.exportText(record))
        assertEquals("שיחה מתאריך 01.01.1970\n\n[04:00:00] בוקר", TranscriptHistoryStore.exportText(record, utcOffsetSeconds = 3 * 3_600))
        // West of Greenwich, a conversation that started at midnight UTC
        // was still on the previous day.
        assertEquals("שיחה מתאריך 31.12.1969\n\n[23:00:00] בוקר", TranscriptHistoryStore.exportText(record, utcOffsetSeconds = -2 * 3_600))
    }

    @Test
    fun `the summary lists the real names that took part, once each, without generic labels`() {
        fun line(name: String?) = SavedSegment(id = UUID.randomUUID(), text = "שלום", speakerName = name, speakerClusterID = null, startTimestamp = 0.0, isCommitted = true)
        val names = TranscriptSessionSummary.realNames(
            listOf(
                line("דובר 2"), line("רותי"), line(null), line("אבי"), line("רותי"),
                line("דובר לא ידוע"), line("Speaker 3"), line("Unknown speaker"), line("דובר חדש"),
            ),
        )
        assertEquals(listOf("רותי", "אבי", "דובר חדש"), names)
    }

    @Test
    fun `a placeholder saved while the app was in one language is still generic after switching to the other`() {
        // The speaker name is a permanent snapshot: a session recorded in
        // Hebrew keeps its placeholder even after the app's language later
        // changes to English, at which point
        // EmbeddingClusterer.unknownSpeakerName itself evaluates to
        // "Unknown speaker" instead.
        Localization.withLanguage(UILanguage.English) {
            assertTrue(TranscriptSessionSummary.isGenericLabel("דובר לא ידוע"))
        }
        Localization.withLanguage(UILanguage.Hebrew) {
            assertTrue(TranscriptSessionSummary.isGenericLabel("Unknown speaker"))
        }
    }

    @Test
    fun `placeholders saved in any of the app's languages stay generic, real names don't`() {
        Localization.withLanguage(UILanguage.English) {
            for (label in listOf("Unbekannter Sprecher", "未知说话人", "متحدث غير معروف", "Sprecher 3", "说话人 12", "Speaker 2")) {
                assertTrue(TranscriptSessionSummary.isGenericLabel(label), label)
            }
            for (name in listOf("Dana", "Sprecher", "Speaker two", "דנה")) {
                assertFalse(TranscriptSessionSummary.isGenericLabel(name), name)
            }
        }
        Localization.withLanguage(UILanguage.German) {
            assertTrue(TranscriptSessionSummary.isUnknownSpeakerLabel("דובר לא ידוע"))
            assertFalse(TranscriptSessionSummary.isUnknownSpeakerLabel("Sprecher 3"))
        }
    }

    private fun summary(names: List<String>) = TranscriptSessionSummary(
        id = UUID.randomUUID(), startedAt = 0.0, endedAt = null, segmentCount = 1, preview = "",
        engine = TranscriptionEngineKind.WhisperKit, speakerNames = names,
    )

    @Test
    fun `top speaker names rank by how many sessions they appeared in, ties broken alphabetically`() {
        val names = TranscriptSessionSummary.topSpeakerNames(
            listOf(
                summary(listOf("רותי", "אבי")),
                summary(listOf("רותי")),
                summary(listOf("רותי", "דנה")),
                summary(listOf("דנה")),
            ),
        )
        assertEquals(listOf("רותי", "דנה", "אבי"), names)
    }

    @Test
    fun `top speaker names counts a name once per session, however many times it repeats in speakerNames`() {
        // "רותי" repeats within one session but should still only count once
        // against that session, not three times.
        val names = TranscriptSessionSummary.topSpeakerNames(listOf(summary(listOf("רותי", "רותי", "אבי")), summary(listOf("אבי"))))
        assertEquals(listOf("אבי", "רותי"), names)
    }

    @Test
    fun `a chosen name stays through a search that finds none of their conversations, and goes once none is left at all`() {
        val othersOnly = listOf(summary(listOf("אבי")), summary(listOf("דנה")))
        assertEquals("רותי", TranscriptSessionSummary.speakerFilter("רותי", keptAfterLoading = othersOnly, everyConversation = false))
        assertNull(TranscriptSessionSummary.speakerFilter("רותי", keptAfterLoading = othersOnly, everyConversation = true))
        assertEquals("רותי", TranscriptSessionSummary.speakerFilter("רותי", keptAfterLoading = listOf(summary(listOf("רותי"))), everyConversation = true))
        assertNull(TranscriptSessionSummary.speakerFilter(null, keptAfterLoading = othersOnly, everyConversation = true))
    }
}

class TranscriptHistorySummaryCacheTest {
    private fun record(id: UUID = UUID.randomUUID(), startedAt: Double, texts: List<String>) = TranscriptSessionRecord(
        id = id,
        startedAt = startedAt,
        endedAt = null,
        engine = TranscriptionEngineKind.WhisperKit,
        modelVariant = "small",
        inputName = null,
        segments = texts.map {
            SavedSegment(id = UUID.randomUUID(), text = it, speakerName = null, speakerClusterID = null, startTimestamp = startedAt, isCommitted = true)
        },
    )

    private fun recordFile(dir: File, id: UUID) = File(dir, "${uuidString(id)}.json")

    private fun summaryFile(dir: File, id: UUID) = File(File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME), "${uuidString(id)}.json")

    @Test
    fun `the list comes from the summary file, without reading the full conversation`() {
        withHistoryDirectory("ozen-history-cache") { dir ->
            val store = TranscriptHistoryStore(dir)
            val saved = record(startedAt = 100.0, texts = listOf("שלום סבתא", "מה שלומך"))
            store.save(saved)
            assertTrue(summaryFile(dir, saved.id).exists())

            // Unreadable conversation, older than its summary: only a list that
            // trusts the summary can still show it.
            recordFile(dir, saved.id).writeText("not json")
            setModified(recordFile(dir, saved.id), 1_000)

            val listed = store.listSummaries()
            assertEquals(1, listed.size)
            assertEquals("שלום סבתא", listed.firstOrNull()?.preview)
            assertEquals(2, listed.firstOrNull()?.segmentCount)
        }
    }

    @Test
    fun `a conversation saved by an older build, with no summary, is listed and gets one`() {
        withHistoryDirectory("ozen-history-cache") { dir ->
            val store = TranscriptHistoryStore(dir)
            val old = record(startedAt = 50.0, texts = listOf("ישן"))
            dir.mkdirs()
            recordFile(dir, old.id).writeText(old.toJson())

            assertEquals(listOf(old.id), store.listSummaries().map { it.id })
            assertTrue(summaryFile(dir, old.id).exists())
        }
    }

    @Test
    fun `a save that skips the search caches writes no summary file, but the conversation still lists correctly`() {
        withHistoryDirectory("ozen-history-cache") { dir ->
            val store = TranscriptHistoryStore(dir)
            val saved = record(startedAt = 100.0, texts = listOf("שלום סבתא", "מה שלומך"))
            store.save(saved, updateSearchCaches = false)

            assertFalse(summaryFile(dir, saved.id).exists())
            val listed = store.listSummaries()
            assertEquals(1, listed.size)
            assertEquals("שלום סבתא", listed.firstOrNull()?.preview)
            assertEquals(2, listed.firstOrNull()?.segmentCount)
            // Listing rebuilds it, the way it does for any other missing cache.
            assertTrue(summaryFile(dir, saved.id).exists())
        }
    }

    @Test
    fun `a summary older than its conversation is rebuilt, not trusted`() {
        withHistoryDirectory("ozen-history-cache") { dir ->
            val store = TranscriptHistoryStore(dir)
            val id = UUID.randomUUID()
            store.save(record(id = id, startedAt = 10.0, texts = listOf("אחת")))

            // The conversation changed after its summary was written.
            recordFile(dir, id).writeText(record(id = id, startedAt = 10.0, texts = listOf("אחת", "שתיים", "שלוש")).toJson())
            setModified(summaryFile(dir, id), 1_000)
            setModified(recordFile(dir, id), 2_000)

            assertEquals(3, store.listSummaries().firstOrNull()?.segmentCount)
        }
    }

    @Test
    fun `an unreadable summary is rebuilt from the conversation`() {
        withHistoryDirectory("ozen-history-cache") { dir ->
            val store = TranscriptHistoryStore(dir)
            val saved = record(startedAt = 10.0, texts = listOf("טקסט"))
            store.save(saved)
            summaryFile(dir, saved.id).writeText("{")

            assertEquals("טקסט", store.listSummaries().firstOrNull()?.preview)
        }
    }

    @Test
    fun `deleting a conversation removes its summary, so it can't reappear in the list`() {
        withHistoryDirectory("ozen-history-cache") { dir ->
            val store = TranscriptHistoryStore(dir)
            val first = record(startedAt = 10.0, texts = listOf("א"))
            val second = record(startedAt = 20.0, texts = listOf("ב"))
            store.save(first)
            store.save(second)

            store.delete(first.id)
            assertFalse(summaryFile(dir, first.id).exists())
            assertEquals(listOf(second.id), store.listSummaries().map { it.id })

            store.deleteAll()
            assertTrue(store.listSummaries().isEmpty())
            assertFalse(File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME).exists())
            assertEquals(0L, store.totalSizeOnDisk())
        }
    }
}

class TranscriptHistorySearchCacheTest {
    private fun record(id: UUID = UUID.randomUUID(), startedAt: Double = 10.0, lines: List<Pair<String, String?>>) = TranscriptSessionRecord(
        id = id,
        startedAt = startedAt,
        endedAt = null,
        engine = TranscriptionEngineKind.WhisperKit,
        modelVariant = null,
        inputName = null,
        segments = lines.map {
            SavedSegment(id = UUID.randomUUID(), text = it.first, speakerName = it.second, speakerClusterID = null, startTimestamp = startedAt, isCommitted = true)
        },
    )

    private fun recordFile(dir: File, id: UUID) = File(dir, "${uuidString(id)}.json")

    private fun searchFile(dir: File, id: UUID, version: Int = 8) = File(File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME), "${uuidString(id)}.search-v$version.txt")

    @Test
    fun `deleting a conversation deletes its search words of the format before too`() {
        withHistoryDirectory("ozen-history-search") { dir ->
            val store = TranscriptHistoryStore(dir)
            val saved = record(lines = listOf("The dentist moved it to Thursday" to null))
            store.save(saved)
            val older = searchFile(dir, saved.id, version = 3)
            older.writeText("the dentist moved it to thursday")
            val previous = searchFile(dir, saved.id, version = 5)
            previous.writeText("the dentist moved it to thursday")

            store.delete(saved.id)
            assertFalse(older.exists())
            assertFalse(previous.exists())
            assertFalse(searchFile(dir, saved.id).exists())
        }
    }

    @Test
    fun `search answers from the prepared text, without reading the conversation`() {
        withHistoryDirectory("ozen-history-search") { dir ->
            val store = TranscriptHistoryStore(dir)
            val saved = record(lines = listOf("הלכנו לשוק" to "שרה"))
            store.save(saved)
            assertTrue(searchFile(dir, saved.id).exists())

            recordFile(dir, saved.id).writeText("not json")
            setModified(recordFile(dir, saved.id), 1_000)

            assertEquals(listOf(saved.id), store.search("שוק").map { it.id })
            assertEquals(listOf(saved.id), store.search("שרה").map { it.id })
            assertTrue(store.search("ים").isEmpty())
        }
    }

    @Test
    fun `a save that skips the search caches writes no search-text file, but the conversation is still found`() {
        withHistoryDirectory("ozen-history-search") { dir ->
            val store = TranscriptHistoryStore(dir)
            val saved = record(lines = listOf("הלכנו לשוק" to "שרה"))
            store.save(saved, updateSearchCaches = false)

            assertFalse(searchFile(dir, saved.id).exists())
            assertEquals(listOf(saved.id), store.search("שוק").map { it.id })
            // The slow path it fell back to writes the file for next time.
            assertTrue(searchFile(dir, saved.id).exists())
        }
    }

    @Test
    fun `a conversation saved by an older build is searched in full and gets its text file`() {
        withHistoryDirectory("ozen-history-search") { dir ->
            val store = TranscriptHistoryStore(dir)
            val old = record(lines = listOf("שָׁלוֹם לכולם" to null))
            dir.mkdirs()
            recordFile(dir, old.id).writeText(old.toJson())

            assertEquals(listOf(old.id), store.search("לכולם שלום").map { it.id })
            assertTrue(searchFile(dir, old.id).exists())
            // And the file it wrote answers the next search the same way.
            assertEquals(listOf(old.id), store.search("שלום").map { it.id })
            assertTrue(store.search("להתראות").isEmpty())
        }
    }

    @Test
    fun `a text file older than its conversation is not trusted`() {
        withHistoryDirectory("ozen-history-search") { dir ->
            val store = TranscriptHistoryStore(dir)
            val id = UUID.randomUUID()
            store.save(record(id = id, lines = listOf("בוקר" to null)))

            recordFile(dir, id).writeText(record(id = id, lines = listOf("בוקר" to null, "ערב" to null)).toJson())
            setModified(searchFile(dir, id), 1_000)
            setModified(recordFile(dir, id), 2_000)

            assertEquals(listOf(id), store.search("ערב").map { it.id })
        }
    }

    @Test
    fun `a word split across two caption lines does not count as found, two words on two lines do`() {
        withHistoryDirectory("ozen-history-search") { dir ->
            val store = TranscriptHistoryStore(dir)
            store.save(record(lines = listOf("אבא" to null, "בית" to null)))

            assertTrue(store.search("אבית").isEmpty())
            assertTrue(store.search("אבאבית").isEmpty())
            assertEquals(1, store.search("אבא\nבית").size)
        }
    }

    @Test
    fun `deleting a conversation removes its text file`() {
        withHistoryDirectory("ozen-history-search") { dir ->
            val store = TranscriptHistoryStore(dir)
            val saved = record(lines = listOf("משהו" to null))
            store.save(saved)
            store.delete(saved.id)
            assertFalse(searchFile(dir, saved.id).exists())
        }
    }
}

class TranscriptHistoryMatchingLinesTest {
    private fun line(text: String, name: String? = null) =
        SavedSegment(id = UUID.randomUUID(), text = text, speakerName = name, speakerClusterID = null, startTimestamp = 0.0, isCommitted = true)

    private fun record(segments: List<SavedSegment>) =
        TranscriptSessionRecord(id = UUID.randomUUID(), startedAt = 0.0, endedAt = null, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null, segments = segments)

    @Test
    fun `Arabic search picks the lines holding the plain-typed word`() {
        val lines = listOf(
            line("قال أحمد إن المَدْرَســة قريبة", "سارة"),
            line("حسنا", "سارة"),
            line("أين المدرسة؟", "منى"),
        )
        val conversation = record(lines)
        assertEquals(listOf(lines[0].id), TranscriptHistoryStore.matchingSegmentIDs(conversation, query = "احمد"))
        assertEquals(listOf(lines[0].id, lines[2].id), TranscriptHistoryStore.matchingSegmentIDs(conversation, query = "مدرسه"))
    }

    @Test
    fun `the lines a search found, in order, by words or by who said them`() {
        val lines = listOf(
            line("הרופא אמר לקחת את התְּרוּפָה בבוקר", "דני"),
            line("טוב", "שרה"),
            line("ואת התרופה השנייה בערב", "דני"),
            line("Aspirin?", "רותי"),
        )
        val conversation = record(lines)
        assertEquals(listOf(lines[0].id, lines[2].id), TranscriptHistoryStore.matchingSegmentIDs(conversation, query = " תרופה "))
        assertEquals(listOf(lines[1].id), TranscriptHistoryStore.matchingSegmentIDs(conversation, query = "שרה"))
        assertEquals(listOf(lines[3].id), TranscriptHistoryStore.matchingSegmentIDs(conversation, query = "ASPIRIN"))
    }

    @Test
    fun `with several words, the lines holding all of them, when no line does, the lines holding any`() {
        val lines = listOf(
            line("הרופא אמר לקחת את התרופה בבוקר", "דני"),
            line("טוב", "שרה"),
            line("ואת התרופה השנייה בערב", "דני"),
        )
        val conversation = record(lines)
        assertEquals(listOf(lines[0].id), TranscriptHistoryStore.matchingSegmentIDs(conversation, query = "בבוקר תרופה"))
        assertEquals(listOf(lines[2].id), TranscriptHistoryStore.matchingSegmentIDs(conversation, query = "דני ערב"))
        assertEquals(listOf(lines[0].id, lines[2].id), TranscriptHistoryStore.matchingSegmentIDs(conversation, query = "רופא ערב"))
        assertEquals(listOf(lines[0].id), TranscriptHistoryStore.matchingSegmentIDs(conversation, query = "רופא ים"))
    }

    @Test
    fun `an empty search, or one that matches nothing, finds no lines`() {
        val conversation = record(listOf(line("שלום")))
        assertTrue(TranscriptHistoryStore.matchingSegmentIDs(conversation, query = "  ").isEmpty())
        assertTrue(TranscriptHistoryStore.matchingSegmentIDs(conversation, query = "להתראות").isEmpty())
    }
}

class TranscriptHistoryStarredTest {
    private fun live(text: String) =
        TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = true, speakerClusterID = null, startTimestamp = 3_600.0, lastUpdateTimestamp = 3_600.0)

    @Test
    fun `starred lines are saved as starred, counted in the summary, and marked in shared text`() {
        val lines = listOf(live("שלום"), live("לקחת כדור אחד בבוקר"), live("ביי"))
        val record = TranscriptSessionRecord.make(
            from = lines,
            speakerName = { null },
            id = UUID.randomUUID(),
            startedAt = 3_600.0,
            endedAt = null,
            engine = TranscriptionEngineKind.WhisperKit,
            modelVariant = null,
            inputName = null,
            starred = setOf(lines[1].id),
        )
        assertEquals(listOf(false, true, false), record.segments.map { it.isStarred })

        withHistoryDirectory("ozen-stars") { dir ->
            val store = TranscriptHistoryStore(dir)
            store.save(record)
            assertEquals(listOf(false, true, false), store.load(record.id)?.segments?.map { it.isStarred })
            assertEquals(1, store.listSummaries().firstOrNull()?.starredCount)

            val text = TranscriptHistoryStore.exportText(record)
            assertEquals("שיחה מתאריך 01.01.1970\n\n[01:00:00] שלום\n★ [01:00:00] לקחת כדור אחד בבוקר\n[01:00:00] ביי", text)
        }
    }

    @Test
    fun `a line saved before stars existed loads as not starred`() {
        val json = """{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","text":"ישן","startTimestamp":1,"isCommitted":true}"""
        val line = SavedSegment.fromJson(json)
        assertEquals(false, line.isStarred)
        assertNull(line.speakerName)
    }

    @Test
    fun `a summary file from before stars were counted is rebuilt`() {
        withHistoryDirectory("ozen-stars-cache") { dir ->
            val store = TranscriptHistoryStore(dir)
            val record = TranscriptSessionRecord(
                startedAt = 1.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
                segments = listOf(SavedSegment(id = UUID.randomUUID(), text = "חשוב", speakerName = null, speakerClusterID = null, startTimestamp = 1.0, isCommitted = true, isStarred = true)),
            )
            store.save(record)
            // What a build with format 1 wrote: no starredCount at all.
            val summaryFile = File(File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME), "${uuidString(record.id)}.json")
            val old = """{"format":1,"summary":{"id":"${uuidString(record.id)}","startedAt":1,"segmentCount":1,"preview":"חשוב","engine":"whisperKit","speakerNames":[]}}"""
            summaryFile.writeText(old)

            assertEquals(1, store.listSummaries().firstOrNull()?.starredCount)
        }
    }
}

class TranscriptHistoryAllStarredTest {
    private fun line(text: String, starred: Boolean) =
        SavedSegment(id = UUID.randomUUID(), text = text, speakerName = null, speakerClusterID = null, startTimestamp = 0.0, isCommitted = true, isStarred = starred)

    @Test
    fun `a starred recording line exports its time into the file regardless of the local clock`() {
        withHistoryDirectory("ozen-recording-star") { dir ->
            val store = TranscriptHistoryStore(dir)
            val star = line("Hello", starred = true).copy(startTimestamp = 4_062.0)
            store.save(TranscriptSessionRecord(
                startedAt = 4_000.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
                segments = listOf(star), fromRecording = true,
            ))
            val lines = store.starredLines()
            assertEquals(62.0, lines.single().recordingPosition)
            assertTrue(TranscriptHistoryStore.exportStarredText(lines, utcOffsetSeconds = 7_200).contains("[1:02] Hello"))
        }
    }

    @Test
    fun `starred lines come newest conversation first, in spoken order, and unstarred conversations are left out`() {
        withHistoryDirectory("ozen-all-stars") { dir ->
            val store = TranscriptHistoryStore(dir)
            val morning = TranscriptSessionRecord(
                startedAt = 100.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
                segments = listOf(line("כדור בבוקר", starred = true), line("טוב", starred = false), line("ובערב שניים", starred = true)),
            )
            val evening = TranscriptSessionRecord(
                startedAt = 900.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
                segments = listOf(line("התור ביום שלישי", starred = true)),
            )
            val chat = TranscriptSessionRecord(
                startedAt = 500.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
                segments = listOf(line("מה נשמע", starred = false)),
            )
            for (record in listOf(morning, evening, chat)) store.save(record)

            val starred = store.starredLines()
            assertEquals(listOf("התור ביום שלישי", "כדור בבוקר", "ובערב שניים"), starred.map { it.segment.text })
            assertEquals(listOf(evening.id, morning.id, morning.id), starred.map { it.sessionID })
            assertEquals(900.0, starred.firstOrNull()?.sessionStartedAt)
        }
    }

    @Test
    fun `a starred line is judged unsure by the engine its conversation was recorded with`() {
        withHistoryDirectory("ozen-unsure-stars") { dir ->
            val store = TranscriptHistoryStore(dir)
            val doubtful = line("שני כדורים בעשר וחצי", starred = true).copy(confidence = 0.7f)
            val clear = line("ולחזור בעוד חודש", starred = true).copy(confidence = 0.97f)
            store.save(TranscriptSessionRecord(startedAt = 900.0, engine = TranscriptionEngineKind.HomeServer, modelVariant = null, inputName = null, segments = listOf(doubtful, clear)))
            store.save(TranscriptSessionRecord(startedAt = 100.0, engine = TranscriptionEngineKind.AppleSpeech, modelVariant = null, inputName = null, segments = listOf(doubtful)))

            val starred = store.starredLines()
            assertEquals(
                listOf(TranscriptionEngineKind.HomeServer, TranscriptionEngineKind.HomeServer, TranscriptionEngineKind.AppleSpeech),
                starred.map { it.engine },
            )
            assertEquals(listOf(true, false, false), starred.map { it.isUncertain })
        }
    }

    @Test
    fun `a starred line and shared text are judged by the model their conversation was recorded with`() {
        withHistoryDirectory("ozen-unsure-model") { dir ->
            val store = TranscriptHistoryStore(dir)
            val noiseTrained = line("שני כדורים בעשר וחצי", starred = true).copy(confidence = 0.82f)
            val ivrit = line("שני כדורים בעשר וחצי", starred = true).copy(confidence = 0.82f)
            val a3Record = TranscriptSessionRecord(
                startedAt = 900.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = "ozen-turbo-hebrew-a3-8bit",
                inputName = null, segments = listOf(noiseTrained),
            )
            store.save(a3Record)
            store.save(
                TranscriptSessionRecord(
                    startedAt = 100.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = "ivrit-large-v3-turbo-8bit",
                    inputName = null, segments = listOf(ivrit),
                ),
            )

            assertEquals(listOf(true, false), store.starredLines().map { it.isUncertain })
            assertTrue(TranscriptHistoryStore.exportText(a3Record, utcOffsetAt = { 0 }, marksUncertain = true).contains("ייתכן שלא נשמעה נכון."))
        }
    }

    @Test
    fun `a conversation that switched models judges each saved line by the model that wrote it, an older line by the conversation's`() {
        withHistoryDirectory("ozen-unsure-line") { dir ->
            val store = TranscriptHistoryStore(dir)
            val a3 = "ozen-turbo-hebrew-a3-8bit"
            val before = line("שני כדורים בעשר וחצי", starred = true).copy(
                confidence = 0.82f,
                scoredBy = CaptionConfidence.Scorer(engine = TranscriptionEngineKind.WhisperKit, model = "ivrit-large-v3-turbo-8bit"),
            )
            val unstamped = line("שני כדורים בעשר וחצי", starred = true).copy(confidence = 0.82f)
            val record = TranscriptSessionRecord(
                startedAt = 900.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = a3, inputName = null,
                segments = listOf(before, unstamped),
            )
            store.save(record)

            val loaded = assertNotNull(store.load(record.id))
            assertEquals(listOf(before.scoredBy, null), loaded.segments.map { it.scoredBy })
            assertEquals(listOf(false, true), store.starredLines().map { it.isUncertain })
            val exported = TranscriptHistoryStore.exportText(loaded, utcOffsetAt = { 0 }, marksUncertain = true)
            assertEquals(2, exported.split("ייתכן שלא נשמעה נכון.").size)
        }
    }

    @Test
    fun `no stars anywhere gives an empty list`() {
        withHistoryDirectory("ozen-no-stars") { dir ->
            val store = TranscriptHistoryStore(dir)
            store.save(
                TranscriptSessionRecord(
                    startedAt = 1.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
                    segments = listOf(line("שלום", starred = false)),
                ),
            )
            assertTrue(store.starredLines().isEmpty())
        }
    }
}

class TranscriptHistoryStarredExportTest {
    // Two conversations of the same morning looked alike in Starred lines:
    // the heading never said the name either had been given.
    @Test
    fun `starred lines are grouped by conversation in the order they come, each with its name when it has one`() {
        val doctor = UUID.randomUUID()
        val shop = UUID.randomUUID()
        val unnamed = UUID.randomUUID()
        fun line(session: UUID, at: Double, title: String?) =
            StarredLine(session, at, SavedSegment(id = UUID.randomUUID(), text = "שורה", speakerName = null, speakerClusterID = null, startTimestamp = at, isCommitted = true, isStarred = true), sessionTitle = title)
        val lines = listOf(line(doctor, 300.0, "אצל הרופא"), line(doctor, 300.0, "אצל הרופא"), line(shop, 200.0, "   "), line(unnamed, 100.0, null), line(doctor, 300.0, "אצל הרופא"))
        val groups = StarredConversation.grouping(lines)
        assertEquals(listOf(doctor, shop, unnamed), groups.map { it.sessionID })
        assertEquals(listOf("אצל הרופא", null, null), groups.map { it.title })
        assertEquals(listOf(300.0, 200.0, 100.0), groups.map { it.startedAt })
        assertEquals(listOf(lines[0].id, lines[1].id, lines[4].id), groups[0].lines.map { it.id })
        assertTrue(StarredConversation.grouping(emptyList()).isEmpty())
    }

    @Test
    fun `starred lines share as dated blocks with times and real names only`() {
        val first = UUID.randomUUID()
        val second = UUID.randomUUID()
        // 2026-09-14 09:05:00 UTC and 2025-02-28 23:30:00 UTC.
        val september = 1_789_376_700.0
        val february = 1_740_785_400.0
        val lines = listOf(
            StarredLine(first, september, SavedSegment(id = UUID.randomUUID(), text = "כדור בבוקר", speakerName = "ד״ר כהן", speakerClusterID = 0, startTimestamp = september, isCommitted = true, isStarred = true)),
            StarredLine(first, september, SavedSegment(id = UUID.randomUUID(), text = "ושניים בערב", speakerName = "דובר 2", speakerClusterID = 1, startTimestamp = september + 65, isCommitted = true, isStarred = true)),
            StarredLine(second, february, SavedSegment(id = UUID.randomUUID(), text = "התור ביום שלישי", speakerName = null, speakerClusterID = null, startTimestamp = february, isCommitted = true, isStarred = true)),
        )
        val text = TranscriptHistoryStore.exportStarredText(lines)
        assertEquals("14.09.2026\n[09:05:00] ד״ר כהן: כדור בבוקר\n[09:06:05] ושניים בערב\n\n28.02.2025\n[23:30:00] התור ביום שלישי", text)
    }

    @Test
    fun `a starred line the screen marked unsure says so when shared, unless the marks are turned off`() {
        // 2026-09-14 09:05:00 UTC.
        val september = 1_789_376_700.0
        val doubtful = SavedSegment(
            id = UUID.randomUUID(), text = "שני כדורים בעשר וחצי", speakerName = "ד״ר כהן", speakerClusterID = 0,
            startTimestamp = september, isCommitted = true, isStarred = true,
        ).copy(confidence = 0.7f)
        val lines = listOf(StarredLine(UUID.randomUUID(), september, doubtful, engine = TranscriptionEngineKind.WhisperKit))
        val offset: (Double) -> Int = { 0 }
        assertEquals(
            "14.09.2026\n[09:05:00] ייתכן שלא נשמעה נכון. ד״ר כהן: שני כדורים בעשר וחצי",
            TranscriptHistoryStore.exportStarredText(lines, utcOffsetAt = offset, marksUncertain = true),
        )
        assertEquals(
            "14.09.2026\n[09:05:00] ד״ר כהן: שני כדורים בעשר וחצי",
            TranscriptHistoryStore.exportStarredText(lines, utcOffsetAt = offset, marksUncertain = false),
        )
    }

    @Test
    fun `two named conversations on one day are headed by their names`() {
        val morning = 1_789_376_700.0
        val line = { session: UUID, title: String?, text: String, at: Double ->
            StarredLine(
                session, at,
                SavedSegment(id = UUID.randomUUID(), text = text, speakerName = null, speakerClusterID = null, startTimestamp = at, isCommitted = true, isStarred = true),
                sessionTitle = title,
            )
        }
        val text = TranscriptHistoryStore.exportStarredText(
            listOf(
                line(UUID.randomUUID(), "אצל הרופא", "כדור בבוקר", morning),
                line(UUID.randomUUID(), "עורך הדין", "לחתום עד חמישי", morning + 3_600),
                line(UUID.randomUUID(), null, "להתקשר לבנק", morning + 7_200),
            ),
        )
        assertEquals(
            "אצל הרופא, 14.09.2026\n[09:05:00] כדור בבוקר\n\nעורך הדין, 14.09.2026\n[10:05:00] לחתום עד חמישי\n\n14.09.2026\n[11:05:00] להתקשר לבנק",
            text,
        )
    }

    @Test
    fun `the date follows the phone's time zone across midnight`() {
        val lateUTC = 1_740_785_400.0 // 2025-02-28 23:30 UTC
        val line = StarredLine(
            UUID.randomUUID(), lateUTC,
            SavedSegment(id = UUID.randomUUID(), text = "א", speakerName = null, speakerClusterID = null, startTimestamp = lateUTC, isCommitted = true, isStarred = true),
        )
        assertEquals("01.03.2025\n[01:30:00] א", TranscriptHistoryStore.exportStarredText(listOf(line), utcOffsetSeconds = 2 * 3_600))
        assertEquals("", TranscriptHistoryStore.exportStarredText(emptyList()))
        val leapDay = 1_709_208_000.0 // 2024-02-29 12:00 UTC
        val leap = StarredLine(
            UUID.randomUUID(), leapDay,
            SavedSegment(id = UUID.randomUUID(), text = "ב", speakerName = null, speakerClusterID = null, startTimestamp = leapDay, isCommitted = true, isStarred = true),
        )
        assertEquals("29.02.2024\n[12:00:00] ב", TranscriptHistoryStore.exportStarredText(listOf(leap)))
    }

    @Test
    fun `a starred line opening with an English word gets a right-to-left mark when shared`() {
        val line = StarredLine(
            UUID.randomUUID(), 0.0,
            SavedSegment(id = UUID.randomUUID(), text = "OK, מחר", speakerName = null, speakerClusterID = null, startTimestamp = 0.0, isCommitted = true, isStarred = true),
        )
        assertEquals("01.01.1970\n‏[00:00:00] OK, מחר", TranscriptHistoryStore.exportStarredText(listOf(line)))
    }

    @Test
    fun `a phone number or star code in shared text stays left to right in a Hebrew line`() {
        val text = "תתקשרי ל 050 123 4567 או *2700"
        val isolated = "תתקשרי ל ⁦050 123 4567⁩ או ⁦*2700⁩"
        val saved = SavedSegment(id = UUID.randomUUID(), text = text, speakerName = null, speakerClusterID = null, startTimestamp = 0.0, isCommitted = true, isStarred = true)
        val session = TranscriptSessionRecord(id = UUID.randomUUID(), startedAt = 0.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null, segments = listOf(saved))
        assertEquals("שיחה מתאריך 01.01.1970\n\n★ [00:00:00] $isolated", TranscriptHistoryStore.exportText(session))

        val line = StarredLine(session.id, 0.0, saved)
        assertEquals("01.01.1970\n[00:00:00] $isolated", TranscriptHistoryStore.exportStarredText(listOf(line)))
    }
}

class TranscriptHistoryTitleTest {
    private fun record(id: UUID, lines: List<String>) = TranscriptSessionRecord(
        id = id, startedAt = 10.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
        segments = lines.map { SavedSegment(id = UUID.randomUUID(), text = it, speakerName = null, speakerClusterID = null, startTimestamp = 10.0, isCommitted = true) },
    )

    @Test
    fun `a named conversation shows its name in the list and is found by it`() {
        withHistoryDirectory("ozen-titles") { dir ->
            val store = TranscriptHistoryStore(dir)
            val id = UUID.randomUUID()
            store.save(record(id, listOf("שלום")))

            store.rename(id, title = "  ביקור אצל הרופא ")
            assertEquals("ביקור אצל הרופא", store.load(id)?.title)
            assertEquals("ביקור אצל הרופא", store.listSummaries().firstOrNull()?.title)
            assertEquals(listOf(id), store.search("רופא").map { it.id })
        }
    }

    @Test
    fun `Arabic search ignores hamza forms, harakat, tatweel, alef maqsura and ta marbuta, in the search and in the saved lines`() {
        withHistoryDirectory("ozen-arabic-search") { dir ->
            val store = TranscriptHistoryStore(dir)
            val id = UUID.randomUUID()
            store.save(record(id, listOf("قال أحمد إن المَدْرَســة قريبة", "ذهب إلى المستشفى")))
            for (query in listOf("احمد", "أحمد", "مدرسه", "المدرسة", "المستشفي", "الي")) {
                assertEquals(listOf(id), store.search(query).map { it.id }, query)
            }
            assertTrue(store.search("سعيد").isEmpty())
        }
    }

    @Test
    fun `without the prepared search files (a copy restored from a backup) a conversation is still found by its name, and they are made again`() {
        withHistoryDirectory("ozen-titles") { dir ->
            val store = TranscriptHistoryStore(dir)
            val id = UUID.randomUUID()
            store.save(record(id, listOf("שלום")))
            store.rename(id, title = "ביקור אצל הרופא")
            val prepared = File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME)
            prepared.deleteRecursively()

            assertEquals(listOf(id), store.search("רופא").map { it.id })
            assertTrue(store.search("סבתא").isEmpty())
            val remade = prepared.list()?.toList() ?: emptyList()
            assertTrue(remade.any { it.endsWith(".search-v8.txt") })
            assertEquals(listOf(id), store.search("רופא").map { it.id })
        }
    }

    @Test
    fun `autosaving a live conversation keeps the name given to it meanwhile`() {
        withHistoryDirectory("ozen-titles") { dir ->
            val store = TranscriptHistoryStore(dir)
            val id = UUID.randomUUID()
            store.save(record(id, listOf("שלום")))
            store.rename(id, title = "ארוחת שישי")

            // The live transcript has grown and knows nothing about the name.
            store.save(record(id, listOf("שלום", "מה נשמע")))

            assertEquals("ארוחת שישי", store.load(id)?.title)
            assertEquals(2, store.load(id)?.segments?.size)
            assertEquals("ארוחת שישי", store.listSummaries().firstOrNull()?.title)
            assertEquals(listOf(id), store.search("שישי").map { it.id })
        }
    }

    @Test
    fun `two quick saves in a row, each skipping the caches, keep the name`() {
        withHistoryDirectory("ozen-titles") { dir ->
            val store = TranscriptHistoryStore(dir)
            val id = UUID.randomUUID()
            store.save(record(id, listOf("שלום")))
            store.rename(id, title = "ביקור אצל הרופא")

            // Leaving the screen, then going to the background: each is a
            // save that waits for the disk and leaves the summary behind.
            store.save(record(id, listOf("שלום", "מה נשמע")), updateSearchCaches = false)
            store.save(record(id, listOf("שלום", "מה נשמע", "בסדר")), updateSearchCaches = false)

            assertEquals("ביקור אצל הרופא", store.load(id)?.title)
            assertEquals(3, store.load(id)?.segments?.size)
            assertEquals("ביקור אצל הרופא", store.listSummaries().firstOrNull()?.title)
        }
    }

    @Test
    fun `an empty name removes it, and a later autosave doesn't bring it back`() {
        withHistoryDirectory("ozen-titles") { dir ->
            val store = TranscriptHistoryStore(dir)
            val id = UUID.randomUUID()
            store.save(record(id, listOf("שלום")))
            store.rename(id, title = "זמני")
            store.rename(id, title = "   ")
            store.save(record(id, listOf("שלום", "עוד")))

            assertNull(store.load(id)?.title)
            assertNull(store.listSummaries().firstOrNull()?.title)
            assertTrue(store.search("זמני").isEmpty())
        }
    }

    @Test
    fun `a conversation saved before names existed loads without one`() {
        val json = """{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","startedAt":1,"engine":"whisperKit","segments":[]}"""
        assertNull(TranscriptSessionRecord.fromJson(json).title)
    }
}

class TranscriptHistoryTitledExportTest {
    @Test
    fun `shared text starts with the conversation's name, if any, and its date`() {
        // 14 September 2026, 07:30 in Israel (UTC+3).
        val startedAt = 1_789_360_200.0
        val line = SavedSegment(id = UUID.randomUUID(), text = "כדור בבוקר", speakerName = null, speakerClusterID = null, startTimestamp = startedAt, isCommitted = true)
        var record = TranscriptSessionRecord(startedAt = startedAt, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null, segments = listOf(line))
        assertEquals("שיחה מתאריך 14.09.2026\n\n[07:30:00] כדור בבוקר", TranscriptHistoryStore.exportText(record, utcOffsetSeconds = 3 * 3_600))
        record = record.copy(title = "ביקור אצל הרופא")
        assertEquals("ביקור אצל הרופא, 14.09.2026\n\n[07:30:00] כדור בבוקר", TranscriptHistoryStore.exportText(record, utcOffsetSeconds = 3 * 3_600))
        record = record.copy(title = "")
        assertEquals("שיחה מתאריך 14.09.2026\n\n[07:30:00] כדור בבוקר", TranscriptHistoryStore.exportText(record, utcOffsetSeconds = 3 * 3_600))
        record = record.copy(segments = emptyList())
        assertEquals("שיחה מתאריך 14.09.2026", TranscriptHistoryStore.exportText(record, utcOffsetSeconds = 3 * 3_600))
    }

    @Test
    fun `a shared line opening with an English word gets a right-to-left mark, Hebrew lines don't`() {
        val english = SavedSegment(id = UUID.randomUUID(), text = "OK, נתראה מחר", speakerName = null, speakerClusterID = null, startTimestamp = 0.0, isCommitted = true)
        val named = SavedSegment(id = UUID.randomUUID(), text = "OK, נתראה מחר", speakerName = "דנה", speakerClusterID = null, startTimestamp = 0.0, isCommitted = true)
        val record = TranscriptSessionRecord(startedAt = 0.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null, segments = listOf(english, named))
        assertEquals("שיחה מתאריך 01.01.1970\n\n‏[00:00:00] OK, נתראה מחר\n[00:00:00] דנה: OK, נתראה מחר", TranscriptHistoryStore.exportText(record))
    }

    @Test
    fun `a Hebrew name opening with an English word gets the mark too, an all-English name doesn't`() {
        var record = TranscriptSessionRecord(startedAt = 0.0, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null, segments = emptyList())
        record = record.copy(title = "WhatsApp מהבנק")
        assertEquals("‏WhatsApp מהבנק, 01.01.1970", TranscriptHistoryStore.exportText(record))
        record = record.copy(title = "Doctor")
        assertEquals("Doctor, 01.01.1970", TranscriptHistoryStore.exportText(record))
    }
}

class ConversationLengthTest {
    @Test
    fun `a conversation cut off when the app closed is as long as its last line, not unknown`() {
        val summary = TranscriptSessionSummary(id = UUID.randomUUID(), startedAt = 1_000.0, endedAt = null, segmentCount = 3, preview = "", engine = TranscriptionEngineKind.WhisperKit, lastLineAt = 1_600.0)
        assertEquals(600.0, summary.durationSeconds)
    }

    @Test
    fun `a closed conversation still ends where it was closed`() {
        val summary = TranscriptSessionSummary(id = UUID.randomUUID(), startedAt = 1_000.0, endedAt = 1_900.0, segmentCount = 3, preview = "", engine = TranscriptionEngineKind.WhisperKit, lastLineAt = 1_600.0)
        assertEquals(900.0, summary.durationSeconds)
    }

    @Test
    fun `with no lines and no end there is still nothing to show`() {
        val summary = TranscriptSessionSummary(id = UUID.randomUUID(), startedAt = 1_000.0, endedAt = null, segmentCount = 0, preview = "", engine = TranscriptionEngineKind.WhisperKit)
        assertNull(summary.durationSeconds)
    }
}

class TranscriptSourceLineTest {
    private fun record(engine: TranscriptionEngineKind, model: String?, input: String? = "iPhone Microphone") =
        TranscriptSessionRecord(startedAt = 0.0, engine = engine, modelVariant = model, inputName = input, segments = emptyList())

    @Test
    fun `names the model as the model screen does, not by its download id`() {
        assertEquals(
            "‏Whisper (במכשיר) · Turbo Hebrew by ivrit.ai · iPhone Microphone",
            record(TranscriptionEngineKind.WhisperKit, model = "ivrit-large-v3-turbo-8bit").sourceLine(UILanguage.Hebrew),
        )
        assertEquals(
            "Whisper (on device) · some-future-model · iPhone Microphone",
            record(TranscriptionEngineKind.WhisperKit, model = "some-future-model").sourceLine(UILanguage.English),
        )
    }

    @Test
    fun `the home computer's placeholder model, which only repeated the engine in English, is left out`() {
        assertEquals("המחשב בבית · iPhone Microphone", record(TranscriptionEngineKind.HomeServer, model = "home server").sourceLine(UILanguage.Hebrew))
    }

    @Test
    fun `cloud models read as their service and Settings name them, missing parts are skipped`() {
        val cloud = TranscriptionEngineKind.Cloud
        val english = UILanguage.English
        assertEquals("Cloud transcription · OpenRouter · Gemini Flash Lite", record(cloud, CloudSpeech.FAST_MODEL, null).sourceLine(english))
        assertEquals("Cloud transcription · OpenRouter · Gemini Flash", record(cloud, CloudSpeech.ACCURATE_MODEL, null).sourceLine(english))
        assertEquals("Cloud transcription · Deepgram · Nova-3", record(cloud, DeepgramSpeech.MODEL, null).sourceLine(english))
        assertEquals("Cloud transcription · Soniox", record(cloud, SonioxSpeech.model, null).sourceLine(english))
        assertEquals("Cloud transcription · OpenAI", record(cloud, OpenAICompatibleSpeech.openAI.model, null).sourceLine(english))
        assertEquals("Cloud transcription · Groq · Whisper large-v3", record(cloud, OpenAICompatibleSpeech.groq.model, null).sourceLine(english))
        assertEquals("Cloud transcription · ElevenLabs · Scribe v2", record(cloud, ElevenLabsSpeech.MODEL, null).sourceLine(english))
        assertEquals("Cloud transcription · Google Gemini · Transcribe", record(cloud, GeminiSpeech.MODEL, null).sourceLine(english))
        assertEquals("Cloud transcription · Speechmatics · Enhanced", record(cloud, SpeechmaticsSpeech.model, null).sourceLine(english))
        assertEquals("Cloud transcription · AssemblyAI · Universal-3.6 Pro", record(cloud, AssemblyAISpeech.model, null).sourceLine(english))
        assertEquals("The phone’s built-in recognition", record(TranscriptionEngineKind.AppleSpeech, null, null).sourceLine(english))
    }
}

class TranscriptHistoryLenientReadTest {
    private fun line(id: UUID, text: String) = SavedSegment(
        id = id,
        text = text,
        speakerName = "Dana",
        speakerClusterID = 1,
        startTimestamp = 1.0,
        isCommitted = true,
        confidence = 0.9f,
    )

    private class Saved(val store: TranscriptHistoryStore, val id: UUID, val file: File, val ids: List<UUID>)

    private fun savedConversation(dir: File): Saved {
        val store = TranscriptHistoryStore(dir)
        val ids = List(3) { UUID.randomUUID() }
        val saved = TranscriptSessionRecord(
            startedAt = 1_000.0,
            engine = TranscriptionEngineKind.WhisperKit,
            modelVariant = "small",
            inputName = "Phone microphone",
            segments = listOf(line(ids[0], "alpha one"), line(ids[1], "bravo two"), line(ids[2], "charlie three")),
        )
        store.save(saved)
        return Saved(store, saved.id, File(dir, "${uuidString(saved.id)}.json"), ids)
    }

    private fun edit(file: File, change: (MutableMap<String, JsonElement>, MutableList<MutableMap<String, JsonElement>>) -> Unit) {
        val root = Json.parseToJsonElement(file.readText()).jsonObject.toMutableMap()
        val lines = root.getValue("segments").jsonArray.map { it.jsonObject.toMutableMap() }.toMutableList()
        change(root, lines)
        root["segments"] = JsonArray(lines.map { JsonObject(it) })
        file.writeText(JsonObject(root).toString())
    }

    private fun rawLines(file: File): List<JsonObject> =
        Json.parseToJsonElement(file.readText()).jsonObject.getValue("segments").jsonArray.map { it.jsonObject }

    @Test
    fun `a record with one bad line keeps the other lines and shows in History`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            edit(saved.file) { _, lines -> lines[1].remove("text") }
            val found = saved.store.listSummaries().first { it.id == saved.id }
            assertEquals(2, found.segmentCount)
            assertEquals(listOf(saved.ids[0], saved.ids[2]), saved.store.load(saved.id)?.segments?.map { it.id })
        }
    }

    @Test
    fun `a line with an unreadable optional value keeps its text`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            edit(saved.file) { _, lines ->
                lines[0]["confidence"] = JsonPrimitive("high")
                lines[1]["speakerClusterID"] = JsonPrimitive("two")
                lines[2]["isStarred"] = JsonPrimitive("yes")
                lines[2]["speakerName"] = JsonPrimitive(7)
            }
            val loaded = assertNotNull(saved.store.load(saved.id))
            assertEquals(listOf("alpha one", "bravo two", "charlie three"), loaded.segments.map { it.text })
            assertNull(loaded.segments[0].confidence)
            assertNull(loaded.segments[1].speakerClusterID)
            assertFalse(loaded.segments[2].isStarred)
            assertNull(loaded.segments[2].speakerName)
            assertEquals("Dana", loaded.segments[1].speakerName)
        }
    }

    @Test
    fun `a record with an engine this build does not know loads with a fallback`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            edit(saved.file) { root, _ ->
                root["engine"] = JsonPrimitive("quantumListener")
                root["modelVariant"] = JsonPrimitive(5)
            }
            val loaded = assertNotNull(saved.store.load(saved.id))
            assertEquals(TranscriptionEngineKind.WhisperKit, loaded.engine)
            assertEquals(3, loaded.segments.size)
            assertTrue(saved.store.listSummaries().any { it.id == saved.id })
        }
    }

    @Test
    fun `a line saved with an engine this build does not know keeps its text`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            edit(saved.file) { _, lines ->
                lines[0]["scoredBy"] = JsonObject(mapOf("engine" to JsonPrimitive("quantumListener"), "model" to JsonPrimitive("x")))
            }
            val loaded = assertNotNull(saved.store.load(saved.id))
            assertEquals(3, loaded.segments.size)
            assertNull(loaded.segments[0].scoredBy)
        }
    }

    @Test
    fun `a file that is not JSON is skipped without hiding the others`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            File(dir, "${UUID.randomUUID()}.json").writeText("{\"id\": \"truncat")
            assertEquals(listOf(saved.id), saved.store.listSummaries().map { it.id })
            assertEquals(listOf(saved.id), saved.store.search("alpha").map { it.id })
        }
    }

    @Test
    fun `search finds text in a partly readable record`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            edit(saved.file) { root, lines ->
                root["engine"] = JsonPrimitive("quantumListener")
                lines[0].remove("isCommitted")
                lines[1]["confidence"] = JsonPrimitive("high")
            }
            assertEquals(listOf(saved.id), saved.store.search("bravo").map { it.id })
            assertEquals(listOf(saved.id), saved.store.search("charlie").map { it.id })
            assertTrue(saved.store.search("alpha").isEmpty())
        }
    }

    private fun partlyUnreadable(saved: Saved) = edit(saved.file) { root, lines ->
        root["engine"] = JsonPrimitive("quantumListener")
        lines[0]["confidence"] = JsonPrimitive("high")
        lines[1].remove("isCommitted")
    }

    private fun assertNothingLost(saved: Saved) {
        val root = Json.parseToJsonElement(saved.file.readText()).jsonObject
        val lines = rawLines(saved.file)
        assertEquals("quantumListener", root.getValue("engine").jsonPrimitive.content)
        assertEquals(3, lines.size)
        assertEquals("high", lines[0].getValue("confidence").jsonPrimitive.content)
        assertNull(lines[1]["isCommitted"])
    }

    @Test
    fun `renaming a partly readable record keeps every line it could not read`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            partlyUnreadable(saved)
            saved.store.rename(saved.id, "Visit")
            assertNothingLost(saved)
            assertEquals("Visit", saved.store.listSummaries().first { it.id == saved.id }.title)
        }
    }

    @Test
    fun `starring in a partly readable record keeps every line it could not read`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            partlyUnreadable(saved)
            assertEquals(true, saved.store.toggleStar(saved.ids[2], saved.id))
            assertNothingLost(saved)
            assertEquals(true, rawLines(saved.file)[2].getValue("isStarred").jsonPrimitive.content.toBoolean())
        }
    }

    @Test
    fun `fixing a word in a partly readable record keeps every line it could not read`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            partlyUnreadable(saved)
            assertTrue(saved.store.fixText(saved.ids[2], saved.id, "charlie fixed"))
            assertNothingLost(saved)
            assertEquals("charlie fixed", rawLines(saved.file)[2].getValue("text").jsonPrimitive.content)
        }
    }

    @Test
    fun `fixing a voice name in a partly readable record keeps every line it could not read`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            partlyUnreadable(saved)
            assertEquals(1, saved.store.renameSpeaker("Dana", "Dani"))
            assertNothingLost(saved)
            assertEquals(listOf("Dani", "Dani", "Dani"), rawLines(saved.file).map { it.getValue("speakerName").jsonPrimitive.content })
        }
    }

    @Test
    fun `a search file of the format before is removed once the new one is written`() {
        withHistoryDirectory("ozen-history-older-search") { dir ->
            val saved = savedConversation(dir)
            val prepared = File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME)
            val current = File(prepared, "${uuidString(saved.id)}.search-v8.txt")
            val previous = File(prepared, "${uuidString(saved.id)}.search-v5.txt")
            assertTrue(current.delete())
            previous.writeText("alpha one")

            assertEquals(listOf(saved.id), saved.store.search("alpha").map { it.id })
            assertTrue(current.exists())
            assertFalse(previous.exists())
        }
    }

    @Test
    fun `a search file of the format before stays when the new one cannot be written`() {
        withHistoryDirectory("ozen-history-older-search") { dir ->
            val saved = savedConversation(dir)
            val prepared = File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME)
            val current = File(prepared, "${uuidString(saved.id)}.search-v8.txt")
            val previous = File(prepared, "${uuidString(saved.id)}.search-v5.txt")
            assertTrue(current.delete())
            assertTrue(current.mkdir())
            previous.writeText("alpha one")

            saved.store.search("alpha")
            assertTrue(previous.exists())
        }
    }

    @Test
    fun `caches written before damaged optional values were tolerated are not trusted`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            edit(saved.file) { _, lines -> lines[0]["confidence"] = JsonPrimitive("high") }
            saved.store.listSummaries()
            val prepared = File(dir, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME)
            val summaryFile = File(prepared, "${uuidString(saved.id)}.json")
            val cached = Json.parseToJsonElement(summaryFile.readText()).jsonObject.toMutableMap()
            cached["summary"] = JsonObject(cached.getValue("summary").jsonObject + ("segmentCount" to JsonPrimitive(2)))
            cached["format"] = JsonPrimitive(4)
            summaryFile.writeText(JsonObject(cached).toString())
            val oldSearch = File(prepared, "${uuidString(saved.id)}.search-v5.txt")
            oldSearch.writeText("bravo two\ncharlie three\nbravo two\ncharlie three")
            val later = System.currentTimeMillis() + 60_000
            summaryFile.setLastModified(later)
            oldSearch.setLastModified(later)

            assertEquals(3, saved.store.listSummaries().first { it.id == saved.id }.segmentCount)
            assertEquals(listOf(saved.id), saved.store.search("alpha").map { it.id })
        }
    }

    @Test
    fun `fixing a word reports failure and writes nothing when the change cannot be made`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            val before = saved.file.readText()
            assertFalse(saved.store.fixText(saved.ids[1], saved.id) { throw IllegalArgumentException("no") })
            assertEquals(before, saved.file.readText())
        }
    }

    @Test
    fun `a voice name only on an unreadable line is still fixed even when the cache lacks it`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            edit(saved.file) { _, lines ->
                lines[1]["speakerName"] = JsonPrimitive("Rina")
                lines[1].remove("text")
            }
            saved.store.listSummaries()
            assertEquals(listOf(saved.id), saved.store.search("alpha").map { it.id })
            assertEquals(1, saved.store.renameSpeaker("Rina", "Rinat"))
            assertEquals(listOf("Dana", "Rinat", "Dana"), rawLines(saved.file).map { it.getValue("speakerName").jsonPrimitive.content })
        }
    }

    @Test
    fun `an autosave keeps the model and microphone of a conversation whose engine this build does not know`() {
        withHistoryDirectory("ozen-history-lenient") { dir ->
            val saved = savedConversation(dir)
            edit(saved.file) { root, _ -> root["engine"] = JsonPrimitive("quantumListener") }
            val again = TranscriptSessionRecord(
                id = saved.id, startedAt = 1_000.0, engine = TranscriptionEngineKind.WhisperKit,
                modelVariant = "large", inputName = "Headset",
                segments = listOf(line(saved.ids[0], "alpha one")),
            )
            TranscriptHistoryStore(dir).save(again)
            val loaded = assertNotNull(TranscriptHistoryStore(dir).load(saved.id))
            assertEquals("small", loaded.modelVariant)
            assertEquals("Phone microphone", loaded.inputName)
        }
    }
}
