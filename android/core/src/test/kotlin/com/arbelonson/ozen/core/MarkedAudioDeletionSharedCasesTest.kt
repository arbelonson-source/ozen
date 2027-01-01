package com.arbelonson.ozen.core

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.time.Instant
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class MarkedAudioDeletionSharedCasesTest {
    private val day = 86_400.0
    private val now = 2_000_000_000.0

    @Test
    fun `a deleted conversation takes the sound its marked problems kept, as in the shared table`() {
        val text = File(System.getProperty("ozen.fixtures"), "logic/marked-audio-deletion.json").readText(Charsets.UTF_8)
        val table = Json.parseToJsonElement(text).jsonObject
        assertEquals(HistoryRetention.Month.days, table.getValue("retentionDays").jsonPrimitive.int)
        val cases = table.getValue("cases").jsonArray.map { it.jsonObject }
        assertTrue(cases.size > 15)
        val failures = cases.mapNotNull { case ->
            val folder = Files.createTempDirectory("ozen-marked-audio").toFile()
            try {
                runCatching { check(case, folder) }.exceptionOrNull()?.let { "${case.text("note")}: $it" }
            } finally {
                folder.setRights(all = true)
                folder.deleteRecursively()
            }
        }
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }

    private fun JsonObject.text(name: String) = get(name)?.jsonPrimitive?.contentOrNull

    private fun JsonObject.list(name: String) = get(name)?.jsonArray.orEmpty()

    /** Gives every right on a folder and those inside it, or takes the right to change it, and to look into it as well. */
    private fun File.setRights(all: Boolean, look: Boolean = true) {
        setReadable(look)
        setExecutable(look)
        setWritable(all)
        if (all) listFiles().orEmpty().filter { it.isDirectory }.forEach { it.setRights(all = true) }
    }

    private fun record(id: UUID, from: Double, to: Double, starred: Boolean) = TranscriptSessionRecord(
        id = id, startedAt = from, endedAt = to, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
        segments = listOf(SavedSegment(UUID.randomUUID(), "Words", null, null, from, true, isStarred = starred)),
    )

    private fun check(case: JsonObject, folder: File) {
        val history = File(folder, "history")
        val sound = File(folder, "clips")
        val journal = SessionJournal(File(folder, "journal.log"))
        var store = TranscriptHistoryStore(history)
        var writer = TranscriptHistoryWriter(store)
        var clips = ProblemAudioStore(sound, keep = 10)
        fun openAgain() {
            store = TranscriptHistoryStore(history)
            writer = TranscriptHistoryWriter(store)
            clips = ProblemAudioStore(sound, keep = 10)
            writer.deleteExpiredNow(HistoryRetention.Forever, now, emptySet(), journal, clips)
        }

        val ids = mutableMapOf("N" to UUID.randomUUID())
        for (item in case.list("conversations").map { it.jsonObject }) {
            val started = now - item.getValue("startedDaysAgo").jsonPrimitive.double * day
            val saved = record(UUID.randomUUID(), started, now - item.getValue("endedDaysAgo").jsonPrimitive.double * day, item.getValue("starred").jsonPrimitive.boolean)
            assertTrue(store.save(saved))
            ids[item.text("name")!!] = saved.id
        }
        fun mark(clip: JsonObject, level: Float) = clips.pendingSave(
            floatArrayOf(level, -level), 16_000,
            Instant.ofEpochMilli(((now - clip.getValue("daysAgo").jsonPrimitive.double * day) * 1_000).toLong()),
            clip.text("of")?.let(ids::getValue),
        )
        val marked = case.list("clips").map { it.jsonObject }
        val all = marked.mapIndexed { index, clip -> assertNotNull(mark(clip, (index + 1) / 32f)()) }.map { it to it.readBytes() }.toMutableList()
        val held = case.list("held").map { it.jsonObject to mark(it.jsonObject, 0.9f) }
        fun beside(name: String) = all[marked.indexOfFirst { it.text("of") == name }].first.parentFile
        val copy = case.text("cutShort")?.let { File(beside(it), "private-123.tmp") }?.also { it.writeBytes(byteArrayOf(1)) }
        val waiting = case.text("waiting")?.let(ids::getValue)
        if (waiting != null) {
            assertTrue(history.setWritable(false))
            writer.saveNow(record(waiting, now - 31 * day, now - day, starred = true))
            assertTrue(history.setWritable(true))
            assertNotNull(writer.lastFailure)
        }
        val blocked = case.text("blocked")
        if (blocked != null) beside(blocked).setRights(all = false)
        val unreadable = case["unreadable"]?.jsonPrimitive?.boolean == true
        if (unreadable) sound.setRights(all = false, look = false)
        val wordsStuck = case["wordsStuck"]?.jsonPrimitive?.boolean == true
        if (wordsStuck) history.setRights(all = false)
        val stuck = case.text("requestStuck")
        val request = File(folder, "clips.delete-${stuck?.let(ids::getValue).toString().uppercase()}")
        if (stuck != null) {
            assertTrue(request.createNewFile())
            folder.setRights(all = false)
        }

        val action = case.text("action")
        val ended = case["ended"]?.jsonPrimitive?.boolean == true
        val left = case.list("left").map { it.jsonPrimitive.int }.toMutableList()
        fun act() {
            when (action) {
                "delete" -> writer.deleteNow(ids.getValue(case.text("delete")!!), journal, now, clips)
                "expire" -> writer.deleteExpiredNow(HistoryRetention.Month, now, emptySet(), journal, clips)
                else -> {
                    clips.startOver()
                    val during = case.list("during").map { mark(it.jsonObject, 0.8f) }
                    val first = during.firstOrNull()?.invoke()
                    writer.deleteAllInTurn(clips)()
                    val kept = listOfNotNull(first) + during.drop(1).map { assertNotNull(it()) }
                    assertEquals(during.size, kept.size, "a mark in the next conversation lost its sound")
                    if (!ended) {
                        try {
                            clips.finishDeleteAll()
                        } catch (_: IOException) {
                        }
                    }
                    for (clip in kept) {
                        left += all.size
                        assertTrue(clip.exists(), "delete all took a clip of the next conversation")
                        all += clip to clip.readBytes()
                    }
                }
            }
        }
        act()
        if (wordsStuck) history.setRights(all = true)
        if (ended) openAgain()
        for ((clip, write) in held) {
            assertNull(write(), "written after its conversation went")
            assertFalse(File(sound, ids.getValue(clip.text("of")!!).toString().uppercase()).exists())
        }
        fun check(step: String, left: List<Int>, words: List<String>, warning: Boolean) {
            assertEquals(left.map { all[it].first.path }.sorted(), clips.clips().map { it.path }.sorted(), step)
            for (index in left) assertContentEquals(all[index].second, all[index].first.readBytes(), "$step, sound $index")
            assertEquals(words.map(ids::getValue).toSet(), store.listSummaries().map { it.id }.toSet(), "$step, words")
            assertEquals(warning, store.expiryFailed, "$step, warning")
            if (copy != null) assertFalse(copy.exists(), "$step, copy")
        }
        val words = case.list("words").map { it.jsonPrimitive.content }
        check("after it", if (unreadable) emptyList() else left, words, case.getValue("warning").jsonPrimitive.boolean)
        if (waiting != null) {
            writer.saveNow(record(ids.getValue("B"), now - 1.5 * day, now - day, starred = false))
            check("once there is room", left, words, warning = false)
        }
        if (wordsStuck) {
            fun sweep() = writer.deleteExpiredNow(HistoryRetention.Forever, now, emptySet(), journal, clips)
            if (unreadable) {
                sound.setRights(all = true)
                sweep()
                check("with the clip folder back", left, words, warning = stuck != null)
            }
            if (stuck != null) {
                val next = JsonObject(mapOf("of" to JsonPrimitive(stuck), "daysAgo" to JsonPrimitive(0.0)))
                assertNull(mark(next, 0.7f)(), "the request would take it after a restart")
                folder.setRights(all = true)
                assertNotNull(mark(next, 0.7f)())
                sweep()
                assertFalse(store.expiryFailed || request.exists())
            }
            act()
            check("done again", listOf(1), listOf("B"), warning = false)
            return
        }
        if (blocked == null && !unreadable) return

        openAgain()
        assertTrue(store.expiryFailed, "still blocked")
        sound.setRights(all = true)
        writer.deleteExpiredNow(HistoryRetention.Forever, now, emptySet(), journal, clips)
        check("with its rights back", left, words, warning = false)
        assertEquals(emptyList(), sound.list().orEmpty().filter { it.startsWith("deleted-") })
        assertEquals(emptySet(), folder.list().orEmpty().toSet() - setOf("history", "clips", "journal.log"))
    }
}
