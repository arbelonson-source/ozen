package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class CaptionToolbarTest {
    private val short = List(5) { 48..48 }

    @Test
    fun `one row gives way when a translated label would need tiny type`() {
        val labels = listOf(48..62, 89..112, 48..64, 48..63, 69..86)
        assertEquals(3, captionToolColumns(280, labels))
        assertEquals(5, captionToolColumns(302, labels))
        assertEquals(listOf(48, 89, 48, 48, 69), captionToolWidths(302, labels))
    }

    @Test
    fun `even a long microphone name and Settings leave 48 dp for every control`() {
        val widths = captionToolWidths(280, listOf(48..48, 48..95, 48..48, 48..48, 48..87))
        assertEquals(280, widths.sum())
        assertTrue(widths.all { it >= 48 })
        assertTrue(widths[1] > widths[4] && widths[4] > widths[2])
    }

    @Test
    fun `a wide bar gives every label enough space without leaving any untappable gaps`() {
        val labels = listOf(53, 90, 30, 42, 82)
        val widths = captionToolWidths(389, labels.map { 48..maxOf(48, it) })
        assertEquals(389, widths.sum())
        assertTrue(widths.zip(labels).all { (width, label) -> width >= maxOf(label, 48) })
    }

    @Test
    fun `small windows move to two rows without stranding the last button`() {
        assertEquals(5, captionToolColumns(240, short))
        assertEquals(3, captionToolColumns(239, short))
        assertEquals(2, captionToolColumns(142, short))
        assertEquals(1, captionToolColumns(72, short))
        assertEquals(1, captionToolColumns(0, short))
        assertEquals(listOf(32), captionToolWidths(32, listOf(48..70)))
    }

    @Test
    fun `there are no rounding gaps in short Hebrew labels`() {
        for (width in 240..402) {
            val slots = captionToolWidths(width, short)
            assertEquals(width, slots.sum())
            assertTrue(slots.all { it >= 48 })
            assertTrue(slots.max() - slots.min() <= 1)
        }
    }
}
