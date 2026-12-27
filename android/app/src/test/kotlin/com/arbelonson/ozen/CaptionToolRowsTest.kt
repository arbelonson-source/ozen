package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class CaptionToolRowsTest {
    @Test
    fun everyRowProtectsReadableWidthsAsASplitWindowResizes() {
        val labels = listOf(57..71, 96..122, 48..56, 56..75, 89..115)
        for (room in 48..440) {
            val columns = captionToolColumns(room, labels)
            for (row in labels.chunked(columns)) {
                val widths = captionToolWidths(room, row)
                assertEquals(room, widths.sum(), "gap at $room px")
                assertEquals(row.size, widths.size)
                val fullSizeFits = row.sumOf { it.last } <= room
                for ((size, width) in row.zip(widths)) {
                    val minimum = if (fullSizeFits) size.last else minOf(size.first, room)
                    assertTrue(width >= minimum, "$width px for a $minimum px label in a $room px row")
                }
            }
        }
    }
}
