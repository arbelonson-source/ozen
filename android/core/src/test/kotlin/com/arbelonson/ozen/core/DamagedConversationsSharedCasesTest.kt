package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class DamagedConversationsSharedCasesTest {
    private val day = 86_400.0
    private val now = 2_000_000_000.0

    @Test
    fun `a search with no matches cannot authorize automatic deletion`() {
        val directory = Files.createTempDirectory("ozen-search").toFile()
        try {
            val store = TranscriptHistoryStore(directory)
            val (matches, dates) = store.historyForDisplay("missing", emptySet())
            assertTrue(matches.isEmpty())
            assertNull(dates)
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun `the full scan counts only damaged files that can be deleted`() {
        val directory = Files.createTempDirectory("ozen-count").toFile()
        try {
            val store = TranscriptHistoryStore(directory)
            val open = UUID.randomUUID()
            for (id in listOf(open, UUID.randomUUID())) {
                val file = File(directory, "$id.json")
                file.writeText("{")
                assertTrue(file.setLastModified(((now - 40 * day) * 1_000).toLong()))
            }
            val (summaries, dates, unreadable) = store.historyForDisplay("", setOf(open))
            assertEquals(2, unreadable)
            val count = HistoryRetention.Month.expiringCount(summaries, now, requireNotNull(dates))
            assertEquals(1, count)
            assertEquals(count, store.deleteConversations(now - 30 * day, setOf(open)))
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun `expired files go whether or not they can be read, as in the shared table`() {
        val text = File(System.getProperty("ozen.fixtures"), "logic/retention-damaged-files.json").readText(Charsets.UTF_8)
        val table = Json.parseToJsonElement(text).jsonObject
        val retentionDays = table.getValue("retentionDays").jsonPrimitive.double
        val cases = table.getValue("cases").jsonArray.map { it.jsonObject }
        val directory = Files.createTempDirectory("ozen-damaged").toFile()
        try {
            val store = TranscriptHistoryStore(directory)
            val files = mutableListOf<File>()
            val protected = mutableSetOf<UUID>()
            val recent = UUID.randomUUID()
            for (case in cases) {
                val id = UUID.randomUUID()
                val ageDays = case.getValue("ageDays").jsonPrimitive.double
                val named = case.getValue("name").jsonPrimitive.content
                val content = case.getValue("content").takeIf { it !is JsonNull }?.jsonPrimitive?.content
                val file = if (content == null) {
                    val date = now - ageDays * day
                    val started = case["startDaysAgo"]?.let { now - it.jsonPrimitive.double * day } ?: (date - 60)
                    val line = case["lineDaysAgo"]?.let { now - it.jsonPrimitive.double * day } ?: (date - 60)
                    val ended = case["endTime"]?.jsonPrimitive?.double ?: date
                    val record = TranscriptSessionRecord(
                        id = if (named == "copied" || named == "recent") recent else id, startedAt = started, endedAt = ended, engine = TranscriptionEngineKind.WhisperKit,
                        modelVariant = null, inputName = null,
                        segments = listOf(SavedSegment(UUID.randomUUID(), "Gone soon", null, null, line, true)),
                    )
                    assertTrue(store.save(record))
                    val saved = File(directory, "${record.id.toString().uppercase()}.json")
                    if (named == "copied") File(directory, "${id.toString().uppercase()}.json").also {
                        Files.move(saved.toPath(), it.toPath())
                    } else saved
                } else {
                    File(directory, if (named == "uuid") "${id.toString().uppercase()}.json" else "damaged-$id.json").also { it.writeText(content) }
                }
                file.setLastModified((now * 1_000 - ageDays * day * 1_000).toLong())
                files += file
                if (case.getValue("protected").jsonPrimitive.boolean) protected += id
            }
            val failures = mutableListOf<String>()
            val (summaries, scanned) = store.historyForDisplay("", protected)
            val dates = requireNotNull(scanned)
            val count = HistoryRetention.Month.expiringCount(summaries, now, dates)
            if (count != cases.count { it.getValue("gone").jsonPrimitive.boolean }) failures += "warning count: $count"
            val damagedOnly = HistoryRetention.Month.expiringCount(emptyList(), now, dates)
            if (damagedOnly != cases.count { it.getValue("content") !is JsonNull && it.getValue("gone").jsonPrimitive.boolean }) {
                failures += "warning with only damaged files: $damagedOnly"
            }
            store.deleteConversations(now - retentionDays * day, protected)
            for ((case, file) in cases.zip(files)) {
                val gone = case.getValue("gone").jsonPrimitive.boolean
                if (file.exists() == gone) failures += "${case.getValue("note").jsonPrimitive.content}: expected ${if (gone) "gone" else "kept"}"
            }
            assertEquals(emptyList(), failures, failures.joinToString("\n"))
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun `a delete the phone refuses is logged by file name, never by what the conversation said`() {
        val directory = Files.createTempDirectory("ozen-damaged-log").toFile()
        try {
            val store = TranscriptHistoryStore(directory)
            val file = File(directory, "${UUID.randomUUID().toString().uppercase()}.json")
            file.writeText("secret words said in the kitchen, cut off mid")
            file.setLastModified(((now - 40 * day) * 1_000).toLong())
            val logged = mutableListOf<String>()
            Files.setPosixFilePermissions(directory.toPath(), PosixFilePermissions.fromString("r-xr-xr-x"))
            val deleted = try {
                store.deleteConversations(now - 30 * day, log = logged::add)
            } finally {
                Files.setPosixFilePermissions(directory.toPath(), PosixFilePermissions.fromString("rwx------"))
            }
            assertEquals(0, deleted)
            assertTrue(file.exists())
            assertEquals(1, logged.size, logged.toString())
            assertTrue(logged.single().startsWith("delete failed"), logged.single())
            assertTrue("secret" !in logged.single() && "kitchen" !in logged.single(), logged.single())
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun `the writer tells its log of a delete the phone refuses when it deletes what has expired`() {
        val directory = Files.createTempDirectory("ozen-damaged-writer").toFile()
        try {
            val logged = mutableListOf<String>()
            val writer = TranscriptHistoryWriter(TranscriptHistoryStore(directory), log = logged::add)
            val file = File(directory, "${UUID.randomUUID().toString().uppercase()}.json")
            file.writeText("secret words said in the kitchen, cut off mid")
            file.setLastModified(((now - 40 * day) * 1_000).toLong())
            Files.setPosixFilePermissions(directory.toPath(), PosixFilePermissions.fromString("r-xr-xr-x"))
            val deleted = try {
                writer.deleteExpiredNow(HistoryRetention.Month, now, emptySet())
            } finally {
                Files.setPosixFilePermissions(directory.toPath(), PosixFilePermissions.fromString("rwx------"))
            }
            assertEquals(0, deleted)
            assertEquals(1, logged.size, logged.toString())
            assertTrue("secret" !in logged.single(), logged.single())
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun `a deleted damaged file takes the marked caption lines of its conversation from the journal, and a kept file keeps them`() {
        val root = Files.createTempDirectory("ozen-damaged-journal").toFile()
        try {
            val directory = File(root, "history").also { it.mkdirs() }
            val store = TranscriptHistoryStore(directory)
            val journal = SessionJournal(File(root, "journal.log"))
            val damaged = UUID.randomUUID()
            val newer = UUID.randomUUID()
            fun write(text: String, id: UUID) {
                File(directory, "${id.toString().uppercase()}.json").also { it.writeText(text) }.setLastModified(((now - 40 * day) * 1_000).toLong())
            }
            write("not a conversation", damaged)
            write("{\"version\": 99}", newer)
            fun header(id: UUID) = "PROBLEM MARKED: engine whisperKit model - lang he microphone - conversation ${id.toString().uppercase()}"
            val lines = listOf(
                "listening", header(damaged), "  line (1): the damaged one's words",
                header(newer), "  line (1): the newer one's words", "stopped",
            )
            lines.forEachIndexed { index, text -> journal.append(text, now - 40 * day + index) }
            store.deleteConversations(now - 30 * day, journal = journal)
            assertEquals(listOf("listening", header(damaged), header(newer), "  line (1): the newer one's words", "stopped"), journal.entries().map { it.text })
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun `a file kept because this build cannot tell what it is gets one log line with its name only`() {
        val directory = Files.createTempDirectory("ozen-damaged-kept").toFile()
        try {
            val store = TranscriptHistoryStore(directory)
            val file = File(directory, "${UUID.randomUUID().toString().uppercase()}.json")
            file.writeText("{\"version\": 99, \"title\": \"secret dinner\"}")
            file.setLastModified(((now - 40 * day) * 1_000).toLong())
            val logged = mutableListOf<String>()
            assertEquals(0, store.deleteConversations(now - 30 * day, log = logged::add))
            assertTrue(file.exists())
            assertEquals(1, logged.size, logged.toString())
            assertTrue(file.name in logged.single(), logged.single())
            assertTrue("secret" !in logged.single() && "dinner" !in logged.single(), logged.single())
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun `a delete the phone refuses names the file in the log, as on the iPhone`() {
        val directory = Files.createTempDirectory("ozen-damaged-name").toFile()
        try {
            val store = TranscriptHistoryStore(directory)
            val id = UUID.randomUUID()
            val record = TranscriptSessionRecord(
                id = id, startedAt = now - 40 * day - 60, endedAt = now - 40 * day, engine = TranscriptionEngineKind.WhisperKit,
                modelVariant = null, inputName = null,
                segments = listOf(SavedSegment(UUID.randomUUID(), "Gone soon", null, null, now - 40 * day - 60, true)),
            )
            assertTrue(store.save(record))
            val logged = mutableListOf<String>()
            Files.setPosixFilePermissions(directory.toPath(), PosixFilePermissions.fromString("r-xr-xr-x"))
            try {
                store.deleteConversations(now - 30 * day, log = logged::add)
            } finally {
                Files.setPosixFilePermissions(directory.toPath(), PosixFilePermissions.fromString("rwx------"))
            }
            assertEquals(listOf("delete failed: ${id.toString().uppercase()}.json"), logged)
        } finally {
            directory.deleteRecursively()
        }
    }
}
