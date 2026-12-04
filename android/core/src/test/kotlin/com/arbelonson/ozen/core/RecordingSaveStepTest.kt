package com.arbelonson.ozen.core

import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.runBlocking

class RecordingSaveStepTest {
    private val saved = HistorySave.Saved(UUID.randomUUID())

    @Test
    fun aCancelBeforeTheSaveStartsSavesNothing() = runBlocking {
        val events = CopyOnWriteArrayList<String>()
        val cancelled = CompletableDeferred<Unit>()
        val job = launch(Dispatchers.Default, start = CoroutineStart.UNDISPATCHED) {
            withContext(NonCancellable) { cancelled.await() }
            try {
                RecordingSaveStep.finish(Dispatchers.IO, save = { events.add("save"); saved }, afterSave = { events.add("after") })
            } catch (stopped: kotlin.coroutines.cancellation.CancellationException) {
                events.add("stopped")
                throw stopped
            }
        }
        job.cancel()
        cancelled.complete(Unit)
        job.join()
        assertEquals(listOf("stopped"), events.toList())
    }

    @Test
    fun aCancelDuringTheSaveStillKeepsTheRecordAndShowsItAsSaved() = runBlocking {
        val events = CopyOnWriteArrayList<String>()
        val saving = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        var result: HistorySave? = null
        val job = launch(Dispatchers.Default) {
            result = RecordingSaveStep.finish(
                Dispatchers.IO,
                save = { events.add("save"); saving.complete(Unit); release.await(); saved },
                afterSave = { events.add("after:${it == saved}") },
            )
        }
        saving.await()
        job.cancel()
        release.complete(Unit)
        job.join()
        assertEquals(listOf("save", "after:true"), events.toList())
        assertEquals(saved, result)
    }

    @Test
    fun aCancelAfterTheSaveChangesNothingThatWasAlreadyDone() = runBlocking {
        val events = CopyOnWriteArrayList<String>()
        var result: HistorySave? = null
        val job = launch(Dispatchers.Default) {
            result = RecordingSaveStep.finish(Dispatchers.IO, save = { saved }, afterSave = { events.add("after") })
        }
        job.join()
        job.cancel()
        assertEquals(listOf("after"), events.toList())
        assertEquals(saved, result)
    }
}
