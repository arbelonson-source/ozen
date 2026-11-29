package com.arbelonson.ozen

import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield

class HistoryStarsTest {
    private fun waitUntil(what: () -> Boolean) = runBlocking {
        withTimeout(5_000) { while (!what()) yield() }
    }

    @Test
    fun aReadWhoseScreenClosedWhileItWaitedIsNeverRunAndTheNextStarIsNotHeldUpByIt() = runBlocking {
        val gate = CountDownLatch(1)
        val begun = CountDownLatch(1)
        val ran = CopyOnWriteArrayList<String>()
        val held = launch(Dispatchers.IO) {
            HistoryStars.inTurn {
                begun.countDown()
                gate.await(5, TimeUnit.SECONDS)
                ran += "star"
            }
        }
        assertTrue(begun.await(5, TimeUnit.SECONDS))
        val read = launch(Dispatchers.IO, start = CoroutineStart.UNDISPATCHED) { HistoryStars.read { ran += "read" } }
        read.cancel()
        val next = async(Dispatchers.IO) { HistoryStars.inTurn { ran += "next star" } }
        gate.countDown()
        next.await()
        held.join()
        assertEquals(listOf("star", "next star"), ran.toList())
    }

    @Test
    fun aReadStillComesAfterTheStarsAskedBeforeIt() = runBlocking {
        val gate = CountDownLatch(1)
        val ran = CopyOnWriteArrayList<String>()
        val begun = CountDownLatch(1)
        launch(Dispatchers.IO) { HistoryStars.inTurn { begun.countDown(); gate.await(5, TimeUnit.SECONDS); ran += "star" } }
        assertTrue(begun.await(5, TimeUnit.SECONDS))
        val read = async(Dispatchers.IO) { HistoryStars.read { ran += "read" } }
        gate.countDown()
        read.await()
        assertEquals(listOf("star", "read"), ran.toList())
    }

    @Test
    fun aStarRefusedAfterItsScreenWentIsKeptForTheScreenThatTakesItsPlace() = runBlocking {
        val screen = UUID.randomUUID().toString()
        val gate = CountDownLatch(1)
        val begun = CountDownLatch(1)
        val asked = launch(Dispatchers.IO) {
            HistoryStars.star(screen) {
                begun.countDown()
                gate.await(5, TimeUnit.SECONDS)
                null
            }
        }
        assertTrue(begun.await(5, TimeUnit.SECONDS))
        asked.cancel()
        gate.countDown()
        waitUntil { screen in HistoryStars.refused.value }
        HistoryStars.seen(screen)
        assertFalse(screen in HistoryStars.refused.value)
    }

    @Test
    fun aStarThatWentThroughLeavesNoRefusal() = runBlocking {
        val screen = UUID.randomUUID().toString()
        assertEquals(true, HistoryStars.star(screen) { true })
        assertFalse(screen in HistoryStars.refused.value)
    }
}
