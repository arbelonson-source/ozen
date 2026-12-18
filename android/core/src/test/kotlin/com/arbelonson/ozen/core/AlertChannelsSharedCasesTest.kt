package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class AlertChannelsSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/alert-channels.json").readText(Charsets.UTF_8)).jsonObject
    private val day = 20_000.0 * 86_400

    private class Row(val alert: SoundEvent, val label: String, val expected: JsonElement)

    private fun rows(channel: String): List<Row> {
        val rows = table.getValue("rows").jsonArray.map { it.jsonObject }.filter { it.getValue("channel").jsonPrimitive.content == channel }
        assertTrue(rows.size >= 4, channel)
        return rows.map {
            val id = it.getValue("alert").jsonPrimitive.content
            Row(SoundEventCatalog.event(id)!!, "$id $channel", it.getValue("expected"))
        }
    }

    private fun JsonElement.obj(key: String): JsonObject? = jsonObject.getValue(key).takeIf { it !is JsonNull }?.jsonObject

    private fun JsonObject.number(key: String) = getValue(key).jsonPrimitive.double

    private fun failures(check: MutableList<String>.() -> Unit) {
        val failures = mutableListOf<String>()
        failures.check()
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }

    private fun MutableList<String>.expect(label: String, actual: Any?, expected: Any?) {
        val same = if (actual is Double && expected is Double) abs(actual - expected) < 1e-9 else actual == expected
        if (!same) add("$label: table $expected, Kotlin $actual")
    }

    @Test
    fun `every alert has the importance the table says`() = failures {
        for (row in rows("importance")) expect(row.label, row.alert.importance.name.lowercase(), row.expected.jsonPrimitive.content)
    }

    @Test
    fun `the screen reader is given the same words, urgent or not`() = failures {
        Localization.withLanguage(UILanguage.English) {
            for (row in rows("announcement")) {
                expect(row.label, SoundAlertSpeech.spoken(row.alert), row.expected.jsonObject.getValue("text").jsonPrimitive.content)
                expect("${row.label} urgent", SoundAlertSpeech.isUrgent(row.alert), row.expected.jsonObject.getValue("urgent").jsonPrimitive.boolean)
            }
        }
    }

    @Test
    fun `the buzz is the same pattern`() = failures {
        for (row in rows("vibration")) {
            val pattern = AlertVibration.pattern(row.alert.importance)
            val want = row.expected.jsonObject
            expect("${row.label} pulses", pattern.pulses.size, want.getValue("pulses").jsonPrimitive.int)
            expect("${row.label} seconds", pattern.totalSeconds, want.number("seconds"))
            expect("${row.label} sharpness", pattern.pulses[0].sharpness.toDouble(), want.number("sharpness").toFloat().toDouble())
        }
    }

    @Test
    fun `the screen flash is the same pattern, with and without reduce motion`() = failures {
        for (row in rows("screenFlash")) {
            for ((key, reduce) in listOf("normal" to false, "reduceMotion" to true)) {
                val flash = AlertFlash.pattern(row.alert.importance, reduce)
                val want = if (row.expected is JsonNull) null else row.expected.obj(key)
                if (want == null) {
                    expect("${row.label} $key", flash, null)
                    continue
                }
                expect("${row.label} $key lit", flash?.litSeconds, want.number("lit"))
                expect("${row.label} $key dark", flash?.darkSeconds, want.number("dark"))
                expect("${row.label} $key count", flash?.count, want.getValue("count").jsonPrimitive.int)
            }
        }
    }

    @Test
    fun `the camera light runs the same pattern and under the same conditions`() = failures {
        val window = table.getValue("quietHours").jsonObject
        val hours = QuietHours(true, window.getValue("start").jsonPrimitive.int, window.getValue("end").jsonPrimitive.int)
        val midday = day + window.number("awayMiddaySecond")
        val night = day + window.number("awayQuietSecond")
        for (row in rows("cameraLight")) {
            val want = row.expected.jsonObject
            val importance = row.alert.importance
            for ((key, reduce) in listOf("normal" to false, "reduceMotion" to true)) {
                val steps = TorchFlash.pattern(importance, reduce)
                val pattern = want.obj(key)
                if (pattern == null) {
                    expect("${row.label} $key", steps, null)
                    continue
                }
                expect("${row.label} $key steps", steps?.size, pattern.getValue("steps").jsonPrimitive.int)
                expect("${row.label} $key first", steps?.first()?.onSeconds, pattern.number("firstOn"))
                expect("${row.label} $key seconds", steps?.sumOf { it.onSeconds + it.offSeconds }, pattern.number("seconds"))
            }
            expect("${row.label} away", TorchFlash.shouldFlash(true, importance, false, hours, midday, 0), want.getValue("androidAway").jsonPrimitive.boolean)
            expect("${row.label} away at night", TorchFlash.shouldFlash(true, importance, false, hours, night, 0), want.getValue("androidAwayQuietHours").jsonPrimitive.boolean)
            expect("${row.label} in front", TorchFlash.shouldFlash(true, importance, true, hours, midday, 0), want.getValue("androidInFront").jsonPrimitive.boolean)
        }
    }

    @Test
    fun `every camera light difference between the phones is marked with a kind and a reason, and no other is`() = failures {
        val situations = listOf(
            Triple("inFront", "iphoneInFront", "androidInFront"),
            Triple("away", "iphoneAway", "androidAway"),
            Triple("awayInQuietHours", "iphoneAway", "androidAwayQuietHours"),
            Triple("sound", "iphoneSound", "androidAway"),
        )
        for (row in rows("cameraLight")) {
            val want = row.expected.jsonObject
            val marks = want["differences"]?.jsonObject ?: JsonObject(emptyMap())
            val differing = situations.filter { (_, iphone, android) -> want[iphone]?.jsonPrimitive?.content != want[android]?.jsonPrimitive?.content }.map { it.first }.toSet()
            expect("${row.label} marked", marks.keys, differing)
            for ((situation, mark) in marks) {
                expect("${row.label} $situation kind", mark.jsonObject["kind"]?.jsonPrimitive?.content in setOf("platform", "owner"), true)
                expect("${row.label} $situation reason", mark.jsonObject["reason"]?.jsonPrimitive?.content.isNullOrBlank(), false)
            }
        }
    }

    @Test
    fun `the notification with the phone locked or Ozen away, and in quiet hours, is the same`() = failures {
        val window = table.getValue("quietHours").jsonObject
        val hours = QuietHours(true, window.getValue("start").jsonPrimitive.int, window.getValue("end").jsonPrimitive.int)
        Localization.withLanguage(UILanguage.English) {
            for (row in rows("notification")) {
                val cases = listOf(
                    Triple("inFront", true, window.number("awayMiddaySecond")),
                    Triple("away", false, window.number("awayMiddaySecond")),
                    Triple("awayInQuietHours", false, window.number("awayQuietSecond")),
                )
                for ((key, active, second) in cases) {
                    val now = day + second
                    val made = BackgroundAlertPolicy(quietHours = hours).notification(SoundAlert(event = row.alert, confidence = 0.9, timestamp = now), active, now, 0)
                    val want = row.expected.obj(key)
                    val label = "${row.label} $key"
                    if (want == null) {
                        expect(label, made, null)
                        continue
                    }
                    expect("$label title", made?.title, want.getValue("title").jsonPrimitive.content)
                    expect("$label body", made?.body, want.getValue("body").jsonPrimitive.content)
                    expect("$label urgent", made?.isUrgent, want.getValue("urgent").jsonPrimitive.boolean)
                    expect("$label thread", made?.threadIdentifier, want.getValue("thread").jsonPrimitive.content)
                }
            }
        }
    }

    @Test
    fun `the table gives a carbon monoxide alarm every channel exactly as a smoke alarm has it`() {
        val rows = table.getValue("rows").jsonArray.map { it.jsonObject }
        fun expected(id: String, channel: String) = rows.first { it.getValue("alert").jsonPrimitive.content == id && it.getValue("channel").jsonPrimitive.content == channel }.getValue("expected")
        for (channel in listOf("importance", "vibration", "screenFlash", "cameraLight")) {
            assertEquals(expected("smoke_detector", channel), expected("carbon_monoxide_alarm", channel), channel)
        }
        assertTrue(expected("smoke_detector", "announcement").jsonObject.getValue("urgent").jsonPrimitive.boolean)
        assertTrue(expected("carbon_monoxide_alarm", "announcement").jsonObject.getValue("urgent").jsonPrimitive.boolean)
        for (key in listOf("inFront", "away", "awayInQuietHours")) {
            val smoke = expected("smoke_detector", "notification").obj(key)
            val monoxide = expected("carbon_monoxide_alarm", "notification").obj(key)
            assertEquals(smoke == null, monoxide == null, key)
            assertEquals(smoke?.get("urgent"), monoxide?.get("urgent"), key)
            assertEquals(smoke?.get("thread"), monoxide?.get("thread"), key)
        }
    }
}
