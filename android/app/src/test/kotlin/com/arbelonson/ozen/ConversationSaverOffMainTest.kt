package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptHistoryWriter
import com.arbelonson.ozen.core.TranscriptSegment
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.coroutines.EmptyCoroutineContext
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.test.TestScope

class ConversationSaverOffMainTest {
    private val folder = Files.createTempDirectory("ozen-off-main").toFile()
    private val store = TranscriptHistoryStore(folder)
    private val writer = TranscriptHistoryWriter(store)
    private val scope = TestScope()
    private val lines = mutableListOf<TranscriptSegment>()
    private val settings = AppSettings.default
    private val callers = CopyOnWriteArrayList<Thread>()
    private var listening = false
    private val saver = ConversationSaver(
        writer = writer,
        lines = { lines.toList() },
        isListening = { listening },
        settings = { settings },
        transcribing = { settings },
        speakerName = { callers += Thread.currentThread(); null },
        inputName = { null },
        startNewConversation = {},
        setSaveHistory = { settings.saveHistory = it },
        scope = scope,
        now = { 1_800_000_000.0 },
        io = EmptyCoroutineContext,
    )

    @AfterTest
    fun removeFolder() {
        folder.deleteRecursively()
    }

    private fun begin() {
        listening = true
        saver.listeningChanged()
        lines += TranscriptSegment(id = UUID.randomUUID(), text = "Take three pills", isCommitted = true, startTimestamp = 1_800_000_000.0, lastUpdateTimestamp = 1_800_000_000.0)
    }

    private fun assertBuiltAway() {
        writer.waitUntilIdle()
        assertTrue(callers.isNotEmpty())
        assertTrue(callers.none { it === Thread.currentThread() })
    }

    @Test
    fun `stopping the captions builds the record away from the calling thread`() {
        begin()
        listening = false
        saver.listeningChanged()
        assertBuiltAway()
        assertEquals(1, store.listSummaries().size)
    }

    @Test
    fun `clearing the captions builds the record away from the calling thread`() {
        begin()
        saver.clear { lines.clear() }
        assertBuiltAway()
        assertEquals(1, store.listSummaries().size)
    }

    @Test
    fun `clearing for History builds the record away from the calling thread`() {
        begin()
        saver.clear(keepingHistory = true, answered = {}) { lines.clear() }
        assertBuiltAway()
    }

    @Test
    fun `fixing a word builds the record away from the calling thread`() {
        begin()
        saver.fixLiveLine(lines.single().id, "Take four pills")
        assertBuiltAway()
    }
}
