package com.arbelonson.ozen

import com.arbelonson.ozen.core.WordFixResult
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async

internal object HistoryFixes {
    private val running = ConcurrentHashMap<String, Deferred<WordFixResult>>()
    private val saving = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    fun start(opening: String, work: () -> WordFixResult): Deferred<WordFixResult> =
        saving.async { work() }.also { running[opening] = it }

    fun pending(opening: String): Deferred<WordFixResult>? = running[opening]

    fun done(opening: String) {
        running.remove(opening)
    }
}
