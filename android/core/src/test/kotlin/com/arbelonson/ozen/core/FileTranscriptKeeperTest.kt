package com.arbelonson.ozen.core

import java.io.File
import java.nio.file.Files
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class FileTranscriptKeeperTest {
    private val folder = Files.createTempDirectory("ozen-keeper").toFile()
    private val history = File(folder, "history")
    private val marker = File(folder, "in-progress.txt")
    private var clock = 10_000.0
    private var saving = true
    private val store = TranscriptHistoryStore(history)

    private fun keeper(): FileTranscriptKeeper =
        FileTranscriptKeeper(store, marker, historyOn = { saving }, now = { clock }).also {
            it.begin("Lecture.mp3", 3_600.0, "small", "en")
        }

    private fun said(count: Int) = (1..count).map { TranscribedLine(it * 10.0, it * 10.0 + 4, "line $it") }

    private fun saved() = store.listSummaries()

    @Test
    fun linesAreSavedInBatchesWhileTheFileRuns() {
        val keeper = keeper()
        keeper.linesSoFar(said(4))
        assertTrue(saved().isEmpty(), "four lines is not yet a batch")
        keeper.linesSoFar(said(5))
        val record = store.load(keeper.id)!!
        assertEquals((1..5).map { "line $it" }, record.segments.map { it.text })
        assertNull(record.endedAt, "the file is still being worked on")
        keeper.linesSoFar(said(7))
        assertEquals(5, store.load(keeper.id)!!.segments.size)
        clock += 31
        keeper.linesSoFar(said(7))
        assertEquals(7, store.load(keeper.id)!!.segments.size)
        assertEquals(1, saved().size)
    }

    @Test
    fun anInterruptedRunBecomesACutShortConversationWithItsLinesNextLaunch() {
        val first = keeper()
        first.linesSoFar(said(6))
        val id = first.id
        val second = FileTranscriptKeeper(store, marker, historyOn = { saving }, now = { clock })
        val back = assertNotNull(second.recoverInterrupted())
        assertEquals(id, back.id)
        assertEquals("Lecture", back.name)
        val record = store.load(id)!!
        assertTrue(record.cutShort)
        assertNotNull(record.endedAt)
        assertEquals((1..6).map { "line $it" }, record.segments.map { it.text })
        assertEquals(1, saved().size)
        assertNull(second.recoverInterrupted(), "told only once")
        assertFalse(marker.exists())
    }

    @Test
    fun aKeptFileThatCannotBeReadKeepsTheMarkerSoALaterLaunchCanMarkItCutShort() {
        val first = keeper()
        first.linesSoFar(said(6))
        val file = history.listFiles()!!.single { it.extension == "json" }
        val bytes = file.readBytes()
        file.delete()
        file.mkdir()
        val second = FileTranscriptKeeper(store, marker, historyOn = { saving }, now = { clock })
        assertNull(second.recoverInterrupted())
        assertTrue(marker.exists(), "an unreadable file is not a missing one")
        file.delete()
        file.writeBytes(bytes)
        assertNotNull(second.recoverInterrupted())
        assertTrue(store.load(first.id)!!.cutShort)
        assertFalse(marker.exists())
    }

    @Test
    fun aSecondRecordingCannotHideMissingWordsWhenBothRecoveryWritesFail() {
        val first = keeper()
        first.linesSoFar(said(5))
        var attempts = 0
        store.whileSaving = {
            attempts++
            throw java.io.IOException("No space left")
        }
        val next = FileTranscriptKeeper(store, marker, historyOn = { saving })
        assertNull(next.recoverInterrupted())
        next.begin("Second.mp3", 60.0, "small", "en")
        assertEquals(2, attempts)
        store.whileSaving = null
        val record = assertNotNull(TranscriptHistoryStore(history).load(first.id))
        assertTrue(record.cutShort, "The first recording is missing its ending")
        assertTrue(TranscriptHistoryStore.exportText(record).startsWith(TranscriptSessionRecord.cutShortNote))
    }

    @Test
    fun aNormalFinishLeavesExactlyOneConversationAndNothingToRecover() {
        val keeper = keeper()
        keeper.linesSoFar(said(5))
        val full = FileTranscriptRecord.make("Lecture.mp3", said(8), clock + 60, 3_600.0, "small", id = keeper.id, languageCode = "en")
        assertTrue(store.save(full))
        keeper.finished()
        assertEquals(listOf(keeper.id), saved().map { it.id })
        assertEquals(8, store.load(keeper.id)!!.segments.size)
        assertFalse(store.load(keeper.id)!!.cutShort)
        assertNull(FileTranscriptKeeper(store, marker, historyOn = { saving }).recoverInterrupted())
        assertEquals(1, saved().size)
    }

    @Test
    fun withHistoryOffNothingIsWrittenAndNothingIsSaidLater() {
        saving = false
        val keeper = keeper()
        keeper.linesSoFar(said(12))
        clock += 100
        keeper.linesSoFar(said(13))
        assertFalse(history.exists())
        assertFalse(marker.exists())
        assertNull(FileTranscriptKeeper(store, marker, historyOn = { saving }).recoverInterrupted())
    }

    @Test
    fun aStoppedRunLeavesNothingBehind() {
        val keeper = keeper()
        keeper.linesSoFar(said(9))
        keeper.discard()
        assertTrue(saved().isEmpty())
        assertFalse(marker.exists())
    }

    @Test
    fun aFileThatBreaksPartwayIsSavedOnceUnderTheSameIdWithItsLines() {
        val keeper = keeper()
        keeper.linesSoFar(said(6))
        val partial = FileTranscriptRecord.make("Lecture.mp3", said(6), clock + 90, 3_600.0, "small", id = keeper.id, languageCode = "en")
        assertTrue(store.save(partial))
        keeper.finished()
        assertEquals(listOf(keeper.id), saved().map { it.id })
        assertEquals(6, store.load(keeper.id)!!.segments.size)
        assertFalse(marker.exists())
        assertNull(FileTranscriptKeeper(store, marker, historyOn = { saving }).recoverInterrupted())
    }

    @Test
    fun stoppingBeforeAnyBatchWasSavedHasNothingToRemoveAndNothingToRecover() {
        val keeper = keeper()
        keeper.linesSoFar(said(2))
        keeper.discard()
        assertTrue(saved().isEmpty())
        assertNull(FileTranscriptKeeper(store, marker, historyOn = { saving }).recoverInterrupted())
    }

    @Test
    fun turningHistoryOffMidRunRemovesWhatWasAlreadyKept() {
        val keeper = keeper()
        keeper.linesSoFar(said(5))
        assertEquals(1, saved().size)
        saving = false
        keeper.linesSoFar(said(6))
        assertTrue(saved().isEmpty())
        assertFalse(marker.exists())
    }

    @Test
    fun finishingWithHistoryOffLeavesNoUnfinishedCopy() {
        val keeper = keeper()
        keeper.linesSoFar(said(5))
        saving = false
        keeper.finished()
        assertTrue(saved().isEmpty())
        assertFalse(marker.exists())
        assertNull(FileTranscriptKeeper(store, marker, historyOn = { saving }).recoverInterrupted())
    }

    @Test
    fun historyTurnedOffBeforeTheAppWasEndedLeavesNothingToRecover() {
        val keeper = keeper()
        keeper.linesSoFar(said(5))
        assertEquals(1, saved().size)
        saving = false
        assertNull(FileTranscriptKeeper(store, marker, historyOn = { saving }).recoverInterrupted())
        assertTrue(saved().isEmpty())
        assertFalse(marker.exists())
    }

    @Test
    fun aRunThatFailsAfterLinesWereSavedKeepsThemAsACutShortConversation() {
        val keeper = keeper()
        keeper.linesSoFar(said(6))
        assertTrue(keeper.keepCutShort())
        val record = store.load(keeper.id)!!
        assertTrue(record.cutShort)
        assertNotNull(record.endedAt)
        assertEquals((1..6).map { "line $it" }, record.segments.map { it.text })
        assertFalse(marker.exists())
        keeper.discard()
        assertEquals(1, saved().size)
        assertNull(FileTranscriptKeeper(store, marker, historyOn = { saving }).recoverInterrupted())
    }

    @Test
    fun aFailureBeforeAnyBatchWasSavedKeepsNothing() {
        val keeper = keeper()
        keeper.linesSoFar(said(2))
        assertFalse(keeper.keepCutShort())
        assertTrue(saved().isEmpty())
    }

    @Test
    fun aFailureWithHistoryOffKeepsNothing() {
        val keeper = keeper()
        keeper.linesSoFar(said(5))
        saving = false
        assertFalse(keeper.keepCutShort())
        assertTrue(saved().isEmpty())
        assertFalse(marker.exists())
    }

    @Test
    fun anUnfinishedCopyIsReportedUntilItIsKeptDiscardedOrFinished() {
        val keeper = keeper()
        assertFalse(keeper.hasUnfinishedCopy())
        keeper.linesSoFar(said(5))
        assertTrue(keeper.hasUnfinishedCopy())
        assertTrue(keeper.keepCutShort())
        assertFalse(keeper.hasUnfinishedCopy())
    }

    @Test
    fun beginningAnotherRunSettlesAnUnfinishedCopyLeftBehind() {
        val keeper = keeper()
        keeper.linesSoFar(said(6))
        val first = keeper.id
        keeper.begin("Second.mp3", 60.0, "small", "en")
        assertTrue(store.load(first)!!.cutShort)
        assertFalse(marker.exists())
        keeper.linesSoFar(said(5))
        assertEquals(keeper.id.toString(), marker.readText().trim())
    }
}
