package com.arbelonson.ozen

import java.util.concurrent.Executor
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class MemoryReadingTest {
    private class Queue : Executor {
        val waiting = ArrayDeque<Runnable>()
        override fun execute(command: Runnable) {
            waiting.addLast(command)
        }
        fun runAll() {
            while (waiting.isNotEmpty()) waiting.removeFirst().run()
        }
    }

    @Test
    fun `on the main thread the reading is never taken there`() {
        var reads = 0
        val queue = Queue()
        val memory = MemoryReading(read = { reads++; 300_000L }, onMainThread = { true }, background = queue)
        assertNull(memory.kilobytes())
        assertEquals(0, reads)
        queue.runAll()
        assertEquals(1, reads)
        assertEquals(300_000L, memory.kilobytes())
    }

    @Test
    fun `main thread callers waiting on a slow reading start only one`() {
        var reads = 0
        val queue = Queue()
        val memory = MemoryReading(read = { reads++; 1L }, onMainThread = { true }, background = queue)
        repeat(5) { memory.kilobytes() }
        assertEquals(1, queue.waiting.size)
        queue.runAll()
        assertEquals(1, reads)
    }

    @Test
    fun `off the main thread the reading is taken at once`() {
        val memory = MemoryReading(read = { 412_000L }, onMainThread = { false }, background = Queue())
        assertEquals(412_000L, memory.kilobytes())
    }
}
