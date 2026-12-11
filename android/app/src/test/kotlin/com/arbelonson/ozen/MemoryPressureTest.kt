package com.arbelonson.ozen

import android.content.ComponentCallbacks2
import com.arbelonson.ozen.core.MemorySeverity
import kotlin.test.Test
import kotlin.test.assertEquals

@Suppress("DEPRECATION")
class MemoryPressureTest {
    @Test
    fun `only levels that say memory is short count as a warning, not leaving the app`() {
        val levels = mapOf(
            ComponentCallbacks2.TRIM_MEMORY_RUNNING_MODERATE to false,
            ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW to true,
            ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL to true,
            ComponentCallbacks2.TRIM_MEMORY_UI_HIDDEN to false,
            ComponentCallbacks2.TRIM_MEMORY_BACKGROUND to true,
            ComponentCallbacks2.TRIM_MEMORY_MODERATE to true,
            ComponentCallbacks2.TRIM_MEMORY_COMPLETE to true,
        )
        assertEquals(levels, levels.mapValues { (level, _) -> MemoryPressure.isWarning(level) })
    }

    @Test
    fun `a warning for an app out of sight is one whose save is waited for`() {
        val levels = mapOf(
            ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW to false,
            ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL to false,
            ComponentCallbacks2.TRIM_MEMORY_BACKGROUND to true,
            ComponentCallbacks2.TRIM_MEMORY_MODERATE to true,
            ComponentCallbacks2.TRIM_MEMORY_COMPLETE to true,
        )
        assertEquals(levels, levels.mapValues { (level, _) -> MemoryPressure.outOfSight(level) })
    }

    @Test
    fun `levels map to how much may be freed`() {
        val severities = mapOf(
            ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW to MemorySeverity.Low,
            ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL to MemorySeverity.Critical,
            ComponentCallbacks2.TRIM_MEMORY_BACKGROUND to MemorySeverity.OutOfSight,
            ComponentCallbacks2.TRIM_MEMORY_COMPLETE to MemorySeverity.OutOfSight,
        )
        assertEquals(severities, severities.mapValues { (level, _) -> MemoryPressure.severity(level) })
    }
}
