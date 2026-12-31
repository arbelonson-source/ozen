package com.arbelonson.ozen

import com.arbelonson.ozen.core.BatteryWarning
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class BatteryWatchTest {
    private var shown: BatteryWarning? = null
    private val warned = mutableListOf<BatteryWarning>()
    private var withdrawn = 0
    private val announced = mutableListOf<BatteryWarning>()
    private val watch = BatteryWatch(
        show = { warning, announce ->
            shown = warning
            if (announce) announced += requireNotNull(warning)
        },
        warned = { warned += it },
        withdraw = { withdrawn += 1 },
    )

    @Test
    fun `nothing is said while nothing listens`() {
        watch.reading(0.15f, pluggedIn = false, listening = false)
        assertNull(shown)
        assertEquals(emptyList(), warned)
    }

    @Test
    fun `while listening it says so once at twenty percent and again at ten`() {
        watch.reading(0.5f, pluggedIn = false, listening = true)
        assertNull(shown)
        watch.reading(0.19f, pluggedIn = false, listening = true)
        assertEquals(BatteryWarning.Low(19), shown)
        watch.reading(0.18f, pluggedIn = false, listening = true)
        assertEquals(listOf<BatteryWarning>(BatteryWarning.Low(19)), warned)
        watch.reading(0.09f, pluggedIn = false, listening = true)
        assertEquals(BatteryWarning.Critical(9), shown)
        assertEquals(listOf(BatteryWarning.Low(19), BatteryWarning.Critical(9)), warned)
    }

    @Test
    fun `plugging in or the listening stopping takes the warning down`() {
        watch.reading(0.19f, pluggedIn = false, listening = true)
        watch.reading(0.19f, pluggedIn = true, listening = true)
        assertNull(shown)
        watch.reading(0.30f, pluggedIn = false, listening = true)
        watch.reading(0.19f, pluggedIn = false, listening = true)
        assertEquals(BatteryWarning.Low(19), shown)
        watch.listeningChanged(false)
        assertNull(shown)
        watch.listeningChanged(false)
        assertEquals(2, warned.size)
    }

    @Test
    fun `plugging in takes the warning off the lock screen too, once, whether or not anything listens, as on the iPhone`() {
        watch.reading(0.09f, pluggedIn = false, listening = true)
        assertEquals(0, withdrawn)
        watch.reading(0.09f, pluggedIn = true, listening = true)
        assertEquals(1, withdrawn)
        watch.reading(0.10f, pluggedIn = true, listening = true)
        assertEquals(1, withdrawn)
        watch.reading(0.10f, pluggedIn = false, listening = true)
        watch.reading(0.10f, pluggedIn = false, listening = false)
        assertEquals(2, withdrawn)
        watch.reading(0.10f, pluggedIn = true, listening = false)
        assertEquals(3, withdrawn)
    }

    @Test
    fun `captions stopping takes the warning off the lock screen too, as on the iPhone`() {
        watch.reading(0.09f, pluggedIn = false, listening = true)
        assertEquals(0, withdrawn)
        watch.listeningChanged(false)
        assertEquals(1, withdrawn)
        watch.listeningChanged(false)
        assertEquals(1, withdrawn)
    }

    @Test
    fun `only listening starting asks for a reading`() {
        assertEquals(false, watch.listeningChanged(false))
        assertEquals(true, watch.listeningChanged(true))
        assertEquals(false, watch.listeningChanged(true))
    }

    @Test
    fun `a reply and a charger during a pause both restore the current warning quietly`() {
        watch.reading(0.10f, pluggedIn = false, listening = true)
        watch.listeningChanged(false)
        assertNull(shown)
        watch.reading(0.10f, pluggedIn = true, listening = false)
        watch.listeningChanged(true)
        watch.reading(0.10f, pluggedIn = true, listening = true)
        assertNull(shown)
        watch.reading(0.09f, pluggedIn = false, listening = true)
        assertEquals(BatteryWarning.Critical(9), shown)
        watch.listeningChanged(false)
        watch.listeningChanged(true)
        watch.reading(null, pluggedIn = false, listening = true)
        assertNull(shown)
        watch.reading(0.08f, pluggedIn = false, listening = true)
        assertEquals(BatteryWarning.Critical(8), shown)
        assertEquals(listOf<BatteryWarning>(BatteryWarning.Critical(10)), warned)
        assertEquals(warned, announced)
    }

    @Test
    fun `while listening the banner tracks the level and clears above the threshold`() {
        watch.reading(0.20f, pluggedIn = false, listening = true)
        assertEquals(BatteryWarning.Low(20), shown)
        watch.reading(0.22f, pluggedIn = false, listening = true)
        assertNull(shown)
        watch.reading(0.18f, pluggedIn = false, listening = true)
        assertEquals(BatteryWarning.Low(18), shown)
        watch.reading(0.10f, pluggedIn = false, listening = true)
        assertEquals(BatteryWarning.Critical(10), shown)
        watch.reading(0.05f, pluggedIn = false, listening = true)
        assertEquals(BatteryWarning.Critical(5), shown)
        watch.reading(null, pluggedIn = false, listening = true)
        assertNull(shown)
        assertEquals(listOf(BatteryWarning.Low(20), BatteryWarning.Critical(10)), warned)
        assertEquals(warned, announced)
    }

    @Test
    fun `dismissal lasts through pauses and charging until a fresh threshold`() {
        watch.reading(0.19f, pluggedIn = false, listening = true)
        watch.dismiss()
        assertNull(shown)
        watch.listeningChanged(false)
        watch.reading(0.17f, pluggedIn = false, listening = true)
        assertNull(shown)
        watch.reading(0.10f, pluggedIn = false, listening = true)
        assertEquals(BatteryWarning.Critical(10), shown)
        watch.dismiss()
        watch.reading(0.10f, pluggedIn = true, listening = false)
        watch.reading(0.09f, pluggedIn = false, listening = true)
        assertNull(shown)
        assertEquals(listOf(BatteryWarning.Low(19), BatteryWarning.Critical(10)), warned)
        assertEquals(warned, announced)
    }
}
