package com.arbelonson.ozen

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

@OptIn(ExperimentalCoroutinesApi::class)
class AnnouncementHoldTest {
    private val clockBefore = AnnouncementHold.now

    @AfterTest
    fun reset() {
        AnnouncementHold.now = clockBefore
        AnnouncementHold.heldUntil = 0L
    }

    @Test
    fun `something said during a safety alert's hold waits until the hold is over`() = runTest {
        AnnouncementHold.now = { testScheduler.currentTime }
        AnnouncementHold.heldUntil = 0L
        AnnouncementHold.holdFor(4_000)
        val saidAt = mutableListOf<Long>()
        launch {
            AnnouncementHold.waitOut()
            saidAt += testScheduler.currentTime
        }
        advanceTimeBy(1_000)
        runCurrent()
        assertTrue(saidAt.isEmpty(), "said during the hold")
        AnnouncementHold.holdFor(1_000)
        advanceUntilIdle()
        assertEquals(listOf(4_000L), saidAt)
    }

    @Test
    fun `with no safety alert held it is said at once`() = runTest {
        AnnouncementHold.now = { testScheduler.currentTime }
        AnnouncementHold.heldUntil = 0L
        val saidAt = mutableListOf<Long>()
        launch {
            AnnouncementHold.waitOut()
            saidAt += testScheduler.currentTime
        }
        runCurrent()
        assertEquals(listOf(0L), saidAt)
    }

    @Test
    fun `what waited is said one after another, each given time to be heard`() = runTest {
        AnnouncementHold.now = { testScheduler.currentTime }
        AnnouncementHold.heldUntil = 0L
        AnnouncementHold.holdFor(4_000)
        val saidAt = mutableListOf<Pair<String, Long>>()
        listOf("Listening stopped at noon", "Battery at 19%", "Said: Doctor").forEach { text ->
            launch {
                AnnouncementHold.waitOut {
                    saidAt += text to testScheduler.currentTime
                    text
                }
            }
        }
        advanceUntilIdle()
        val first = 4_000L
        val second = first + AnnouncementHold.spokenMillis("Listening stopped at noon")
        val third = second + AnnouncementHold.spokenMillis("Battery at 19%")
        assertEquals(listOf("Listening stopped at noon" to first, "Battery at 19%" to second, "Said: Doctor" to third), saidAt)
    }

    @Test
    fun `something that turned out to have nothing to say holds nobody back`() = runTest {
        AnnouncementHold.now = { testScheduler.currentTime }
        AnnouncementHold.heldUntil = 0L
        AnnouncementHold.holdFor(1_000)
        val saidAt = mutableListOf<Long>()
        launch { AnnouncementHold.waitOut { null } }
        launch {
            AnnouncementHold.waitOut {
                saidAt += testScheduler.currentTime
                "Captions are back"
            }
        }
        advanceUntilIdle()
        assertEquals(listOf(1_000L), saidAt)
    }

    @Test
    fun `an alert that arrives while the queue is draining holds the rest again`() = runTest {
        AnnouncementHold.now = { testScheduler.currentTime }
        AnnouncementHold.heldUntil = 0L
        AnnouncementHold.holdFor(1_000)
        val saidAt = mutableListOf<Long>()
        repeat(2) {
            launch {
                AnnouncementHold.waitOut {
                    saidAt += testScheduler.currentTime
                    "Said: Doctor"
                }
            }
        }
        advanceTimeBy(1_001)
        runCurrent()
        AnnouncementHold.holdFor(10_000)
        advanceUntilIdle()
        assertEquals(listOf(1_000L, 11_001L), saidAt)
    }
}
