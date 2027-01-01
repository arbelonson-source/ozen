package com.arbelonson.ozen

import android.os.Handler
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull

internal class AudioServiceWorkers(private val main: Handler) {
    private val pool = ThreadPoolExecutor(
        3, 3, 30, TimeUnit.SECONDS, LinkedBlockingQueue(),
        { task -> Thread(task, "ozen-audio-service").apply { isDaemon = true } },
    ).apply { allowCoreThreadTimeOut(true) }

    var delayMillis = 15_000L
    var changed: ((Boolean) -> Unit)? = null
    @Volatile var stuck = false
        private set
    private var waiting = 0
    private val warn = Runnable { publish(true) }

    private fun publish(value: Boolean) {
        if (stuck == value) return
        stuck = value
        changed?.invoke(value)
    }

    private val pending = linkedMapOf<String, () -> Unit>()

    @Synchronized
    fun refresh(key: String, task: () -> Unit) {
        if (!submit(task = task)) pending[key] = task
    }

    @Synchronized
    fun submit(cleanup: Boolean = false, task: () -> Unit): Boolean {
        if (!cleanup && waiting >= pool.maximumPoolSize) return false
        if (++waiting == pool.maximumPoolSize) main.postDelayed(warn, delayMillis)
        pool.execute {
            try {
                task()
            } catch (_: RuntimeException) {
                // A route or recorder can disappear during a snapshot.
                // Never turn a failed query into permission to record.
            } finally {
                synchronized(this) {
                    if (waiting-- == pool.maximumPoolSize) {
                        main.removeCallbacks(warn)
                        main.post { publish(false) }
                        pending.keys.firstOrNull()?.let { submit(task = pending.remove(it)!!) }
                    }
                }
            }
        }
        return true
    }

    suspend fun <T : Any> ask(task: () -> T): T {
        val answer = CompletableDeferred<T>()
        check(submit {
            try {
                answer.complete(task())
            } catch (error: Exception) {
                answer.completeExceptionally(error)
            }
        }) { "the microphone did not answer" }
        return withTimeoutOrNull(5_000) { answer.await() } ?: error("the microphone did not answer")
    }
}
