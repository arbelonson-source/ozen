package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

class TranscriptAutosaveLinesTest {
    private val scorer = CaptionConfidence.Scorer(TranscriptionEngineKind.WhisperKit, "ivrit-large-v3-turbo-8bit")

    private fun line(index: Int, text: String = "line $index with a few words, \"quoted\" and \\ slashed", committed: Boolean = true) =
        SavedSegment(UUID.nameUUIDFromBytes("line$index".toByteArray()), text, if (index % 3 == 0) null else "Speaker ${index % 3}", if (index % 3 == 0) null else index % 3, 1_000.5 + index, committed, index % 7 == 0, if (index % 2 == 0) 0.8f else null, if (index % 5 == 0) scorer else null)

    private fun record(id: UUID, lines: List<SavedSegment>, title: String? = null, ended: Boolean = false) =
        TranscriptSessionRecord(id = id, startedAt = 1_000.0, endedAt = if (ended) 9_000.25 else null, engine = TranscriptionEngineKind.WhisperKit, modelVariant = "small", inputName = "mic", segments = lines, title = title, languageCode = "he", utcOffsetSeconds = 7_200, timeZoneId = "Asia/Jerusalem")

    private fun withDirectory(body: (File) -> Unit) {
        val dir = File(System.getProperty("java.io.tmpdir"), "ozen-autosave-lines-${UUID.randomUUID()}")
        try { body(dir) } finally {
            if (dir.exists()) Files.setPosixFilePermissions(dir.toPath(), PosixFilePermissions.fromString("rwx------"))
            dir.deleteRecursively()
        }
    }

    private fun fileOf(dir: File, id: UUID) = File(dir, "${id.toString().uppercase()}.json")

    private fun assertWrittenWhole(store: TranscriptHistoryStore, dir: File, record: TranscriptSessionRecord) {
        val expected = store.keepingSavedDetails(record).toJson().toByteArray(Charsets.UTF_8)
        assertContentEquals(expected, fileOf(dir, record.id).readBytes(), "the file must be exactly what encoding the whole conversation writes")
        assertEquals(store.keepingSavedDetails(record), store.load(record.id))
    }

    @Test
    fun `a long conversation's later autosaves encode only their new and changed lines`() = withDirectory { dir ->
        val store = TranscriptHistoryStore(dir)
        val writer = TranscriptHistoryWriter(store, SerialQueue("test.autosave-lines"))
        val id = UUID.randomUUID()
        val lines = (0 until 1_000).map { line(it) }.toMutableList()
        writer.saveInBackground(record(id, lines + line(1_000, "still being", committed = false)))
        writer.waitUntilIdle()
        val first = store.linesEncoded.get()
        var latest = record(id, lines)
        for (step in 1..30) {
            lines += line(999 + step)
            latest = record(id, lines + line(1_000 + step, "still being said $step", committed = false))
            writer.saveInBackground(latest)
        }
        writer.waitUntilIdle()
        val later = store.linesEncoded.get() - first
        assertTrue(later <= 30 * 2, "30 autosaves that each add a line and change the unfinished one encoded $later lines")
        assertWrittenWhole(store, dir, latest)
    }

    @Test
    fun `every kind of change to a saved line is written`() = withDirectory { dir ->
        val store = TranscriptHistoryStore(dir)
        val id = UUID.randomUUID()
        val base = (0 until 12).map { line(it) }
        val changes: List<(SavedSegment) -> SavedSegment> = listOf(
            { it.copy(text = it.text + " fixed") },
            { it.copy(speakerName = "Dana") },
            { it.copy(speakerName = null) },
            { it.copy(speakerClusterID = 9) },
            { it.copy(startTimestamp = it.startTimestamp + 0.001) },
            { it.copy(isCommitted = !it.isCommitted) },
            { it.copy(isStarred = !it.isStarred) },
            { it.copy(confidence = 0.25f) },
            { it.copy(confidence = null) },
            { it.copy(scoredBy = CaptionConfidence.Scorer(TranscriptionEngineKind.Cloud)) },
            { it.copy(scoredBy = null) },
        )
        store.save(record(id, base))
        for ((index, change) in changes.withIndex()) {
            val changed = base.toMutableList().also { it[5] = change(it[5]) }
            store.save(record(id, changed))
            assertWrittenWhole(store, dir, record(id, changed))
            store.save(record(id, base))
            assertWrittenWhole(store, dir, record(id, base))
            assertEquals(base, store.load(id)?.segments, "change $index taken back")
        }
    }

    @Test
    fun `a time or confidence that differs only in its sign is written as it is`() = withDirectory { dir ->
        val store = TranscriptHistoryStore(dir)
        val id = UUID.randomUUID()
        val plain = SavedSegment(UUID.randomUUID(), "zero", null, null, 0.5, true, confidence = 0.0f)
        store.save(record(id, listOf(plain)))
        val negative = plain.copy(confidence = -0.0f)
        store.save(record(id, listOf(negative)))
        assertWrittenWhole(store, dir, record(id, listOf(negative)))
        val atZero = SavedSegment(plain.id, "zero", null, null, 0.0, true)
        store.save(record(id, listOf(atZero)))
        val belowZero = SavedSegment(plain.id, "zero", null, null, -0.0, true)
        store.save(record(id, listOf(belowZero)))
        assertWrittenWhole(store, dir, record(id, listOf(belowZero)))
    }

    @Test
    fun `the file is the whole encoding whatever the conversation's details hold`() = withDirectory { dir ->
        val store = TranscriptHistoryStore(dir)
        val id = UUID.randomUUID()
        val lines = (0 until 5).map { line(it) }
        val tricky = listOf("\"segments\":[]", "a\\\"segments\\\":[]", "}],\"segments\":[", "שיחה ‫עם‬ רופא")
        for (title in tricky) {
            store.save(record(id, lines, title = title))
            assertWrittenWhole(store, dir, record(id, lines, title = title))
        }
        val bare = TranscriptSessionRecord(id = UUID.randomUUID(), startedAt = 5.0, engine = TranscriptionEngineKind.Cloud, modelVariant = null, inputName = null, segments = lines)
        store.save(bare)
        assertWrittenWhole(store, dir, bare)
        val done = record(id, lines + line(5), title = "Done", ended = true).copy(cutShort = true, fromRecording = true)
        store.save(done)
        assertWrittenWhole(store, dir, done)
    }

    @Test
    fun `two conversations saved in turn are each written whole`() = withDirectory { dir ->
        val store = TranscriptHistoryStore(dir)
        val first = UUID.randomUUID()
        val second = UUID.randomUUID()
        val shared = (0 until 20).map { line(it) }
        for (step in 0 until 4) {
            val a = record(first, shared.take(10 + step))
            val b = record(second, shared.take(12 + step).map { it.copy(text = it.text + " second") })
            store.save(a)
            store.save(b)
            assertWrittenWhole(store, dir, a)
            assertWrittenWhole(store, dir, b)
        }
    }

    @Test
    fun `an autosave the disk refused leaves the last file, and the next one writes the whole conversation`() = withDirectory { dir ->
        val store = TranscriptHistoryStore(dir)
        val id = UUID.randomUUID()
        val lines = (0 until 50).map { line(it) }.toMutableList()
        store.save(record(id, lines), throttleCaches = true)
        val before = fileOf(dir, id).readBytes()
        lines[3] = lines[3].copy(text = "named later")
        lines += line(50)
        Files.setPosixFilePermissions(dir.toPath(), PosixFilePermissions.fromString("r-x------"))
        assertFailsWith<Exception> { store.save(record(id, lines), throttleCaches = true) }
        assertContentEquals(before, fileOf(dir, id).readBytes())
        Files.setPosixFilePermissions(dir.toPath(), PosixFilePermissions.fromString("rwx------"))
        lines += line(51)
        store.save(record(id, lines), throttleCaches = true)
        assertWrittenWhole(store, dir, record(id, lines))
        assertEquals("named later", assertNotNull(TranscriptHistoryStore(dir).load(id)).segments[3].text)
    }

    @Test
    fun `deleting a conversation, or all of them, lets go of its encoded lines`() = withDirectory { dir ->
        val store = TranscriptHistoryStore(dir)
        val kept = record(UUID.randomUUID(), (0 until 5).map { line(it) })
        for (forget in listOf({ store.delete(kept.id) }, { store.deleteAll() })) {
            store.save(kept)
            forget()
            val before = store.linesEncoded.get()
            store.save(kept)
            assertEquals(5, store.linesEncoded.get() - before, "the deleted words were still held to be written from")
        }
    }

    @Test
    fun `deleting another conversation keeps the lines of the one being saved`() = withDirectory { dir ->
        val store = TranscriptHistoryStore(dir)
        val live = record(UUID.randomUUID(), (0 until 5).map { line(it) })
        store.save(live)
        store.delete(UUID.randomUUID())
        val before = store.linesEncoded.get()
        store.save(live)
        assertEquals(before, store.linesEncoded.get())
    }
}
