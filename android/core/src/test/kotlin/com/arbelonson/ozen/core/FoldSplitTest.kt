package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class FoldSplitTest {
    private fun division(x: Double = 0.0, y: Double = 0.0, width: Double, height: Double) = FoldRect(x, y, width, height)

    @Test
    fun `no fold, no split`() {
        assertNull(FoldSplit.make(800.0, 600.0, null))
    }

    @Test
    fun `a fold with no width or height splits nothing`() {
        assertNull(FoldSplit.make(800.0, 600.0, division(x = 400.0, width = 0.0, height = 600.0)))
        assertNull(FoldSplit.make(800.0, 600.0, division(y = 300.0, width = 800.0, height = 0.0)))
    }

    @Test
    fun `a fold across the screen puts the captions above it and the buttons below it`() {
        val split = requireNotNull(FoldSplit.make(800.0, 700.0, division(y = 400.0, width = 800.0, height = 40.0)))
        assertEquals(FoldRect(0.0, 0.0, 800.0, 400.0), split.captions)
        assertEquals(FoldRect(0.0, 440.0, 800.0, 260.0), split.controls)
        assertEquals(300.0, split.captionsInsets.bottom)
        assertEquals(0.0, split.captionsInsets.top)
        assertEquals(0.0, split.controlsInsets.left)
        assertEquals(0.0, split.controlsInsets.right)
    }

    @Test
    fun `a fold down the screen puts the captions on the wider side`() {
        val split = requireNotNull(FoldSplit.make(900.0, 700.0, division(x = 340.0, width = 40.0, height = 700.0)))
        assertEquals(FoldRect(380.0, 0.0, 520.0, 700.0), split.captions)
        assertEquals(FoldRect(0.0, 0.0, 340.0, 700.0), split.controls)
        assertEquals(380.0, split.captionsInsets.left)
        assertEquals(0.0, split.captionsInsets.right)
        assertEquals(0.0, split.controlsInsets.left)
        assertEquals(560.0, split.controlsInsets.right)
    }

    @Test
    fun `a fold down the screen with a wider left side puts the captions on the left`() {
        val split = requireNotNull(FoldSplit.make(900.0, 700.0, division(x = 520.0, width = 40.0, height = 700.0)))
        assertEquals(FoldRect(0.0, 0.0, 520.0, 700.0), split.captions)
        assertEquals(FoldRect(560.0, 0.0, 340.0, 700.0), split.controls)
        assertEquals(380.0, split.captionsInsets.right)
        assertEquals(560.0, split.controlsInsets.left)
    }

    @Test
    fun `two equal sides give the captions the right one`() {
        val split = requireNotNull(FoldSplit.make(840.0, 700.0, division(x = 400.0, width = 40.0, height = 700.0)))
        assertEquals(440.0, split.captions.x)
        assertEquals(0.0, split.controls.x)
    }

    @Test
    fun `a half too small for the captions is not split`() {
        assertNull(FoldSplit.make(800.0, 700.0, division(y = 150.0, width = 800.0, height = 40.0)))
        assertNull(FoldSplit.make(400.0, 700.0, division(x = 180.0, width = 40.0, height = 700.0)))
    }

    @Test
    fun `a half too small for the buttons is not split`() {
        assertNull(FoldSplit.make(800.0, 700.0, division(y = 600.0, width = 800.0, height = 40.0)))
        assertNull(FoldSplit.make(800.0, 700.0, division(x = 500.0, width = 40.0, height = 700.0)))
    }

    @Test
    fun `folding and unfolding in turn gives the same split each time`() {
        val fold = FoldRect(0.0, 560.0, 744.0, 20.0)
        val first = FoldSplit.make(744.0, 1133.0, fold)
        assertNotNull(first)
        repeat(3) {
            assertNull(FoldSplit.make(744.0, 1133.0, null))
            assertNull(FoldSplit.make(375.0, 812.0, null))
            assertEquals(first, FoldSplit.make(744.0, 1133.0, fold))
        }
    }

    @Test
    fun `the 5 point 4 inch outer screen is never cut into pieces too small to use`() {
        var y = 0.0
        while (y <= 812) {
            FoldSplit.make(375.0, 812.0, FoldRect(0.0, y, 375.0, 10.0))?.let {
                assertTrue(it.captions.height >= FoldSplit.MINIMUM_CAPTIONS_EXTENT)
                assertTrue(it.controls.height >= FoldSplit.MINIMUM_CONTROLS_HEIGHT)
            }
            y += 20
        }
        var x = 0.0
        while (x <= 375) {
            assertNull(FoldSplit.make(375.0, 812.0, FoldRect(x, 0.0, 10.0, 812.0)))
            x += 15
        }
    }

    @Test
    fun `no hinge width puts a caption pixel inside the hinge`() {
        val edge = 16.0
        for (hinge in 1..48) {
            val split = requireNotNull(FoldSplit.make(800.0, 700.0, division(y = 400.0, width = 800.0, height = hinge.toDouble())))
            val captionsEnd = split.controls.y - edge - split.captionsBottomClearance(edge)
            assertTrue(captionsEnd <= split.captions.maxY + 1e-9, "hinge $hinge: captions end at $captionsEnd, hinge starts at ${split.captions.maxY}")
        }
    }

    @Test
    fun `a hinge near the bottom leaves too little room for a button once the insets are taken off`() {
        val split = requireNotNull(FoldSplit.make(800.0, 700.0, division(y = 594.0, width = 800.0, height = 10.0)))
        assertEquals(false, split.controlsFit(64.0))
        assertTrue(split.controlsFit(48.0))
    }
}
