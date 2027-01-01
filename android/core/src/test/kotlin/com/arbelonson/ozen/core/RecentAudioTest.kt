package com.arbelonson.ozen.core

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.Path
import java.time.Instant
import java.util.UUID
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class RecentAudioTest {
    private val temporary = TemporaryFolders()

    @AfterTest
    fun deleteTemporaryFolders() {
        temporary.deleteAll()
    }

    private fun floats(vararg values: Float) = floatArrayOf(*values)

    private fun newClipDirectory(): File = File(temporary.make("ozen-problem-audio-"), "clips")

    private fun at(seconds: Double): Instant = Instant.ofEpochMilli((seconds * 1000).toLong())

    @Test
    fun `the tail since a position counts every sample ever appended and is cut to what is still kept`() {
        val recent = RecentAudio(seconds = 1.0, sampleRate = 4.0)
        recent.append(floats(1f, 2f, 3f))
        assertEquals(3L, recent.totalAppended)
        assertContentEquals(floats(2f, 3f), recent.tail(since = 1, maxSamples = 10))
        assertContentEquals(floats(3f), recent.tail(since = 1, maxSamples = 1))
        recent.append(floats(4f, 5f, 6f))
        assertEquals(6L, recent.totalAppended)
        assertContentEquals(floats(3f, 4f, 5f, 6f), recent.tail(since = 0, maxSamples = 10))
        assertContentEquals(floats(6f), recent.tail(since = 5, maxSamples = 10))
        assertTrue(recent.tail(since = 6, maxSamples = 10).isEmpty())
        assertTrue(recent.tail(since = 9, maxSamples = 10).isEmpty())
        recent.clear()
        assertEquals(6L, recent.totalAppended)
        assertTrue(recent.tail(since = 0, maxSamples = 10).isEmpty())
    }

    @Test
    fun `keeps only the newest samples, oldest first, and a broken sample as silence`() {
        val recent = RecentAudio(seconds = 1.0, sampleRate = 4.0)
        recent.append(floats(1f, 2f))
        assertContentEquals(floats(1f, 2f), recent.samples())
        recent.append(floats(3f, 4f, 5f))
        assertContentEquals(floats(2f, 3f, 4f, 5f), recent.samples())
        recent.append(floats(6f, Float.NaN, 8f, 9f, 10f, 11f))
        assertContentEquals(floats(8f, 9f, 10f, 11f), recent.samples())
        recent.append(floats(12f, Float.POSITIVE_INFINITY))
        assertContentEquals(floats(10f, 11f, 12f, 0f), recent.samples())
        recent.clear()
        assertTrue(recent.samples().isEmpty())
    }

    @Test
    fun `appending exactly one capacity's worth in a single call replaces every sample, in order, from wherever the ring currently sits`() {
        val recent = RecentAudio(seconds = 1.0, sampleRate = 4.0)
        recent.append(floats(1f, 2f, 3f))
        recent.append(floats(10f, 20f, 30f, 40f))
        assertContentEquals(floats(10f, 20f, 30f, 40f), recent.samples())
    }

    @Test
    fun `a single chunk bigger than capacity is truncated to its newest samples, without upsetting count`() {
        val recent = RecentAudio(seconds = 1.0, sampleRate = 100.0)
        recent.append(FloatArray(150) { (it + 1).toFloat() })
        assertEquals(100, recent.count)
        assertContentEquals(FloatArray(100) { (it + 51).toFloat() }, recent.samples())
    }

    @Test
    fun `a saved clip is a WAV file, only the newest few are kept, nothing is saved from silence never heard`() {
        val store = ProblemAudioStore(newClipDirectory(), keep = 2)
        assertNull(store.save(floatArrayOf(), 16_000, Instant.now()))
        val saved = (0 until 3).map { second ->
            assertNotNull(store.save(floats(0.1f, -0.1f), 16_000, at(1_790_000_000.0 + second)))
        }
        val clips = store.clips()
        assertEquals(listOf(saved[2].name, saved[1].name), clips.map { it.name })
        val data = clips.first().readBytes()
        assertEquals("RIFF", String(data, 0, 4, Charsets.UTF_8))
        assertEquals(44 + 4, data.size)
        store.remove(clips.first())
        assertEquals(1, store.clips().size)
    }

    @Test
    fun `the clip just saved stays even when the clock went back since the last one`() {
        val store = ProblemAudioStore(newClipDirectory(), keep = 2)
        val start = 1_792_879_800.0
        store.save(floats(0.1f), 16_000, at(start))
        store.save(floats(0.1f), 16_000, at(start + 300))
        val afterClockChange = assertNotNull(store.save(floats(0.1f), 16_000, at(start - 2_400)))
        assertTrue(afterClockChange.exists())
        assertEquals(2, store.clips().size)
    }

    @Test
    fun `deleting everything removes every clip`() {
        val store = ProblemAudioStore(newClipDirectory(), keep = 5)
        for (second in 0 until 3) {
            assertNotNull(store.save(floats(0.1f), 16_000, at(1_790_000_000.0 + second)))
        }
        store.deleteAll()
        assertTrue(store.clips().isEmpty())
    }

    @Test
    fun aBlockedClipReportsFailureAfterDeletingTheOtherClipsAndTemporaryFiles() {
        checkBlockedDeletion("problem-9999-12-31-235959.wav")
    }

    @Test
    fun aBlockedTemporaryFileReportsFailureAfterDeletingTheOtherClipsAndTemporaryFiles() {
        checkBlockedDeletion("private-blocked.tmp")
    }

    private fun checkBlockedDeletion(blockedName: String) {
        val store = ProblemAudioStore(newClipDirectory())
        val now = 1_790_000_000.0
        repeat(3) { second ->
            assertNotNull(store.save(floats(0.1f), 16_000, at(now + second)))
        }
        val blocked = File(store.directory, blockedName)
        assertTrue(blocked.mkdir())
        File(blocked, "child").writeText("keep")
        val leftover = Files.createTempFile(store.directory.toPath(), "private-", ".tmp").toFile()
        leftover.writeBytes(WAVFile.pcm16(floats(0.2f), 16_000))
        val pending = store.pendingSave(floats(0.3f), 16_000, at(now + 3))

        val failure = assertFailsWith<IOException> { store.deleteAll() }
        val detail = failure.message ?: failure.toString()
        assertFalse(store.directory.absolutePath in detail)
        assertFalse(blockedName in detail)
        assertNull(pending())
        assertEquals(listOf(blockedName), store.directory.list()?.toList())
        assertTrue(store.hasPendingDeletion())
        assertTrue(store.clips().isEmpty())
        assertTrue(File(blocked, "child").delete())
        assertFailsWith<IOException> { store.deleteAll() }
        assertTrue(blocked.delete())
        blocked.writeText("unblocked")
        store.deleteAll()
        assertFalse(store.hasPendingDeletion())
    }

    @Test
    fun missingAndUnlistableClipFoldersAreDifferent() {
        val directory = newClipDirectory()
        val store = ProblemAudioStore(directory)
        assertFalse(store.hasPendingDeletion())
        store.deleteAll()
        directory.writeText("not a directory")
        assertTrue(store.hasPendingDeletion())
        val failure = assertFailsWith<IOException> { store.deleteAll() }
        assertFalse(directory.path in failure.toString())
        assertEquals("not a directory", directory.readText())
    }

    @Test
    fun anEmptyMarkReturnsWithoutWaitingForAnotherClipToFinishWriting() {
        val store = ProblemAudioStore(newClipDirectory())
        val empty = FutureTask<File?> { store.pendingSave(floats(), 16_000, at(0.0))() }
        val worker = Thread(empty)
        try {
            synchronized(store) {
                worker.start()
                assertNull(empty.get(5, TimeUnit.SECONDS))
            }
        } finally {
            worker.join(5_000)
        }
        assertTrue(store.clips().isEmpty())
    }

    @Test
    fun `a mark waiting for disk cannot put sound back after delete all`() {
        val store = ProblemAudioStore(newClipDirectory())
        val now = at(1_790_000_000.0)
        val pending = store.pendingSave(floats(0.4f), 16_000, now)
        val delayed = store.pendingSave(floats(0.2f), 16_000, now)

        store.deleteAll()
        assertNull(pending())
        assertTrue(store.clips().isEmpty())

        // A fresh mark can use the same filename within the same second.
        val fresh = assertNotNull(store.pendingSave(floats(0.8f), 16_000, now)())
        val saved = fresh.readBytes()
        assertNull(delayed())
        assertContentEquals(saved, fresh.readBytes())
    }

    @Test
    fun `deleting everything also removes a clip a save cut short left behind`() {
        val store = ProblemAudioStore(newClipDirectory(), keep = 5)
        assertNotNull(store.save(floats(0.1f), 16_000, at(1_790_000_000.0)))
        val leftover = Files.createTempFile(store.directory.toPath(), "private-", ".tmp").toFile()
        leftover.writeBytes(WAVFile.pcm16(floats(0.1f, 0.2f), 16_000))

        store.deleteAll()
        assertTrue(store.directory.list().isNullOrEmpty(), "left behind: ${store.directory.list()?.toList()}")
    }

    @Test
    fun `a clip past the keep-for time that the phone can't remove shows as a failed deletion until it goes`() {
        val store = ProblemAudioStore(newClipDirectory())
        val history = TranscriptHistoryStore(newClipDirectory())
        val writer = TranscriptHistoryWriter(history)
        val now = 1_790_000_000.0
        assertNotNull(store.save(floats(0.1f), 16_000, at(now - 40 * 86_400)))
        val recent = assertNotNull(store.save(floats(0.1f), 16_000, at(now), UUID.randomUUID()))
        try {
            assertTrue(store.directory.setWritable(false))
            writer.deleteExpiredNow(HistoryRetention.Month, now, emptySet(), clips = store)
            assertEquals(2, store.clips().size)
            assertTrue(history.expiryFailed)
        } finally {
            store.directory.setWritable(true)
        }
        writer.deleteExpiredNow(HistoryRetention.Month, now, emptySet(), clips = store)
        assertEquals(listOf(recent.name), store.clips().map { it.name })
        assertFalse(history.expiryFailed)
    }

    @Test
    fun `the newest few are kept and listed newest first across conversations and older loose clips, each named by its time alone`() {
        val store = ProblemAudioStore(newClipDirectory(), keep = 3)
        val first = UUID.randomUUID()
        val second = UUID.randomUUID()
        val clips = listOf(null, first, null, second, first).mapIndexed { index, owner ->
            assertNotNull(store.save(floats(0.1f), 16_000, at(1_790_000_000.0 + index), owner))
        }
        assertEquals(clips.takeLast(3).reversed(), store.clips())
        assertTrue(clips.all { Regex("problem-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}\\.wav").matches(it.name) })
        store.remove(clips[3])
        assertEquals(listOf(clips[4], clips[2]), store.clips())
        assertFalse(clips[3].parentFile.exists())
        assertEquals(1, store.deleteClips(olderThan = 1_790_000_003.0))
        assertEquals(listOf(clips[4]), store.clips())
    }

    @Test
    fun `only folders of deleted conversations are swept, and a link in one is never followed`() {
        val directory = newClipDirectory()
        val store = ProblemAudioStore(directory)
        val outside = File(directory.parentFile, "outside")
        val trash = File(directory, "deleted-${UUID.randomUUID()}")
        val other = File(directory, "deleted-things")
        for (folder in listOf(outside, trash, other)) {
            assertTrue(folder.mkdirs())
            File(folder, "file").writeText("kept")
        }
        Files.createSymbolicLink(File(trash, "link").toPath(), outside.toPath())
        Files.createSymbolicLink(File(directory, "deleted-${UUID.randomUUID()}").toPath(), outside.toPath())
        val linked = UUID.randomUUID().toString().uppercase()
        Files.createSymbolicLink(File(directory, linked).toPath(), outside.toPath())
        val copy = File(outside, "private-9.tmp").also { it.writeText("kept") }
        assertTrue(store.emptyTrash())
        assertEquals(setOf("deleted-things", linked), directory.list()?.toSet())
        for (folder in listOf(outside, other)) assertEquals("kept", File(folder, "file").readText())
        assertTrue(copy.exists())
    }

    @Test
    fun `no new clip is kept until the request of a delete all is gone, so no later sweep takes one`() {
        val directory = File(newClipDirectory(), "clips")
        val store = ProblemAudioStore(directory)
        fun save(seconds: Double) = store.save(floats(0.1f), 16_000, at(1_790_000_000.0 + seconds), UUID.randomUUID())
        fun setRights(folder: File, all: Boolean, look: Boolean = true) {
            folder.setReadable(look)
            folder.setExecutable(look)
            folder.setWritable(all)
        }
        assertNotNull(save(0.0))
        try {
            setRights(directory, all = false, look = false)
            assertFailsWith<IOException> { store.deleteAll() }
            setRights(directory, all = true)
            setRights(directory.parentFile, all = false)
            assertNull(save(1.0))
            assertFalse(store.emptyTrash())
            assertTrue(store.hasPendingDeletion())
            assertEquals(emptyList(), directory.list()?.toList())
        } finally {
            setRights(directory.parentFile, all = true)
            setRights(directory, all = true)
        }
        val kept = assertNotNull(save(2.0))
        assertTrue(store.emptyTrash())
        assertEquals(listOf(kept), store.clips())
    }

    @Test
    fun `an older mark keeps no sound when delete all begins while its write is cleaning up`() {
        var pause: (() -> Unit)? = null
        // The store asks for the folder's path first when it cleans up: the write stops there.
        val directory = object : File(newClipDirectory().path) {
            override fun toPath(): Path {
                val stop = pause
                pause = null
                stop?.invoke()
                return super.toPath()
            }
        }
        val store = ProblemAudioStore(directory)
        val writer = TranscriptHistoryWriter(TranscriptHistoryStore(newClipDirectory()))
        store.startOver()
        val older = store.pendingSave(floats(0.4f), 16_000, at(1_790_000_000.0), UUID.randomUUID())
        var mainThread: Thread? = null
        pause = { mainThread = thread { store.startOver() }.also { it.join(5_000) } }
        older()
        assertFalse(assertNotNull(mainThread).isAlive)
        val newer = assertNotNull(store.pendingSave(floats(0.8f), 16_000, at(1_790_000_001.0), UUID.randomUUID())())
        writer.deleteAllInTurn(store)()
        store.finishDeleteAll()
        assertEquals(listOf(newer), store.clips())
    }

    @Test
    fun `a deletion that failed still says so when the sound can't come back either`() {
        val store = ProblemAudioStore(newClipDirectory())
        val directory = newClipDirectory()
        val history = TranscriptHistoryStore(directory)
        val id = UUID.randomUUID()
        val words = SavedSegment(UUID.randomUUID(), "Words", null, null, 1_790_000_000.0, true)
        assertTrue(history.save(TranscriptSessionRecord(id, 1_790_000_000.0, null, TranscriptionEngineKind.WhisperKit, null, null, listOf(words))))
        assertNotNull(store.save(floats(0.1f), 16_000, at(1_790_000_000.0), id))
        // A folder in the way, so the clip's folder can't be moved, nor moved back.
        assertTrue(File(store.directory, "deleted-${id.toString().uppercase()}/inside").mkdirs())
        try {
            assertTrue(directory.setWritable(false))
            assertFailsWith<IOException> { TranscriptHistoryWriter(history).deleteNow(id, null, 1_790_000_100.0, store) }
        } finally {
            directory.setWritable(true)
        }
        assertTrue(history.expiryFailed)
    }

    @Test
    fun `asking what is still to be deleted is safe while conversations are being deleted`() {
        val directory = File(newClipDirectory(), "clips")
        val store = ProblemAudioStore(directory)
        assertNotNull(store.save(floats(0.1f), 16_000, at(1_790_000_000.0)))
        try {
            // Nothing can be moved or noted down, so every request stays in memory.
            directory.setExecutable(false)
            directory.parentFile.setWritable(false)
            val deleting = thread { repeat(2_000) { store.discard(UUID.randomUUID()) } }
            while (deleting.isAlive) assertTrue(store.hasPendingDeletion())
        } finally {
            directory.parentFile.setWritable(true)
            directory.setExecutable(true)
        }
    }

    @Test
    fun `a copy left by a write that was cut short is gone after the next mark`() {
        val store = ProblemAudioStore(newClipDirectory())
        val clip = assertNotNull(store.save(floats(0.1f), 16_000, at(1_790_000_000.0), UUID.randomUUID()))
        val copies = listOf(store.directory, clip.parentFile).map { File(it, "private-9.tmp") }
        for (copy in copies) copy.writeText("sound")
        assertNotNull(store.save(floats(0.1f), 16_000, at(1_790_000_001.0), UUID.randomUUID()))
        for (copy in copies) assertFalse(copy.exists())
        assertEquals(2, store.clips().size)
    }

    @Test
    fun `clips older than the chosen keep-for time are deleted, newer ones stay`() {
        val store = ProblemAudioStore(newClipDirectory(), keep = 5)
        val now = 1_790_000_000.0
        val old = assertNotNull(store.save(floats(0.1f), 16_000, at(now - 10 * 86_400)))
        val recent = assertNotNull(store.save(floats(0.1f), 16_000, at(now - 2 * 86_400)))
        val weekCutoff = now - 7 * 86_400.0
        assertEquals(1, store.deleteClips(weekCutoff))
        assertEquals(listOf(recent.name), store.clips().map { it.name })
        assertTrue(!old.exists())
    }
}
