package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals

class RecordedTimeTest {
    private val second = 1_000_000_000L

    private fun began(stamp: Pair<Long, Long>?) =
        RecordedTime.began(now = 10 * second, count = 1_600, readBefore = 32_000, rate = 16_000, stamp = stamp, buffered = 6_400)

    @Test
    fun `the recorder's own clock says when a piece was recorded, however late it is read`() {
        assertEquals(9 * second + second / 2, began(32_000L to 9 * second + second / 2))
        assertEquals(9 * second, began(40_000L to 9 * second + second / 2))
    }

    @Test
    fun `a piece never began later than its length before now`() {
        assertEquals(9 * second + second * 9 / 10, began(32_000L to 11 * second))
    }

    @Test
    fun `without that clock it may have waited in the whole buffer`() {
        assertEquals(9 * second + second / 2, began(null))
    }
}
