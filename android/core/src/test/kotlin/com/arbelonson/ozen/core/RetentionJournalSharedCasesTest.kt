package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class RetentionJournalSharedCasesTest {
    private val day = 86_400.0
    private val now = 2_000_000_000.0

    @Test
    fun `deleting expired conversations takes their marked caption lines from the journal, as in the shared table`() {
        val text = File(System.getProperty("ozen.fixtures"), "logic/retention-journal-lines.json").readText(Charsets.UTF_8)
        val table = Json.parseToJsonElement(text).jsonObject
        val retentionDays = table.getValue("retentionDays").jsonPrimitive.double
        val cases = table.getValue("cases").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (case in cases) {
            val directory = Files.createTempDirectory("ozen-retention-journal").toFile()
            try {
                val store = TranscriptHistoryStore(File(directory, "history"))
                val file = File(directory, "journal.log")
                val sweeps = case["retrySweeps"]?.jsonPrimitive?.int ?: 0
                val journal = if (sweeps > 0) SessionJournal(file, 60_000) { _, _ -> throw java.io.IOException("disk full") } else SessionJournal(file)
                val protected = mutableSetOf<UUID>()
                for (item in case.getValue("conversations").jsonArray.map { it.jsonObject }) {
                    val started = now - item.getValue("startedDaysAgo").jsonPrimitive.double * day
                    val ended = item.getValue("endedDaysAgo").let { if (it is JsonNull) null else now - it.jsonPrimitive.double * day }
                    val record = TranscriptSessionRecord(
                        id = item["id"]?.jsonPrimitive?.content?.let(UUID::fromString) ?: UUID.randomUUID(),
                        startedAt = started,
                        endedAt = ended,
                        engine = TranscriptionEngineKind.WhisperKit,
                        modelVariant = null,
                        inputName = null,
                        segments = listOf(
                            SavedSegment(UUID.randomUUID(), "Words", null, null, started, true, isStarred = item.getValue("starred").jsonPrimitive.boolean),
                        ),
                    )
                    assertTrue(store.save(record))
                    if (item.getValue("protected").jsonPrimitive.boolean) protected += record.id
                }
                for (entry in case.getValue("journal").jsonArray.map { it.jsonObject }) {
                    journal.append(entry.getValue("text").jsonPrimitive.content, now - entry.getValue("daysAgo").jsonPrimitive.double * day)
                }
                if (case["unreadableNeighbour"]?.jsonPrimitive?.boolean == true) {
                    File(directory, "history/${UUID.randomUUID()}.json").writeText("{}")
                }
                val blocked = case["blockedRetryFiles"]?.jsonPrimitive?.boolean == true
                if (blocked) {
                    for (name in listOf(".pending-caption-removals", ".pending-expiry-removals")) {
                        assertTrue(File(directory, "history/$name").mkdir())
                    }
                }
                store.deleteConversations(now - retentionDays * day, protected, journal)
                if (blocked) {
                    val kept = case.getValue("keptDaysAgo").jsonArray.map { now - it.jsonPrimitive.double * day }
                    assertEquals(kept, store.listSummaries().map { it.startedAt })
                    assertEquals(case["warning"]?.jsonPrimitive?.boolean ?: true, store.expiryFailed)
                }
                if (sweeps > 0) {
                    assertEquals(1, store.listSummaries().size)
                    assertTrue(journal.entries().any { "old words" in it.text })
                    for (index in 1..sweeps) {
                        if (index == sweeps) {
                            val reopened = TranscriptHistoryStore(File(directory, "history"))
                            val writer = TranscriptHistoryWriter(reopened)
                            writer.deleteExpiredNow(HistoryRetention.Forever, now, emptySet(), SessionJournal(file))
                        } else {
                            store.deleteConversations(now - retentionDays * day, journal = journal)
                            assertTrue(journal.entries().any { "old words" in it.text })
                        }
                    }
                }
                val actual = journal.entries().map { it.text }
                val expected = case.getValue("left").jsonArray.map { it.jsonPrimitive.content }
                if (actual != expected) failures += "${case.getValue("note").jsonPrimitive.content}: table $expected, Kotlin $actual"
            } finally {
                directory.deleteRecursively()
            }
        }
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }

    @Test
    fun `an expired conversation and an expired damaged file both take their marked lines in one deletion, and a recent one keeps them`() {
        val directory = Files.createTempDirectory("ozen-retention-both").toFile()
        try {
            val history = File(directory, "history")
            val store = TranscriptHistoryStore(history)
            val text = File(System.getProperty("ozen.fixtures"), "logic/retention-journal-lines.json").readText()
            val batch = Json.parseToJsonElement(text).jsonObject.getValue("mixedBatch").jsonObject
            var rewrites = 0
            val journal = SessionJournal(File(directory, "journal.log"), 60_000) { file, bytes ->
                rewrites++
                PrivateFileWrites.write(file, bytes)
            }
            val ids = mutableMapOf<String, UUID>()
            for ((name, endedDaysAgo) in listOf("old" to 40.0, "recent" to 2.0)) {
                val ended = now - endedDaysAgo * day
                val record = TranscriptSessionRecord(
                    startedAt = ended - 60, endedAt = ended, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
                    segments = listOf(SavedSegment(UUID.randomUUID(), "Words", null, null, ended - 60, true)),
                )
                assertTrue(store.save(record))
                ids[name] = record.id
            }
            val copy = UUID.randomUUID()
            val recent = ids.getValue("recent")
            val ended = now - batch.getValue("expiredCopyOfRecentDaysAgo").jsonPrimitive.double * day
            val copied = TranscriptSessionRecord(
                id = recent, startedAt = ended - 60, endedAt = ended, engine = TranscriptionEngineKind.WhisperKit, modelVariant = null, inputName = null,
                segments = listOf(SavedSegment(UUID.randomUUID(), "Copy", null, null, ended - 60, true)),
            )
            File(history, "${copy.toString().uppercase()}.json").writeText(copied.toJson())
            val damaged = UUID.randomUUID()
            File(history, "${damaged.toString().uppercase()}.json").also { it.writeText("not a conversation") }.setLastModified(((now - 40 * day) * 1_000).toLong())
            fun header(id: UUID) = "PROBLEM MARKED: engine whisperKit model - lang he microphone - conversation ${id.toString().uppercase()}"
            val lines = listOf(header(ids.getValue("old")), "  line (1): old words", header(damaged), "  line (1): damaged words", header(copy), "  line (1): copy words", header(recent), "  line (1): recent words")
            lines.forEachIndexed { index, text -> journal.append(text, now - 40 * day + index) }
            assertEquals(batch.getValue("deleted").jsonPrimitive.int, store.deleteConversations(now - 30 * day, journal = journal))
            assertEquals(batch.getValue("rewrites").jsonPrimitive.int, rewrites)
            assertEquals(listOf(header(ids.getValue("old")), header(damaged), header(copy), header(recent), "  line (1): recent words"), journal.entries().map { it.text })
        } finally {
            directory.deleteRecursively()
        }
    }
}
