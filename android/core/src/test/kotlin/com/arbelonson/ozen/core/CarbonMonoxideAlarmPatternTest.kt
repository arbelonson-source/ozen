package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlin.random.Random
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class CarbonMonoxideAlarmPatternTest {
    private val rate = 16_000
    private val noise = Random(3)

    private fun tone(hertz: Double, seconds: Double, level: Double = 0.1) =
        FloatArray((rate * seconds).toInt()) { (level * sin(2 * PI * hertz * it / rate)).toFloat() }

    private fun square(hertz: Double, seconds: Double): FloatArray {
        val harmonics = generateSequence(1.0) { it + 2.0 }.takeWhile { it < 7_800 / hertz }.toList()
        return FloatArray((rate * seconds).toInt()) { i ->
            var sum = 0.0
            for (k in harmonics) sum += sin(2 * PI * k * hertz * i / rate) / k
            (0.1 * sum).toFloat()
        }
    }

    private fun quiet(seconds: Double) = FloatArray((rate * seconds).toInt())

    private fun beeps(count: Int, hertz: Double = 3_100.0, on: Double = 0.1, off: Double = 0.1, pause: Double = 5.0, wave: String = "tone"): FloatArray {
        val beep = if (wave == "square") square(hertz, on) else tone(hertz, on)
        var sound = FloatArray(0)
        repeat(count) { sound += beep + quiet(off) }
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
        val pattern = CarbonMonoxideAlarmPattern()
        val heard = mutableListOf<Double>()
        sound.toList().chunked(chunk).forEachIndexed { index, part ->
            if (pattern.add(part.toFloatArray())) heard += (index + 1) * chunk.toDouble() / rate
        }
        return heard
    }

    @Test
    fun `a carbon monoxide alarm's four short beeps and pause are heard by their second round`() {
        val heard = heardAt(repeated(3, beeps(4)))
        assertTrue(heard.isNotEmpty(), "never heard")
        assertTrue(heard.first() in 7.0..10.5, "heard at ${heard.first()} s")
    }

    @Test
    fun `the beeps are heard at the pitches carbon monoxide alarms use`() {
        for (hertz in listOf(2_900.0, 3_100.0, 3_400.0, 3_700.0)) {
            assertTrue(heardAt(repeated(3, beeps(4, hertz = hertz))).isNotEmpty(), "$hertz Hz")
        }
    }

    @Test
    fun `the beeps are still heard under noise as loud as the alarm`() {
        assertTrue(heardAt(withNoise(repeated(3, beeps(4)), 0.12)).isNotEmpty())
    }

    @Test
    fun `chunks of any size hear the same thing at the same moment`() {
        val alarm = repeated(6, beeps(4))
        val tenths = heardAt(alarm, 1_600)
        assertTrue(tenths.isNotEmpty())
        for (chunk in listOf(1, 160, 777, 4_096)) {
            val other = heardAt(alarm, chunk)
            assertEquals(tenths.size, other.size, "chunk $chunk")
            tenths.zip(other).forEach { (a, b) -> assertTrue(abs(a - b) <= 4_096.0 / rate, "chunk $chunk heard at $b s, not $a s") }
        }
    }

    @Test
    fun `an alarm that keeps sounding is heard again after two more rounds`() {
        val heard = heardAt(repeated(8, beeps(4)))
        assertTrue(heard.size >= 3, "heard at $heard")
        heard.zipWithNext().forEach { (a, b) -> assertTrue(b - a >= 9.0, "heard at $a s and again at $b s") }
    }

    @Test
    fun `a break in the sound starts the count again`() {
        val pattern = CarbonMonoxideAlarmPattern()
        val first = beeps(4)
        assertFalse(first.toList().chunked(1_600).any { pattern.add(it.toFloatArray()) })
        pattern.add(FloatArray(0))
        val rest = beeps(4) + quiet(3.0)
        assertFalse(rest.toList().chunked(1_600).any { pattern.add(it.toFloatArray()) })
    }

    @Test
    fun `one round of four beeps, like a button pressed on a detector, is not a carbon monoxide alarm`() {
        assertEquals(emptyList(), heardAt(beeps(4) + quiet(10.0)))
    }

    @Test
    fun `three or five short beeps a round are not the four-beep signal`() {
        assertEquals(emptyList(), heardAt(repeated(4, beeps(3))))
        assertEquals(emptyList(), heardAt(repeated(4, beeps(5))))
        assertEquals(emptyList(), heardAt(repeated(4, beeps(6))))
    }

    @Test
    fun `the three half-second beeps of a smoke alarm are not a carbon monoxide alarm`() {
        assertEquals(emptyList(), heardAt(repeated(4, beeps(3, on = 0.5, off = 0.5, pause = 1.5))))
        assertEquals(emptyList(), heardAt(repeated(4, beeps(4, on = 0.5, off = 0.5, pause = 1.5))))
    }

    @Test
    fun `even short beeps that never pause, like a button toy or a countdown, are not a carbon monoxide alarm`() {
        assertEquals(emptyList(), heardAt(repeated(60, tone(3_100.0, 0.1) + quiet(0.1))))
        assertEquals(emptyList(), heardAt(repeated(8, beeps(4, pause = 1.5))))
    }

    @Test
    fun `rounds much further apart or much closer than the signal are not a carbon monoxide alarm`() {
        assertEquals(emptyList(), heardAt(repeated(4, beeps(4, pause = 9.0))))
        assertEquals(emptyList(), heardAt(repeated(4, beeps(4, pause = 3.0))))
    }

    @Test
    fun `long beeps and wide gaps are not the signal's short beeps`() {
        assertEquals(emptyList(), heardAt(repeated(4, beeps(4, on = 0.35, off = 0.1))))
        assertEquals(emptyList(), heardAt(repeated(4, beeps(4, on = 0.1, off = 0.35))))
        assertEquals(emptyList(), heardAt(repeated(4, beeps(4, on = 0.03, off = 0.1))))
    }

    @Test
    fun `beeps of two pitches in one round are not one alarm`() {
        val round = tone(3_000.0, 0.1) + quiet(0.1) + tone(3_000.0, 0.1) + quiet(0.1) +
            tone(3_700.0, 0.1) + quiet(0.1) + tone(3_700.0, 0.1) + quiet(4.9)
        assertEquals(emptyList(), heardAt(repeated(4, round)))
    }

    @Test
    fun `the pattern under or over the beeper's pitch is not taken for one`() {
        assertEquals(emptyList(), heardAt(repeated(4, beeps(4, hertz = 440.0))))
        assertEquals(emptyList(), heardAt(repeated(4, beeps(4, hertz = 1_500.0))))
        assertEquals(emptyList(), heardAt(repeated(4, beeps(4, hertz = 4_800.0))))
        assertEquals(emptyList(), heardAt(repeated(4, beeps(4, hertz = 520.0))))
    }

    @Test
    fun `a low 520 Hz square-wave alarm in the four-beep rhythm is heard through its harmonics in the beeper band`() {
        assertTrue(heardAt(repeated(3, beeps(4, hertz = 520.0, wave = "square"))).isNotEmpty())
    }

    @Test
    fun `a chime in the pause between rounds is not a carbon monoxide alarm`() {
        val round = beeps(4, pause = 1.5) + tone(3_100.0, 0.1) + quiet(1.4)
        assertEquals(emptyList(), heardAt(repeated(5, round)))
    }

    @Test
    fun `a steady tone, silence and plain noise are not a carbon monoxide alarm`() {
        assertEquals(emptyList(), heardAt(tone(3_100.0, 12.0)))
        assertEquals(emptyList(), heardAt(quiet(12.0)))
        assertEquals(emptyList(), heardAt(withNoise(quiet(12.0), 0.3)))
    }

    @Test
    fun `smoke alarm timing is still heard by the smoke alarm and not by this one`() {
        val alarm = repeated(3, beeps(3, on = 0.5, off = 0.5, pause = 1.5))
        val smoke = SmokeAlarmPattern()
        var smokeHeard = false
        alarm.toList().chunked(1_600).forEach { if (smoke.add(it.toFloatArray())) smokeHeard = true }
        assertTrue(smokeHeard)
        assertEquals(emptyList(), heardAt(alarm))
    }

    @Test
    fun continuingAlarm() {
        val file = File(System.getProperty("ozen.fixtures"), "logic/co-continuation.json")
        val failures = mutableListOf<String>()
        for (item in Json.parseToJsonElement(file.readText()).jsonArray.map { it.jsonObject }) {
            val starts = item.getValue("starts").jsonArray.map { it.jsonPrimitive.int }
            val expected = item.getValue("alerts").jsonArray.map { it.jsonPrimitive.int }
            val offAt = item["offAt"]?.jsonPrimitive?.int ?: -1
            val resumeAt = item["resumeAt"]?.jsonPrimitive?.int ?: (offAt + 1)
            val history = CarbonMonoxideAlarmPattern.History()
            var pattern = CarbonMonoxideAlarmPattern(history)
            var gate = SoundAlertGate()
            val policy = SoundEventPolicy()
            val alerts = mutableListOf<Int>()
            // Keep listening past the 18-second sound history so the first beep
            // falling out of the buffer cannot turn a rejected round into an alert.
            for (second in 0 until starts.last() + 20) {
                if (second == resumeAt && item["restart"]?.jsonPrimitive?.content == "true") {
                    pattern = CarbonMonoxideAlarmPattern(history)
                    gate = SoundAlertGate()
                }
                val count = if (second == starts.last()) item["lastCount"]?.jsonPrimitive?.int ?: 4 else 4
                val hz = if (second == starts.last()) item["lastHz"]?.jsonPrimitive?.int ?: 3100 else 3100
                val beep = tone(hz.toDouble(), 0.1)
                for (tick in 0 until 10) {
                    val on = second in starts && tick % 2 == 0 && tick < 2 * count
                    for (chunk in gate.pass(if (on) beep else quiet(0.1), second !in offAt until resumeAt)) {
                        val time = second + (tick + 1) / 10.0
                        if (!pattern.add(chunk, time)) continue
                        val reading = SoundObservation("carbon_monoxide_alarm", 1.0, time)
                        if (policy.evaluate(reading) != null) alerts += time.toInt()
                    }
                }
            }
            if (alerts != expected) failures += "${item["name"]} expected $expected, got $alerts"
        }
        assertTrue(failures.isEmpty(), failures.joinToString())
    }
}
