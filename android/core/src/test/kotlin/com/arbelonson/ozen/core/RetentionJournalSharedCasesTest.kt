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
                val journal = SessionJournal(File(directory, "journal.log"))
                val protected = mutableSetOf<UUID>()
                for (item in case.getValue("conversations").jsonArray.map { it.jsonObject }) {
                    val started = now - item.getValue("startedDaysAgo").jsonPrimitive.double * day
                    val ended = item.getValue("endedDaysAgo").let { if (it is JsonNull) null else now - it.jsonPrimitive.double * day }
                    val record = TranscriptSessionRecord(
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
                store.deleteConversations(now - retentionDays * day, protected, journal)
                val actual = journal.entries().map { it.text }
                val expected = case.getValue("left").jsonArray.map { it.jsonPrimitive.content }
                if (actual != expected) failures += "${case.getValue("note").jsonPrimitive.content}: table $expected, Kotlin $actual"
            } finally {
                directory.deleteRecursively()
            }
        }
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
