package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals

class DrawnCaptionSizeTest {
    private fun label(setting: Double, fontScale: Float) = DrawnCaptionSize.label(setting, DrawnCaptionSize.linear(fontScale))

    @Test
    fun labelIsTheStoredSizeAtNormalFontScale() {
        assertEquals(30, label(30.0, 1.0f))
    }

    @Test
    fun labelIsTheDrawnSizeAtDoubleFontScale() {
        assertEquals(60, label(30.0, 2.0f))
    }

    @Test
    fun labelUsesTheClampedSettingBeforeScaling() {
        assertEquals(128, label(80.0, 2.0f))
        assertEquals(40, label(10.0, 2.0f))
    }

    @Test
    fun pinchedSizeIsClampedThenScaled() {
        val pinched = DisplayPreferences.fontSize(50.0, 3.0)
        assertEquals(128, label(pinched, 2.0f))
    }

    @Test
    fun oddFontScaleFallsBackToOne() {
        assertEquals(30, label(30.0, 0f))
        assertEquals(30, label(30.0, Float.NaN))
    }

    @Test
    fun labelFollowsWhatTheCaptionTextConversionGivesWhenThatIsNotLinear() {
        val shrinkingAtLargeSizes = { sp: Double -> if (sp > 40.0) 40.0 + (sp - 40.0) * 0.5 else sp * 2.0 }
        assertEquals(52, DrawnCaptionSize.label(64.0, shrinkingAtLargeSizes))
        assertEquals(60, DrawnCaptionSize.label(30.0, shrinkingAtLargeSizes))
    }
}
