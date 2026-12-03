@file:OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)

package com.arbelonson.ozen

import com.arbelonson.ozen.core.KeywordAlert
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.WordFix
import java.io.File
import java.nio.file.Files
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.test.StandardTestDispatcher

class WordsPushOrderTest {
    private val folder = Files.createTempDirectory("ozen-words-push").toFile()
    private val holder = SettingsHolder(SettingsStore(File(folder, "ozen-settings.json")))
    private val dispatcher = StandardTestDispatcher()
    private val scope = CoroutineScope(dispatcher)
    private val gate = CompletableDeferred<Unit>()
    private val fixGate = CompletableDeferred<Unit>()
    private val words = mutableListOf<List<String>>()
    private val fixes = mutableListOf<List<WordFix>>()
    private val alerts = mutableListOf<List<KeywordAlert>>()
    private var wordArrivals = 0
    private var fixArrivals = 0
    private var holdFirstFix = false
    private val push = WordsPush(
        scope,
        holder,
        setVocabulary = { terms ->
            if (wordArrivals++ == 0) gate.await()
            words.add(terms)
        },
        setFixes = { kept ->
            if (holdFirstFix && fixArrivals++ == 0) fixGate.await()
            fixes.add(kept)
        },
        setAlerts = { alerts.add(it) },
    )

    @AfterTest
    fun clean() {
        folder.deleteRecursively()
    }

    @Test
    fun `two word changes whose pushes would finish in reverse order leave the newest list in the pipeline`() {
        holder.change { it.vocabulary = listOf("Dana") }
        push.words()
        dispatcher.scheduler.runCurrent()
        holder.change { it.vocabulary = listOf("Noa", "Dana") }
        push.words()
        dispatcher.scheduler.runCurrent()
        gate.complete(Unit)
        dispatcher.scheduler.runCurrent()

        assertEquals(listOf("Noa", "Dana"), words.last())
    }

    @Test
    fun `two word fix changes whose pushes would finish in reverse order leave the newest list in the pipeline`() {
        holdFirstFix = true
        holder.change { it.wordFixes = listOf(WordFix("dona", "Dana")) }
        push.fixes()
        dispatcher.scheduler.runCurrent()
        holder.change { it.wordFixes = listOf(WordFix("nome", "Noam"), WordFix("dona", "Dana")) }
        push.fixes()
        dispatcher.scheduler.runCurrent()
        fixGate.complete(Unit)
        dispatcher.scheduler.runCurrent()

        assertEquals(listOf(WordFix("nome", "Noam"), WordFix("dona", "Dana")), fixes.last())
    }

    @Test
    fun `an alert change that pushes the vocabulary while a word is added leaves the newest words in the pipeline`() {
        holder.change { it.vocabulary = listOf("Dana") }
        push.alerts()
        dispatcher.scheduler.runCurrent()
        holder.change { it.vocabulary = listOf("Noa", "Dana") }
        push.words()
        dispatcher.scheduler.runCurrent()
        gate.complete(Unit)
        dispatcher.scheduler.runCurrent()

        assertEquals(listOf("Noa", "Dana"), words.last())
    }

    @Test
    fun `alerts and word fixes are applied while a vocabulary send is stalled`() {
        holder.change { it.vocabulary = listOf("Dana") }
        push.words()
        dispatcher.scheduler.runCurrent()
        holder.change {
            it.keywordAlerts = listOf(KeywordAlert(phrase = "Dana", isEnabled = false))
            it.wordFixes = listOf(WordFix("dona", "Dana"))
        }
        push.alerts()
        push.fixes()
        dispatcher.scheduler.runCurrent()

        assertEquals(listOf(listOf(KeywordAlert(id = holder.current.value.keywordAlerts.single().id, phrase = "Dana", isEnabled = false))), alerts)
        assertEquals(listOf(listOf(WordFix("dona", "Dana"))), fixes)
        assertTrue(words.isEmpty(), "the stalled vocabulary send is still waiting")
    }

    @Test
    fun `a vocabulary send that never finishes does not hold back a newer list past the send limit`() {
        val stalled = mutableListOf<List<String>>()
        var arrivals = 0
        val bounded = WordsPush(
            scope,
            holder,
            setVocabulary = { terms ->
                if (arrivals++ == 0) kotlinx.coroutines.awaitCancellation()
                stalled.add(terms)
            },
            setFixes = {},
            sendLimitMillis = 1_000,
        )
        holder.change { it.vocabulary = listOf("Dana") }
        bounded.words()
        dispatcher.scheduler.runCurrent()
        holder.change { it.vocabulary = listOf("Noa", "Dana") }
        bounded.words()
        dispatcher.scheduler.runCurrent()
        assertEquals(emptyList(), stalled)

        dispatcher.scheduler.advanceTimeBy(1_001)
        dispatcher.scheduler.runCurrent()
        assertEquals(listOf(listOf("Noa", "Dana")), stalled)
    }
}
