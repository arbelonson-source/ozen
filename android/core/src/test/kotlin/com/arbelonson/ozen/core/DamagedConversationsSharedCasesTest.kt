package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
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

class DamagedConversationsSharedCasesTest {
    private val day = 86_400.0
    private val now = 2_000_000_000.0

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
            for (case in cases) {
                val id = UUID.randomUUID()
                val ageDays = case.getValue("ageDays").jsonPrimitive.double
                val named = case.getValue("name").jsonPrimitive.content
                val content = case.getValue("content").takeIf { it !is JsonNull }?.jsonPrimitive?.content
                val file = if (content == null) {
                    val ended = now - ageDays * day
                    val record = TranscriptSessionRecord(
                        id = id, startedAt = ended - 60, endedAt = ended, engine = TranscriptionEngineKind.WhisperKit,
                        modelVariant = null, inputName = null,
                        segments = listOf(SavedSegment(UUID.randomUUID(), "Gone soon", null, null, ended - 60, true)),
                    )
                    assertTrue(store.save(record))
                    File(directory, "${id.toString().uppercase()}.json")
                } else {
                    File(directory, if (named == "uuid") "${id.toString().uppercase()}.json" else "damaged-$id.json").also { it.writeText(content) }
                }
                file.setLastModified((now * 1_000 - ageDays * day * 1_000).toLong())
                files += file
                if (case.getValue("protected").jsonPrimitive.boolean) protected += id
            }
            val failures = mutableListOf<String>()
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
}
