package com.arbelonson.ozen

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class FirstAppearanceStartSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/first-appearance-start.json").readText(Charsets.UTF_8)).jsonObject

    private val now = 1_800_000_000_000L

    private fun stamp(row: JsonObject, key: String): Long? =
        row[key]?.takeUnless { it is JsonNull }?.jsonPrimitive?.long?.let { now - it * 1_000 }

    private fun FirstAppearanceStart.token() = when (this) {
        FirstAppearanceStart.Captions -> "captions"
        FirstAppearanceStart.SoundsOnly -> "soundsOnly"
        FirstAppearanceStart.StayStopped -> "stayStopped"
    }

    private class Phone(override var pausedAt: Long?) : HandPauseStore {
        override fun save(pausedAt: Long?): Boolean {
            this.pausedAt = pausedAt
            return true
        }
    }

    @Test
    fun `a pause holds for as long as the table says`() {
        assertEquals(table.getValue("pauseHoldsSeconds").jsonPrimitive.long * 1_000, FirstAppearanceStart.PAUSE_HOLDS_MILLIS)
    }

    @Test
    fun `every row starts what the table says`() {
        val rows = table.getValue("rows").jsonArray.map { it.jsonObject }
        assertTrue(rows.size >= 10)
        val wrong = rows.mapNotNull { row ->
            val start = FirstAppearanceStart.decide(
                askedForCaptions = row.getValue("askedForCaptions").jsonPrimitive.boolean,
                pausedAt = stamp(row, "pausedSecondsAgo"),
                now = now,
                soundsOnlyChosen = row.getValue("soundsOnlyChosen").jsonPrimitive.boolean,
                soundsOnlyListening = row.getValue("soundsOnlyListening").jsonPrimitive.boolean,
            ).token()
            val expected = row.getValue("expected").jsonPrimitive.content
            "${row.getValue("name").jsonPrimitive.content}: $start, expected $expected".takeIf { start != expected }
        }
        assertEquals(emptyList(), wrong)
    }

    @Test
    fun `every pause is read as the table says`() {
        val rows = table.getValue("pauseAsRead").jsonArray.map { it.jsonObject }
        assertTrue(rows.size >= 4)
        val wrong = rows.mapNotNull { row ->
            val read = HandPause(Phone(stamp(row, "pausedSecondsAgo"))).pausedAt(now)
            val expected = stamp(row, "readSecondsAgo")
            "${row.getValue("name").jsonPrimitive.content}: $read, expected $expected".takeIf { read != expected }
        }
        assertEquals(emptyList(), wrong)
    }
}
