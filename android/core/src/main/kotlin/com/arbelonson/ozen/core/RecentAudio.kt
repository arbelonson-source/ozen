package com.arbelonson.ozen.core

import java.io.File
import java.io.IOException
import java.io.UncheckedIOException
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.nio.file.NoSuchFileException
import java.nio.file.Path
import java.nio.file.StandardCopyOption
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.util.Locale
import java.util.UUID
import java.util.concurrent.atomic.AtomicLong

/**
 * The last stretch of sound, newest samples kept and oldest dropped, so a
 * marked problem can be saved with the audio that led up to it. Not thread
 * safe; the caller serialises access.
 */
class RecentAudio(seconds: Double, sampleRate: Double) {
    val capacity: Int = maxOf(1, (seconds * sampleRate).toInt())
    private val storage = FloatArray(capacity)
    private var next = 0
    private var isFull = false

    val count: Int get() = if (isFull) capacity else next

    /** Every sample ever appended, cleared ones too: a position in the sound heard so far. A Long, as 16 kHz passes Int's range in about 37 hours. */
    var totalAppended = 0L
        private set

    fun append(samples: FloatArray) {
        totalAppended += samples.size
        val tail = if (samples.size > capacity) samples.copyOfRange(samples.size - capacity, samples.size) else samples
        if (tail.isEmpty()) return
        val sanitized = FloatArray(tail.size) { if (tail[it].isFinite()) tail[it] else 0f }
        val firstCount = minOf(sanitized.size, capacity - next)
        sanitized.copyInto(storage, next, 0, firstCount)
        val secondCount = sanitized.size - firstCount
        if (secondCount > 0) {
            sanitized.copyInto(storage, 0, firstCount, sanitized.size)
            next = secondCount
            isFull = true
        } else {
            next += firstCount
            if (next == capacity) {
                next = 0
                isFull = true
            }
        }
    }

    fun samples(): FloatArray {
        if (!isFull) return storage.copyOfRange(0, next)
        return storage.copyOfRange(next, capacity) + storage.copyOfRange(0, next)
    }

    /** What was heard from [since] on, at most the newest [maxSamples] of it, and only what is still kept. */
    fun tail(since: Long, maxSamples: Int): FloatArray {
        val wanted = minOf(maxOf(totalAppended - since, 0L), maxSamples.toLong(), count.toLong()).toInt()
        if (wanted <= 0) return FloatArray(0)
        val all = samples()
        return all.copyOfRange(all.size - wanted, all.size)
    }

    fun clear() {
        next = 0
        isFull = false
    }
}

/**
 * Saved clips of marked problems. Each conversation's clips lie in a folder
 * named by its ID. Clips of older versions lie loose beside those folders
 * and keep only their own deletion. The iOS app also excludes the folder
 * from cloud and computer backups; on Android the app must keep [directory]
 * out of backups itself (a no-backup directory or backup rules).
 *
 * Before a conversation's words are removed, its folder is renamed to
 * `deleted-…`. What lies in such a folder is nobody's: it goes at once, or
 * at a later sweep when the phone refused or the app was ended.
 *
 * Words never wait for the sound: should the phone refuse to move it, they go
 * and the request stays in a file beside the folder (see [owed]). Until that
 * file is gone no clip is written that carrying it out would remove.
 */
class ProblemAudioStore(val directory: File, val keep: Int = 5) {
    private val starts = AtomicLong()
    private var setAsideFor = 0L
    private val owedHere = HashSet<String>()

    /**
     * Requests whose words could not be removed. While the file of one stays,
     * nothing carries it out, and no clip is added that it would take once
     * the app opens again.
     */
    private val withdrawn = HashSet<String>()

    /** The conversations deleted since the app opened: a clip still waiting to be written must not bring the sound of one back. */
    private val deleted = HashSet<UUID>()

    /**
     * Delete all begins: what was marked until now goes, and what is marked
     * from now on stays. For the main thread, as the next conversation
     * starts, so it only counts. [catchUp] does the work.
     */
    fun startOver() {
        starts.incrementAndGet()
    }

    // Mark on the UI thread, write on the worker. Delete all either removes
    // a completed write or prevents an older mark from recreating the clip.
    fun pendingSave(samples: FloatArray, sampleRate: Int, at: Instant, conversation: UUID? = null): () -> File? {
        if (samples.isEmpty()) return { null }
        val atMark = starts.get()
        return { write(samples, sampleRate, at, conversation, atMark) }
    }

    /** [conversation] is the one the sound was heard in. */
    fun save(samples: FloatArray, sampleRate: Int, at: Instant, conversation: UUID? = null): File? =
        pendingSave(samples, sampleRate, at, conversation)()

    @Synchronized
    private fun write(samples: FloatArray, sampleRate: Int, at: Instant, conversation: UUID?, atMark: Long): File? {
        if (conversation in deleted) return null
        emptyTrash()
        val owed = owed() ?: return null
        // Only now: a Delete all that began meanwhile may have been carried
        // out just above, and nothing would remove an older mark after that.
        if (atMark != starts.get() || ALL in owed || conversation?.let(::nameOf) in owed) return null
        val folder = conversation?.let { File(directory, nameOf(it)) } ?: directory
        val file = File(folder, "problem-${nameFormatter().format(at.atZone(ZoneId.systemDefault()))}.wav")
        try {
            folder.mkdirs()
            PrivateFileWrites.write(file, WAVFile.pcm16(samples, sampleRate))
        } catch (_: IOException) {
            return null
        }
        // Never the clip just written: names follow the local clock, and one
        // set back (daylight saving ending, a flight west) names it oldest.
        for (old in clips().filter { it != file }.drop(maxOf(keep - 1, 0))) remove(old)
        return file
    }

    private fun isClip(file: File): Boolean = file.name.startsWith("problem-") && file.name.endsWith(".wav")

    private fun nameOf(conversation: UUID): String = conversation.toString().uppercase(Locale.ROOT)

    private fun isConversation(file: File): Boolean = isId(file.name)

    private fun isTrash(file: File): Boolean = file.name.startsWith(TRASH) && isId(file.name.removePrefix(TRASH))

    private fun isId(name: String): Boolean = name.length == 36 && try {
        UUID.fromString(name)
        true
    } catch (_: IllegalArgumentException) {
        false
    }

    // A missing folder is empty. An unreadable one must still offer a retry.
    private fun entries(folder: File): List<File>? = try {
        val path = folder.toPath()
        when {
            Files.notExists(path, NOFOLLOW_LINKS) -> emptyList()
            !Files.isDirectory(path, NOFOLLOW_LINKS) -> null
            else -> folder.listFiles()?.toList()
        }
    } catch (_: SecurityException) {
        null
    }

    /** Newest first. */
    @Synchronized
    fun clips(): List<File> {
        val loose = entries(directory).orEmpty()
        return (loose + loose.filter(::isConversation).flatMap { entries(it).orEmpty() })
            .filter { isClip(it) && Files.isRegularFile(it.toPath(), NOFOLLOW_LINKS) }
            .sortedWith(compareByDescending<File> { it.name }.thenByDescending { it.path })
    }

    @Synchronized
    fun remove(file: File) {
        deleteFile(file)
    }

    private fun deleteFile(file: File): Boolean = try {
        val path = file.toPath()
        if (Files.isRegularFile(path, NOFOLLOW_LINKS)) {
            Files.deleteIfExists(path)
            // Only a conversation's folder that is empty now goes with it.
            file.parentFile?.takeIf(::isConversation)?.delete()
            true
        } else {
            Files.notExists(path, NOFOLLOW_LINKS)
        }
    } catch (_: IOException) {
        false
    } catch (_: SecurityException) {
        false
    }

    private fun request(what: String) = File(directory.absoluteFile.parentFile, "${directory.name}.delete-$what")

    /**
     * The deletions still to be carried out: [ALL], or the ID of one
     * conversation. Each is a file beside the folder, and kept in memory
     * should the phone refuse the file. Null when the phone can't tell.
     */
    private fun owed(): Set<String>? {
        val beside = request("").parentFile
        val names = try {
            if (Files.notExists(beside.toPath())) emptyList() else beside.list()?.toList()
        } catch (_: SecurityException) {
            null
        } ?: return null
        return owedHere + names.filter { it.startsWith(request("").name) }.map { it.removePrefix(request("").name) }.filter { it == ALL || isId(it) }
    }

    private fun owe(what: String) {
        owedHere += what
        try {
            request(what).createNewFile()
        } catch (_: IOException) {
        } catch (_: SecurityException) {
        }
    }

    private fun settle(what: String): Boolean = try {
        Files.deleteIfExists(request(what).toPath())
        owedHere -= what
        withdrawn -= what
        true
    } catch (_: IOException) {
        false
    } catch (_: SecurityException) {
        false
    }

    /**
     * Carries out the deletions still owed, and returns what is left of
     * them. Also the first step of a Delete all that has begun (see
     * [startOver]), before any words go.
     */
    @Synchronized
    internal fun catchUp(): Set<String>? {
        val start = starts.get()
        if (setAsideFor != start || owed()?.contains(ALL) == true) {
            val entries = entries(directory)
            entries.orEmpty().filter(::isClip).forEach(::deleteFile)
            val moved = entries != null && entries.filter(::isConversation).map { moveToTrash(it.name) }.all { it }
            if (moved) settle(ALL) else owe(ALL)
            setAsideFor = start
        }
        for (id in owed().orEmpty() - ALL) if (id in withdrawn || moveToTrash(id)) settle(id)
        return owed()
    }

    /** Takes a conversation's sound out of use before its words go. */
    @Synchronized
    internal fun discard(conversation: UUID) {
        deleted += conversation
        withdrawn -= nameOf(conversation)
        if (!moveToTrash(nameOf(conversation))) owe(nameOf(conversation))
    }

    /**
     * Its words could not be removed after all: its sound comes back, and it
     * can be marked again. False when the sound can't come back: then the
     * next sweep takes it.
     */
    @Synchronized
    internal fun restore(conversation: UUID): Boolean {
        val name = nameOf(conversation)
        deleted -= conversation
        owedHere -= name
        withdrawn += name
        settle(name)
        return move(TRASH + name, name)
    }

    private fun moveToTrash(name: String): Boolean = move(name, TRASH + name)

    private fun move(from: String, to: String): Boolean = try {
        if (Files.isDirectory(directory.toPath(), NOFOLLOW_LINKS)) {
            Files.move(File(directory, from).toPath(), File(directory, to).toPath(), StandardCopyOption.ATOMIC_MOVE)
        }
        true
    } catch (_: NoSuchFileException) {
        true
    } catch (_: IOException) {
        false
    } catch (_: SecurityException) {
        false
    }

    /** Removes what is nobody's any more: the sound of deleted conversations and copies of writes that were cut short. False when some of it stays. */
    @Synchronized
    internal fun emptyTrash(): Boolean {
        val settled = catchUp()?.isEmpty() == true
        val entries = entries(directory) ?: return false
        val folders = entries.filter { isConversation(it) && Files.isDirectory(it.toPath(), NOFOLLOW_LINKS) }
        val copies = (listOf(directory) + folders).flatMap(PrivateFileWrites::leftovers)
        return (entries.filter(::isTrash).map(::deleteTree) + copies.map(::deleteFile)).all { it } && settled
    }

    private fun deleteTree(folder: File): Boolean = try {
        // Without FOLLOW_LINKS a link is removed itself, never what it leads to.
        val paths = Files.walk(folder.toPath()).use { found -> found.toArray().map { it as Path } }
        paths.asReversed().map { path -> runCatching { Files.delete(path) }.isSuccess }.all { it }
    } catch (_: IOException) {
        false
    } catch (_: UncheckedIOException) {
        false
    } catch (_: SecurityException) {
        false
    }

    // An unreadable folder must leave Delete all available for another try.
    @Synchronized
    fun hasPendingDeletion(): Boolean {
        val entries = entries(directory) ?: return true
        return owed()?.isEmpty() != true || entries.any { isClip(it) || isConversation(it) || isTrash(it) } || PrivateFileWrites.leftovers(directory).isNotEmpty()
    }

    /**
     * Every clip, for "delete all saved conversations": a clip is her
     * voice, and deleting everything must not leave it behind - nor the
     * copy a save the system cut short left in the folder.
     */
    @Synchronized
    fun deleteAll() {
        startOver()
        finishDeleteAll()
    }

    /** The last step of Delete all. What was marked since it began stays. Throws when something older is left. */
    @Synchronized
    fun finishDeleteAll() {
        if (!emptyTrash() || entries(directory).orEmpty().any(::isClip)) throw IOException("Could not delete all problem clips")
    }

    /**
     * Clips are her voice: they follow the same "delete after" choice as
     * her saved conversations instead of staying on the phone for good.
     * [olderThan] is a cutoff in seconds since 1970.
     */
    @Synchronized
    fun deleteClips(olderThan: Double): Int = clips(olderThan).count(::deleteFile)

    internal fun clips(olderThan: Double): List<File> {
        val formatter = nameFormatter()
        return clips().filter { clip ->
            try {
                val at = LocalDateTime.parse(clip.name.removeSuffix(".wav").removePrefix("problem-"), formatter)
                at.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli() / 1000.0 < olderThan
            } catch (_: DateTimeParseException) {
                false
            }
        }
    }

    private fun nameFormatter(): DateTimeFormatter = DateTimeFormatter.ofPattern("yyyy-MM-dd-HHmmss", Locale.ROOT)

    private companion object {
        const val TRASH = "deleted-"
        const val ALL = "all"
    }
}
