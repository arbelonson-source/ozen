package com.arbelonson.ozen.core

import kotlin.math.PI
import kotlin.math.sin
import kotlin.random.Random
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class SmokeAlarmPatternTest {
    private val rate = 16_000
    private val noise = Random(3)

    private fun tone(hertz: Double, seconds: Double, level: Double = 0.1) =
        FloatArray((rate * seconds).toInt()) { (level * sin(2 * PI * hertz * it / rate)).toFloat() }

    private fun quiet(seconds: Double) = FloatArray((rate * seconds).toInt())

    private fun beeps(count: Int, hertz: Double = 3_100.0, on: Double = 0.5, off: Double = 0.5, pause: Double = 1.5): FloatArray {
        var sound = FloatArray(0)
        repeat(count) { sound += tone(hertz, on) + quiet(off) }
        return sound + quiet(pause - off)
    }

    private fun repeated(times: Int, cycle: FloatArray): FloatArray {
        var sound = FloatArray(0)
        repeat(times) { sound += cycle }
        return sound
    }

    private fun withNoise(sound: FloatArray, level: Double) =
        FloatArray(sound.size) { sound[it] + (level * (noise.nextDouble() * 2 - 1)).toFloat() }

    private fun heardAt(sound: FloatArray, chunk: Int = 1_600): List<Double> {
        val pattern = SmokeAlarmPattern()
        val heard = mutableListOf<Double>()
        sound.toList().chunked(chunk).forEachIndexed { index, part ->
            if (pattern.add(part.toFloatArray())) heard += (index + 1) * chunk.toDouble() / rate
        }
        return heard
    }

    @Test
    fun `a smoke alarm's three beeps and pause are heard by their second round`() {
        val heard = heardAt(repeated(3, beeps(3)))
        assertTrue(heard.isNotEmpty(), "never heard")
        assertTrue(heard.first() in 6.0..8.5, "heard at ${heard.first()} s")
    }

    @Test
    fun `the beeps are still heard under noise as loud as the alarm`() {
        val alarm = repeated(3, beeps(3))
        assertTrue(heardAt(withNoise(alarm, 0.12)).isNotEmpty())
    }

    @Test
    fun `chunks of any size hear the same thing`() {
        val alarm = repeated(3, beeps(3))
        assertEquals(heardAt(alarm, 1_600).size, heardAt(alarm, 777).size)
        assertTrue(heardAt(alarm, 777).isNotEmpty())
    }

    @Test
    fun `one round of three beeps, like a microwave finishing, is not a smoke alarm`() {
        assertEquals(emptyList(), heardAt(beeps(3) + quiet(10.0)))
    }

    @Test
    fun `beeps evenly a second apart, like a truck reversing or an alarm clock, are not a smoke alarm`() {
        assertEquals(emptyList(), heardAt(repeated(14, tone(3_100.0, 0.5) + quiet(0.5))))
    }

    @Test
    fun `four beeps a round is not the three-beep fire pattern`() {
        assertEquals(emptyList(), heardAt(repeated(3, beeps(4))))
    }

    @Test
    fun `a steady tone, silence and plain noise are not a smoke alarm`() {
        assertEquals(emptyList(), heardAt(tone(3_100.0, 12.0)))
        assertEquals(emptyList(), heardAt(quiet(12.0)))
        assertEquals(emptyList(), heardAt(withNoise(quiet(12.0), 0.3)))
    }

    @Test
    fun `the pattern in a low voice, well under the beeper's pitch, is not taken for one`() {
        assertEquals(emptyList(), heardAt(repeated(3, beeps(3, hertz = 440.0))))
    }

    @Test
    fun `a break in the sound starts the count again`() {
        val pattern = SmokeAlarmPattern()
        val first = beeps(3)
        assertFalse(first.toList().chunked(1_600).any { pattern.add(it.toFloatArray()) })
        pattern.add(FloatArray(0))
        val rest = beeps(3) + quiet(2.0)
        assertFalse(rest.toList().chunked(1_600).any { pattern.add(it.toFloatArray()) })
    }

    @Test
    fun `an alarm that keeps sounding is heard again after it was heard`() {
        assertTrue(heardAt(repeated(6, beeps(3))).size >= 2)
    }
}
