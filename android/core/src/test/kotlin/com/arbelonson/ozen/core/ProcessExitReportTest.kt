package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class ProcessExitReportTest {
    private fun exit(
        reason: String = "low memory",
        importance: String = "cached",
        at: Long = 1_700_000_000_000,
        pss: Long = 120_000,
        rss: Long = 300_000,
        description: String = "",
    ) = ProcessExit(reason, importance, at, pss, rss, description)

    @Test
    fun `an exit is one compact line with its reason, importance, time and memory`() {
        val lines = ProcessExitReport.lines(listOf(exit(description = "lmkd")), { 7_200 })
        assertEquals(listOf("11-15 00:13 low memory importance: cached pss 117 MB rss 292 MB: lmkd"), lines)
    }

    @Test
    fun `only the newest ten exits are listed, newest first`() {
        val exits = (1..14).map { exit(at = 1_700_000_000_000 + it * 60_000L, reason = "crash $it") }
        val lines = ProcessExitReport.lines(exits) { 0 }
        assertEquals(10, lines.size)
        assertTrue(lines.first().contains("crash 14"))
        assertTrue(lines.last().contains("crash 5"))
        assertFalse(lines.any { it.contains("crash 4 ") })
    }

    @Test
    fun `a path, an e-mail address or a long description never reaches the report`() {
        val noisy = "crash in /data/user/0/com.arbelonson.ozen/files/dana-transcript.txt mail dana@example.com " + "x".repeat(300)
        val line = ProcessExitReport.lines(listOf(exit(description = noisy))) { 0 }.single()
        assertFalse(line.contains("/data"))
        assertFalse(line.contains("dana"))
        assertFalse(line.contains("@"))
        assertTrue(line.length < 200, line)
    }

    @Test
    fun `no exits and missing memory read plainly`() {
        assertEquals(emptyList(), ProcessExitReport.lines(emptyList()) { 0 })
        val line = ProcessExitReport.lines(listOf(exit(pss = 0, rss = 0))) { 0 }.single()
        assertEquals("11-14 22:13 low memory importance: cached pss - rss -", line)
    }

    @Test
    fun `each exit is shown in the offset of its own day`() {
        val january = 1_768_478_400_000
        val july = 1_784_116_800_000
        val berlin = { at: Long -> if (at == july) 7_200 else 3_600 }
        val lines = ProcessExitReport.lines(listOf(exit(at = january), exit(at = july)), berlin)
        assertTrue(lines[0].startsWith("07-15 14:00"), lines[0])
        assertTrue(lines[1].startsWith("01-15 13:00"), lines[1])
    }

    @Test
    fun `a foreground service, a visible app and a cached one are told apart`() {
        assertEquals("foreground", ProcessExitReport.importance(100))
        assertEquals("foreground service", ProcessExitReport.importance(125))
        assertEquals("visible", ProcessExitReport.importance(200))
        assertEquals("service", ProcessExitReport.importance(300))
        assertEquals("cached", ProcessExitReport.importance(400))
        assertEquals("gone", ProcessExitReport.importance(1_000))
    }
}
