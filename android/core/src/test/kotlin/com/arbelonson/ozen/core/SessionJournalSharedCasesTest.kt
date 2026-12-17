package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlin.math.abs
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

    private fun lineText(item: JsonObject) =
        item.getValue("text").jsonPrimitive.content.repeat(item["repeat"]?.jsonPrimitive?.int ?: 1) + (item["suffix"]?.jsonPrimitive?.content ?: "")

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
                    "restart" in op -> {
                        journal.entries()
                        val onDisk = if (file.exists()) file.readText(Charsets.UTF_8) else ""
                        for (wanted in op["onDisk"]?.jsonArray.orEmpty().map { it.jsonPrimitive.content }) {
                            if (wanted !in onDisk) failures += "${item.getValue("note").jsonPrimitive.content}: $wanted is not in the file before the restart"
                        }
                        for (unwanted in op["absentFromDisk"]?.jsonArray.orEmpty().map { it.jsonPrimitive.content }) {
                            if (unwanted in onDisk) failures += "${item.getValue("note").jsonPrimitive.content}: $unwanted is still in the file before the restart"
                        }
                        journal = SessionJournal(file)
                    }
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
                val wanted = item.getValue("entries").jsonArray.map { it.jsonObject }
                val actual = entries.map { "${it.at} ${it.text}" }
                val expected = wanted.map { "${it.getValue("at").jsonPrimitive.double} ${lineText(it)}" }
                val same = entries.size == wanted.size && entries.zip(wanted).all { (entry, row) -> abs(entry.at - row.getValue("at").jsonPrimitive.double) < 1e-9 && entry.text == lineText(row) }
                if (!same) failures += "$note: table $expected, Kotlin $actual"
            } else {
                val actual = listOf(entries.size, entries.firstOrNull()?.at?.toInt() ?: -1, entries.lastOrNull()?.at?.toInt() ?: -1)
                val expected = listOf("count", "firstAt", "lastAt").map { item.getValue(it).jsonPrimitive.int }
                if (actual != expected) failures += "$note: table $expected, Kotlin $actual"
            }
            item["report"]?.jsonObject?.let { report ->
                val changes = report["changes"]?.jsonArray.orEmpty().map { it.jsonObject }
                val actual = journal.reportLines { time ->
                    (changes.lastOrNull { time >= it.getValue("from").jsonPrimitive.double } ?: report).getValue("offset").jsonPrimitive.int
                }
                val expected = report.getValue("lines").jsonArray.map { it.jsonPrimitive.content }
                if (actual != expected) failures += "$note: table $expected, Kotlin $actual"
            }
        }
        assertTrue(cases.size > 15)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
