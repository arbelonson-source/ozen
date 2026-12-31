package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class RecordedTimeTest {
    private val second = 1_000_000_000L
    private val time = RecordedTime(rate = 16_000, waiting = 8_000)

    private fun read(startedAt: Long, endedAt: Long = startedAt + second / 2, stamp: Pair<Long, Long>? = null): Long? {
        time.reading(startedAt)
        return time.began(endedAt, 8_000, stamp)
    }

    @Test
    fun `the recorder's own clock says when a piece was recorded, however late it is read`() {
        assertEquals(second, read(second, stamp = 0L to second))
        assertEquals(second * 3 / 2, read(5 * second, stamp = 16_000L to 2 * second))
    }

    @Test
    fun `a piece never began later than its length before now`() {
        assertEquals(second / 2, read(second / 2, second, stamp = 0L to 11 * second))
    }

    @Test
    fun `without that clock only what the buffer cannot have held is sure, however long the reader slept`() {
        assertNull(read(second))
        assertEquals(second, read(2 * second))
        assertEquals(2 * second, read(60 * second))
        assertEquals(60 * second, read(61 * second))
    }

    @Test
    fun `reads that bring nothing are not kept and still count`() {
        repeat(100_000) { time.reading(it.toLong()) }
        assertNull(time.began(second, 8_000, null))
        assertEquals(99_999L, read(2 * second))
    }
}
