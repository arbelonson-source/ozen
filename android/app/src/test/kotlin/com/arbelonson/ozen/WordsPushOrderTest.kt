package com.arbelonson.ozen

import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.WordFix
import java.nio.file.Files
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job

class WordsPushOrderTest {
    private val folder = Files.createTempDirectory("ozen-words-push").toFile()
    private val holder = SettingsHolder(SettingsStore(java.io.File(folder, "ozen-settings.json")))
    private val job = Job()
    private val scope = CoroutineScope(Dispatchers.Default + job)

    @AfterTest
    fun clean() {
        job.cancel()
        folder.deleteRecursively()
    }

    @Test
    fun `two word changes whose pushes finish in reverse order leave the newest list in the pipeline`() {
        val pushed = CopyOnWriteArrayList<List<String>>()
        val arrivals = AtomicInteger()
        val firstStarted = CountDownLatch(1)
        val releaseFirst = CountDownLatch(1)
        val push = WordsPush(scope, holder, setVocabulary = { terms ->
            if (arrivals.getAndIncrement() == 0) {
                firstStarted.countDown()
                releaseFirst.await(10, TimeUnit.SECONDS)
            }
            pushed.add(terms)
        }, setFixes = {})

        holder.change { it.vocabulary = listOf("Dana") }
        push.words()
        assertTrue(firstStarted.await(10, TimeUnit.SECONDS))
        holder.change { it.vocabulary = listOf("Noa", "Dana") }
        push.words()
        releaseFirst.countDown()
        waitFor { pushed.size == 2 }

        assertEquals(listOf("Noa", "Dana"), pushed.last())
    }

    @Test
    fun `two word fix changes whose pushes finish in reverse order leave the newest list in the pipeline`() {
        val pushed = CopyOnWriteArrayList<List<WordFix>>()
        val arrivals = AtomicInteger()
        val firstStarted = CountDownLatch(1)
        val releaseFirst = CountDownLatch(1)
        val push = WordsPush(scope, holder, setVocabulary = {}, setFixes = { fixes ->
            if (arrivals.getAndIncrement() == 0) {
                firstStarted.countDown()
                releaseFirst.await(10, TimeUnit.SECONDS)
            }
            pushed.add(fixes)
        })

        holder.change { it.wordFixes = listOf(WordFix("dona", "Dana")) }
        push.fixes()
        assertTrue(firstStarted.await(10, TimeUnit.SECONDS))
        holder.change { it.wordFixes = listOf(WordFix("nome", "Noam"), WordFix("dona", "Dana")) }
        push.fixes()
        releaseFirst.countDown()
        waitFor { pushed.size == 2 }

        assertEquals(listOf(WordFix("nome", "Noam"), WordFix("dona", "Dana")), pushed.last())
    }

    @Test
    fun `an alert change that pushes the vocabulary while a word is added leaves the newest words in the pipeline`() {
        val pushed = CopyOnWriteArrayList<List<String>>()
        val arrivals = AtomicInteger()
        val firstStarted = CountDownLatch(1)
        val releaseFirst = CountDownLatch(1)
        val push = WordsPush(scope, holder, setVocabulary = { terms ->
            if (arrivals.getAndIncrement() == 0) {
                firstStarted.countDown()
                releaseFirst.await(10, TimeUnit.SECONDS)
            }
            pushed.add(terms)
        }, setFixes = {})

        holder.change { it.vocabulary = listOf("Dana") }
        push.alerts()
        assertTrue(firstStarted.await(10, TimeUnit.SECONDS))
        holder.change { it.vocabulary = listOf("Noa", "Dana") }
        push.words()
        releaseFirst.countDown()
        waitFor { pushed.size == 2 }

        assertEquals(listOf("Noa", "Dana"), pushed.last())
    }

    private fun waitFor(done: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (!done()) {
            assertTrue(System.nanoTime() < deadline, "both pushes finished")
            Thread.sleep(5)
        }
    }
}
