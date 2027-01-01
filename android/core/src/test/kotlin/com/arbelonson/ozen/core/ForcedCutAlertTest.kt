package com.arbelonson.ozen.core

import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonPrimitive

class ForcedCutAlertTest {
    @Test
    fun phrasesAcrossTimedLines() = runTest {
        val file = File(System.getProperty("ozen.fixtures"), "logic/forced-cut-alerts.json")
        for (item in Json.parseToJsonElement(file.readText()).jsonArray) {
            val row = item.jsonArray.map { it.jsonPrimitive.content }
            val engine = FakeEngine()
            val (pipeline, _, _) = makePipeline(engines = mapOf(TranscriptionEngineKind.WhisperKit to engine))
            val settings = AppSettings.default
            settings.keywordAlerts = listOf(KeywordAlert(phrase = row[0]))
            val delivered = mutableListOf<java.util.UUID>()
            pipeline.onKeywordHits = { hits, _ -> delivered.addAll(hits.map { it.segmentID }) }
            pipeline.start(settings)
            val cloud = CloudStreamLines()
            fun word(text: String, start: Int, voice: String = "A") = CloudStreamToken(text, true, voice, start, start + 300)
            val words = mutableListOf(word(row[1], 0))
            if (row[3] == "pause") words.add(word(CloudStreamLines.END_OF_LINE, 27000))
            words.add(word(" " + row[2], 28000, if (row[3] == "speaker") "B" else "A"))
            val lines = cloud.take(words, 1000.0)
            if (row[3] == "preview") {
                engine.emit(lines.first().copy(text = row[1] + " " + row[2], isFinal = false))
                assertTrue(eventually { pipeline.keywordHits.size == 1 })
            }
            engine.emit(if (row[3] == "cluster") lines.first().copy(speakerClusterID = 1) else lines.first())
            assertTrue(eventually { pipeline.segments.singleOrNull()?.isSettled == true })
            if (row[3] == "conversation") pipeline.startNewConversation()
            if (row[3] == "language") {
                pipeline.restart(settings.copy().apply { languageCode = "en" })
                assertTrue(eventually { pipeline.phase.isListening })
            }
            if (row[3] == "revision") {
                engine.emit(lines.last())
                assertTrue(eventually { pipeline.keywordHits.size == 1 })
                cloud.take(listOf(word(" please", 29000)), 1001.0)
            }
            val last = cloud.finish(1002.0).first()
            engine.emit(if (row[3] == "cluster") last.copy(speakerClusterID = 2) else last)
            assertTrue(eventually { pipeline.segments.lastOrNull()?.let { it.id == last.utteranceID && it.isCommitted } == true })
            assertEquals(pipeline.keywordHits.map { it.segmentID }, delivered)
            assertEquals(row[4].toInt(), pipeline.keywordHits.size, row.toString())
            if (row[4] == "1" && !row[1].contains(row[0])) {
                assertTrue(last.utteranceID in pipeline.keywordHitSegmentIDs)
            }
            pipeline.stop()
        }
    }
}
