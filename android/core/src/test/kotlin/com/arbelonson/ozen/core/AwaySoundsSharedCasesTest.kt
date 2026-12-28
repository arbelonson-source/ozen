package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class AwaySoundsSharedCasesTest {
    private val start = 1_800_000_000.0

    @Test
    fun `each different sound heard while away shows on return, with its own time`() {
        val table = Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/away-sounds.json").readText(Charsets.UTF_8)).jsonObject
        assertEquals(AwaySounds.KEPT_AT_MOST, table.getValue("keptAtMost").jsonPrimitive.int)
        val cases = table.getValue("cases").jsonArray.map { it.jsonObject }
        assertTrue(cases.size >= 10)
        val failures = mutableListOf<String>()
        for (case in cases) {
            val note = case.getValue("note").jsonPrimitive.content
            var away = AwaySounds(null, start)
            var last = start
            for (step in case.getValue("heard").jsonArray.map { it.jsonObject }) {
                val at = start + step.getValue("second").jsonPrimitive.double
                away.heard(SoundAlert(event = SoundEventCatalog.event(step.getValue("sound").jsonPrimitive.content)!!, confidence = 0.9, timestamp = at))
                last = at
            }
            if (case["restart"]?.jsonPrimitive?.booleanOrNull == true) away = AwaySounds(away.record, last + 60)
            val bannerUp = case["bannerStillUp"]?.jsonPrimitive?.contentOrNull
            val shown = away.returned { it.event.identifier == bannerUp }.map { "${it.event.identifier}@${(it.timestamp - start).toInt()}" }
            val expected = case.getValue("shown").jsonArray.map { it.jsonObject }
                .map { "${it.getValue("sound").jsonPrimitive.content}@${it.getValue("second").jsonPrimitive.int}" }
            if (shown != expected) failures += "$note: table $expected, Kotlin $shown"
        }
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
