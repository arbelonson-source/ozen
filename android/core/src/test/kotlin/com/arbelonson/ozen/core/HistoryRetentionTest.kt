package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import java.nio.file.attribute.PosixFilePermissions
import java.util.UUID
import java.util.concurrent.Semaphore
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject

private const val DAY = 86_400.0
private const val NOW = 2_000_000_000.0

private fun <T> withRetentionStore(body: (TranscriptHistoryStore) -> T): T {
    val directory = File(System.getProperty("java.io.tmpdir"), "ozen-retention-${UUID.randomUUID()}")
    try {
        return body(TranscriptHistoryStore(directory))
    } finally {
        val summaries = File(directory, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME)
        if (summaries.exists()) Files.setPosixFilePermissions(summaries.toPath(), PosixFilePermissions.fromString("rwx------"))
        directory.deleteRecursively()
    }
}

private fun conversation(
    startedDaysAgo: Double,
    endedDaysAgo: Double?,
    starred: Boolean = false,
    title: String? = null,
    titleIsAutomatic: Boolean = false,
    lastLineDaysAgo: Double? = null,
    id: UUID = UUID.randomUUID(),
): TranscriptSessionRecord = TranscriptSessionRecord(
    id = id,
    startedAt = NOW - startedDaysAgo * DAY,
    endedAt = endedDaysAgo?.let { NOW - it * DAY },
    engine = TranscriptionEngineKind.WhisperKit,
    modelVariant = null,
    inputName = null,
    segments = listOf(
        SavedSegment(UUID.randomUUID(), "שלום", null, null, NOW - startedDaysAgo * DAY, true, isStarred = starred),
    ) + (lastLineDaysAgo?.let {
        listOf(SavedSegment(UUID.randomUUID(), "להתראות", null, null, NOW - it * DAY, true))
    } ?: emptyList()),
    title = title,
    titleIsAutomatic = titleIsAutomatic,
)

class HistoryRetentionTest {
    @Test
    fun `forever keeps everything, the others count back whole days`() {
        assertNull(HistoryRetention.Forever.cutoff(NOW))
        assertEquals(NOW - 7 * DAY, HistoryRetention.Week.cutoff(NOW))
        assertEquals(NOW - 30 * DAY, HistoryRetention.Month.cutoff(NOW))
        assertEquals(NOW - 90 * DAY, HistoryRetention.ThreeMonths.cutoff(NOW))
        assertEquals(NOW - 365 * DAY, HistoryRetention.Year.cutoff(NOW))
    }

    @Test
    fun `old conversations go, recent ones, starred ones and named ones stay`() {
        withRetentionStore { store ->
            val old = conversation(startedDaysAgo = 40.0, endedDaysAgo = 40.0)
            val recent = conversation(startedDaysAgo = 3.0, endedDaysAgo = 3.0)
            val oldStarred = conversation(startedDaysAgo = 40.0, endedDaysAgo = 40.0, starred = true)
            val oldNamed = conversation(startedDaysAgo = 40.0, endedDaysAgo = 40.0, title = "יום הולדת")
            val longRunning = conversation(startedDaysAgo = 40.0, endedDaysAgo = 1.0)
            val neverClosed = conversation(startedDaysAgo = 40.0, endedDaysAgo = null)
            val neverClosedButTalkedYesterday = conversation(startedDaysAgo = 40.0, endedDaysAgo = null, lastLineDaysAgo = 1.0)
            for (record in listOf(old, recent, oldStarred, oldNamed, longRunning, neverClosed, neverClosedButTalkedYesterday)) {
                store.save(record)
            }

            val deleted = store.deleteConversations(inactiveBefore = NOW - 30 * DAY)

            assertEquals(2, deleted)
            val left = store.listSummaries().map { it.id }.toSet()
            assertEquals(setOf(recent.id, oldStarred.id, oldNamed.id, longRunning.id, neverClosedButTalkedYesterday.id), left)
            assertNull(store.load(old.id))
            assertEquals(5, store.search("שלום").size)
        }
    }

    @Test
    fun `a transcribed recording titled by its file name is cleared out like any untitled conversation, until the person renames it`() {
        withRetentionStore { store ->
            val fromFile = conversation(startedDaysAgo = 40.0, endedDaysAgo = 40.0, title = "IMG_0042", titleIsAutomatic = true)
            val renamed = conversation(startedDaysAgo = 40.0, endedDaysAgo = 40.0, title = "IMG_0043", titleIsAutomatic = true)
            val named = conversation(startedDaysAgo = 40.0, endedDaysAgo = 40.0, title = "יום הולדת")
            for (record in listOf(fromFile, renamed, named)) store.save(record)
            store.rename(renamed.id, "ביקור אצל הרופא")

            val summaries = store.listSummaries()
            assertEquals("IMG_0042", summaries.first { it.id == fromFile.id }.title)
            assertFalse(summaries.first { it.id == fromFile.id }.isKeptByChoice)
            assertTrue(summaries.first { it.id == renamed.id }.isKeptByChoice)
            assertEquals(1, HistoryRetention.Month.expiringCount(summaries, NOW))
            assertEquals(1, store.deleteConversations(inactiveBefore = NOW - 30 * DAY))
            assertEquals(setOf(renamed.id, named.id), store.listSummaries().map { it.id }.toSet())
        }
    }

    @Test
    fun `a later save without a title keeps the file-name title as automatic, from memory and from disk`() {
        val directory = File(System.getProperty("java.io.tmpdir"), "ozen-retention-${UUID.randomUUID()}")
        try {
            val store = TranscriptHistoryStore(directory)
            val fromMemory = conversation(startedDaysAgo = 40.0, endedDaysAgo = 40.0, title = "IMG_1", titleIsAutomatic = true)
            val fromDisk = conversation(startedDaysAgo = 40.0, endedDaysAgo = 40.0, title = "IMG_2", titleIsAutomatic = true)
            store.save(fromMemory)
            TranscriptHistoryStore(directory).save(fromDisk)
            store.save(conversation(startedDaysAgo = 40.0, endedDaysAgo = 40.0, id = fromMemory.id))
            store.save(conversation(startedDaysAgo = 40.0, endedDaysAgo = 40.0, id = fromDisk.id))

            for (id in listOf(fromMemory.id, fromDisk.id)) {
                assertEquals(true, store.load(id)?.titleIsAutomatic)
                assertFalse(store.listSummaries().first { it.id == id }.isKeptByChoice)
            }
            assertEquals(2, store.deleteConversations(inactiveBefore = NOW - 30 * DAY))
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun `the automatic-title mark is written only when set, so a record without it reads as named and older builds ignore it`() {
        val automatic = conversation(startedDaysAgo = 1.0, endedDaysAgo = 1.0, title = "IMG_1", titleIsAutomatic = true)
        val named = conversation(startedDaysAgo = 1.0, endedDaysAgo = 1.0, title = "שם")
        assertTrue(automatic.toJson().contains("titleIsAutomatic"))
        assertFalse(named.toJson().contains("titleIsAutomatic"))
        assertTrue(TranscriptSessionRecord.fromJson(automatic.toJson()).titleIsAutomatic)
        assertFalse(TranscriptSessionRecord.fromJson(named.toJson()).titleIsAutomatic)
        assertFalse(TranscriptSessionRecord.fromJson(automatic.toJson().replace("\"titleIsAutomatic\":true", "\"titleIsAutomatic\":\"yes\"")).titleIsAutomatic)
    }

    @Test
    fun `picking a shorter time counts what it would delete from every saved conversation, and doesn't know while that list isn't loaded`() {
        val summaries = listOf(
            conversation(startedDaysAgo = 40.0, endedDaysAgo = 40.0),
            conversation(startedDaysAgo = 3.0, endedDaysAgo = 3.0),
            conversation(startedDaysAgo = 40.0, endedDaysAgo = 40.0, starred = true),
            conversation(startedDaysAgo = 40.0, endedDaysAgo = 40.0, title = "יום הולדת"),
            conversation(startedDaysAgo = 400.0, endedDaysAgo = null),
        ).map { TranscriptSessionSummary.summarizing(it) }

        assertEquals(2, HistoryRetention.Month.expiringCount(summaries, NOW))
        assertEquals(1, HistoryRetention.Year.expiringCount(summaries, NOW))
        assertEquals(0, HistoryRetention.Week.expiringCount(emptyList(), NOW))
        assertNull(HistoryRetention.Week.expiringCount(null, NOW))
        assertEquals(0, HistoryRetention.Forever.expiringCount(null, NOW))
    }

    @Test
    fun `the conversation still on screen is never deleted`() {
        withRetentionStore { store ->
            val live = conversation(startedDaysAgo = 40.0, endedDaysAgo = null)
            store.save(live)

            assertEquals(0, store.deleteConversations(inactiveBefore = NOW - 30 * DAY, protecting = setOf(live.id)))
            assertNotNull(store.load(live.id))
        }
    }

    @Test
    fun `manual deletion clears the warning only after journal cleanup`() {
        for (blocked in listOf(false, true)) {
            val root = Files.createTempDirectory("ozen-retention-journal").toFile()
            try {
                val store = TranscriptHistoryStore(File(root, "history"))
                val journal = SessionJournal(File(root, "journal.log"), 60_000) { _, _ -> throw java.io.IOException("disk full") }
                val old = conversation(40.0, 40.0)
                assertTrue(store.save(old))
                journal.append("PROBLEM MARKED: engine whisperKit model - lang he microphone - conversation ${old.id}", old.startedAt)
                journal.append("  line (1): old", old.startedAt)
                val history = File(root, "history")
                val queues = listOf(".pending-caption-removals", ".pending-expiry-removals").map { File(history, it) }
                queues.forEach { it.writeText("broken") }
                assertEquals(0, store.deleteConversations(NOW - 30 * DAY, emptySet(), journal))
                assertTrue(store.expiryFailed)
                queues.forEach { assertTrue(it.delete()) }
                val retry = if (blocked) journal else SessionJournal(File(root, "journal.log"))
                store.delete(old.id, retry, NOW) {}
                assertNull(store.load(old.id))
                assertEquals(blocked, store.expiryFailed)
                if (blocked) {
                    assertTrue(queues.first().renameTo(queues.last()))
                    val recent = conversation(3.0, 3.0)
                    assertTrue(store.save(recent))
                    store.delete(recent.id, journal, NOW) {}
                    assertTrue(store.expiryFailed)
                }
            } finally {
                root.deleteRecursively()
            }
        }
    }

    @Test
    fun `a listing missing the newest caption time is rebuilt before deletion`() {
        val directory = Files.createTempDirectory("ozen-missing-line").toFile()
        try {
            val store = TranscriptHistoryStore(directory)
            val record = conversation(40.0, 40.0, lastLineDaysAgo = 1.0)
            assertTrue(store.save(record))
            val summaries = File(directory, TranscriptHistoryStore.SUMMARIES_FOLDER_NAME)
            val file = File(summaries, "${record.id.toString().uppercase()}.json")
            val cached = Json.parseToJsonElement(file.readText()).jsonObject.toMutableMap()
            cached["summary"] = JsonObject(cached.getValue("summary").jsonObject - "lastLineAt")
            file.writeText(JsonObject(cached).toString())
            val listing = store.historyForDisplay("", emptySet())
            assertEquals(0, HistoryRetention.Month.expiringCount(listing.summaries, NOW))
            assertEquals(0, store.deleteConversations(NOW - 30 * DAY))
        } finally {
            directory.deleteRecursively()
        }
    }

    @Test
    fun `Never clears a refused deletion when no captions await cleanup`() = retryWithNever("blocked")

    @Test
    fun `Never still retries a failed journal rewrite`() = retryWithNever("unchanged")

    @Test
    fun `a malformed ID does not hide valid retries`() = retryWithNever("invalidID")

    @Test
    fun `a damaged retry record does not lose a failed cleanup`() = retryWithNever("damaged")

    @Test
    fun `a damaged alternate record does not lose a failed cleanup`() = retryWithNever("alternate")

    @Test
    fun `a warning about caption lines left behind stays when their retry record can't be read`() {
        for (retention in listOf(HistoryRetention.Forever, HistoryRetention.Month)) {
            val root = Files.createTempDirectory("ozen-retry-lost").toFile()
            try {
                val directory = File(root, "history")
                val store = TranscriptHistoryStore(directory)
                val journal = SessionJournal(File(root, "journal.log"), 60_000) { _, _ -> throw java.io.IOException("disk full") }
                val old = conversation(40.0, 40.0)
                assertTrue(store.save(old))
                journal.append("PROBLEM MARKED: engine whisperKit model - lang he microphone - conversation ${old.id}", old.startedAt)
                journal.append("  line (1): old", old.startedAt)
                assertEquals(1, store.deleteConversations(NOW - 30 * DAY, journal = journal))
                for (name in listOf(".pending-caption-removals", ".pending-caption-removals.recovery")) File(directory, name).writeText("broken")
                TranscriptHistoryWriter(store).deleteExpiredNow(retention, NOW, emptySet(), journal)
                assertTrue(journal.entries().any { it.text == "  line (1): old" })
                assertTrue(store.expiryFailed, retention.name)
            } finally {
                root.deleteRecursively()
            }
        }
    }

    private fun retryWithNever(record: String) {
        val root = Files.createTempDirectory("ozen-retry").toFile()
        try {
            val directory = File(root, "history")
            val store = TranscriptHistoryStore(directory)
            val journalFile = File(root, "journal.log")
            val journal = SessionJournal(journalFile, 60_000) { _, _ -> throw java.io.IOException("disk full") }
            val old = conversation(40.0, 40.0)
            val live = conversation(35.0, 35.0)
            assertTrue(store.save(old))
            assertTrue(store.save(live))
            journal.append("PROBLEM MARKED: engine whisperKit model - lang he microphone - conversation ${old.id}", old.startedAt)
            journal.append("  line (1): old", old.startedAt)
            val primary = File(directory, ".pending-caption-removals")
            if (record == "blocked") {
                primary.writeText("blocked")
                File(directory, ".pending-expiry-removals").writeText("blocked")
                assertEquals(0, store.deleteConversations(NOW - 30 * DAY, setOf(live.id), journal))
                assertTrue(store.expiryFailed)
                val writer = TranscriptHistoryWriter(store)
                assertEquals(0, writer.deleteExpiredNow(HistoryRetention.Forever, NOW, emptySet(), journal))
                assertFalse(store.expiryFailed)
                assertNotNull(store.load(old.id))
                return
            }
            if (record == "alternate") primary.writeText("blocked")
            assertEquals(1, store.deleteConversations(NOW - 30 * DAY, setOf(live.id), journal))
            assertNull(store.load(old.id))
            val file = if (record == "alternate") File(directory, ".pending-expiry-removals") else primary
            if (record == "alternate") assertTrue(primary.delete())
            when (record) {
                "invalidID" -> file.writeText("[{\"stem\":\"invalid\"}," + file.readText().drop(1))
                "damaged" -> file.writeText("broken")
                "alternate" -> file.writeText("[{}]")
            }
            val restarted = TranscriptHistoryStore(directory)
            val writer = TranscriptHistoryWriter(restarted)
            assertEquals(0, writer.deleteExpiredNow(HistoryRetention.Forever, NOW, emptySet(), journal))
            val warned = restarted.expiryFailed
            val writable = SessionJournal(journalFile)
            assertEquals(0, writer.deleteExpiredNow(HistoryRetention.Forever, NOW, emptySet(), writable))
            assertFalse(writable.entries().any { it.text == "  line (1): old" })
            assertTrue(warned)
            assertFalse(restarted.expiryFailed)
            assertNotNull(restarted.load(live.id))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun `caption lines the journal cannot drop show as a failed deletion until a retry drops them`() {
        val root = Files.createTempDirectory("ozen-retention-journal").toFile()
        try {
            val store = TranscriptHistoryStore(File(root, "history"))
            val journal = SessionJournal(File(root, "journal.log"), 60_000) { _, _ -> throw java.io.IOException("disk full") }
            val old = conversation(40.0, 40.0)
            assertTrue(store.save(old))
            journal.append("PROBLEM MARKED: engine whisperKit model - lang he microphone - conversation ${old.id}", old.startedAt)
            journal.append("  line (1): old", old.startedAt)
            val before = journal.entries().map { it.text }
            val displayed = store.historyForDisplay("", emptySet())
            assertFalse(displayed.expiryFailed.value)

            assertEquals(1, store.deleteConversations(NOW - 30 * DAY, emptySet(), journal))
            assertNull(store.load(old.id))
            assertEquals(before, journal.entries().map { it.text })
            assertTrue(store.expiryFailed)
            assertTrue(displayed.expiryFailed.value)

            // Nothing is left to expire, and the retry fails again.
            assertEquals(0, store.deleteConversations(NOW - 30 * DAY, emptySet(), journal))
            assertTrue(store.expiryFailed)
            assertEquals(0, store.deleteUnreadable(NOW - 30 * DAY, journal = journal))
            assertTrue(store.expiryFailed)

            val writable = SessionJournal(File(root, "journal.log"))
            assertEquals(0, store.deleteConversations(NOW - 30 * DAY, emptySet(), writable))
            assertEquals(before - "  line (1): old", writable.entries().map { it.text })
            assertFalse(store.expiryFailed)
            assertFalse(displayed.expiryFailed.value)
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun `when the retry record is unusable expiry cleans the journal or reserves an alternate retry`() {
        for (directoryAtQueue in listOf(false, true)) {
            for (journalBlocked in listOf(false, true)) {
                expiryWithoutRetry(directoryAtQueue, journalBlocked)
            }
        }
    }

    @Test
    fun `without either retry record only unmarked conversations can expire`() {
        for (blocked in listOf(false, true)) {
            expiryWithoutRetry(directoryAtQueue = true, journalBlocked = blocked, alternateBlocked = true)
            expiryWithoutRetry(directoryAtQueue = true, journalBlocked = blocked, alternateBlocked = true, markOld = false)
        }
    }

    private fun expiryWithoutRetry(
        directoryAtQueue: Boolean, journalBlocked: Boolean, alternateBlocked: Boolean = false, markOld: Boolean = true,
    ) {
        val root = Files.createTempDirectory("ozen-retention-queue").toFile()
        try {
            val history = File(root, "history")
            val store = TranscriptHistoryStore(history)
            val journal = SessionJournal(File(root, "journal.log"), 60_000) { file, bytes ->
                if (journalBlocked) throw java.io.IOException("disk full")
                PrivateFileWrites.write(file, bytes)
            }
            val old = conversation(40.0, 40.0)
            val live = conversation(35.0, 35.0)
            val recent = conversation(3.0, 3.0)
            for ((record, label) in listOf(old to "old", live to "live", recent to "recent")) {
                assertTrue(store.save(record))
                if (record.id == old.id && !markOld) continue
                journal.append("PROBLEM MARKED: engine whisperKit model - lang he microphone - conversation ${record.id}", record.startedAt)
                journal.append("  line (1): $label", record.startedAt)
            }
            val queue = File(history, ".pending-caption-removals")
            if (directoryAtQueue) assertTrue(queue.mkdir())
            val marker = if (directoryAtQueue) File(queue, "kept") else queue
            marker.writeText("not json")
            val alternate = File(history, ".pending-expiry-removals")
            val alternateMarker = File(alternate, "kept")
            if (alternateBlocked) {
                assertTrue(alternate.mkdir())
                alternateMarker.writeText("not json")
            }
            val before = journal.entries().map { it.text }
            val logged = mutableListOf<String>()
            val deleted = store.deleteConversations(NOW - 30 * DAY, setOf(live.id), journal) { logged.add(it) }
            val blocked = alternateBlocked && markOld
            assertEquals(if (blocked) 0 else 1, deleted)
            assertEquals(blocked, store.load(old.id) != null)
            assertNotNull(store.load(live.id))
            assertNotNull(store.load(recent.id))
            val after = journal.entries().map { it.text }
            assertEquals(if (journalBlocked || alternateBlocked) before else before - "  line (1): old", after)
            assertEquals("not json", marker.readText())
            val leftBehind = blocked || (journalBlocked && !alternateBlocked)
            assertEquals(leftBehind, store.expiryFailed)
            assertEquals(leftBehind, store.historyForDisplay("", setOf(live.id)).expiryFailed.value)
            if (alternateBlocked) {
                assertEquals("not json", alternateMarker.readText())
                assertEquals(blocked, "journal cleanup blocked expiry" in logged)
                if (blocked) {
                    assertFailsWith<java.io.IOException> { store.delete(old.id, journal, NOW) {} }
                    assertEquals(0, store.deleteUnreadable(NOW - 30 * DAY))
                    store.listSummaries()
                    assertNotNull(store.load(old.id))
                    assertTrue(store.expiryFailed)
                    if (journalBlocked) {
                        store.deleteAll()
                    } else {
                        assertTrue(alternateMarker.delete())
                        assertTrue(alternate.delete())
                        assertTrue(marker.delete())
                        assertTrue(queue.delete())
                        assertEquals(1, store.deleteConversations(NOW - 30 * DAY, setOf(live.id), journal))
                    }
                    assertNull(store.load(old.id))
                    assertFalse(store.expiryFailed)
                    assertFalse(store.historyForDisplay("", setOf(live.id)).expiryFailed.value)
                }
            } else if (journalBlocked) {
                assertTrue(alternate.isFile)
                assertTrue(marker.delete())
                if (directoryAtQueue) assertTrue(queue.delete())
                // The usual record works again, but the alternate one still can't be finished.
                store.deleteConversations(NOW - 30 * DAY, setOf(live.id), journal)
                assertTrue(store.expiryFailed)
                val reopenedJournal = SessionJournal(File(root, "journal.log"))
                val reopenedStore = TranscriptHistoryStore(history)
                reopenedStore.retryJournalCleanup(reopenedJournal) {}
                assertEquals(before - "  line (1): old", reopenedJournal.entries().map { it.text })
                assertNotNull(reopenedStore.load(live.id))
                assertNotNull(reopenedStore.load(recent.id))
                assertFalse(alternate.exists())
            } else {
                assertFalse(alternate.exists())
            }
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun `the writer does nothing when set to keep forever, and prunes behind queued saves otherwise`() {
        withRetentionStore { store ->
            val queue = SerialQueue("test.retention")
            val writer = TranscriptHistoryWriter(store, queue)
            val old = conversation(startedDaysAgo = 400.0, endedDaysAgo = 400.0)
            writer.saveNow(old)

            assertEquals(0, writer.deleteExpiredNow(HistoryRetention.Forever, NOW, emptySet()))
            assertNotNull(store.load(old.id))

            // An autosave of the same old conversation is still waiting to be
            // written; pruning must run after it, not before.
            queue.suspend()
            writer.saveInBackground(old)
            val pruned = Semaphore(0)
            val count = AtomicInteger()
            thread {
                count.set(writer.deleteExpiredNow(HistoryRetention.Year, NOW, emptySet()))
                pruned.release()
            }
            val returnedEarly = pruned.tryAcquire(200, TimeUnit.MILLISECONDS)
            queue.resume()
            if (!returnedEarly) pruned.acquire()
            writer.waitUntilIdle()

            assertFalse(returnedEarly)
            assertEquals(1, count.get())
            assertTrue(store.listSummaries().isEmpty())
        }
    }

    @Test
    fun `settings default to keeping forever, and an unknown choice from a newer build reads as forever`() {
        assertEquals(HistoryRetention.Forever, AppSettings.default.historyRetention)
        val old = AppSettings.fromJson("{}")
        assertEquals(HistoryRetention.Forever, old.historyRetention)
        val unknown = AppSettings.fromJson("""{"historyRetention":"fortnight"}""")
        assertEquals(HistoryRetention.Forever, unknown.historyRetention)

        val settings = AppSettings.default
        settings.historyRetention = HistoryRetention.Month
        val roundTripped = AppSettings.fromJson(settings.toJson())
        assertEquals(HistoryRetention.Month, roundTripped.historyRetention)
    }
}
