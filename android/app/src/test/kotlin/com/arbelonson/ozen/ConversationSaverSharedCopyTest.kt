package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.HistoryRetention
import com.arbelonson.ozen.core.SavedSegment
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptHistoryWriter
import com.arbelonson.ozen.core.TranscriptSessionRecord
import com.arbelonson.ozen.core.TranscriptionEngineKind
import java.io.File
import java.nio.file.Files
import java.util.UUID
import kotlin.coroutines.EmptyCoroutineContext
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent

class ConversationSaverSharedCopyTest {
    private val folder = Files.createTempDirectory("ozen-shared-copy").toFile()
    private val store = TranscriptHistoryStore(File(folder, "history"))
    private val writer = TranscriptHistoryWriter(store)
    private val scope = TestScope()
    private val settings = AppSettings.default
    private val clock = 1_800_000_000.0
    private val shared = File(folder, CaptionSession.SHARED_FOLDER)
    private val saver = ConversationSaver(
        writer = writer,
        lines = { emptyList() },
        isListening = { false },
        settings = { settings },
        transcribing = { settings },
        speakerName = { null },
        inputName = { null },
        startNewConversation = {},
        setSaveHistory = { settings.saveHistory = it },
        scope = scope,
        now = { clock },
        io = EmptyCoroutineContext,
        sharedCopies = shared,
    )

    @AfterTest
    fun removeFolder() {
        folder.deleteRecursively()
    }

    private fun conversation(at: Double): UUID {
        val record = TranscriptSessionRecord(
            startedAt = at,
            endedAt = at + 60,
            engine = TranscriptionEngineKind.WhisperKit,
            modelVariant = null,
            inputName = null,
            segments = listOf(SavedSegment(UUID.randomUUID(), "Long gone", null, null, at, true)),
        )
        assertTrue(store.save(record))
        return record.id
    }

    private fun sharedCopy(ageSeconds: Long = 360): File {
        val copy = SharedFile.create(folder, "Conversation 2026-12-20.txt")
        copy.writeText("Long gone")
        assertTrue(copy.parentFile!!.setLastModified(System.currentTimeMillis() - ageSeconds * 1_000))
        return copy
    }

    @Test
    fun `automatic deletion removes an old share but keeps a recent one readable`() {
        settings.historyRetention = HistoryRetention.Week
        conversation(clock - 30 * 86_400)
        val old = sharedCopy()
        val recent = sharedCopy(ageSeconds = 5)

        saver.deleteExpiredIfDue()
        scope.runCurrent()

        assertFalse(old.exists())
        assertEquals("Long gone", recent.readText())
    }

    @Test
    fun `a share can finish writing after expired conversations are deleted`() {
        settings.historyRetention = HistoryRetention.Week
        conversation(clock - 30 * 86_400)
        val pending = SharedFile.create(folder, "Lecture.srt")

        assertEquals(1, runBlocking { saver.deleteExpired(clock) })

        pending.writeText("Lecture")
        assertEquals("Lecture", pending.readText())
    }

    @Test
    fun `automatic deletion takes the shared copy of the expired words with it`() {
        settings.historyRetention = HistoryRetention.Week
        conversation(clock - 30 * 86_400)
        val copy = sharedCopy()

        saver.deleteExpiredIfDue()
        scope.runCurrent()

        assertTrue(store.listSummaries().isEmpty())
        assertFalse(copy.exists())
        assertFalse(shared.exists())
    }

    @Test
    fun `deleting what has expired when asked takes the shared copy with it`() {
        settings.historyRetention = HistoryRetention.Week
        conversation(clock - 30 * 86_400)
        val copy = sharedCopy()

        assertEquals(1, runBlocking { saver.deleteExpired(clock) })

        assertFalse(copy.exists())
    }

    @Test
    fun `a shared copy stays when nothing expired`() {
        settings.historyRetention = HistoryRetention.Week
        val recent = conversation(clock - 86_400)
        val copy = sharedCopy()

        saver.deleteExpiredIfDue()
        scope.runCurrent()
        assertEquals(0, runBlocking { saver.deleteExpired(clock) })

        assertEquals(listOf(recent), store.listSummaries().map { it.id })
        assertTrue(copy.exists())
    }
}
