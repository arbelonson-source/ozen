package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class PhoneSpeedOnThisPhoneSharedCasesTest {
    private val rows =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/phone-speed-on-this-phone.json").readText(Charsets.UTF_8))
            .jsonObject.getValue("rows").jsonArray.map { it.jsonObject }

    @Test
    fun `a phone test and its live timing count only on the phone that measured them`() {
        assertTrue(rows.size >= 6)
        for (row in rows) {
            val name = row.getValue("name").jsonPrimitive.content
            val measuredOn = row.getValue("measuredOn").jsonPrimitive.content
            val here = row.getValue("thisPhone").jsonPrimitive.content
            val counts = row.getValue("counts").jsonPrimitive.boolean
            val tested = AppSettings.default.also { it.phoneSpeed = PhoneSpeed(900.0, 4, 600.0, device = measuredOn) }
            assertEquals(counts, tested.phoneSpeedOn(here) != null, name)
            assertEquals(counts, tested.gflopsOn(here) != null, name)
            val timed = AppSettings.default.also { it.phoneLiveMeasurement = LiveMeasurement("ggml-base-q5_1.bin", 0.5, 20, 700.0, 600.0, device = measuredOn) }
            assertEquals(counts, timed.gflopsOn(here) != null, name)
        }
    }
}
