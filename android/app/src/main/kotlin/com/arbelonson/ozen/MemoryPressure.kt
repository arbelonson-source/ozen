package com.arbelonson.ozen

import android.content.ComponentCallbacks2
import com.arbelonson.ozen.core.MemorySeverity

@Suppress("DEPRECATION")
object MemoryPressure {
    fun isWarning(level: Int): Boolean =
        level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW && level != ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN

    fun outOfSight(level: Int): Boolean = level >= ComponentCallbacks2.TRIM_MEMORY_BACKGROUND

    fun severity(level: Int): MemorySeverity = when {
        outOfSight(level) -> MemorySeverity.OutOfSight
        level >= ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL -> MemorySeverity.Critical
        else -> MemorySeverity.Low
    }
}
