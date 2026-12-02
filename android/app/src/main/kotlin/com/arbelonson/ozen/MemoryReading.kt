package com.arbelonson.ozen

import android.os.Debug
import android.os.Looper
import java.util.concurrent.Executor
import java.util.concurrent.Executors

class MemoryReading(
    private val read: () -> Long = Debug::getPss,
    private val onMainThread: () -> Boolean = { Looper.myLooper() == Looper.getMainLooper() },
    private val background: Executor = Executors.newSingleThreadExecutor { task -> Thread(task, "ozen-memory-reading").apply { isDaemon = true } },
) {
    @Volatile
    private var kilobytes: Long? = null

    @Volatile
    private var refreshing = false

    fun kilobytes(): Long? {
        if (!onMainThread()) return read().also { kilobytes = it }
        refresh()
        return kilobytes
    }

    fun refresh() {
        if (refreshing) return
        refreshing = true
        background.execute {
            try {
                kilobytes = read()
            } finally {
                refreshing = false
            }
        }
    }
}
