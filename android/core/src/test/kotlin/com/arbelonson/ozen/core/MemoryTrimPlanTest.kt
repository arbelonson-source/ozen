package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class MemoryTrimPlanTest {
    @Test
    fun `running captions never lose the engine or the voice model in use`() {
        MemorySeverity.values().forEach {
            val actions = MemoryTrimPlan.actions(it, captionsRunning = true)
            assertFalse(MemoryTrimAction.DropEngines in actions)
            assertFalse(MemoryTrimAction.ReleaseVoiceModel in actions)
        }
    }

    @Test
    fun `a low warning while captions run frees nothing the captions need`() {
        assertEquals(emptySet(), MemoryTrimPlan.actions(MemorySeverity.Low, captionsRunning = true))
    }

    @Test
    fun `a critical warning while captions run also drops the model waiting in the background`() {
        assertEquals(
            setOf(MemoryTrimAction.ReleaseWaitingModel),
            MemoryTrimPlan.actions(MemorySeverity.Critical, captionsRunning = true),
        )
        assertEquals(
            MemoryTrimPlan.actions(MemorySeverity.Critical, captionsRunning = true),
            MemoryTrimPlan.actions(MemorySeverity.OutOfSight, captionsRunning = true),
        )
    }

    @Test
    fun `with captions not running every warning frees everything`() {
        MemorySeverity.values().forEach {
            assertEquals(MemoryTrimAction.values().toSet(), MemoryTrimPlan.actions(it, captionsRunning = false))
        }
    }

    @Test
    fun `higher levels free at least what lower levels free`() {
        val low = MemoryTrimPlan.actions(MemorySeverity.Low, captionsRunning = true)
        val critical = MemoryTrimPlan.actions(MemorySeverity.Critical, captionsRunning = true)
        assertTrue(critical.containsAll(low))
    }
}
