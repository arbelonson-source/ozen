package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlin.io.path.createTempDirectory
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ExportAllSkipsSharedCasesTest {
    @Test
    fun `only damaged conversation files count in an otherwise empty folder`() {
        val text = File(System.getProperty("ozen.fixtures"), "logic/export-all-skips.json").readText()
        for (item in Json.parseToJsonElement(text).jsonObject.getValue("folders").jsonArray) {
            val folder = createTempDirectory().toFile()
            try {
                val names = item.jsonObject.getValue("names").jsonArray
                for (name in names) File(folder, name.jsonPrimitive.content).writeText("{}")
                val store = TranscriptHistoryStore(folder)
                val listed = store.listForExport()
                val expected = item.jsonObject.getValue("skipped").jsonPrimitive.int
                assertEquals(List<TranscriptSessionSummary?>(expected) { null }, listed, names.toString())
                store.deleteAll()
                for (name in names) assertTrue(!File(folder, name.jsonPrimitive.content).exists())
            } finally {
                folder.deleteRecursively()
            }
        }
    }

    @Test
    fun `the export counts a damaged conversation even when History cannot list it`() {
        val folder = createTempDirectory().toFile()
        try {
            File(folder, "${UUID.randomUUID()}.json").writeText("{}")
            val store = TranscriptHistoryStore(folder)
            assertTrue(store.listSummaries().isEmpty())
            val records = store.listForExport().asSequence().map { it?.let { summary -> store.load(summary.id) } }
            val out = StringBuilder()
            assertEquals(ExportAllOutcome(false, 1), TranscriptHistoryStore.exportAllCounting(records, { 0 }, false, false, out))
            assertTrue(out.isEmpty())
        } finally {
            folder.deleteRecursively()
        }
    }

    @Test
    fun `every set of conversations with some unreadable is written and counted as in the shared table`() {
        val text = File(System.getProperty("ozen.fixtures"), "logic/export-all-skips.json").readText(Charsets.UTF_8)
        val cases = Json.parseToJsonElement(text).jsonObject.getValue("cases").jsonArray
        assertTrue(cases.size >= 6)
        val failures = mutableListOf<String>()
        for (element in cases) {
            val item = element.jsonObject
            val note = item.getValue("note").jsonPrimitive.content
            val entries = item.getValue("conversations").jsonArray.map { it.jsonObject }
            val made = entries.map { entry ->
                val started = entry.getValue("startedAt").jsonPrimitive.double
                TranscriptSessionRecord(
                    id = UUID.randomUUID(),
                    startedAt = started,
                    endedAt = null,
                    engine = TranscriptionEngineKind.WhisperKit,
                    modelVariant = "small",
                    inputName = null,
                    segments = listOf(SavedSegment(UUID.randomUUID(), entry.getValue("text").jsonPrimitive.content, null, null, started, true)),
                ) to entry.getValue("readable").jsonPrimitive.boolean
            }
            val out = StringBuilder()
            val oldestFirst = made.sortedBy { it.first.startedAt }.asSequence().map { (record, readable) -> if (readable) record else null }
            val outcome = TranscriptHistoryStore.exportAllCounting(oldestFirst, { 0 }, false, false, out)
            val expected = item.getValue("expected").jsonObject
            val written = out.toString()
            if (outcome.wroteAny != expected.getValue("wroteAny").jsonPrimitive.boolean) failures += "$note: wroteAny was ${outcome.wroteAny}"
            if (outcome.skipped != expected.getValue("skipped").jsonPrimitive.int) failures += "$note: skipped was ${outcome.skipped}"
            var from = 0
            for (readText in expected.getValue("readTexts").jsonArray.map { it.jsonPrimitive.content }) {
                val found = written.indexOf(readText, from)
                if (found < 0) failures += "$note: $readText missing or out of order" else from = found + readText.length
            }
            for ((record, readable) in made) {
                if (!readable && written.contains(record.segments[0].text)) failures += "$note: unreadable ${record.segments[0].text} was written"
            }
            val notice = expected["notice"]?.takeIf { it.toString() != "null" }?.jsonObject
            if (notice != null) {
                if (TranscriptHistoryStore.exportAllSkippedNotice(outcome.skipped, UILanguage.Hebrew) != notice.getValue("hebrew").jsonPrimitive.content) failures += "$note: Hebrew notice"
                if (TranscriptHistoryStore.exportAllSkippedNotice(outcome.skipped, UILanguage.English) != notice.getValue("english").jsonPrimitive.content) failures += "$note: English notice"
                val line = TranscriptHistoryStore.exportAllSkippedNotice(outcome.skipped)
                if (line == null || !written.endsWith("\n\n──────────\n\n$line")) failures += "$note: the file does not end with the notice"
            } else {
                if (written.contains(TranscriptHistoryStore.exportAllSkippedNotice(maxOf(outcome.skipped, 1))!!)) failures += "$note: a notice was written"
                if (!outcome.wroteAny && written.isNotEmpty()) failures += "$note: wrote with nothing readable"
            }
        }
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }

    @Test
    fun `no skip means no line and a count gives the line`() {
        assertNull(TranscriptHistoryStore.exportAllSkippedNotice(0))
        assertEquals("5 conversations could not be read", TranscriptHistoryStore.exportAllSkippedNotice(5, UILanguage.English))
    }
}
