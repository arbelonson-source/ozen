package com.arbelonson.ozen

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class CaptionControlLayoutTest {
    @Test
    fun aWideMicrophoneCanShareTheFirstRowWhileTheOtherThreeToolsFitBelow() {
        val labels = listOf(60..66, 110..119, 56..60, 58..62, 84..88)
        val rows = captionToolRows(210, labels)
        assertEquals(listOf(2, 3), rows.map { it.size })
        assertTrue(rows.flatten().zip(labels).all { (width, label) -> width >= label.last })
    }

    @Test
    fun aDifferentTwoRowBreakCanKeepEveryLabelAtNormalSize() {
        val labels = listOf(58..65, 95..105, 50..56, 48..52, 72..84)
        val rows = captionToolRows(210, labels)
        assertEquals(listOf(2, 3), rows.map { it.size })
        assertTrue(rows.flatten().zip(labels).all { (width, label) -> width >= label.last })
    }

    @Test
    fun oneOversizedDeviceNameDoesNotForceFiveSingleButtonRows() {
        val labels = listOf(58..66, 172..192, 54..59, 50..57, 88..101)
        val rows = captionToolRows(220, labels)
        assertEquals(listOf(1, 1, 3), rows.map { it.size })
        assertTrue(rows.all { it.sum() == 220 })
    }

    @Test
    fun shortTargetsShareSpaceEvenlyAroundTheWidestLabel() {
        val labels = listOf(48..52, 96..116, 48..48, 48..52, 68..78)
        assertEquals(listOf(80, 116, 80, 80, 80), captionToolRows(436, labels).single())
        assertEquals(List(5) { 120 }, captionToolRows(600, labels).single())
    }

    @Test
    fun everyToolRemainsTouchableAndInOrderAcrossSplitScreenWidths() {
        val labels = listOf(58..66, 172..192, 54..59, 50..57, 88..101)
        for (room in 48..600) {
            val rows = captionToolRows(room, labels)
            assertEquals(labels.size, rows.sumOf { it.size })
            var start = 0
            for (row in rows) {
                assertEquals(room, row.sum())
                val sizes = labels.subList(start, start + row.size)
                val regular = sizes.sumOf { it.last } <= room
                row.zip(sizes).forEach { (width, size) ->
                    val minimum = if (regular) size.last else minOf(room, size.first)
                    assertTrue(width >= minimum, "$width px for a $minimum px label in a $room px row")
                }
                start += row.size
            }
        }
    }
}
