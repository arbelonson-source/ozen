package com.arbelonson.ozen

internal class RunWakeLock(private val lock: TimedLock) {
    private var held = false

    @Synchronized
    fun hold() {
        if (held) return
        held = true
        lock.acquire(LIMIT_MILLISECONDS)
    }

    @Synchronized
    fun release() {
        if (!held) return
        held = false
        lock.release()
    }

    companion object {
        const val LIMIT_MILLISECONDS = 4 * 60 * 60 * 1_000L
    }
}
