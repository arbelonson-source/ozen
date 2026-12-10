package com.arbelonson.ozen.core

import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotSame
import kotlin.test.assertSame
import kotlin.test.assertTrue

class MainThreadReadTest {
    private val french = mapOf("Start captions" to "Démarrer les sous-titres")

    @AfterTest
    fun noMainThread() {
        StartupResources.onMainThread = { false }
    }

    @Test
    fun `a lookup on the main thread before the start-up load reads on another thread and still answers`() {
        val main = Thread.currentThread()
        StartupResources.onMainThread = { Thread.currentThread() === main }
        val readers = CopyOnWriteArrayList<Thread>()
        val tables = LanguageTables {
            readers += Thread.currentThread()
            french
        }
        assertEquals("Démarrer les sous-titres", tables[UILanguage.French]["Start captions"])
        assertEquals(1, readers.size)
        assertNotSame(main, readers.single())
    }

    @Test
    fun `a main-thread lookup during the start-up load waits for it and reads nothing`() {
        val reading = CountDownLatch(1)
        val release = CountDownLatch(1)
        val readers = CopyOnWriteArrayList<Thread>()
        val tables = LanguageTables {
            readers += Thread.currentThread()
            reading.countDown()
            release.await(10, TimeUnit.SECONDS)
            french
        }
        val startUp = thread(name = "start-up") { tables[UILanguage.French] }
        assertTrue(reading.await(10, TimeUnit.SECONDS))
        var seen: String? = null
        val main = thread(start = false, name = "main") { seen = tables[UILanguage.French]["Start captions"] }
        StartupResources.onMainThread = { Thread.currentThread() === main }
        main.start()
        release.countDown()
        main.join(10_000)
        startUp.join(10_000)
        assertEquals("Démarrer les sous-titres", seen)
        assertSame(startUp, readers.single())
    }
}
