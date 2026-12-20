package com.arbelonson.ozen.core

import java.io.File
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class ColourContrastSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/colour-contrast.json").readText(Charsets.UTF_8)).jsonObject

    private class Sample(val fg: Rgb, val alpha: Double, val bg: Rgb)

    private fun rgb(value: JsonArray): Rgb = Rgb(value[0].jsonPrimitive.double, value[1].jsonPrimitive.double, value[2].jsonPrimitive.double)

    private fun same(first: Rgb, second: Rgb) =
        abs(first.first - second.first) < 0.003 && abs(first.second - second.second) < 0.003 && abs(first.third - second.third) < 0.003

    private fun androidPairs(): Map<String, Sample> {
        val pairs = LinkedHashMap<String, Sample>()
        val looks = listOf(
            "dark" to CaptionColours.look(DisplayPreferences.Theme.Dark),
            "highContrast" to CaptionColours.look(DisplayPreferences.Theme.HighContrast),
            "light" to CaptionColours.look(DisplayPreferences.Theme.Light),
        )
        for ((name, look) in looks) {
            pairs["caption.$name.text"] = Sample(look.text, 1.0, look.background)
            pairs["caption.$name.pending"] = Sample(look.pendingText, look.pendingAlpha, look.background)
            pairs["caption.$name.number"] = Sample(look.numberText, 1.0, look.background)
            pairs["caption.$name.chrome"] = Sample(look.chrome, 1.0, look.background)
        }
        CaptionColours.speakerOnDark.forEachIndexed { slot, colour -> pairs["speaker.onDark.$slot"] = Sample(colour, 1.0, CaptionColours.black) }
        CaptionColours.speakerOnLight.forEachIndexed { slot, colour -> pairs["speaker.onLight.$slot"] = Sample(colour, 1.0, CaptionColours.white) }
        pairs["speaker.unnamed.onDark"] = Sample(CaptionColours.unnamedSpeakerOnDark, 1.0, CaptionColours.black)
        pairs["speaker.unnamed.onLight"] = Sample(CaptionColours.unnamedSpeakerOnLight, 1.0, CaptionColours.white)
        for (dark in listOf(false, true)) {
            pairs["notice.warning.${if (dark) "dark" else "light"}"] =
                Sample(CaptionColours.onWarningContainer(dark), 1.0, CaptionColours.warningContainer(dark))
        }
        for (importance in SoundEvent.Importance.entries) {
            val name = importance.name.lowercase()
            pairs["flash.$name.overBlack"] = Sample(CaptionColours.flashTint(importance), 1.0, CaptionColours.black)
            pairs["flash.$name.overWhite"] = Sample(CaptionColours.flashTint(importance), 1.0, CaptionColours.white)
        }
        return pairs
    }

    private fun rows() = table.getValue("rows").jsonArray.map { it.jsonObject }
        .filter { row -> row.getValue("phones").jsonArray.any { it.jsonPrimitive.content == "android" } }

    @Test
    fun `the table and the Android colours name exactly the same pairs`() {
        val inTable = rows().map { it.getValue("id").jsonPrimitive.content }.toSet()
        val defined = androidPairs().keys
        assertEquals(emptySet(), defined - inTable, "no row for these")
        assertEquals(emptySet(), inTable - defined, "no Android colour for these")
        assertTrue(inTable.size >= 30)
    }

    @Test
    fun `each Android colour is the one in its row and reaches the ratio the row asks for`() {
        val pairs = androidPairs()
        val problems = mutableListOf<String>()
        for (row in rows()) {
            val id = row.getValue("id").jsonPrimitive.content
            val pair = pairs.getValue(id)
            if (!same(pair.fg, rgb(row.getValue("fg").jsonArray))) problems += "$id foreground differs from the table"
            if (abs(pair.alpha - row.getValue("alpha").jsonPrimitive.double) > 0.001) problems += "$id alpha differs from the table"
            if (!same(pair.bg, rgb(row.getValue("bg").jsonArray))) problems += "$id background differs from the table"
            val minimum = row.getValue("min").jsonPrimitive.double
            if (minimum < 3.0) problems += "$id asks for less than 3:1"
            val ratio = ContrastRatio.ratio(pair.fg, pair.alpha, pair.bg)
            if (ratio < minimum) problems += "$id is only %.2f:1, the row needs %.1f:1".format(ratio, minimum)
        }
        assertTrue(problems.isEmpty(), problems.joinToString("; "))
    }

    @Test
    fun `a row that asks for less than 4_5 to 1 says it is not text`() {
        for (row in rows()) {
            if (row.getValue("min").jsonPrimitive.double < 4.5) {
                assertTrue(row.getValue("use").jsonPrimitive.content.contains("not text"), row.getValue("id").jsonPrimitive.content)
            }
        }
    }

    @Test
    fun `every exemption has a reason`() {
        val exemptions = table.getValue("exemptions").jsonArray.map { it.jsonObject }
        assertTrue(exemptions.isNotEmpty())
        for (entry in exemptions) assertTrue(entry.getValue("why").jsonPrimitive.content.length > 40)
    }
}
