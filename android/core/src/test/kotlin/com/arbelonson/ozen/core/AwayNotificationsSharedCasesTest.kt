package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class AwayNotificationsSharedCasesTest {
    private val start = 1_800_000_000.0

    @Test
    fun `one sound event heard while away notifies once, and a different sound still does`() {
        val table = Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/away-notifications.json").readText(Charsets.UTF_8)).jsonObject
        val sequences = table.getValue("sequences").jsonArray.map { it.jsonObject }
        assertTrue(sequences.size >= 8)
        val failures = mutableListOf<String>()
        for (sequence in sequences) {
            val policy = BackgroundAlertPolicy()
            val note = sequence.getValue("note").jsonPrimitive.content
            for (step in sequence.getValue("steps").jsonArray.map { it.jsonObject }) {
                val identifier = step.getValue("sound").jsonPrimitive.content
                val second = step.getValue("second").jsonPrimitive.double
                val now = start + second
                val made = policy.notification(SoundAlert(event = SoundEventCatalog.event(identifier)!!, confidence = 0.9, timestamp = now), false, now)
                val expected = step.getValue("notification").jsonPrimitive.contentOrNull
                if (made?.identifier != expected) failures += "$note: $identifier at $second: table $expected, Kotlin ${made?.identifier}"
            }
        }
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
