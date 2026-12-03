package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals

class DrawnCaptionSizeTest {
    @Test
    fun labelIsTheStoredSizeAtNormalFontScale() {
        assertEquals(30, DrawnCaptionSize.label(30.0, 1.0f))
    }

    @Test
    fun labelIsTheDrawnSizeAtDoubleFontScale() {
        assertEquals(60, DrawnCaptionSize.label(30.0, 2.0f))
        assertEquals(60.0, DrawnCaptionSize.points(30.0, 2.0f))
    }

    @Test
    fun labelUsesTheClampedSettingBeforeScaling() {
        assertEquals(128, DrawnCaptionSize.label(80.0, 2.0f))
        assertEquals(40, DrawnCaptionSize.label(10.0, 2.0f))
    }

    @Test
    fun pinchedSizeIsClampedThenScaled() {
        val pinched = DisplayPreferences.fontSize(50.0, 3.0)
        assertEquals(128, DrawnCaptionSize.label(pinched, 2.0f))
    }

    @Test
    fun oddFontScaleFallsBackToOne() {
        assertEquals(30, DrawnCaptionSize.label(30.0, 0f))
        assertEquals(30, DrawnCaptionSize.label(30.0, Float.NaN))
    }
}
