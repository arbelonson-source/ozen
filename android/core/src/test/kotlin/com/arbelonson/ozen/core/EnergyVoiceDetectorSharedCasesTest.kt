package com.arbelonson.ozen.core

import java.io.File
import kotlin.math.abs
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.float
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class EnergyVoiceDetectorSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/energy-voice-detector.json").readText(Charsets.UTF_8)).jsonObject

    @Test
    fun `every chunk is voice or not the same way as in the shared table, and the floor and line end where it says`() {
        val cases = table.getValue("detectors").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (item in cases) {
            val note = item.getValue("note").jsonPrimitive.content
            val detector = if (item["detector"]?.jsonPrimitive?.content == "whisper") EnergyVoiceDetector.forWhisperLines() else EnergyVoiceDetector()
            val heard = StringBuilder()
            for (step in item.getValue("steps").jsonArray.map { it.jsonObject }) {
                val amplitude = step.getValue("amp").jsonPrimitive.float
                val length = step["length"]?.jsonPrimitive?.int ?: 1024
                val nan = step["nan"]?.jsonPrimitive?.int ?: 0
                repeat(step.getValue("chunks").jsonPrimitive.int) {
                    val chunk = FloatArray(length) { index -> if (index < nan) Float.NaN else amplitude }
                    heard.append(if (detector.isSpeech(chunk)) '1' else '0')
                }
            }
            val expect = item.getValue("expect").jsonPrimitive.content
            if (heard.toString() != expect) failures += "$note: table $expect, Kotlin $heard"
            val floor = item.getValue("floor").jsonPrimitive.float
            if (abs(detector.noiseFloor - floor) >= 2e-6f) failures += "$note: floor, table $floor, Kotlin ${detector.noiseFloor}"
            val line = item.getValue("threshold").jsonPrimitive.float
            if (abs(detector.threshold - line) >= 2e-6f) failures += "$note: line, table $line, Kotlin ${detector.threshold}"
        }
        assertTrue(cases.size >= 20)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
