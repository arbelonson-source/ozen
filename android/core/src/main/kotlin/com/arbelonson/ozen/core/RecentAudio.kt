package com.arbelonson.ozen.core

import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption.NOFOLLOW_LINKS
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeParseException
import java.util.Locale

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
    val isEmpty: Boolean get() = count == 0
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
 * Saved clips of a marked problem. The iOS app also excludes the folder from
 * cloud and computer backups; on Android the app must keep [directory] out of
 * backups itself (a no-backup directory or backup rules).
 */
class ProblemAudioStore(val directory: File, val keep: Int = 5) {
    @Volatile private var deletions = 0L

    // Mark on the UI thread, write on the worker. Delete all either removes
    // a completed write or prevents an older mark from recreating the clip.
    fun pendingSave(samples: FloatArray, sampleRate: Int, at: Instant): () -> File? {
        if (samples.isEmpty()) return { null }
        val atMark = deletions
        return {
            synchronized(this) {
                if (atMark == deletions) save(samples, sampleRate, at) else null
            }
        }
    }

    fun save(samples: FloatArray, sampleRate: Int, at: Instant): File? {
        if (samples.isEmpty()) return null
        val file = File(directory, "problem-${nameFormatter().format(at.atZone(ZoneId.systemDefault()))}.wav")
        try {
            directory.mkdirs()
            PrivateFileWrites.write(file, WAVFile.pcm16(samples, sampleRate))
        } catch (_: IOException) {
            return null
        }
        // Never the clip just written: names follow the local clock, and one
        // set back (daylight saving ending, a flight west) names it oldest.
        for (old in clips().filter { it.name != file.name }.drop(maxOf(keep - 1, 0))) {
            old.delete()
        }
        return file
    }

    private fun isClip(name: String): Boolean = name.startsWith("problem-") && name.endsWith(".wav")

    fun clips(): List<File> {
        if (!Files.isDirectory(directory.toPath(), NOFOLLOW_LINKS)) return emptyList()
        val names = directory.list()?.toList() ?: emptyList()
        return names.filter(::isClip)
            .sortedDescending()
            .map { File(directory, it) }
            .filter { Files.isRegularFile(it.toPath(), NOFOLLOW_LINKS) }
    }

    fun remove(file: File) {
        file.delete()
    }

    // An unreadable folder must leave Delete all available for another try.
    fun hasPendingDeletion(): Boolean = deletionTargets()?.isNotEmpty() ?: true

    private fun deletionTargets(): List<File>? = try {
        val folder = directory.toPath()
        when {
            Files.notExists(folder, NOFOLLOW_LINKS) -> emptyList()
            !Files.isDirectory(folder, NOFOLLOW_LINKS) -> null
            else -> directory.listFiles()?.filter { file ->
                isClip(file.name) || (file.name.startsWith("private-") && file.name.endsWith(".tmp"))
            }
        }
    } catch (_: SecurityException) {
        null
    }

    /**
     * Every clip, for "delete all saved conversations": a clip is her
     * voice, and deleting everything must not leave it behind - nor the
     * copy a save the system cut short left in the folder.
     */
    @Synchronized
    fun deleteAll() {
        deletions++
        val files = deletionTargets() ?: throw IOException("Could not list problem clips")
        var failed = false
        for (file in files) {
            try {
                val path = file.toPath()
                if (Files.isRegularFile(path, NOFOLLOW_LINKS)) Files.deleteIfExists(path)
                else if (!Files.notExists(path, NOFOLLOW_LINKS)) failed = true
            } catch (_: IOException) {
                failed = true
            } catch (_: SecurityException) {
                failed = true
            }
        }
        if (failed) throw IOException("Could not delete all problem clips")
    }

    /**
     * Clips are her voice: they follow the same "delete after" choice as
     * her saved conversations instead of staying on the phone for good.
     * [olderThan] is a cutoff in seconds since 1970.
     */
    fun deleteClips(olderThan: Double): Int {
        val formatter = nameFormatter()
        var deleted = 0
        for (clip in clips()) {
            val stamp = clip.name.removeSuffix(".wav").removePrefix("problem-")
            val instant = try {
                LocalDateTime.parse(stamp, formatter).atZone(ZoneId.systemDefault()).toInstant()
            } catch (_: DateTimeParseException) {
                continue
            }
            if (instant.toEpochMilli() / 1000.0 >= olderThan) continue
            if (clip.delete()) deleted += 1
        }
        return deleted
    }

    private fun nameFormatter(): DateTimeFormatter = DateTimeFormatter.ofPattern("yyyy-MM-dd-HHmmss", Locale.ROOT)
}
