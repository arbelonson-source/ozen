package com.arbelonson.ozen.core

import java.io.IOException
import java.util.UUID
import java.util.concurrent.Callable
import java.util.concurrent.ExecutionException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.FutureTask

/**
 * A serial queue: work runs one piece at a time on a thread of its own, in
 * the order it was handed in. [async] returns at once, [sync] waits for its
 * work, and [queued] hands it in at once and returns the wait for it. A
 * suspended queue holds everything back until [resume].
 */
class SerialQueue(name: String = "ozen.serial-queue") {
    private val executor: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, name).also { it.isDaemon = true }
    }
    private val gate = Object()
    private var suspendCount = 0

    fun suspend() {
        synchronized(gate) { suspendCount += 1 }
    }

    fun resume() {
        synchronized(gate) {
            if (suspendCount > 0) suspendCount -= 1
            gate.notifyAll()
        }
    }

    private fun waitWhileSuspended() {
        synchronized(gate) {
            while (suspendCount > 0) gate.wait()
        }
    }

    fun async(work: () -> Unit) {
        executor.execute {
            waitWhileSuspended()
            work()
        }
    }

    fun <T> sync(work: () -> T): T = queued(work)()

    /** Hands [work] in now; the function returned waits for it and returns its result, or throws what it threw. */
    fun <T> queued(work: () -> T): () -> T {
        val task = FutureTask(Callable {
            waitWhileSuspended()
            work()
        })
        executor.execute(task)
        return {
            try {
                task.get()
            } catch (error: ExecutionException) {
                throw error.cause ?: error
            }
        }
    }
}

/**
 * Writes conversations to history away from the caption screen's thread.
 *
 * The periodic autosave re-encodes the whole conversation, which for a
 * long afternoon with the family is enough work to stutter the captions
 * if it runs on the main thread every twenty seconds. Autosaves therefore
 * go to a serial queue and return at once.
 *
 * Saves that end a conversation (listening stopped, a conversation break,
 * Clear captions) queue behind any autosave still in flight, so an older
 * autosave can never land on top of the final version of a conversation.
 * The caption screen no longer waits for them, and hears back through
 * [whenWritten]; the save as the app leaves the screen still waits.
 *
 * An autosave identical to what this writer last wrote is skipped: in a
 * quiet room the conversation doesn't change for hours, and writing the
 * same file again every twenty seconds only spends battery.
 */
class TranscriptHistoryWriter(
    private val store: TranscriptHistoryStore,
    private val queue: SerialQueue = SerialQueue("ozen.history-writer"),
    /** Hears of a delete the phone refused, in words that name the file and never what the conversation said. */
    private val log: (String) -> Unit = {},
) {
    private val failure = FailureBox()
    private val lastWritten = WrittenRecord()
    private val pendingRenames = PendingRenames()
    private val pendingSaves = PendingSaves()

    /**
     * Why the most recent save or rename didn't reach the disk (a full
     * phone, most likely), or null when it did. Autosaves have no one to
     * report to when they fail; without this a conversation could stop
     * being saved with nothing on screen saying so.
     */
    val lastFailure: String? get() = failure.value

    /**
     * Queues a save and returns immediately. [finished] runs on the
     * writer's queue once the save is done, with [lastFailure] already
     * saying how it went.
     */
    fun saveInBackground(record: TranscriptSessionRecord, finished: (() -> Unit)? = null) {
        queue.async { saveOnQueue(record, finished) }
    }

    /**
     * [saveInBackground] of a record [make] makes on the writer's queue, in
     * turn with the rest, so a long conversation's record is not made on the
     * thread that asks. [make] reads only what can't change meanwhile. If
     * [make] throws, only the kind of error is kept in [lastFailure] (the
     * message could hold what was said) and the next save goes on.
     */
    fun saveInBackground(make: () -> TranscriptSessionRecord) {
        queue.async {
            val record = try {
                make()
            } catch (error: Exception) {
                failure.record(error.javaClass.name)
                return@async
            }
            saveOnQueue(record, finished = null)
        }
    }

    private fun saveOnQueue(incoming: TranscriptSessionRecord, finished: (() -> Unit)?) {
        // A later rename or star must keep any hand corrections made since the snapshot.
        val record = if (incoming.wordsFrozen) {
            val current = try {
                pendingSaves.records[incoming.id] ?: store.loadThrowing(incoming.id)
            } catch (error: Exception) {
                failure.record(error.javaClass.name)
                null
            }
            if (current == null) {
                finished?.invoke()
                return
            }
            val labels = incoming.segments.associateBy { it.id }
            current.copy(segments = current.segments.map { line ->
                val update = labels[line.id] ?: return@map line
                line.copy(speakerName = update.speakerName, speakerClusterID = update.speakerClusterID, isStarred = update.isStarred)
            })
        } else incoming
        var saved = true
        if (lastWritten.record != record) {
            saved = failure.capture { store.save(record, throttleCaches = record.endedAt == null) }
            lastWritten.record = if (saved) record else null
            if (saved) pendingSaves.records.remove(record.id) else pendingSaves.records[record.id] = record
            pendingRenames.dropTexts(record)
        }
        // Unchanged, this one wasn't written again, so nothing cleared
        // the error of a waiting one that has now gone through.
        if (catchUp(record.id) && saved) {
            failure.clear()
        }
        finished?.invoke()
    }

    /**
     * Waits for earlier queued saves, then writes this one before
     * returning. Called directly from the main thread when the app leaves
     * the screen, so what it blocks on matters:
     * the summary and search-text caches are skipped here (see
     * `TranscriptHistoryStore.save`) so this holds the caller up only for
     * the one write that must not be lost, not for the whole
     * conversation's search index too.
     */
    fun saveNow(record: TranscriptSessionRecord): Boolean = saveInTurn(record)()

    /**
     * [saveNow] handed in now, so every save asked after this call lands
     * after it; the function returned waits for it and says whether it
     * reached the disk. History's star is handed in by the main thread,
     * which must not wait for a slow disk, and waited for on its own thread.
     */
    fun saveInTurn(record: TranscriptSessionRecord): () -> Boolean = saveInTurn { record }

    /**
     * [saveInTurn] of a record [make] makes on the writer's queue, in turn
     * with the rest, so the thread that asks does not build a long
     * conversation's record. [make] reads only what can't change meanwhile.
     */
    fun saveInTurn(make: () -> TranscriptSessionRecord): () -> Boolean = queue.queued {
        val record = make()
        val saved = failure.capture { store.save(record, updateSearchCaches = false) }
        lastWritten.record = if (saved) record else null
        if (saved) pendingSaves.records.remove(record.id) else pendingSaves.records[record.id] = record
        pendingRenames.dropTexts(record)
        catchUp(record.id)
        saved
    }

    /**
     * Names a conversation in the same queue as the saves, so an autosave
     * that already read the old summary can't land after the new name
     * and drop it.
     *
     * A version still waiting for room takes the name too: never written
     * before, it had no file for the name to go into, and it was written
     * later without one. False when the name was lost: the disk refused it,
     * or the file is there but couldn't be read just now, and no waiting
     * version keeps it, so the screen must say so.
     *
     * A name that wrote nothing (the file couldn't be read just now, or
     * there is no such conversation) leaves [lastFailure] as it was, as a
     * fix does: kept as the last save's outcome, it took away the warning
     * of a save that really had failed.
     */
    fun renameNow(id: UUID, title: String): Boolean = queue.sync {
        lastWritten.record = null
        var read = false
        var kept = failure.capture(counts = { read }) { store.rename(id, title) { read = true } }
        val waiting = pendingSaves.records[id]
        if (waiting != null) {
            val trimmed = historyTrimmed(title)
            pendingSaves.records[id] = waiting.copy(title = trimmed, titleIsAutomatic = false)
            kept = true
        }
        if (read) catchUp(null) else catchUpAfterFix()
        kept
    }

    /**
     * A saved conversation as it will be saved, in order with the saves
     * already queued: its newer version still waiting for room (a phone too
     * full), with the name and source its save keeps from the file (see
     * [TranscriptHistoryStore.keepingSavedDetails]), or else its file, with
     * the line changes still waiting put in.
     * History shows this: read from the file alone, a word fixed while the
     * phone was full kept its old words there though the fix was called
     * done, and the person fixed the same word again.
     *
     * Throws when there is no waiting version and the file is there but
     * can't be read just now (see [TranscriptHistoryStore.loadThrowing]);
     * null when there is no such conversation, or its file is damaged for
     * good. Read as gone, the conversation open in History turned into
     * "Conversation not found" after a star or a name it refused there, as
     * on the iPhone.
     */
    @Throws(IOException::class)
    fun loadNow(id: UUID): TranscriptSessionRecord? = queue.sync {
        val waiting = pendingSaves.records[id]?.let {
            try {
                store.keepingSavedDetails(it)
            } catch (_: Exception) {
                if (it.title == "") it.copy(title = null) else it
            }
        }
        val record = waiting ?: store.loadThrowing(id) ?: return@sync null
        val texts = pendingRenames.texts.filter { it.sessionID == id }
        val stars = pendingRenames.stars.filter { it.sessionID == id }
        record.copy(
            segments = record.segments.map { line ->
                val fixed = texts.lastOrNull { it.segmentID == line.id }?.let { line.copy(text = it.text) } ?: line
                stars.lastOrNull { it.segmentID == line.id }?.let { fixed.copy(isStarred = it.starring) } ?: fixed
            },
        )
    }

    /**
     * Renames a voice across every saved conversation, queued behind the
     * saves already waiting so none of them lands the old name back.
     */
    fun renameSpeakerInBackground(oldName: String, newName: String, finished: (() -> Unit)? = null) {
        queue.async {
            lastWritten.record = null
            pendingSaves.renameSpeaker(oldName, newName)
            pendingRenames.list.add(PendingRename(oldName, newName))
            failure.capture { runRenames() }
            if (catchUp(null)) {
                failure.clear()
            }
            finished?.invoke()
        }
    }

    /**
     * A rename the disk refused part way (a full phone) left the rest of
     * the saved conversations with the old name, and the next save that
     * worked cleared the error. It stays waiting instead, is tried again
     * after every save until it goes through, and until then its error
     * is the one reported.
     */
    private fun retryRenames() {
        if (pendingRenames.list.isNotEmpty()) {
            try {
                runRenames()
            } catch (error: Exception) {
                failure.record(error.toString())
            }
        }
        for (next in pendingRenames.texts.toList()) {
            try {
                store.fixText(next.segmentID, next.sessionID, next.text)
                pendingRenames.texts.remove(next)
            } catch (error: Exception) {
                failure.record(error.toString())
            }
        }
        for (next in pendingRenames.stars.toList()) {
            try {
                store.toggleStar(next.segmentID, next.sessionID, next.starring, throwIfUnreadable = true)
                pendingRenames.stars.remove(next)
            } catch (error: Exception) {
                failure.record(error.toString())
            }
        }
    }

    /**
     * A conversation the disk refused (a full phone) was never tried
     * again: the next save of another one worked and cleared the error,
     * and the warning with it, though the refused one was never written.
     * It stays waiting instead, is tried after every save of another
     * conversation, and until it is written its error is the one reported.
     */
    private fun retrySaves(current: UUID?) {
        for ((id, record) in pendingSaves.records.toList()) {
            if (id == current) continue
            try {
                store.save(record)
                pendingSaves.records.remove(id)
            } catch (error: Exception) {
                failure.record(error.toString())
            }
        }
    }

    /**
     * Tries again everything the disk refused before, after any write:
     * a star or a rename that worked used to clear the error, and the
     * warning with it, while a conversation was still waiting. Says
     * whether nothing is left waiting.
     */
    private fun catchUp(current: UUID?): Boolean {
        retrySaves(current)
        retryRenames()
        return pendingSaves.records.isEmpty() && pendingRenames.list.isEmpty() && pendingRenames.texts.isEmpty() && pendingRenames.stars.isEmpty()
    }

    /** The waiting renames, oldest first; one refused stops the rest. */
    private fun runRenames() {
        while (pendingRenames.list.isNotEmpty()) {
            val next = pendingRenames.list.first()
            store.renameSpeaker(next.from, next.to)
            pendingRenames.list.removeAt(0)
        }
    }

    /**
     * Writes a hand-fixed line of a saved conversation. A write the disk
     * refused stays waiting, is tried again after every later write, and
     * until it goes through its error is the one reported. Whether the line
     * was found (see [write]).
     */
    fun fixTextNow(sessionID: UUID, segmentID: UUID, text: String): Boolean = queue.sync {
        lastWritten.record = null
        write(text, sessionID, segmentID)
    }

    /**
     * The caption screen's fix of a line a long quiet closed: [fixTextNow]
     * in the first of [sessionIDs] that has the line, handed in now and not
     * waited for. Waited for, each conversation tried in turn froze the
     * captions on a phone slow to write.
     */
    fun fixTextInBackground(sessionIDs: List<UUID>, segmentID: UUID, text: String) {
        queue.async {
            lastWritten.record = null
            for (sessionID in sessionIDs) if (write(text, sessionID, segmentID)) break
        }
    }

    /**
     * History's fix of a word, changing the line's words as they are when
     * the write happens. A text of that line still waiting for room has its
     * newest words: any later save of the conversation takes its place (see
     * [PendingRenames.dropTexts]). The fix changes that text, as on the
     * iPhone, and needs nothing from the file: worked out from the file's
     * words, a fix made while the file couldn't be read just now was
     * refused, though it could wait for room like the one before it.
     *
     * [WordFixResult.Saved] when it changed the line's newest words and they
     * are kept: in the file, in the waiting version, or waiting for room by
     * themselves, which History calls saved, as the iPhone does. Otherwise
     * nothing new is kept, and History says the fix was not saved; one kept
     * waiting all the same was written once there was room, and again by
     * the tap that tried once more. [WordFixResult.LineChanged] when the
     * line is gone or keeps its words, and when the version of its
     * conversation waiting for room no longer has the line (a replay took it
     * off the screen before the conversation closed): the fix was written to
     * the file and called saved, then that version was written over it
     * without the line. [WordFixResult.Unreadable] when no text of the line
     * waits and the file is there but its words couldn't be read just now:
     * History said the line changed or was gone, though the same fix went
     * through once the file could be read.
     *
     * A fix that wrote nothing (the file couldn't be read just now, has no
     * such line, or its line doesn't have the word) leaves [lastFailure] as
     * it was, as on the iPhone. Kept
     * as the last save's error, that read made the caption screen say the
     * phone was probably full though nothing had failed to save, and a line
     * that was gone took away the warning of a save that really had failed.
     */
    fun fixTextNow(sessionID: UUID, segmentID: UUID, change: (String) -> String): WordFixResult = queue.sync {
        val waiting = pendingSaves.records[sessionID]
        val index = waiting?.segments?.indexOfFirst { it.id == segmentID } ?: -1
        if (waiting != null && index < 0) {
            if (catchUp(null)) failure.clear()
            return@sync WordFixResult.LineChanged
        }
        lastWritten.record = null
        val newest = pendingRenames.texts.lastOrNull { it.sessionID == sessionID && it.segmentID == segmentID }?.text
        if (newest != null) {
            val text = change(newest)
            if (text == newest) {
                catchUpAfterFix()
                return@sync WordFixResult.LineChanged
            }
            write(text, sessionID, segmentID)
            return@sync WordFixResult.Saved
        }
        val stored = try {
            waiting ?: store.loadThrowing(sessionID)
        } catch (error: Exception) {
            return@sync WordFixResult.Unreadable
        }
        if (stored?.wordsFrozen == true) {
            val segments = stored.segments.toMutableList()
            val at = segments.indexOfFirst { it.id == segmentID }
            if (at < 0) return@sync WordFixResult.LineChanged
            val text = change(segments[at].text)
            if (text == segments[at].text) return@sync WordFixResult.LineChanged
            segments[at] = segments[at].copy(text = text)
            val edited = stored.copy(segments = segments)
            if (failure.capture { store.save(edited) }) {
                pendingSaves.records.remove(sessionID)
                catchUpAfterFix()
            } else {
                pendingSaves.records[sessionID] = edited
            }
            return@sync WordFixResult.Saved
        }
        var fixed: String? = null
        var changed: Boolean? = null
        val fix = { now: String -> change(now).also { fixed = it; changed = it != now } }
        var done = false
        val written = failure.capture(counts = { changed == true }) { done = store.fixText(segmentID, sessionID, fix) }
        if (waiting != null) {
            val segments = waiting.segments.toMutableList()
            segments[index] = segments[index].copy(text = fix(segments[index].text))
            pendingSaves.records[sessionID] = waiting.copy(segments = segments)
            done = true
        } else if (!written) {
            if (changed != true) {
                catchUpAfterFix()
                return@sync if (changed == null) WordFixResult.Unreadable else WordFixResult.LineChanged
            }
            fixed?.let { pendingRenames.texts.add(PendingText(sessionID, segmentID, it)) }
            done = true
        }
        catchUpAfterFix()
        if (done && changed == true) WordFixResult.Saved else WordFixResult.LineChanged
    }

    /**
     * A line's new words, in the file and in the version of its
     * conversation waiting for room when that has the line; refused with
     * neither, they wait for room by themselves. An older text of the line
     * still waiting goes either way: once there was room it was written
     * after this one and brought the old words back. Whether the line was
     * found, in the file or in the waiting version.
     *
     * Words that wrote nothing (no such conversation or line, or the line
     * has them already) leave [lastFailure] as it was, as a History fix
     * does. The caption screen tries each closed conversation in turn, and
     * each one without the line took away the warning of a write that had
     * really been refused, while the phone was still full.
     */
    private fun write(text: String, sessionID: UUID, segmentID: UUID): Boolean {
        if (pendingSaves.records[sessionID]?.wordsFrozen == true) return false
        var found = false
        var changed = false
        val written = failure.capture(counts = { changed }) {
            store.fixText(segmentID, sessionID) { now -> text.also { found = true; changed = it != now } }
        }
        pendingRenames.texts.removeAll { it.sessionID == sessionID && it.segmentID == segmentID }
        val waiting = pendingSaves.records[sessionID]
        val index = waiting?.segments?.indexOfFirst { it.id == segmentID } ?: -1
        if (waiting != null && index >= 0) {
            val segments = waiting.segments.toMutableList()
            segments[index] = segments[index].copy(text = text)
            pendingSaves.records[sessionID] = waiting.copy(segments = segments)
            found = true
        } else if (!written) {
            pendingRenames.texts.add(PendingText(sessionID, segmentID, text))
        }
        catchUpAfterFix()
        return found
    }

    /**
     * [catchUp] after a fix, or after a star or a name that wrote nothing.
     * When something waited for room and all of it is written now, there is
     * room again, and the error of the write that left it waiting is gone:
     * kept, the caption screen still said the phone was probably full until
     * the next save. With nothing waiting, an earlier error stays as it was.
     */
    private fun catchUpAfterFix() {
        val waited = pendingSaves.records.isNotEmpty() || pendingRenames.list.isNotEmpty() || pendingRenames.texts.isNotEmpty() || pendingRenames.stars.isNotEmpty()
        if (catchUp(null) && waited) failure.clear()
    }

    /**
     * Stars or unstars a line of a saved conversation, in order with the
     * saves already queued. Null when the line wasn't found or couldn't be
     * saved.
     *
     * A newer version of the conversation still waiting for room takes the
     * same state: starring only the older file on disk was undone when the
     * waiting one was written over it. The tap follows the conversation as
     * History shows it (see [loadNow]): the waiting version when it has the
     * line, and the file then takes the waiting version's new state. Toggled
     * on its own, a file without the waiting version's star got the star
     * back when History offered to take it off. A file the disk still
     * refuses gives the waiting version the star when
     * [keepingRefused] (the caption screen, whose star shows from memory and
     * is saved once there is room). History passes false: the person is told
     * the star didn't change, so it mustn't turn up once there is room, or
     * be undone by the tap that tries again. With [to], the line takes that
     * state instead: the starred lines list shows the files' stars, and its
     * Remove the star, followed as a tap, put the star back on a line the
     * waiting version had none on. A line only the waiting version has is
     * not in the file, which then had nothing to refuse: History's star was
     * called saved while it only waited. Without [keepingRefused] the
     * waiting version is written first, and the star is refused while that
     * version still can't be.
     *
     * A star that wrote nothing (the file couldn't be read just now, or has
     * no such line) leaves [lastFailure] as it was, as a fix does: kept as
     * the last save's outcome, it took away the warning of a save that
     * really had failed, while the phone was still full.
     */
    fun toggleStarNow(sessionID: UUID, segmentID: UUID, keepingRefused: Boolean = true, to: Boolean? = null): Boolean? =
        queue.sync { toggleStarOnQueue(sessionID, segmentID, keepingRefused, to) }

    /**
     * [toggleStarNow] handed in now, so every save asked after this call
     * lands after it; the function returned waits for it. History takes a
     * refused star back this way, from the main thread, in a conversation
     * Clear captions took off the screen meanwhile.
     */
    fun toggleStarInTurn(sessionID: UUID, segmentID: UUID, keepingRefused: Boolean, to: Boolean): () -> Boolean? =
        queue.queued { toggleStarOnQueue(sessionID, segmentID, keepingRefused, to) }

    /**
     * The caption screen's star of a line a long quiet closed:
     * [toggleStarNow] giving the line [to], in the first of [sessionIDs]
     * whose file has it, handed in now and not waited for. The screen shows
     * the star from memory, and on a phone slow to write it froze while the
     * star was written.
     */
    fun toggleStarInBackground(sessionIDs: List<UUID>, segmentID: UUID, to: Boolean) {
        queue.async {
            for (sessionID in sessionIDs) if (toggleStarOnQueue(sessionID, segmentID, keepingRefused = true, to = to) != null) break
        }
    }

    /**
     * [toggleStarNow]'s work. A star the disk refuses with no waiting version
     * of its line waits for room by itself when [keepingRefused], as a text
     * fix does: History took a refused star back after Clear captions had
     * saved its conversation with it, and the star came back once there was
     * room. Written by the catch-up right after, by itself or in the waiting
     * version of its conversation, with nothing left waiting, it leaves no
     * error: the caption screen said the phone was probably full until the
     * next save.
     *
     * A star of a line that already has one waiting takes its place even
     * when the file couldn't be read just now: the read took the line for
     * gone, and the older one, written once there was room, undid this one.
     * History ([keepingRefused] false) keeps the lenient read, and is told
     * the star didn't change.
     */
    private fun toggleStarOnQueue(sessionID: UUID, segmentID: UUID, keepingRefused: Boolean, to: Boolean?): Boolean? {
        lastWritten.record = null
        val sameLine = { star: PendingStar -> star.sessionID == sessionID && star.segmentID == segmentID }
        val starring = to ?: pendingRenames.stars.lastOrNull(sameLine)?.let { !it.starring }
            ?: pendingSaves.records[sessionID]?.segments?.firstOrNull { it.id == segmentID }?.let { !it.isStarred }
        var result: Boolean? = null
        val star = { failure.capture(counts = { succeeded -> !succeeded || result != null }) { result = store.toggleStar(segmentID, sessionID, starring) } }
        var reached = star()
        if (reached && result == null && !keepingRefused && pendingSaves.records[sessionID]?.segments?.any { it.id == segmentID } == true) {
            catchUp(null)
            if (pendingSaves.records.containsKey(sessionID)) return null
            reached = star()
        }
        val counted = !reached || result != null
        val waiting = pendingSaves.records[sessionID]
        if ((reached || keepingRefused) && waiting != null) {
            val index = waiting.segments.indexOfFirst { it.id == segmentID }
            if (index >= 0) {
                val line = waiting.segments[index]
                val starred = result ?: to ?: !line.isStarred
                val segments = waiting.segments.toMutableList()
                segments[index] = line.copy(isStarred = starred)
                pendingSaves.records[sessionID] = waiting.copy(segments = segments)
                result = starred
            }
        }
        if (reached && result != null) pendingRenames.stars.removeAll(sameLine)
        val replacing = reached && result == null && pendingRenames.stars.any(sameLine)
        if ((!reached || replacing) && keepingRefused && result == null && starring != null) {
            pendingRenames.stars.removeAll(sameLine)
            pendingRenames.stars += PendingStar(sessionID, segmentID, starring)
            result = starring
        }
        val keptThoughRefused = !reached && keepingRefused && result != null
        if (!counted) {
            catchUpAfterFix()
        } else if (catchUp(null) && keptThoughRefused) {
            failure.clear()
        }
        return result
    }

    /**
     * Deletes a conversation after any autosave of it already queued, so
     * that autosave can't write it back a moment after it was deleted.
     */
    fun deleteNow(id: UUID) = deleteNow(id, null, 0.0)

    fun deleteNow(id: UUID, journal: SessionJournal?, deletedAt: Double, clips: ProblemAudioStore? = null) {
        queue.sync {
            store.delete(id, journal, deletedAt, clips, log)
            lastWritten.record = null
            pendingSaves.records.remove(id)
            pendingRenames.texts.removeAll { it.sessionID == id }
            pendingRenames.stars.removeAll { it.sessionID == id }
            // Deleting the one conversation that could not be written left
            // the warning up until the next save, while captions were stopped
            // for good.
            if (pendingSaves.records.isEmpty() && pendingRenames.list.isEmpty() && pendingRenames.texts.isEmpty() && pendingRenames.stars.isEmpty()) {
                failure.clear()
            }
        }
    }

    /** Deletes every conversation, after the saves already queued. */
    fun deleteAllNow() = deleteAllInTurn()()

    /**
     * [deleteAllNow] handed in now, so every save asked after this call
     * lands after the deletion; the function returned waits for it. The
     * sound in [clips] is set aside first: were the app ended in between, no
     * clip could outlive the words. When that fails the words still go.
     */
    fun deleteAllInTurn(clips: ProblemAudioStore? = null): () -> Unit = queue.queued {
        clips?.catchUp()
        lastWritten.record = null
        pendingSaves.records.clear()
        store.deleteAll()
        if (clips != null) store.removeSound(clips)
        pendingRenames.list.clear()
        pendingRenames.texts.clear()
        pendingRenames.stars.clear()
        failure.clear()
    }

    /**
     * Deletes conversations that have outlived the retention setting,
     * after the saves already queued. Returns how many were deleted. One
     * with a star or a newer version still waiting for room is kept: judged
     * by its old file, it was deleted star and all, or came back without its
     * sound. The caption lines a marked problem kept of a deleted
     * conversation leave [journal] too, and its sound leaves [clips], as does
     * any clip that is itself too old.
     */
    fun deleteExpiredNow(retention: HistoryRetention, now: Double, protecting: Set<UUID>, journal: SessionJournal? = null, clips: ProblemAudioStore? = null): Int {
        val cutoff = retention.cutoff(now) ?: run {
            if (journal != null) store.retryJournalCleanup(journal, log)
            if (clips != null) store.removeSound(clips)
            return 0
        }
        return queue.sync {
            lastWritten.record = null
            val waiting = pendingSaves.records.keys + pendingRenames.stars.filter { it.starring }.map { it.sessionID }
            store.deleteConversations(cutoff, protecting + waiting, journal, clips, log)
        }
    }

    /** Returns once every queued save has been written. */
    fun waitUntilIdle() {
        queue.sync {}
    }

    /**
     * Runs [then] on the writer's thread once everything handed in before
     * it is done, without waiting for it here: the caption screen hears
     * back this way from the saves it hands in and does not wait for.
     */
    fun whenWritten(then: () -> Unit) {
        queue.async(then)
    }

    private class FailureBox {
        private val lock = Any()
        private var stored: String? = null

        val value: String? get() = synchronized(lock) { stored }

        fun record(error: String) {
            synchronized(lock) { stored = error }
        }

        fun clear() {
            synchronized(lock) { stored = null }
        }

        /**
         * Runs [work], keeps its error (or that there was none), and returns
         * whether it succeeded. When [counts], asked once [work] is done with
         * whether it succeeded, says it only read, the error kept before
         * stays as it was.
         */
        fun capture(counts: (Boolean) -> Boolean = { true }, work: () -> Any?): Boolean {
            val outcome: String? = try {
                work()
                null
            } catch (error: Exception) {
                error.toString()
            }
            if (counts(outcome == null)) synchronized(lock) { stored = outcome }
            return outcome == null
        }
    }

    private class PendingRename(val from: String, val to: String)

    private class PendingText(val sessionID: UUID, val segmentID: UUID, val text: String)

    private class PendingStar(val sessionID: UUID, val segmentID: UUID, val starring: Boolean)

    /** Voice renames, line-text fixes and stars not yet written to every saved conversation. Only touched on the writer's queue. */
    private class PendingRenames {
        val list = ArrayList<PendingRename>()
        val texts = ArrayList<PendingText>()
        val stars = ArrayList<PendingStar>()

        /**
         * A save of a conversation, written or left waiting, is newer than any
         * text or star of its lines still waiting: that text was written after
         * it once there was room, and History's next fix started from the
         * older words.
         */
        fun dropTexts(record: TranscriptSessionRecord) {
            val lines = record.segments.mapTo(HashSet()) { it.id }
            texts.removeAll { it.sessionID == record.id && it.segmentID in lines }
            stars.removeAll { it.sessionID == record.id && it.segmentID in lines }
        }
    }

    /** Conversations the disk refused, waiting to be written. Only touched on the writer's queue. */
    private class PendingSaves {
        val records = LinkedHashMap<UUID, TranscriptSessionRecord>()

        /**
         * A voice renamed while they wait would otherwise come back under the
         * old name when they are finally written.
         */
        fun renameSpeaker(oldName: String, newName: String) {
            for ((id, record) in records.toList()) {
                records[id] = record.copy(
                    segments = record.segments.map { if (it.speakerName == oldName) it.copy(speakerName = newName) else it },
                )
            }
        }
    }

    /**
     * The conversation as the writer last wrote it; null after a failure or
     * anything else that changed history. Only touched on the writer's queue.
     */
    private class WrittenRecord {
        var record: TranscriptSessionRecord? = null
    }
}
