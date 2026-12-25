package com.arbelonson.ozen.core

import java.io.File
import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive

class LineLifeSharedCasesTest {
    private val cases = Json.parseToJsonElement(
        File(System.getProperty("ozen.fixtures"), "logic/line-life.json").readText(Charsets.UTF_8),
    ).jsonObject.getValue("cases").jsonArray.map { it.jsonObject }

    private fun JsonObject.text(key: String) = get(key)?.jsonPrimitive?.content

    private fun seen(line: TranscriptSegment) =
        (if (line.isSettled) "done: " else if (line.isCommitted) "closed: " else "open: ") + line.text

    @Test
    fun `every shared case shows the same lines after every change`() = runTest {
        assertTrue(cases.size >= 13)
        for (item in cases) run(item)
    }

    private suspend fun TestScope.run(item: JsonObject) {
        val name = item.text("name")!!
        val engine = FakeEngine()
        val (pipeline, _, _) = makePipeline(engines = mapOf(TranscriptionEngineKind.WhisperKit to engine))
        val settings = AppSettings.default
        item["names"]?.jsonArray?.let { names -> settings.keywordAlerts = names.map { KeywordAlert(phrase = it.jsonPrimitive.content) } }
        pipeline.start(settings)
        val told = mutableListOf<String>()
        pipeline.onKeywordHits = { hits, line -> hits.forEach { told.add("${it.match.matchedText} in ${line.text}") } }
        val shown = mutableListOf(emptyList<String>())
        pipeline.onCaptionsChanged = {
            val now = pipeline.segments.map(::seen)
            if (shown.last() != now) shown.add(now)
        }
        val lines = HashMap<String, UUID>()
        var heard = 0
        for (step in item.getValue("steps").jsonArray.map { it.jsonObject }) {
            val line = step.text("hear")
            val quiet = step["quiet"]?.jsonPrimitive?.double
            val fixed = step.text("fix")
            if (line != null) {
                heard += 1
                engine.emit(
                    TranscriptToken(
                        utteranceID = lines.getOrPut(line) { UUID.randomUUID() },
                        text = step.text("text")!!,
                        isFinal = step["final"]?.jsonPrimitive?.boolean == true,
                        timestamp = step.getValue("at").jsonPrimitive.double,
                    ),
                )
                assertTrue(eventually { pipeline.stats.tokensReceived == heard }, "$name: piece $heard never arrived")
            } else if (quiet != null) {
                pipeline.commitStaleSegments(quiet)
            } else if (fixed != null) {
                assertNotNull(pipeline.correctWord(lines.getValue(fixed), WordFix(step.text("heard")!!, step.text("written")!!)), "$name: the word was not fixed")
            } else {
                when (step.text("do")) {
                    "stop" -> pipeline.stop()
                    "pause" -> pipeline.pause()
                    "clear" -> pipeline.clearTranscript()
                    else -> error("$name: unknown step")
                }
            }
        }
        val wanted = item.getValue("shown").jsonArray.map { lines -> lines.jsonArray.map { it.jsonPrimitive.content } }
        assertEquals(wanted, shown.drop(1), name)
        item["told"]?.jsonArray?.let { wanted -> assertEquals(wanted.map { it.jsonPrimitive.content }, told, "$name: told") }
        assertEquals(item.getValue("finished").jsonPrimitive.int, pipeline.stats.segmentsCommitted, "$name: finished")
        assertEquals(item.getValue("readOut").jsonPrimitive.int, pipeline.committedLineCount, "$name: read out")
        pipeline.stop()
    }
}
