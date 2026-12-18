package com.arbelonson.ozen.core

import java.io.File
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class CloudStreamLinesSharedCasesTest {
    private val table: JsonObject =
        Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/cloud-stream-lines.json").readText(Charsets.UTF_8)).jsonObject

    @Test
    fun `word pieces become the same caption lines on this platform`() {
        val cases = table.getValue("cases").jsonArray.map { it.jsonObject }
        val failures = mutableListOf<String>()
        for (item in cases) {
            val lines = CloudStreamLines(spaced = item["spaced"]?.jsonPrimitive?.boolean ?: true)
            val order = mutableListOf<Any>()
            for (step in item.getValue("steps").jsonArray.map { it.jsonObject }) {
                val at = step.getValue("at").jsonPrimitive.double
                val tokens = when {
                    step["finish"]?.jsonPrimitive?.booleanOrNull == true -> lines.finish(at)
                    step["cutOff"]?.jsonPrimitive?.booleanOrNull == true -> listOfNotNull(lines.cutOff(at))
                    else -> lines.take(
                        step.getValue("tokens").jsonArray.map { it.jsonObject }.map {
                            CloudStreamToken(
                                text = it.getValue("t").jsonPrimitive.content,
                                isFinal = it.getValue("f").jsonPrimitive.boolean,
                                speaker = it["s"]?.jsonPrimitive?.content,
                                startMs = it["a"]?.jsonPrimitive?.int,
                                endMs = it["b"]?.jsonPrimitive?.int,
                            )
                        },
                        at,
                    )
                }
                val actual = tokens.map { token ->
                    if (token.utteranceID !in order) order.add(token.utteranceID)
                    listOf(token.text, "${token.isFinal}", "${token.startsNewSpeakerTurn}", "${token.isCutOff}", "${order.indexOf(token.utteranceID)}").toString()
                }
                val expected = step.getValue("out").jsonArray.map { row ->
                    val cells = row.jsonArray.map { it.jsonPrimitive.content }
                    cells.toString()
                }
                if (actual != expected) failures += "${item.getValue("note").jsonPrimitive.content}, at $at: table $expected, Kotlin $actual"
            }
        }
        assertTrue(cases.size > 15)
        assertEquals(emptyList(), failures, failures.joinToString("\n"))
    }

    @Test
    fun `the engines wait and give up after the same times on this platform`() {
        val wanted = table.getValue("constants").jsonObject.mapValues { it.value.jsonPrimitive.double }
        val actual = mapOf(
            "pauseSeconds" to CloudSpeechEngine.PAUSE_SECONDS,
            "livePassSeconds" to CloudSpeechEngine.LIVE_PASS_SECONDS,
            "maxUtteranceSeconds" to CloudSpeechEngine.MAX_UTTERANCE_SECONDS,
            "failuresBeforeStopping" to CloudSpeechEngine.FAILURES_BEFORE_STOPPING.toDouble(),
            "defaultStallSeconds" to CloudStreamEngine.DEFAULT_STALL_SECONDS,
            "defaultApprovalSeconds" to CloudSpeechEngine.DEFAULT_APPROVAL_SECONDS,
        )
        assertEquals(wanted, actual)
    }
}
