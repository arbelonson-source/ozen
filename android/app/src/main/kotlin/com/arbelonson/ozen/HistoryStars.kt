package com.arbelonson.ozen

import java.util.concurrent.Executors
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.withContext

internal object HistoryStars {
    private val thread = Executors.newSingleThreadExecutor { work -> Thread(work, "ozen.history-stars").apply { isDaemon = true } }.asCoroutineDispatcher()
    private val inOrder = CoroutineScope(SupervisorJob() + thread)
    private val refusals = MutableStateFlow(emptySet<String>())

    val refused: StateFlow<Set<String>> = refusals

    suspend fun <T> inTurn(work: () -> T): T = inOrder.async { work() }.await()

    suspend fun <T> read(work: () -> T): T = withContext(thread) { work() }

    suspend fun star(screen: String, work: () -> Boolean?): Boolean? =
        inTurn { work().also { if (it == null) refusals.update { it + screen } } }

    fun seen(screen: String) = refusals.update { it - screen }
}
