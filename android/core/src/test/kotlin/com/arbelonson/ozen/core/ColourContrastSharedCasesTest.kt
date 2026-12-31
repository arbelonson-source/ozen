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

    private class Sample(val fg: Rgb, val alpha: Double, val bg: Rgb, val bgAlpha: Double? = null, val bgOver: Rgb? = null) {
        fun fill(): Rgb {
            val over = bgOver ?: return bg
            val a = bgAlpha ?: return bg
            return Rgb(bg.first * a + over.first * (1 - a), bg.second * a + over.second * (1 - a), bg.third * a + over.third * (1 - a))
        }
    }

    private fun rgb(value: JsonArray): Rgb = Rgb(value[0].jsonPrimitive.double, value[1].jsonPrimitive.double, value[2].jsonPrimitive.double)

    private fun same(first: Rgb, second: Rgb) =
        abs(first.first - second.first) < 0.003 && abs(first.second - second.second) < 0.003 && abs(first.third - second.third) < 0.003

    private fun androidPairs(): Map<String, Sample> {
        val pairs = LinkedHashMap<String, Sample>()
        val highlight = CaptionColours.keywordHighlight
        val onDark = CaptionColours.KEYWORD_HIGHLIGHT_ALPHA_ON_DARK
        val onLight = CaptionColours.KEYWORD_HIGHLIGHT_ALPHA_ON_LIGHT
        for (theme in DisplayPreferences.Theme.entries) {
            if (theme == DisplayPreferences.Theme.MatchPhone) continue
            val name = theme.rawValue
            val look = CaptionColours.look(theme)
            pairs["caption.$name.text"] = Sample(look.text, 1.0, look.background)
            pairs["caption.$name.pending"] = Sample(look.pendingText, look.pendingAlpha, look.background)
            pairs["caption.$name.number"] = Sample(look.numberText, 1.0, look.background)
            pairs["caption.$name.chrome"] = Sample(look.chrome, 1.0, look.background)
            fun onHighlight(color: Rgb, alpha: Double = 1.0): Sample {
                look.keyword?.let { return Sample(color, alpha, it.field) }
                val tint = if (look.isLight) onLight else onDark
                val base = if (look.isLight) CaptionColours.white else CaptionColours.black
                return Sample(color, alpha, highlight, tint, base)
            }
            pairs["caption.$name.text.onHighlight"] = onHighlight(look.text)
            pairs["caption.$name.pending.onHighlight"] = onHighlight(look.pendingText, look.pendingAlpha)
            pairs["caption.$name.number.onHighlight"] = onHighlight(look.numberText)
            look.keyword?.let {
                pairs["caption.$name.edge.onHighlight"] = Sample(it.edge, 1.0, it.field)
                pairs["caption.$name.edge.onScreen"] = Sample(it.edge, 1.0, look.background)
            }
        }
        CaptionColours.speakerOnDark.forEachIndexed { slot, colour -> pairs["speaker.onDark.$slot"] = Sample(colour, 1.0, CaptionColours.black) }
        CaptionColours.speakerOnLight.forEachIndexed { slot, colour -> pairs["speaker.onLight.$slot"] = Sample(colour, 1.0, CaptionColours.white) }
        pairs["speaker.unnamed.onDark"] = Sample(CaptionColours.unnamedSpeakerOnDark, 1.0, CaptionColours.black)
        pairs["speaker.unnamed.onLight"] = Sample(CaptionColours.unnamedSpeakerOnLight, 1.0, CaptionColours.white)
        CaptionColours.speakerOnDark.forEachIndexed { slot, colour ->
            pairs["speaker.onDark.$slot.onHighlight"] = Sample(colour, 1.0, highlight, onDark, CaptionColours.black)
        }
        CaptionColours.speakerOnLight.forEachIndexed { slot, colour ->
            pairs["speaker.onLight.$slot.onHighlight"] = Sample(colour, 1.0, highlight, onLight, CaptionColours.white)
        }
        pairs["speaker.unnamed.onDark.onHighlight"] = Sample(CaptionColours.unnamedSpeakerOnDark, 1.0, highlight, onDark, CaptionColours.black)
        pairs["speaker.unnamed.onLight.onHighlight"] = Sample(CaptionColours.unnamedSpeakerOnLight, 1.0, highlight, onLight, CaptionColours.white)
        for (dark in listOf(true, false)) {
            val place = if (dark) "onDark" else "onLight"
            val field = CaptionColours.highlightField(dark)
            (if (dark) CaptionColours.speakerOnDark else CaptionColours.speakerOnLight).forEachIndexed { slot, colour ->
                pairs["found.speaker.$place.$slot"] = Sample(colour, 1.0, field)
            }
            pairs["found.speaker.unnamed.$place"] = Sample(if (dark) CaptionColours.unnamedSpeakerOnDark else CaptionColours.unnamedSpeakerOnLight, 1.0, field)
        }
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
            val rowAlpha = row["bgAlpha"]?.jsonPrimitive?.double
            if (rowAlpha != pair.bgAlpha && (rowAlpha == null || pair.bgAlpha == null || abs(rowAlpha - pair.bgAlpha) > 0.001)) problems += "$id background alpha differs from the table"
            val rowOver = row["bgOver"]?.jsonArray?.let { rgb(it) }
            if ((rowOver == null) != (pair.bgOver == null) || (rowOver != null && !same(rowOver, pair.bgOver!!))) problems += "$id screen differs from the table"
            val minimum = row.getValue("min").jsonPrimitive.double
            if (minimum < 3.0) problems += "$id asks for less than 3:1"
            val ratio = ContrastRatio.ratio(pair.fg, pair.alpha, pair.fill())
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
