package com.arbelonson.ozen.core

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.time.Instant
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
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
        assertTrue(cases.size > 8)
        val failures = cases.mapNotNull { case ->
            val folder = Files.createTempDirectory("ozen-marked-audio").toFile()
            try {
                runCatching { check(case, folder) }.exceptionOrNull()?.let { "${case.getValue("note").jsonPrimitive.content}: $it" }
            } finally {
                folder.deleteRecursively()
            }
        }
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }

    private fun check(case: JsonObject, folder: File) {
        val history = File(folder, "history")
        val store = TranscriptHistoryStore(history)
        val writer = TranscriptHistoryWriter(store)
        val journal = SessionJournal(File(folder, "journal.log"))
        val clips = ProblemAudioStore(File(folder, "clips"), keep = 10)
        val ids = case.getValue("conversations").jsonArray.map { it.jsonObject }.associate { item ->
            val started = now - item.getValue("startedDaysAgo").jsonPrimitive.double * day
            val record = TranscriptSessionRecord(
                startedAt = started, endedAt = now - item.getValue("endedDaysAgo").jsonPrimitive.double * day,
                engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
                segments = listOf(SavedSegment(UUID.randomUUID(), "Words", null, null, started, true, isStarred = item.getValue("starred").jsonPrimitive.boolean)),
            )
            assertTrue(store.save(record))
            item.getValue("name").jsonPrimitive.content to record.id
        }
        fun mark(clip: JsonObject, sound: Float) = clips.pendingSave(
            floatArrayOf(sound, -sound), 16_000,
            Instant.ofEpochMilli(((now - clip.getValue("daysAgo").jsonPrimitive.double * day) * 1_000).toLong()),
            clip.getValue("of").jsonPrimitive.contentOrNull?.let(ids::getValue),
        )
        val saved = case.getValue("clips").jsonArray.mapIndexed { index, clip -> assertNotNull(mark(clip.jsonObject, (index + 1) / 16f)()) }
        val sounds = saved.map { it.readBytes() }
        val held = case.getValue("held").jsonArray.map { mark(it.jsonObject, 0.9f) }
        val blocked = case["blocked"]?.jsonArray?.map { saved[it.jsonPrimitive.int] }.orEmpty()
        for (clip in blocked) assertTrue(clip.delete() && File(clip, "inside").mkdirs())

        when (case.getValue("action").jsonPrimitive.content) {
            "delete" -> writer.deleteNow(ids.getValue(case.getValue("delete").jsonPrimitive.content), journal, now, clips)
            "expire" -> writer.deleteExpiredNow(HistoryRetention.Month, now, emptySet(), journal, clips)
            else -> {
                writer.deleteAllNow()
                try {
                    clips.deleteAll()
                } catch (_: IOException) {
                    writer.retryLater(clips, journal)
                }
            }
        }
        for (write in held) assertNull(write(), "written after its conversation went")

        val left = case.getValue("left").jsonArray.map { it.jsonPrimitive.int }
        fun checkLeft() {
            assertEquals(left.map { saved[it].name }.sorted(), clips.clips().map { it.name }.sorted())
            for (index in left) assertContentEquals(sounds[index], saved[index].readBytes())
        }
        checkLeft()
        assertEquals(case.getValue("warning").jsonPrimitive.boolean, store.expiryFailed, "warning")
        if (blocked.isEmpty()) return

        val reopened = TranscriptHistoryStore(history)
        val sweep = TranscriptHistoryWriter(reopened)
        sweep.deleteExpiredNow(HistoryRetention.Forever, now, emptySet(), journal, clips)
        assertTrue(reopened.expiryFailed, "still blocked")
        for (clip in blocked) {
            assertTrue(clip.deleteRecursively())
            clip.writeBytes(byteArrayOf(1))
        }
        sweep.deleteExpiredNow(HistoryRetention.Forever, now, emptySet(), journal, clips)
        checkLeft()
        assertEquals(false, reopened.expiryFailed, "after the retry")
    }
}
