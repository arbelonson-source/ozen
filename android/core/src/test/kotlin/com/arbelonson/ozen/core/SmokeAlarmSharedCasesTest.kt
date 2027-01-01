package com.arbelonson.ozen.core

import java.io.File
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.double
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class SmokeAlarmSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/smoke-alarm-pattern.json").readText(Charsets.UTF_8)).jsonObject
    private val rate = 16_000

    private fun quiet(seconds: Double) = FloatArray((rate * seconds).toInt())

    private fun tone(hertz: Double, seconds: Double, level: Double): FloatArray {
        val sampleRate = rate.toDouble()
        return FloatArray((sampleRate * seconds).toInt()) { (level * sin(2 * PI * hertz * (it.toDouble() / sampleRate))).toFloat() }
    }

    private fun square(hertz: Double, seconds: Double): FloatArray {
        val harmonics = generateSequence(1.0) { it + 2.0 }.takeWhile { it < 7_800 / hertz }.toList()
        return FloatArray((rate * seconds).toInt()) { i ->
            val time = i.toDouble() / rate
            var sum = 0.0
            for (k in harmonics) sum += sin(2 * PI * k * hertz * time) / k
            (0.1 * sum).toFloat()
        }
    }

    private fun slide(from: Double, to: Double, seconds: Double): FloatArray {
        val count = (rate * seconds).toInt()
        var phase = 0.0
        return FloatArray(count) {
            phase += 2 * PI * (from + (to - from) * it.toDouble() / count) / rate
            (0.1 * sin(phase)).toFloat()
        }
    }

    private fun wobble(hertz: Double, seconds: Double, perSecond: Double, start: Double): FloatArray {
        var phase = 0.0
        return FloatArray((rate * seconds).toInt()) {
            val time = start + it.toDouble() / rate
            phase += 2 * PI * hertz * (1 + 0.05 * sin(2 * PI * perSecond * time)) / rate
            (0.1 * sin(phase)).toFloat()
        }
    }

    private fun build(segments: JsonArray): FloatArray {
        var sound = FloatArray(0)
        for (part in segments.map { it.jsonObject }) {
            fun number(key: String) = part.getValue(key).jsonPrimitive.double
            sound += when {
                "quiet" in part -> quiet(number("quiet"))
                "tone" in part -> tone(number("tone"), number("seconds"), number("level"))
                "square" in part -> square(number("square"), number("seconds"))
                "slide" in part -> part.getValue("slide").jsonArray.let { slide(it[0].jsonPrimitive.double, it[1].jsonPrimitive.double, number("seconds")) }
                "wobble" in part -> wobble(number("wobble"), number("seconds"), number("perSecond"), number("from"))
                "beeps" in part -> {
                    val beeps = part.getValue("beeps").jsonObject
                    fun value(key: String) = beeps.getValue(key).jsonPrimitive.double
                    val beep = if (beeps.getValue("wave").jsonPrimitive.content == "square") square(value("hertz"), value("on")) else tone(value("hertz"), value("on"), 0.1)
                    var round = FloatArray(0)
                    repeat(beeps.getValue("count").jsonPrimitive.int) { round += beep + quiet(value("off")) }
                    round + quiet(value("pause") - value("off"))
                }
                else -> {
                    val once = build(part.getValue("parts").jsonArray)
                    var all = FloatArray(0)
                    repeat(part.getValue("repeat").jsonPrimitive.int) { all += once }
                    all
                }
            }
        }
        return sound
    }

    private fun withNoise(sound: FloatArray, level: Double, seed: Long): FloatArray {
        var state = seed.toULong()
        return FloatArray(sound.size) {
            state += 0x9E37_79B9_7F4A_7C15UL
            var z = state
            z = (z xor (z shr 30)) * 0xBF58_476D_1CE4_E5B9UL
            z = (z xor (z shr 27)) * 0x94D0_49BB_1331_11EBUL
            z = z xor (z shr 31)
            sound[it] + (level * ((z shr 11).toDouble() / 9_007_199_254_740_992.0 * 2 - 1)).toFloat()
        }
    }

    private fun heardAt(sound: FloatArray, chunk: Int, add: (FloatArray) -> Boolean): List<Double> {
        val heard = mutableListOf<Double>()
        var index = 0
        var start = 0
        while (start < sound.size) {
            if (add(sound.copyOfRange(start, minOf(start + chunk, sound.size)))) heard += (index + 1) * chunk.toDouble() / rate
            index += 1
            start += chunk
        }
        return heard
    }

    private fun soundOf(item: JsonObject): FloatArray {
        val sound = build(item.getValue("signal").jsonArray)
        item["echo"]?.jsonObject?.let { echo ->
            val delay = echo.getValue("delaySamples").jsonPrimitive.int
            val gain = echo.getValue("gain").jsonPrimitive.double.toFloat()
            for (i in delay until sound.size) sound[i] += gain * sound[i - delay]
            // Verify that the first gap really contains a fading tail.
            val end = rate / 10
            val first = (end until end + delay).maxOf { abs(sound[it]) }
            val next = (end + delay until end + 2 * delay).maxOf { abs(sound[it]) }
            assertTrue(first > 0 && abs(next / first - gain) < 0.001f, "Missing decaying echo: $first, $next")
        }
        val level = item["noise"]?.jsonPrimitive?.double ?: return sound
        return withNoise(sound, level, table.getValue("noiseSeed").jsonPrimitive.int.toLong())
    }

    private fun mismatches(key: String, absent: List<Double>?, listen: () -> (FloatArray) -> Boolean): Pair<List<String>, Pair<Int, Int>> {
        val failures = mutableListOf<String>()
        var yes = 0
        var no = 0
        for (item in table.getValue("cases").jsonArray.map { it.jsonObject }) {
            val heard = heardAt(soundOf(item), table.getValue("chunk").jsonPrimitive.int, listen())
            val expected = item[key] as? JsonArray
            val id = item.getValue("id").jsonPrimitive.content
            val wanted = if (expected != null) expected.map { it.jsonPrimitive.doubleOrNull ?: Double.NaN } else absent
            if (wanted == null) {
                failures += "$id: table has no answer, Kotlin $heard"
            } else if (wanted.size != heard.size || wanted.zip(heard).any { (a, b) -> abs(a - b) > 0.001 }) {
                failures += "$id: table $wanted, Kotlin $heard"
            }
            if (heard.isEmpty()) no += 1 else yes += 1
        }
        return failures to (yes to no)
    }

    @Test
    fun `every signal raises the same smoke alarm alerts at the same moments as on the other phone`() {
        assertEquals(rate, table.getValue("rate").jsonPrimitive.int)
        val (failures, counts) = mismatches("alertAt", null) { SmokeAlarmPattern().let { pattern -> pattern::add } }
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
        assertTrue(counts.first >= 15 && counts.second >= 20, "${counts.first} alerting, ${counts.second} silent")
    }

    @Test
    fun `every signal raises the same carbon monoxide alarm alerts at the same moments as on the other phone`() {
        val (failures, counts) = mismatches("monoxideAt", emptyList()) { CarbonMonoxideAlarmPattern().let { pattern -> pattern::add } }
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
        assertTrue(counts.first >= 8 && counts.second >= 40, "${counts.first} alerting, ${counts.second} silent")
    }
}
