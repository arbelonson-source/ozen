package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runTest

class StreamingPassesTest {
    private class Line : RecognitionLine {
        var samples = 0
        var flushed = false
        var closed = false

        override fun accept(audio: FloatArray, finish: Boolean): String {
            check(!closed && !flushed)
            samples += audio.size
            if (finish) {
                flushed = true
                assertTrue(audio.size == 24000 && audio.all { it == 0f })
            }
            return if (finish) "שלום עולם" else "שלום"
        }

        override fun close() { closed = true }
    }

    @Test
    fun previewsAndFinalShareOneLineAndTheNextLineStartsFresh() = runTest {
        val lines = mutableListOf<Line>()
        val passes = StreamingPasses { Line().also(lines::add) }
        val loader = object : WhisperModelLoader {
            override suspend fun load(languageCode: String, cellularDownloadAllowed: Boolean, progress: (EnginePreparationProgress) -> Unit) =
                WhisperLoadedModel(passes)
        }
        val engine = OnDeviceWhisperEngine("test", loader, passDispatcher = StandardTestDispatcher(testScheduler))
        assertEquals(EngineAvailability.Available, engine.prepare("he") {})
        assertTrue(lines.all { it.closed })
        lines.clear()
        val tokens = engine.stream("he", flow {
            repeat(2) {
                repeat(30) { delay(100); emit(FloatArray(1600) { 0.2f }) }
                repeat(12) { delay(100); emit(FloatArray(1600)) }
            }
        }).toList()
        assertEquals(2, lines.size)
        assertTrue(lines.all { it.closed && it.flushed })
        val groups = tokens.groupBy { it.utteranceID }.values
        assertEquals(2, groups.size)
        groups.forEach {
            assertTrue(it.size >= 2)
            assertEquals("שלום", it.first().text)
            assertEquals("שלום עולם", it.single { token -> token.isFinal }.text)
            assertTrue(it.all { token -> token.confidence == null })
        }
        assertEquals(tokens.first { it.isFinal }.speechEndSample!! + 24000, lines.first().samples)
    }

    @Test
    fun shorterFinalFlushesWithoutReplayingSpeech() = runTest {
        val line = Line()
        val passes = StreamingPasses { line }
        passes.run(FloatArray(18000), WhisperPassOptions.live("he"))
        val final = passes.run(FloatArray(17000), WhisperPassOptions.final("he"))
        assertEquals("שלום עולם", final.single().text)
        assertEquals(18000 + 24000, line.samples)
        assertTrue(line.closed)
    }

    @Test
    fun pauseClosesTheStreamAndNoiseDoesNotOpenOne() = runTest {
        val lines = mutableListOf<Line>()
        val loader = object : WhisperModelLoader {
            override suspend fun load(languageCode: String, cellularDownloadAllowed: Boolean, progress: (EnginePreparationProgress) -> Unit) =
                WhisperLoadedModel(StreamingPasses { Line().also(lines::add) })
        }
        var voice = 1f
        val engine = OnDeviceWhisperEngine("test", loader, voiceScorerFactory = { { voice } }, passDispatcher = StandardTestDispatcher(testScheduler))
        engine.prepare("he") {}
        lines.clear()
        val speech = flow {
            repeat(30) { delay(100); emit(FloatArray(1600) { 0.6f }) }
            repeat(12) { delay(100); emit(FloatArray(1600)) }
        }
        assertTrue(!engine.stream("he", speech).first().isFinal)
        assertTrue(lines.single().closed)
        lines.clear()
        voice = 0f
        assertTrue(engine.stream("he", speech).toList().isEmpty())
        assertTrue(lines.isEmpty())
        voice = 1f
        assertTrue(engine.stream("he", speech).toList().last().isFinal)
        assertTrue(lines.single().closed)
        engine.release()
    }
}
