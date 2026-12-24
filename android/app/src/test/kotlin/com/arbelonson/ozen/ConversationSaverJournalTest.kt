package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.HistoryRetention
import com.arbelonson.ozen.core.PrivateFileWrites
import com.arbelonson.ozen.core.SavedSegment
import com.arbelonson.ozen.core.SessionJournal
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptHistoryWriter
import com.arbelonson.ozen.core.TranscriptSessionRecord
import com.arbelonson.ozen.core.TranscriptionEngineKind
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.UUID
import kotlin.coroutines.EmptyCoroutineContext
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent

class ConversationSaverJournalTest {
    private val folder = Files.createTempDirectory("ozen-saver-journal").toFile()
    private val store = TranscriptHistoryStore(File(folder, "history"))
    private val writer = TranscriptHistoryWriter(store)
    private val journal = SessionJournal(File(folder, "journal.log"))
    private val scope = TestScope()
    private val settings = AppSettings.default
    private val clock = 1_800_000_000.0
    private var changed = 0
    private val saver = saver(journal)

    private fun saver(journal: SessionJournal) = ConversationSaver(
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
        journal = journal,
        journalChanged = { changed += 1 },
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

    private fun markProblem(at: Double, words: String, journal: SessionJournal = this.journal) {
        journal.append("PROBLEM MARKED: engine whisperKit model - lang he microphone -", at)
        journal.append("  line (1): $words", at + 1)
    }

    private fun lines() = journal.entries().map { it.text }

    @Test
    fun `automatic deletion takes the marked caption lines of the expired conversation from the journal`() {
        settings.historyRetention = HistoryRetention.Week
        val old = clock - 30 * 86_400
        conversation(old)
        conversation(clock - 86_400)
        markProblem(old + 10, "words from a month ago")
        markProblem(clock - 86_400 + 10, "words from yesterday")

        saver.deleteExpiredIfDue()
        scope.runCurrent()

        assertEquals(
            listOf(
                "PROBLEM MARKED: engine whisperKit model - lang he microphone -",
                "PROBLEM MARKED: engine whisperKit model - lang he microphone -",
                "  line (1): words from yesterday",
            ),
            lines(),
        )
        assertEquals(1, changed)
    }

    @Test
    fun `deleting what has expired when asked takes them too, and nothing expired changes nothing`() {
        settings.historyRetention = HistoryRetention.Week
        val recent = clock - 86_400
        conversation(recent)
        markProblem(recent + 10, "words from yesterday")

        assertEquals(0, runBlocking { saver.deleteExpired(clock) })
        assertEquals(0, changed)
        assertTrue("  line (1): words from yesterday" in lines())

        assertEquals(1, runBlocking { saver.deleteExpired(clock + 30 * 86_400) })
        assertTrue("  line (1): words from yesterday" !in lines())
        assertEquals(1, changed)
    }

    @Test
    fun `a sweep that only finishes an earlier journal cleanup drops the copy read before it`() {
        var refuse = true
        val flaky = SessionJournal(File(folder, "flaky.log"), rewrite = { file, bytes ->
            if (refuse) throw IOException("no room")
            PrivateFileWrites.write(file, bytes)
        })
        val saver = saver(flaky)
        settings.historyRetention = HistoryRetention.Week
        val old = clock - 30 * 86_400
        conversation(old)
        markProblem(old + 10, "words from a month ago", flaky)

        assertEquals(1, runBlocking { saver.deleteExpired(clock) })
        assertTrue("  line (1): words from a month ago" in flaky.entries().map { it.text })
        assertEquals(1, changed)

        refuse = false
        settings.historyRetention = HistoryRetention.Forever
        assertEquals(0, runBlocking { saver.deleteExpired(clock) })
        assertTrue("  line (1): words from a month ago" !in flaky.entries().map { it.text })
        assertEquals(2, changed)
    }
}
