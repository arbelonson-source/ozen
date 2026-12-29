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
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent

class ConversationSaverJournalTest {
    private val folder = Files.createTempDirectory("ozen-saver-journal").toFile()
    private val store = TranscriptHistoryStore(File(folder, "history"))
    private val messages = mutableListOf<String>()
    private val writer = TranscriptHistoryWriter(store, log = { messages.add(it) })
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

    private val pending get() = File(folder, "history/.pending-caption-removals")

    private fun refusingJournal() = SessionJournal(File(folder, "journal.log"), rewrite = { _, _ ->
        throw IOException("no room")
    })

    private fun retryAfterReopening() {
        val reopened = TranscriptHistoryWriter(TranscriptHistoryStore(File(folder, "history")))
        val fresh = SessionJournal(File(folder, "journal.log"))
        assertEquals(0, reopened.deleteExpiredNow(HistoryRetention.Forever, clock + 600, emptySet(), fresh))
    }

    @Test
    fun `manual deletion retries after reopening and respects line owners and the next saved start`() {
        val old = conversation(clock - 500)
        val next = conversation(clock - 100)
        val header = "PROBLEM MARKED: engine whisperKit model - lang he microphone -"
        val guest = "  line (held, conversation $next): keep this"
        val held = "  line (held, conversation $old): old held words"
        journal.append("$header conversation $old", clock - 480)
        journal.append("  line (1): old words", clock - 479)
        journal.append(guest, clock - 478)
        markProblem(clock - 300, "old words after silence")
        markProblem(clock - 101, "at next start")
        journal.append("$header conversation $next", clock - 90)
        journal.append(held, clock - 89)
        journal.append("  line (1): next words", clock - 88)
        val before = lines()

        saver(refusingJournal()).delete(old)
        assertNull(store.load(old))
        assertEquals(before, lines())
        assertTrue(pending.isFile)
        assertTrue("words" !in pending.readText())
        assertTrue("journal cleanup will retry" in messages)
        assertEquals(1, changed)

        retryAfterReopening()
        assertEquals(
            listOf(
                "$header conversation $old", guest, header, header, "  line (1): at next start",
                "$header conversation $next", "  line (1): next words",
            ),
            lines(),
        )
        assertEquals(next, store.load(next)?.id)
        assertTrue(!pending.exists())
    }

    @Test
    fun `manual retry for the last saved conversation stops at deletion even before another was saved`() {
        val old = conversation(clock - 200)
        markProblem(clock - 30, "before deletion")
        saver(refusingJournal()).delete(old)
        val next = conversation(clock)
        markProblem(clock - 1, "at deletion")
        markProblem(clock + 10, "after deletion")

        settings.historyRetention = HistoryRetention.Forever
        assertEquals(0, runBlocking { saver.deleteExpired(clock + 120) })
        assertEquals(listOf("  line (1): at deletion", "  line (1): after deletion"), lines().filter { it.startsWith("  line") })
        assertEquals(next, store.load(next)?.id)
        assertEquals(2, changed)
    }

    @Test
    fun `a manual retry bounds an earlier expiry that had no following conversation`() {
        settings.historyRetention = HistoryRetention.Week
        val old = clock - 30 * 86_400
        conversation(old)
        markProblem(old + 10, "expired")
        val refusing = saver(refusingJournal())
        assertEquals(1, runBlocking { refusing.deleteExpired(clock - 1_000) })
        assertTrue(pending.isFile)

        val kept = conversation(clock - 600)
        markProblem(clock - 570, "kept")
        val deleted = conversation(clock - 300)
        markProblem(clock - 270, "deleted")
        refusing.delete(deleted)
        retryAfterReopening()

        assertEquals(kept, store.load(kept)?.id)
        assertEquals(listOf("  line (1): kept"), lines().filter { it.startsWith("  line") })
    }

    @Test
    fun `another deletion cannot extend an older cleanup to the new deletion time`() {
        val gone = conversation(clock - 500)
        conversation(clock - 400)
        val id = UUID.randomUUID()
        pending.writeText("""[{"stem":"$id","start":${clock - 300}}]""")
        journal.append("  line (held, conversation $id): tagged", clock - 280)
        markProblem(clock - 250, "later")
        saver.delete(gone)
        assertNull(store.load(gone))
        assertEquals(listOf("  line (1): later"), lines().filter { it.startsWith("  line") })
    }

    @Test
    fun `legacy retry keeps marks with no owner when two starts round to the same hundredth`() {
        val kept = conversation(clock - 300 + 0.001)
        conversation(clock - 100)
        val deleted = UUID.randomUUID()
        pending.writeText("""[{"stem":"$deleted","start":${clock - 300}}]""")
        markProblem(clock - 250, "ambiguous")
        journal.append("  line (held, conversation $deleted): identified", clock - 240)
        journal.append("  line (held, conversation $kept): neighbour", clock - 230)
        retryAfterReopening()
        assertEquals(
            listOf("  line (1): ambiguous", "  line (held, conversation $kept): neighbour"),
            lines().filter { it.startsWith("  line") },
        )
    }

    @Test
    fun foreverBoundsAnOlderExpiryAtTheNextSavedHundredth() = olderExpiry(true)

    @Test
    fun anotherSweepBoundsAnOlderExpiryAtTheNextSavedHundredth() = olderExpiry(false)

    private fun olderExpiry(forever: Boolean) {
        val kept = conversation(clock - 100 + 0.004)
        pending.writeText("""[{"stem":"${UUID.randomUUID()}","start":${clock - 300}}]""")
        markProblem(clock - 250, "expired")
        markProblem(clock - 101, "boundary")
        markProblem(clock - 70, "later")
        if (forever) {
            retryAfterReopening()
        } else {
            assertEquals(0, writer.deleteExpiredNow(HistoryRetention.Week, clock, emptySet(), journal))
        }
        assertEquals(listOf("  line (1): boundary", "  line (1): later"), lines().filter { it.startsWith("  line") })
        assertEquals(kept, store.load(kept)?.id)
        assertTrue(!pending.exists())
    }

    @Test
    fun expiryKeepsTimeOnlyMarksWhenTwoStartsRoundToTheSameHundredth() {
        val old = clock - 30 * 86_400
        val kept = conversation(old + 0.001)
        val deleted = conversation(old + 0.004)
        markProblem(old - 1, "ambiguous")
        journal.append("PROBLEM MARKED: conversation $deleted", old + 1)
        journal.append("  line (1): identified", old + 2)
        assertEquals(1, writer.deleteExpiredNow(HistoryRetention.Week, clock, setOf(kept), journal))
        assertEquals(kept, store.load(kept)?.id)
        assertEquals(listOf("  line (1): ambiguous"), lines().filter { it.startsWith("  line") })
    }

    @Test
    fun expiryWithUnreadableNeighbourRetriesOnlyIdentifiedMarks() {
        val old = clock - 30 * 86_400
        val expired = conversation(old)
        conversation(clock - 86_400)
        val newer = File(folder, "history/" + UUID.randomUUID().toString().uppercase() + ".json")
        newer.writeText("""{"version": 99}""")
        assertTrue(newer.setLastModified(((old + 120) * 1_000).toLong()))
        journal.append("PROBLEM MARKED: conversation $expired", old + 10)
        journal.append("  line (1): identified", old + 10)
        markProblem(old + 130, "unknown owner")

        assertEquals(1, writer.deleteExpiredNow(HistoryRetention.Week, clock, emptySet(), refusingJournal()))
        assertNull(store.load(expired))
        assertTrue(newer.exists())
        assertTrue(pending.exists())
        retryAfterReopening()
        assertEquals(listOf("  line (1): unknown owner"), lines().filter { it.startsWith("  line") })
    }

    @Test
    fun lastExpiryDoesNotReplayIntoLaterMarksWithoutASavedNeighbour() {
        val old = clock - 30 * 86_400
        conversation(old)
        markProblem(old + 10, "expired")
        assertEquals(1, writer.deleteExpiredNow(HistoryRetention.Week, clock, emptySet(), refusingJournal()))
        markProblem(clock + 10, "later")
        retryAfterReopening()
        assertEquals(listOf("  line (1): later"), lines().filter { it.startsWith("  line") })
    }

    @Test
    fun failedRetryCannotWidenAnIdOnlyCleanup() {
        val id = UUID.randomUUID()
        pending.parentFile!!.mkdirs()
        pending.writeText("""[{"stem":"$id","start":${clock - 300}}]""")
        journal.append("PROBLEM MARKED: conversation $id", clock - 250)
        journal.append("  line (1): expired", clock - 250)
        assertEquals(0, writer.deleteExpiredNow(HistoryRetention.Forever, clock, emptySet(), refusingJournal()))
        assertTrue(pending.exists())
        markProblem(clock - 100, "later")
        conversation(clock - 50)
        retryAfterReopening()
        assertEquals(listOf("  line (1): later"), lines().filter { it.startsWith("  line") })
        assertTrue(!pending.exists())
    }

    @Test
    fun `a failed file deletion never authorizes journal removal`() {
        val id = UUID.randomUUID()
        val record = File(folder, "history/" + id.toString().uppercase() + ".json")
        assertTrue(record.mkdirs())
        File(record, "child").writeText("prevent removal")
        val waiting = requireNotNull(store.load(conversation(clock - 600))).copy(id = id)
        assertTrue(!writer.saveNow(waiting))
        journal.append("PROBLEM MARKED: conversation $id", clock - 10)
        journal.append("  line (1): still present", clock - 9)
        val before = lines()

        assertFailsWith<IOException> { saver.delete(id) }
        assertEquals(waiting, writer.loadNow(id))
        assertTrue(pending.isFile)
        assertEquals(before, lines())
        retryAfterReopening()
        assertEquals(before, lines())
        assertTrue(!pending.exists())
    }

    @Test
    fun `a restored conversation keeps its marked words on retry`() {
        val id = conversation(clock - 300)
        val record = requireNotNull(store.load(id))
        markProblem(clock - 250, "restored")
        val before = lines()
        saver(refusingJournal()).delete(id)
        assertTrue(pending.isFile)
        assertTrue(store.save(record))

        retryAfterReopening()
        assertEquals(before, lines())
        assertTrue(!pending.exists())
    }

    @Test
    fun `if cleanup cannot be scheduled the conversation stays available for another attempt`() {
        val old = conversation(clock - 300)
        markProblem(clock - 250, "old words")
        val before = lines()
        assertTrue(pending.mkdir())

        assertFailsWith<IOException> { saver(refusingJournal()).delete(old) }
        assertEquals(old, store.load(old)?.id)
        assertEquals(before, lines())
        assertTrue(pending.isDirectory)
    }

    @Test
    fun `an unreadable cleanup queue cannot be replaced by a manual deletion`() {
        val old = conversation(clock - 300)
        pending.writeText("unreadable")
        assertFailsWith<IOException> { saver.delete(old) }
        assertEquals(old, store.load(old)?.id)
        assertEquals("unreadable", pending.readText())
    }

    @Test
    fun `an unreadable neighbour makes only identified marks safe to remove`() {
        val old = conversation(clock - 300)
        File(folder, "history/" + UUID.randomUUID().toString().uppercase() + ".json").writeText("damaged")
        markProblem(clock - 100, "unknown owner")
        journal.append("PROBLEM MARKED: conversation $old", clock - 90)
        journal.append("  line (1): identified", clock - 89)

        saver(refusingJournal()).delete(old)
        retryAfterReopening()
        assertEquals(listOf("  line (1): unknown owner"), lines().filter { it.startsWith("  line") })
    }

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
