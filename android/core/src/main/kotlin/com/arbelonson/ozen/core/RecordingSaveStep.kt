package com.arbelonson.ozen.core

import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext

object RecordingSaveStep {
    suspend fun finish(
        dispatcher: CoroutineDispatcher,
        save: suspend () -> HistorySave,
        afterSave: suspend (HistorySave) -> Unit,
    ): HistorySave? {
        currentCoroutineContext().ensureActive()
        var kept: HistorySave? = null
        try {
            withContext(NonCancellable + dispatcher) {
                val history = save()
                kept = history
                afterSave(history)
            }
        } catch (_: CancellationException) {
            if (kept == null) throw CancellationException("cancelled while saving")
        }
        return kept
    }
}
