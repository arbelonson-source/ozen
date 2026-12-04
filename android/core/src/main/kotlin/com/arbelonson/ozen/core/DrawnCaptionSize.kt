package com.arbelonson.ozen.core

import kotlin.math.roundToInt

object DrawnCaptionSize {
    fun clamped(setting: Double): Double =
        minOf(maxOf(setting, DisplayPreferences.minimumFontSize), DisplayPreferences.maximumFontSize)

    fun linear(fontScale: Float): (Double) -> Double {
        val scale = if (fontScale.isFinite() && fontScale > 0f) fontScale.toDouble() else 1.0
        return { it * scale }
    }

    fun label(setting: Double, drawn: (Double) -> Double): Int = drawn(clamped(setting)).roundToInt()
}
