package com.arbelonson.ozen.core

import java.io.File
import java.io.IOException
import java.net.URI
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.locks.ReentrantLock

data class PhoneModelSource(
    val url: URI,
    val bytes: Long,
    val sha256: String,
    val companions: List<PhoneModelSource> = emptyList(),
) {
    fun installedAt(path: File): Boolean =
        if (companions.isEmpty()) path.isFile else files.all { path.resolve(it.name).isFile }

    val totalBytes: Long get() = bytes + companions.sumOf { it.bytes }
    val name: String get() = url.path.substringAfterLast('/')
    val files: List<PhoneModelSource> get() = listOf(this) + companions
}

class PhoneModelDownloader(val file: File, val source: PhoneModelSource, private val fetcher: ReleaseFileFetching) {
    class ChecksumMismatch(name: String) : IOException("$name did not arrive as published")

    val part: File get() = File(file.path + ".part")

    private val bundled get() = source.companions.isNotEmpty()

    val installed: Boolean get() = source.installedAt(file)

    fun pendingMegabytes(): Int? {
        if (installed) return null
        val left = source.totalBytes - resumeFrom()
        return if (left <= 0) null else ((left + 999_999) / 1_000_000).toInt()
    }

    fun shortfallMegabytes(availableBytes: Long?): Int? = StorageSpaceGate.shortfallMegabytes(pendingMegabytes() ?: 0, availableBytes)

    fun download(checking: () -> Unit = {}, progress: (Double) -> Unit) {
        val lock = locks.computeIfAbsent(file.absolutePath) { ReentrantLock() }
        while (!lock.tryLock(WAIT_STEP_MILLIS, TimeUnit.MILLISECONDS)) progress(fraction(resumeFrom()))
        try {
            if (installed) {
                progress(1.0)
                return
            }
            if (bundled) fetchBundle(checking, progress) else fetch(checking, progress)
        } finally {
            lock.unlock()
        }
    }

    /** Removes a model file that is not the file published (wrong size, then wrong checksum, or unreadable); false when it is fine (a file already found fine is not read again while its size and modification time are unchanged), not there, or could not be removed. */
    fun removeIfDamaged(): Boolean {
        val lock = locks.computeIfAbsent(file.absolutePath) { ReentrantLock() }
        lock.lock()
        try {
            if (bundled) {
                if (!file.exists() || source.files.all { checked(it) }) return false
                return file.removeModel()
            }
            if (!file.isFile) return false
            val memo = CheckedModelMemo(file, source.sha256, source.bytes)
            if (memo.isKnownGood()) return false
            if (!damaged()) {
                memo.rememberGood()
                return false
            }
            memo.forget()
            return file.delete()
        } finally {
            lock.unlock()
        }
    }

    private fun memo(item: PhoneModelSource) = CheckedModelMemo(file.resolve(item.name), item.sha256, item.bytes)

    private fun checked(item: PhoneModelSource): Boolean {
        val path = file.resolve(item.name)
        val memo = memo(item)
        if (path.isFile && memo.isKnownGood()) return true
        if (!matches(path, item)) return false
        memo.rememberGood()
        return true
    }

    private fun matches(path: File, item: PhoneModelSource): Boolean =
        path.isFile && path.length() == item.bytes && fetcher.sha256(path).equals(item.sha256, ignoreCase = true)

    private fun fetchBundle(checking: () -> Unit, progress: (Double) -> Unit) {
        if (file.exists() && !file.removeModel()) throw IOException("could not remove incomplete ${file.name}")
        part.mkdirs()
        var done = 0L
        for (item in source.files) {
            val target = part.resolve(item.name)
            if (target.length() > item.bytes) target.delete()
            val from = target.length()
            done += from
            progress(fraction(done))
            if (from < item.bytes) {
                fetcher.fetch(item.url, from, target) { bytes ->
                    done += bytes
                    progress(fraction(done))
                }
            }
        }
        checking()
        for (item in source.files) {
            val target = part.resolve(item.name)
            if (!matches(target, item)) {
                target.delete()
                throw ChecksumMismatch(item.name)
            }
        }
        if (!part.renameTo(file)) throw IOException("could not publish ${file.name}")
        source.files.forEach { memo(it).rememberGood() }
        progress(1.0)
    }

    private fun damaged(): Boolean {
        if (file.length() != source.bytes) return true
        return try {
            !fetcher.sha256(file).equals(source.sha256, ignoreCase = true)
        } catch (unreadable: IOException) {
            true
        }
    }

    private fun fetch(checking: () -> Unit, progress: (Double) -> Unit) {
        file.absoluteFile.parentFile?.mkdirs()
        val from = resumeFrom()
        if (from == 0L) part.delete()
        var done = from
        progress(fraction(done))
        if (from < source.bytes) {
            fetcher.fetch(source.url, from, part) { bytes ->
                done += bytes
                progress(fraction(done))
            }
        }
        checking()
        if (part.length() != source.bytes || !fetcher.sha256(part).equals(source.sha256, ignoreCase = true)) {
            part.delete()
            throw ChecksumMismatch(file.name)
        }
        if (!part.renameTo(file)) throw IOException("could not name ${file.name}")
        progress(1.0)
    }

    private fun resumeFrom(): Long = if (bundled) {
        source.files.sumOf { item -> part.resolve(item.name).length().takeIf { it <= item.bytes } ?: 0L }
    } else part.length().takeIf { part.isFile && it <= source.bytes } ?: 0

    private fun fraction(done: Long): Double = if (source.totalBytes <= 0) 1.0 else (done.toDouble() / source.totalBytes).coerceIn(0.0, 1.0)

    companion object {
        private const val WAIT_STEP_MILLIS = 100L
        private val locks = ConcurrentHashMap<String, ReentrantLock>()

        fun ifNotDownloading(file: File, action: () -> Unit): Boolean {
            val lock = locks.computeIfAbsent(file.absolutePath) { ReentrantLock() }
            if (!lock.tryLock()) return false
            try {
                action()
            } finally {
                lock.unlock()
            }
            return true
        }
    }
}
