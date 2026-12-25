package com.arbelonson.ozen.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertTrue
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class HomeServerProtocolSharedCasesTest {
    private val table = Json.parseToJsonElement(
        File(System.getProperty("ozen.fixtures"), "logic/home-computer-protocol.json").readText(Charsets.UTF_8),
    ).jsonObject

    private fun list(key: String): List<JsonObject> = table.getValue(key).jsonArray.map { it.jsonObject }

    private fun name(item: JsonObject) = item.getValue("name").jsonPrimitive.content

    private fun same(a: JsonElement?, b: JsonElement?): Boolean {
        val left = a ?: JsonNull
        val right = b ?: JsonNull
        return when {
            left is JsonObject && right is JsonObject -> left.keys == right.keys && left.keys.all { same(left[it], right[it]) }
            left is JsonArray && right is JsonArray -> left.size == right.size && left.indices.all { same(left[it], right[it]) }
            left is JsonPrimitive && right is JsonPrimitive -> when {
                left is JsonNull || right is JsonNull -> left is JsonNull && right is JsonNull
                left.isString || right.isString -> left.isString && right.isString && left.content == right.content
                left.content == "true" || left.content == "false" || right.content == "true" || right.content == "false" -> left.content == right.content
                else -> left.content.toDoubleOrNull() == right.content.toDoubleOrNull()
            }
            else -> false
        }
    }

    private fun textOf(item: JsonObject): String =
        item["raw"]?.jsonPrimitive?.content ?: (item["json"] ?: item.getValue("reply")).toString()

    private fun orNull(value: String?): JsonElement = value?.let { JsonPrimitive(it) } ?: JsonNull

    private fun view(message: HomeServerMessage?): JsonElement = when (message) {
        null -> JsonNull
        is HomeServerMessage.Ready -> JsonObject(
            mapOf(
                "kind" to JsonPrimitive("ready"),
                "model" to JsonPrimitive(message.model),
                "release" to orNull(message.release),
                "outOfDate" to JsonPrimitive(HomeServerRelease.isOutOfDate(message.release)),
            ),
        )
        is HomeServerMessage.Refused -> JsonObject(
            mapOf("kind" to JsonPrimitive("refused"), "code" to JsonPrimitive(message.code), "detail" to JsonPrimitive(message.detail)),
        )
        is HomeServerMessage.ReportSaved -> JsonObject(mapOf("kind" to JsonPrimitive("reportSaved"), "name" to JsonPrimitive(message.name)))
        is HomeServerMessage.Text -> JsonObject(
            mapOf(
                "kind" to JsonPrimitive("text"),
                "utterance" to JsonPrimitive(message.utterance),
                "text" to JsonPrimitive(message.text),
                "final" to JsonPrimitive(message.isFinal),
                "confidence" to (message.confidence?.let { JsonPrimitive(it.toDouble()) } ?: JsonNull),
                "segments" to (
                    message.segments?.let { segments ->
                        JsonArray(
                            segments.map {
                                JsonObject(
                                    mapOf(
                                        "text" to JsonPrimitive(it.text),
                                        "noSpeech" to JsonPrimitive(it.noSpeechProb.toDouble()),
                                        "logprob" to JsonPrimitive(it.avgLogprob.toDouble()),
                                        "compression" to JsonPrimitive(it.compressionRatio.toDouble()),
                                    ),
                                )
                            },
                        )
                    } ?: JsonNull
                    ),
            ) + listOfNotNull(message.voicedChunks?.let { "voicedChunks" to JsonPrimitive(it) }),
        )
    }

    private fun check(failures: MutableList<String>, label: String, expected: JsonElement?, actual: JsonElement?) {
        if (!same(expected, actual)) failures += "$label: table $expected, Kotlin $actual"
    }

    @Test
    fun `every hello the phone writes is the one in the table`() {
        val failures = mutableListOf<String>()
        for (item in list("phoneHellos")) {
            val args = item.getValue("args").jsonObject
            val text = HomeServer.hello(
                token = args.getValue("token").jsonPrimitive.content,
                languageCode = args.getValue("language").jsonPrimitive.content,
                vocabulary = args.getValue("vocabulary").jsonArray.map { it.jsonPrimitive.content },
                purpose = args["purpose"]?.jsonPrimitive?.content ?: "captions",
                client = args["client"]?.jsonPrimitive?.content ?: "",
                beam = args["beam"]?.jsonPrimitive?.int,
            )
            check(failures, name(item), item.getValue("expected"), Json.parseToJsonElement(text))
        }
        assertTrue(failures.isEmpty(), failures.joinToString("\n"))
    }

    @Test
    fun `every message the phone writes after the hello is the one in the table`() {
        val failures = mutableListOf<String>()
        for (item in list("phoneMessages")) {
            val args = item.getValue("args").jsonObject
            val text = when (item.getValue("make").jsonPrimitive.content) {
                "vocabularyUpdate" -> HomeServer.vocabularyUpdate(args.getValue("terms").jsonArray.map { it.jsonPrimitive.content })
                "end" -> HomeServer.END
                else -> HomeServer.report(args.getValue("text").jsonPrimitive.content)
            }
            check(failures, name(item), item.getValue("expected"), Json.parseToJsonElement(text))
        }
        assertTrue(failures.isEmpty(), failures.joinToString("\n"))
    }

    @Test
    fun `every chunk of audio the phone writes is the bytes in the table`() {
        val failures = mutableListOf<String>()
        for (item in list("audio")) {
            val samples = item["samples"]?.jsonArray ?: continue
            val floats = FloatArray(samples.size) { index ->
                val sample = samples[index].jsonPrimitive
                if (sample.isString) {
                    when (sample.content) {
                        "nan" -> Float.NaN
                        "inf" -> Float.POSITIVE_INFINITY
                        else -> Float.NEGATIVE_INFINITY
                    }
                } else {
                    sample.content.toFloat()
                }
            }
            val hex = HomeServer.pcm16(floats).joinToString("") { "%02x".format(it) }
            val expected = item.getValue("bytes").jsonPrimitive.content
            if (hex != expected) failures += "${name(item)}: table $expected, Kotlin $hex"
        }
        assertTrue(failures.isEmpty(), failures.joinToString("\n"))
    }

    @Test
    fun `every frame the server can send is read as the table says`() {
        val failures = mutableListOf<String>()
        for (item in list("serverFrames") + list("oddFrames")) {
            val expected = item["kotlin"] ?: item.getValue("decoded")
            check(failures, name(item), expected, view(HomeServerMessage.parse(textOf(item))))
            if (item["kotlin"] != null && item["reason"] == null) failures += "${name(item)} differs on this platform without a reason"
        }
        assertTrue(failures.isEmpty(), failures.joinToString("\n"))
    }

    @Test
    fun `every first reply to the hello ends the way the table says`() = runTest {
        val failures = mutableListOf<String>()
        for (item in list("handshake")) {
            val engine = HomeServerEngine(
                address = "10.0.0.5",
                token = { "1234" },
                connector = ScriptedConnector(ScriptedSocket(textOf(item), timeSource = testScheduler.timeSource)),
                handshakeSeconds = 1.0,
                client = "Ozen 36, iOS 18.2",
                timeSource = testScheduler.timeSource,
            )
            val outcome = item.getValue("outcome").jsonObject
            val expectedResult = outcome.getValue("result").jsonPrimitive.content
            when (val answer = engine.checkAvailability("he")) {
                EngineAvailability.Available -> if (expectedResult != "available") failures += "${name(item)}: table $expectedResult, Kotlin available"
                is EngineAvailability.Unavailable -> {
                    val why = answer.why
                    if (expectedResult != why.kind.rawValue) failures += "${name(item)}: table $expectedResult, Kotlin ${why.kind.rawValue}"
                    if (outcome["detail"]?.jsonPrimitive?.contentOrNull != why.detail) {
                        failures += "${name(item)}: table ${outcome["detail"]}, Kotlin \"${why.detail}\""
                    }
                }
            }
        }
        assertTrue(failures.isEmpty(), failures.joinToString("\n"))
    }

    /**
     * What a person sees of these frames, sent one after another: each goes
     * through the engine and then the pipeline's quiet-room guard.
     */
    private suspend fun TestScope.shown(frames: List<Pair<Double, JsonObject>>, names: List<String>, language: String): List<String> {
        val guardian = SilencePhraseGuard()
        guardian.setListedWords(names)
        val shown = mutableListOf<String>()
        for ((at, frame) in frames) {
            val socket = ScriptedSocket("""{"type":"ready","model":"m","version":1}""", listOf(frame.toString()), testScheduler.timeSource)
            val engine = HomeServerEngine(
                address = "10.0.0.5",
                token = { "1234" },
                connector = ScriptedConnector(socket),
                handshakeSeconds = 1.0,
                client = "",
                timeSource = testScheduler.timeSource,
            )
            engine.setVocabulary(names)
            engine.stream(language, emptyFlow()).toList().filter { guardian.admits(it, at) }.mapTo(shown) { it.text }
        }
        return shown
    }

    @Test
    fun `a line from the computer is shown or dropped as the table says, with its voice count and without one`() = runTest {
        val failures = mutableListOf<String>()
        val cases = list("captions")
        for (item in cases) {
            val frames = item.getValue("frames").jsonArray.map { it.jsonObject }.map { it.getValue("at").jsonPrimitive.double to it.getValue("json").jsonObject }
            val names = item.getValue("names").jsonArray.map { it.jsonPrimitive.content }
            val language = item.getValue("language").jsonPrimitive.content
            fun wanted(key: String) = item.getValue(key).jsonArray.map { it.jsonPrimitive.content }
            val counted = shown(frames, names, language)
            if (counted != wanted("shown")) failures += "${name(item)}: table ${wanted("shown")}, Kotlin $counted"
            if (frames.any { (_, json) -> "voiced_chunks" !in json }) failures += "${name(item)} has a frame without a count"
            val uncounted = shown(frames.map { (at, json) -> at to JsonObject(json - "voiced_chunks") }, names, language)
            if (uncounted != wanted("shownWithoutCount")) {
                failures += "${name(item)}, from an older server: table ${wanted("shownWithoutCount")}, Kotlin $uncounted"
            }
        }
        assertTrue(cases.size > 10)
        assertTrue(failures.isEmpty(), failures.joinToString("\n"))
    }
}
