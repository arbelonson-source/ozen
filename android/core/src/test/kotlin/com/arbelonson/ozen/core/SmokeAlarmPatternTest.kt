package com.arbelonson.ozen.core

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.sin
import kotlin.random.Random
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class SmokeAlarmPatternTest {
    private val rate = 16_000
    private val noise = Random(3)

    private fun tone(hertz: Double, seconds: Double, level: Double = 0.1, fading: Double = 0.0) =
        FloatArray((rate * seconds).toInt()) { (level * sin(2 * PI * hertz * it / rate) * exp(-fading * it / rate)).toFloat() }

    private fun sliding(from: Double, to: Double, seconds: Double): FloatArray {
        val count = (rate * seconds).toInt()
        var phase = 0.0
        return FloatArray(count) {
            phase += 2 * PI * (from + (to - from) * it / count) / rate
            (0.1 * sin(phase)).toFloat()
        }
    }

    private fun joined(vararg parts: FloatArray): FloatArray {
        var sound = FloatArray(0)
        for (part in parts) sound += part
        return sound
    }

    private fun quiet(seconds: Double) = FloatArray((rate * seconds).toInt())

    private fun beeps(count: Int, hertz: Double = 3_100.0, on: Double = 0.5, off: Double = 0.5, pause: Double = 1.5): FloatArray {
        var sound = FloatArray(0)
        repeat(count) { sound += tone(hertz, on) + quiet(off) }
        return sound + quiet(pause - off)
    }

    private fun threeBeepsThen(other: FloatArray, rest: Double) =
        repeated(6, joined(tone(3_100.0, 0.5), quiet(0.5), tone(3_100.0, 0.5), quiet(0.5), tone(3_100.0, 0.5), quiet(0.5), other, quiet(rest)))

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
    fun `chunks of any size hear the same thing at the same moment`() {
        val alarm = repeated(6, beeps(3))
        val tenths = heardAt(alarm, 1_600)
        assertTrue(tenths.isNotEmpty())
        for (chunk in listOf(1, 160, 777, 4_096)) {
            val other = heardAt(alarm, chunk)
            assertEquals(tenths.size, other.size, "chunk $chunk")
            tenths.zip(other).forEach { (a, b) -> assertTrue(abs(a - b) <= 4_096.0 / rate, "chunk $chunk heard at $b s, not $a s") }
        }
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
    fun `the pattern just under or over the beeper's pitch is not taken for one`() {
        assertEquals(emptyList(), heardAt(repeated(4, beeps(3, hertz = 440.0))))
        assertEquals(emptyList(), heardAt(repeated(4, beeps(3, hertz = 1_900.0))))
        assertEquals(emptyList(), heardAt(repeated(4, beeps(3, hertz = 1_950.0))))
        assertEquals(emptyList(), heardAt(repeated(4, beeps(3, hertz = 4_700.0))))
        assertTrue(heardAt(repeated(4, beeps(3, hertz = 2_100.0))).isNotEmpty())
        assertTrue(heardAt(repeated(4, beeps(3, hertz = 4_400.0))).isNotEmpty())
    }

    @Test
    fun `three beeps and then a long tone, like a ringtone, are not a smoke alarm`() {
        assertEquals(emptyList(), heardAt(threeBeepsThen(tone(3_100.0, 1.5), 0.5)))
        assertEquals(emptyList(), heardAt(threeBeepsThen(tone(2_200.0, 1.5), 0.5)))
    }

    @Test
    fun `three dings and a low dong, like a door chime, are not a smoke alarm`() {
        val ding = tone(3_000.0, 0.5, level = 0.2, fading = 4.0)
        val chime = joined(ding, quiet(0.5), ding, quiet(0.5), ding, quiet(0.5), tone(1_200.0, 0.8, level = 0.2, fading = 3.0), quiet(0.7))
        assertEquals(emptyList(), heardAt(repeated(6, chime)))
        assertEquals(emptyList(), heardAt(threeBeepsThen(tone(1_200.0, 0.8), 0.7)))
    }

    @Test
    fun `three beeps and a short blip are not three beeps and a pause`() {
        assertEquals(emptyList(), heardAt(threeBeepsThen(tone(3_100.0, 0.15), 0.85)))
    }

    @Test
    fun `a short blip between the two rounds is not a smoke alarm`() {
        assertEquals(emptyList(), heardAt(threeBeepsThen(joined(quiet(0.7), tone(3_100.0, 0.15)), 0.15)))
    }

    @Test
    fun `an even beeper with every fourth beep drowned by a clatter is not a smoke alarm`() {
        val beeper = repeated(30, tone(2_800.0, 0.5) + quiet(0.5))
        val clatter = Random(9)
        var at = 3.0
        while (at < 29) {
            val first = (at * rate).toInt()
            for (i in first until first + 5_600) beeper[i] += (0.9 * (clatter.nextDouble() * 2 - 1)).toFloat()
            at += 4.0
        }
        assertEquals(emptyList(), heardAt(beeper))
    }

    @Test
    fun `rounds of three beeps much more than four seconds apart are not the fire signal`() {
        for (cycle in listOf(4.8, 5.2, 5.6, 6.0)) {
            assertEquals(emptyList(), heardAt(repeated(6, beeps(3, pause = cycle - 2.5))), "rounds $cycle s apart")
        }
    }

    @Test
    fun `short quick beeps, like a kitchen timer, are not a smoke alarm`() {
        assertEquals(emptyList(), heardAt(repeated(6, beeps(3, hertz = 2_700.0, on = 0.3, off = 0.6, pause = 2.0))))
    }

    @Test
    fun `whistles that slide in pitch are not beeps`() {
        val chirp = sliding(2_500.0, 3_500.0, 0.4)
        assertEquals(emptyList(), heardAt(repeated(6, joined(chirp, quiet(0.6), chirp, quiet(0.6), chirp, quiet(2.0)))))
    }

    @Test
    fun `short bird-like whistles in threes are not a smoke alarm`() {
        val call = joined(tone(3_000.0, 0.3), quiet(0.8), tone(3_100.0, 0.3), quiet(0.8), tone(3_050.0, 0.3), quiet(2.5))
        assertEquals(emptyList(), heardAt(repeated(6, call)))
    }

    @Test
    fun `three notes of a tune in the fire rhythm are not a smoke alarm`() {
        val tune = joined(tone(2_500.0, 0.5), quiet(0.5), tone(3_100.0, 0.5), quiet(0.5), tone(3_900.0, 0.5), quiet(1.5))
        assertEquals(emptyList(), heardAt(repeated(6, tune)))
    }

    @Test
    fun `long beeps with short gaps are not the fire signal's half-second beeps`() {
        assertEquals(emptyList(), heardAt(repeated(6, beeps(3, on = 0.9, off = 0.1, pause = 1.1))))
    }

    @Test
    fun `beeps three quarters of a second long with quarter-second gaps are not the fire signal`() {
        assertEquals(emptyList(), heardAt(repeated(6, beeps(3, on = 0.75, off = 0.25, pause = 1.25))))
    }

    @Test
    fun `short beeps with long gaps are not the fire signal's half-second beeps`() {
        assertEquals(emptyList(), heardAt(repeated(6, beeps(3, on = 0.38, off = 0.7, pause = 1.7))))
    }

    @Test
    fun `a low chime in the pause or between the beeps is not a smoke alarm`() {
        val low = tone(500.0, 0.5)
        assertEquals(emptyList(), heardAt(threeBeepsThen(low, 0.5)), "after the beeps")
        val chime = tone(500.0, 0.4)
        val beepAndChime = joined(tone(3_100.0, 0.5), quiet(0.05), chime, quiet(0.05))
        val between = joined(beepAndChime, beepAndChime, beepAndChime, quiet(1.0))
        assertEquals(emptyList(), heardAt(repeated(6, between)), "between the beeps")
        val round = beeps(3).copyOf().also { sound -> low.forEachIndexed { i, value -> sound[(3.0 * rate).toInt() + i] += value } }
        assertEquals(emptyList(), heardAt(repeated(6, round)), "through the pause")
    }

    @Test
    fun `a low tone that is still sounding when a later tone closes still breaks the pause`() {
        val beep = joined(tone(3_125.0, 0.5), quiet(0.5))
        val before = joined(beep, beep, beep, quiet(1.0), beep, beep, beep)
        val length = (10.0 * rate).toInt()
        val sound = FloatArray(length) { if (it < before.size) before[it] else 0f }
        for ((hertz, from, to) in listOf(Triple(500.0, 6.8, 10.0), Triple(6_000.0, 7.8, 8.0))) {
            val extra = tone(hertz, to - from)
            val offset = (from * rate).toInt()
            for (i in extra.indices) sound[offset + i] += extra[i]
        }
        assertEquals(emptyList(), heardAt(sound))
    }

    @Test
    fun `an alarm at the quick and slow ends of the standard's timing is heard`() {
        assertTrue(heardAt(repeated(6, beeps(3, on = 0.45, off = 0.45, pause = 1.35))).isNotEmpty(), "quick")
        assertTrue(heardAt(repeated(6, beeps(3, on = 0.55, off = 0.55, pause = 1.65))).isNotEmpty(), "slow")
    }

    @Test
    fun `an alarm that runs about 15 percent fast, like a recorded smoke alarm, is heard`() {
        val fast = repeated(6, beeps(3, on = 0.43, off = 0.418, pause = 1.266))
        val heard = heardAt(fast)
        assertTrue(heard.isNotEmpty(), "never heard")
        assertTrue(heard.first() in 5.5..8.5, "heard at ${heard.first()} s")
        assertTrue(heardAt(repeated(6, beeps(3, on = 0.42, off = 0.4, pause = 1.22))).isNotEmpty(), "0.82 s apart")
    }

    @Test
    fun `beeps much faster than the fire signal are still not a smoke alarm`() {
        assertEquals(emptyList(), heardAt(repeated(8, beeps(3, on = 0.4, off = 0.3, pause = 1.0))), "0.7 s apart")
        assertEquals(emptyList(), heardAt(repeated(8, beeps(3, on = 0.38, off = 0.22, pause = 0.8))), "0.6 s apart")
    }

    @Test
    fun `beeps that drop out for a moment in the middle are still whole beeps`() {
        val beep = joined(tone(3_100.0, 0.25), quiet(0.04), tone(3_100.0, 0.21))
        val alarm = repeated(4, joined(beep, quiet(0.5), beep, quiet(0.5), beep, quiet(1.5)))
        assertTrue(heardAt(alarm).isNotEmpty())
    }

    @Test
    fun `an alarm whose echo rings on quietly between the beeps is still heard`() {
        val dry = repeated(4, beeps(3))
        val echo = tone(3_100.0, dry.size.toDouble() / rate, level = 0.1 * 0.18)
        val heard = heardAt(FloatArray(dry.size) { dry[it] + if (dry[it] == 0f) echo[it] else 0f })
        assertTrue(heard.isNotEmpty(), "never heard")
        assertTrue(heard.first() in 6.0..8.5, "heard at ${heard.first()} s")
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

    private fun square(hertz: Double, seconds: Double): FloatArray {
        val harmonics = (1..99 step 2).takeWhile { it * hertz < 7_800 }
        return FloatArray((rate * seconds).toInt()) { i ->
            (0.1 * harmonics.sumOf { sin(2 * PI * it * hertz * i / rate) / it }).toFloat()
        }
    }

    private fun wobbling(hertz: Double, seconds: Double, perSecond: Double, from: Double): FloatArray {
        var phase = 0.0
        return FloatArray((rate * seconds).toInt()) {
            phase += 2 * PI * hertz * (1 + 0.05 * sin(2 * PI * perSecond * (from + it.toDouble() / rate))) / rate
            (0.1 * sin(phase)).toFloat()
        }
    }

    private fun wobblingAlarm(hertz: Double, perSecond: Double) = joined(
        *(0 until 4).flatMap { round ->
            (0 until 3).flatMap { beep ->
                listOf(wobbling(hertz, 0.5, perSecond, round * 4.0 + beep), quiet(0.5))
            } + quiet(1.0)
        }.toTypedArray(),
    )

    private fun squareAlarm(hertz: Double) =
        repeated(4, joined(square(hertz, 0.5), quiet(0.5), square(hertz, 0.5), quiet(0.5), square(hertz, 0.5), quiet(1.5)))

    private fun buzzer(loudest: List<Int>): FloatArray {
        var at = 0
        fun beep(): FloatArray {
            val part = FloatArray(rate / 2) { i ->
                val strong = loudest[(at + i / 1_600) % loudest.size]
                (10..12).sumOf { (if (it == strong) 0.1 else 0.07) * sin(2 * PI * 218.75 * it * i / rate) }.toFloat()
            }
            at += 1
            return part
        }
        return joined(*(0 until 4).flatMap { listOf(beep(), quiet(0.5), beep(), quiet(0.5), beep(), quiet(1.5)) }.toTypedArray())
    }

    @Test
    fun `a low 520 Hz square-wave alarm, made for people who sleep through high beeps, is heard`() {
        for (hertz in listOf(470.0, 520.0, 570.0)) {
            val heard = heardAt(squareAlarm(hertz))
            assertTrue(heard.isNotEmpty(), "$hertz Hz never heard")
            assertTrue(heard.first() in 6.0..8.5, "$hertz Hz heard at ${heard.first()} s")
        }
    }

    @Test
    fun `a low alarm is still heard under noise that drowns its upper harmonics`() {
        assertTrue(heardAt(withNoise(squareAlarm(520.0), 0.12)).isNotEmpty())
    }

    @Test
    fun `a low hum, one long low beep, one round or even low beeps are not a smoke alarm`() {
        assertEquals(emptyList(), heardAt(square(520.0, 14.0)), "hum")
        assertEquals(emptyList(), heardAt(joined(quiet(1.0), square(520.0, 2.0), quiet(10.0))), "one long beep")
        assertEquals(emptyList(), heardAt(joined(square(520.0, 0.5), quiet(0.5), square(520.0, 0.5), quiet(0.5), square(520.0, 0.5), quiet(10.0))), "one round")
        assertEquals(emptyList(), heardAt(repeated(14, joined(square(520.0, 0.5), quiet(0.5)))), "even beeps")
    }

    @Test
    fun `a pure low tone in the fire rhythm, without a square wave's overtones, is not taken for the low alarm`() {
        assertEquals(emptyList(), heardAt(repeated(4, beeps(3, hertz = 520.0))))
    }

    @Test
    fun `three beeps spread further apart in pitch than a wobble leaves them are not a smoke alarm`() {
        val notes = joined(tone(3_100.0, 0.5), quiet(0.5), tone(2_900.0, 0.5), quiet(0.5), tone(3_300.0, 0.5), quiet(1.5))
        assertEquals(emptyList(), heardAt(repeated(6, notes)))
    }

    @Test
    fun `two rounds whose six beeps drift more than 11 percent apart in pitch are not a smoke alarm`() {
        fun round(vararg hertz: Double) =
            joined(tone(hertz[0], 0.5), quiet(0.5), tone(hertz[1], 0.5), quiet(0.5), tone(hertz[2], 0.5), quiet(1.5))
        val drifting = joined(round(3_000.0, 3_150.0, 3_300.0), round(3_000.0, 2_850.0, 2_750.0))
        assertEquals(emptyList(), heardAt(repeated(3, drifting)))
    }

    @Test
    fun `pulsed low beeps beside a steady tone at three times their pitch are not taken for a square wave`() {
        val pulsed = repeated(4, beeps(3, hertz = 520.0))
        val steady = tone(1_560.0, pulsed.size.toDouble() / rate, level = 0.03)
        assertEquals(emptyList(), heardAt(FloatArray(pulsed.size) { pulsed[it] + steady[it] }))
    }

    @Test
    fun `gliding low beeps between two steady tones near three times their pitch are not taken for a square wave`() {
        val sound = tone(1_500.0, 10.0, level = 0.04)
        val second = tone(1_650.0, 10.0, level = 0.015)
        for (i in sound.indices) sound[i] += second[i]
        for (start in listOf(0, 1, 2, 4, 5, 6)) {
            sliding(500.0, 550.0, 0.5).forEachIndexed { i, value -> sound[start * rate + i] += value }
        }
        assertEquals(emptyList(), heardAt(sound))
    }

    @Test
    fun `pulsed low beeps beside two steady tones that beat near three times their pitch are not a square wave`() {
        val pulsed = repeated(3, beeps(3, hertz = 520.0))
        val seconds = pulsed.size.toDouble() / rate
        for ((low, high, level) in listOf(Triple(1_560.0, 1_580.0, 0.02), Triple(1_545.0, 1_576.25, -0.02))) {
            val first = tone(low, seconds, level = 0.02)
            val second = tone(high, seconds, level = level)
            assertEquals(emptyList(), heardAt(FloatArray(pulsed.size) { pulsed[it] + first[it] + second[it] }), "$low and $high Hz")
        }
    }

    @Test
    fun `three notes 15 percent apart that take turns in the fire rhythm are not a smoke alarm`() {
        fun round(a: Double, b: Double, c: Double) =
            joined(tone(a, 0.5), quiet(0.5), tone(b, 0.5), quiet(0.5), tone(c, 0.5), quiet(1.5))
        val turns = joined(round(2_236.0, 2_398.0, 2_571.0), round(2_398.0, 2_571.0, 2_236.0), round(2_571.0, 2_236.0, 2_398.0))
        assertEquals(emptyList(), heardAt(repeated(2, turns)))
    }

    @Test
    fun `a horn near 2 kHz whose pitch wavers is heard`() {
        for ((hertz, perSecond) in listOf(2_050.0 to 3.0, 2_100.0 to 0.5, 2_200.0 to 0.37)) {
            assertTrue(heardAt(wobblingAlarm(hertz, perSecond)).isNotEmpty(), "$hertz Hz wavering $perSecond times a second")
        }
    }

    @Test
    fun `beeps that start at 2 kHz and glide down to 1900 Hz are heard`() {
        val glide = sliding(2_000.0, 1_900.0, 0.5)
        val alarm = repeated(4, joined(glide, quiet(0.5), glide, quiet(0.5), glide, quiet(1.5)))
        assertTrue(heardAt(alarm).isNotEmpty())
    }

    @Test
    fun `a buzzing horn whose loudest overtone moves within a beep is heard`() {
        assertTrue(heardAt(buzzer(listOf(11, 10, 12, 10, 12))).isNotEmpty())
    }

    private fun held(pattern: SmokeAlarmPattern): Int {
        fun field(owner: Any, name: String) = owner.javaClass.getDeclaredField(name).also { it.isAccessible = true }.get(owner)
        var total = (field(pattern, "sounds") as List<*>).size
        for (run in listOf("beepRun", "toneRun", "lowRun")) total += (field(field(pattern, run)!!, "bins") as IntArray).size
        return total
    }

    @Test
    fun `hours of one steady tone keep what is held small and the alarm is still heard after it`() {
        val pattern = SmokeAlarmPattern()
        val second = tone(3_100.0, 1.0)
        val before = held(pattern)
        repeat(3 * 3_600) { assertFalse(pattern.add(second)) }
        assertEquals(before, held(pattern))
        pattern.add(FloatArray(0))
        assertEquals(before, held(pattern))
        val alarm = repeated(6, beeps(3))
        assertTrue(alarm.toList().chunked(1_600).any { pattern.add(it.toFloatArray()) })
    }

    @Test
    fun `hours of one steady tone that stops and starts again keep what is held small`() {
        val pattern = SmokeAlarmPattern()
        val second = tone(3_100.0, 1.0)
        val before = held(pattern)
        repeat(3 * 3_600) { assertFalse(pattern.add(second)) }
        pattern.add(quiet(2.0))
        assertTrue(held(pattern) <= before + 2)
        assertTrue(repeated(6, beeps(3)).toList().chunked(1_600).any { pattern.add(it.toFloatArray()) })
    }
}
