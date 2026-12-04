package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class InferenceCadenceTest {
    @Test
    fun `a cool phone refreshes the live text at the base rate`() {
        assertEquals(InferenceCadence.BASE_SECONDS, InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Nominal, lowPowerMode = false, lastPassSeconds = 0.2))
        assertEquals(InferenceCadence.BASE_SECONDS, InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Fair, lowPowerMode = false, lastPassSeconds = null))
    }

    @Test
    fun `the hotter the phone, the slower the live preview`() {
        val intervals = DeviceHeat.entries.map {
            InferenceCadence.secondsBetweenLivePasses(it, lowPowerMode = false, lastPassSeconds = null)
        }
        assertEquals(intervals.sorted(), intervals)
        assertTrue(intervals[DeviceHeat.Serious.rawValue] > InferenceCadence.BASE_SECONDS)
        assertTrue(intervals[DeviceHeat.Critical.rawValue] > intervals[DeviceHeat.Serious.rawValue])
    }

    @Test
    fun `Low Power Mode slows a cool phone but never speeds up a hot one`() {
        val coolSaver = InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Nominal, lowPowerMode = true, lastPassSeconds = null)
        assertTrue(coolSaver > InferenceCadence.BASE_SECONDS)
        val critical = InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Critical, lowPowerMode = false, lastPassSeconds = null)
        val criticalSaver = InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Critical, lowPowerMode = true, lastPassSeconds = null)
        assertEquals(critical, criticalSaver)
    }

    @Test
    fun `a pass that took longer than the interval doubles it, up to the rest cap`() {
        assertEquals(1.2, InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Nominal, lowPowerMode = false, lastPassSeconds = 0.6))
    }

    @Test
    fun `a slow pass never makes the next one wait more than the rest cap`() {
        assertEquals(InferenceCadence.MAX_REST_SECONDS, InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Nominal, lowPowerMode = false, lastPassSeconds = 1.7))
        assertEquals(InferenceCadence.MAX_REST_SECONDS, InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Nominal, lowPowerMode = false, lastPassSeconds = 12.0))
    }

    @Test
    fun `an older phone whose pass takes 2 to 3 s at nominal heat is held to the rest cap, because live text must not wait more than 1_5 s after a pass`() {
        for (last in listOf(2.0, 2.5, 3.0)) {
            assertEquals(InferenceCadence.MAX_REST_SECONDS, InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Nominal, lowPowerMode = false, lastPassSeconds = last))
        }
    }

    @Test
    fun `the rest cap does not speed up a hot phone`() {
        assertEquals(4.0, InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Critical, lowPowerMode = false, lastPassSeconds = 12.0))
    }

    @Test
    fun `a pass of half a second, shorter than a second but over half the base, still gets as long again to rest`() {
        assertEquals(1.0, InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Nominal, lowPowerMode = false, lastPassSeconds = 0.5))
    }

    @Test
    fun `a nonsense pass duration is ignored`() {
        assertEquals(InferenceCadence.BASE_SECONDS, InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Nominal, lowPowerMode = false, lastPassSeconds = Double.POSITIVE_INFINITY))
        assertEquals(InferenceCadence.BASE_SECONDS, InferenceCadence.secondsBetweenLivePasses(DeviceHeat.Nominal, lowPowerMode = false, lastPassSeconds = -3.0))
    }

    @Test
    fun `the same heat table as the iPhone`() {
        val rows = listOf(
            Row(DeviceHeat.Nominal, false, null, 0.6),
            Row(DeviceHeat.Fair, false, null, 0.6),
            Row(DeviceHeat.Serious, false, null, 1.5),
            Row(DeviceHeat.Critical, false, null, 4.0),
            Row(DeviceHeat.Nominal, true, null, 1.2),
            Row(DeviceHeat.Fair, true, null, 1.2),
            Row(DeviceHeat.Serious, true, null, 1.5),
            Row(DeviceHeat.Critical, true, null, 4.0),
            Row(DeviceHeat.Nominal, false, 0.5, 1.0),
            Row(DeviceHeat.Nominal, false, 1.7, 1.5),
            Row(DeviceHeat.Nominal, false, 2.5, 1.5),
            Row(DeviceHeat.Nominal, false, 12.0, 1.5),
            Row(DeviceHeat.Serious, false, 12.0, 1.5),
            Row(DeviceHeat.Critical, false, 12.0, 4.0),
            Row(DeviceHeat.Nominal, true, 12.0, 1.5),
        )
        for (row in rows) {
            val got = InferenceCadence.secondsBetweenLivePasses(row.heat, row.saver, row.last)
            assertEquals(row.expected, got, "heat ${row.heat} saver ${row.saver} last pass ${row.last}")
        }
    }

    private data class Row(val heat: DeviceHeat, val saver: Boolean, val last: Double?, val expected: Double)
}
