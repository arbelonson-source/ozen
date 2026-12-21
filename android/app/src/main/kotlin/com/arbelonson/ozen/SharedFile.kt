package com.arbelonson.ozen

import java.io.File
import java.util.UUID

internal object SharedFile {
    private const val SHARE_GRACE_MILLIS = 5L * 60 * 1_000
    private const val KEEP_MILLIS = 24L * 60 * 60 * 1_000

    @Synchronized
    fun create(cache: File, fileName: String, now: Long = System.currentTimeMillis()): File {
        val folder = File(cache, CaptionSession.SHARED_FOLDER)
        prune(folder, now - KEEP_MILLIS)
        val own = File(folder, UUID.randomUUID().toString())
        own.mkdirs()
        return File(own, fileName)
    }

    @Synchronized
    fun pruneAfterExpiry(folder: File) {
        prune(folder, System.currentTimeMillis() - SHARE_GRACE_MILLIS)
        folder.delete()
    }

    private fun prune(folder: File, cutoff: Long) {
        folder.listFiles()?.forEach { if (it.lastModified() < cutoff) it.deleteRecursively() }
    }
}
