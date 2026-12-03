package com.arbelonson.ozen.core

import kotlin.math.roundToInt

object DrawnCaptionSize {
    fun points(setting: Double, fontScale: Float): Double {
        val scale = if (fontScale.isFinite() && fontScale > 0f) fontScale.toDouble() else 1.0
        val clamped = minOf(maxOf(setting, DisplayPreferences.minimumFontSize), DisplayPreferences.maximumFontSize)
        return clamped * scale
    }

    fun label(setting: Double, fontScale: Float): Int = points(setting, fontScale).roundToInt()
}
