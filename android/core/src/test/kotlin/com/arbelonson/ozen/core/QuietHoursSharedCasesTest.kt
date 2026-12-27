package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class QuietHoursSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/quiet-hours.json").readText(Charsets.UTF_8)).jsonObject
    private val day = 20_000.0 * 86_400

    private fun rows(key: String) = table.getValue(key).jsonArray.map { it.jsonObject }

    private fun JsonObject.text(key: String) = getValue(key).jsonPrimitive.content

    @Test
    fun `every window answers the same quiet or not on this platform`() {
        val rows = rows("windows")
        assertTrue(rows.size > 30)
        val failures = mutableListOf<String>()
        for (row in rows) {
            val hours = QuietHours(row.getValue("enabled").jsonPrimitive.boolean, row.getValue("start").jsonPrimitive.int, row.getValue("end").jsonPrimitive.int)
            val quiet = hours.isQuiet(day + row.getValue("secondOfUtcDay").jsonPrimitive.double, row.getValue("offsetSeconds").jsonPrimitive.int)
            if (quiet != row.getValue("quiet").jsonPrimitive.boolean) failures += "${row.text("note")}: table ${row.text("quiet")}, Kotlin $quiet"
        }
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }

    @Test
    fun `hours out of range are kept the same way`() {
        for (row in rows("clamping")) {
            val start = row["start"]?.jsonPrimitive?.intOrNull
            val end = row["end"]?.jsonPrimitive?.intOrNull
            val hours = if (start != null && end != null) QuietHours(true, start, end) else QuietHours()
            assertEquals(
                row.getValue("effectiveStart").jsonPrimitive.int to row.getValue("effectiveEnd").jsonPrimitive.int,
                hours.startHour to hours.endHour,
                row.text("note"),
            )
        }
    }

    @Test
    fun `a phone notification is made or held back the same way for sounds and name alerts`() {
        val rows = rows("notifications")
        assertTrue(rows.size > 15)
        val failures = mutableListOf<String>()
        for (row in rows) {
            val window = row.getValue("window").jsonObject
            val hours = QuietHours(window.getValue("enabled").jsonPrimitive.boolean, window.getValue("start").jsonPrimitive.int, window.getValue("end").jsonPrimitive.int)
            val policy = BackgroundAlertPolicy(quietHours = hours)
            val now = day + row.getValue("secondOfUtcDay").jsonPrimitive.double
            val offset = row.getValue("offsetSeconds").jsonPrimitive.int
            val sound = row["sound"]?.jsonPrimitive?.contentOrNull
            val made = if (sound != null) {
                policy.notification(SoundAlert(event = SoundEventCatalog.event(sound)!!, confidence = 0.9, timestamp = now), false, now, offset)
            } else {
                val phrase = row.text("keyword")
                val hit = KeywordHit(segmentID = UUID.randomUUID(), match = KeywordMatch(UUID.randomUUID(), phrase, phrase, 0), timestamp = now)
                policy.notification(hit, phrase, false, now, offset)
            }
            if ((made != null) != row.getValue("notifies").jsonPrimitive.boolean) failures += "${row.text("note")}: table ${row.text("notifies")}, Kotlin ${made != null}"
        }
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
