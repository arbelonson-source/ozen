package com.arbelonson.ozen.core

import java.io.File
import java.util.Locale
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class SessionJournalSharedCasesTest {
    private val temporary = TemporaryFolders()

    @AfterTest
    fun deleteTemporaryFolders() {
        temporary.deleteAll()
    }

    private fun text(item: JsonObject) =
        item.getValue("text").jsonPrimitive.content.repeat(item["repeat"]?.jsonPrimitive?.int ?: 1) + (item["suffix"]?.jsonPrimitive?.content ?: "")

    private fun hundredths(time: Double) = String.format(Locale.ROOT, "%.2f", time)

    @Test
    fun `the journal keeps, clips, restores and trims lines the same on this platform`() {
        val text = File(System.getProperty("ozen.fixtures"), "logic/session-journal.json").readText(Charsets.UTF_8)
        val cases = Json.parseToJsonElement(text).jsonObject.getValue("cases").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (item in cases) {
            val file = File(temporary.make("ozen-journal-shared-"), "journal.log")
            var journal = SessionJournal(file)
            for (op in item.getValue("ops").jsonArray.map { it.jsonObject }) {
                when {
                    "append" in op -> journal.append(op.getValue("append").jsonPrimitive.content.repeat(op["repeat"]?.jsonPrimitive?.int ?: 1), op.getValue("at").jsonPrimitive.double)
                    "restart" in op -> journal = SessionJournal(file)
                    "raw" in op -> file.writeBytes(op.getValue("raw").jsonPrimitive.content.toByteArray(Charsets.UTF_8))
                    "removeContaining" in op -> {
                        val word = op.getValue("removeContaining").jsonPrimitive.content
                        journal.removeEntries { it.contains(word) }
                    }
                    "removeConversation" in op -> {
                        val conversation = op.getValue("removeConversation").jsonObject
                        val summary = TranscriptSessionSummary(
                            id = UUID.fromString("00000000-0000-0000-0000-%012d".format(conversation.getValue("id").jsonPrimitive.int)),
                            startedAt = conversation.getValue("startedAt").jsonPrimitive.double,
                            endedAt = conversation["endedAt"]?.jsonPrimitive?.doubleOrNull,
                            segmentCount = 1,
                            preview = "",
                            engine = TranscriptionEngineKind.WhisperKit,
                        )
                        journal.removeCaptionLines(summary, conversation.getValue("running").jsonPrimitive.boolean, conversation["next"]?.jsonPrimitive?.doubleOrNull)
                    }
                    "bulk" in op -> {
                        val bulk = op.getValue("bulk").jsonObject
                        for (number in 1..bulk.getValue("count").jsonPrimitive.int) {
                            journal.append("x".repeat(bulk.getValue("length").jsonPrimitive.int), number.toDouble())
                        }
                    }
                }
            }
            val entries = journal.entries()
            val note = item.getValue("note").jsonPrimitive.content
            if ("entries" in item) {
                val actual = entries.map { "${hundredths(it.at)} ${it.text}" }
                val expected = item.getValue("entries").jsonArray.map { it.jsonObject }.map { "${hundredths(it.getValue("at").jsonPrimitive.double)} ${text(it)}" }
                if (actual != expected) failures += "$note: table $expected, Kotlin $actual"
            } else {
                val actual = listOf(entries.size, entries.firstOrNull()?.at?.toInt() ?: -1, entries.lastOrNull()?.at?.toInt() ?: -1)
                val expected = listOf("count", "firstAt", "lastAt").map { item.getValue(it).jsonPrimitive.int }
                if (actual != expected) failures += "$note: table $expected, Kotlin $actual"
            }
            item["report"]?.jsonObject?.let { report ->
                val actual = journal.reportLines(report.getValue("offset").jsonPrimitive.int)
                val expected = report.getValue("lines").jsonArray.map { it.jsonPrimitive.content }
                if (actual != expected) failures += "$note: table $expected, Kotlin $actual"
            }
        }
        assertTrue(cases.size > 15)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
