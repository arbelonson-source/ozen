package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.float
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class VoiceEvidenceSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/voice-evidence.json").readText(Charsets.UTF_8)).jsonObject

    private fun steps(value: JsonArray) = value.map { it.jsonArray }.map { it[0].jsonPrimitive.float to it[1].jsonPrimitive.int }

    private fun <T> JsonArray.orNull(read: (JsonPrimitive) -> T): List<T?> = map { (it as JsonPrimitive).takeIf { p -> p !is JsonNull }?.let(read) }

    @Test
    fun `every chunk is decided voiced, unvoiced or unknown the same way, and the voice model is reset after exactly three silent chunks`() {
        val chunk = table.getValue("chunkSamples").jsonPrimitive.int
        val cases = table.getValue("voice").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (item in cases) {
            val note = item.getValue("note").jsonPrimitive.content
            val scores = item.getValue("scores").jsonArray.orNull { it.float }
            var calls = 0
            var forgets = 0
            val intake = AudioIntake(FramedVoiceScorer(forget = { forgets += 1 }) {
                val score = if (calls < scores.size) scores[calls] else 0.1f
                calls += 1
                score?.let { floatArrayOf(it) }
            })
            var length = 0
            for ((amplitude, count) in steps(item.getValue("steps").jsonArray)) {
                intake.append(FloatArray(count * chunk) { amplitude })
                length += count * chunk
            }
            val expect = item.getValue("expect").jsonObject
            if (forgets != expect.getValue("forgets").jsonPrimitive.int) failures += "$note: forgets, table ${expect.getValue("forgets")}, Kotlin $forgets"
            if (calls != expect.getValue("scoreCalls").jsonPrimitive.int) failures += "$note: scored chunks, table ${expect.getValue("scoreCalls")}, Kotlin $calls"
            val counts = expect.getValue("voicedPrefix").jsonArray.orNull { it.int }
            val heard = expect.getValue("hasVoicePrefix").jsonArray.orNull { it.boolean }
            if (counts.size * chunk != length) failures += "$note: table length"
            for ((index, wanted) in counts.withIndex()) {
                val upTo = (index + 1) * chunk
                if (intake.voicedChunks(upTo) != wanted) failures += "$note: voiced chunks in the first ${index + 1}, table $wanted, Kotlin ${intake.voicedChunks(upTo)}"
                if (intake.hasVoice(upTo) != heard[index]) failures += "$note: voice in the first ${index + 1}, table ${heard[index]}, Kotlin ${intake.hasVoice(upTo)}"
            }
        }
        assertTrue(cases.size >= 15)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }

    @Test
    fun `a line ends at the same pause, except where Android rounds to its blocks`() {
        val block = table.getValue("blockSamples").jsonPrimitive.int
        val cases = table.getValue("pauses").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (item in cases) {
            val intake = AudioIntake(null, table.getValue("pauseBlocks").jsonPrimitive.int * block)
            for ((amplitude, count) in steps(item.getValue("signal").jsonArray)) {
                repeat(count) { intake.append(FloatArray(block) { amplitude }) }
            }
            val wanted = (item["android"] ?: item.getValue("expect")).jsonArray.map { it.jsonPrimitive.int * block }
            val actual = intake.status().pauses
            if (actual != wanted) failures += "${item.getValue("note").jsonPrimitive.content}: table $wanted, Kotlin $actual"
        }
        assertTrue(cases.size >= 8)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }
}
