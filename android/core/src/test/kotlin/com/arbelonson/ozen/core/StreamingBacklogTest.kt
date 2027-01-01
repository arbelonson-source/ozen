package com.arbelonson.ozen.core

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout

class StreamingBacklogTest {
    @Test
    fun speechContinuesWhilePreviewIsBlockedAtTheCap() = runBlocking {
        val blocked = CompletableDeferred<Unit>()
        val cut = CompletableDeferred<Unit>()
        val resume = CountDownLatch(1)
        var warmup = true
        var position = 0
        var closed = 0
        val expected = FloatArray(32 * 16000) { Float.fromBits(0x3f100000 + it) }
        expected.fill(0f, 412800, 413600)
        expected.fill(0.0001f, 438400, 448000)
        val passes = StreamingPasses {
            object : RecognitionLine {
                override fun accept(audio: FloatArray, finish: Boolean): String {
                    if (warmup) return ""
                    if (blocked.complete(Unit)) check(resume.await(10, TimeUnit.SECONDS))
                    if (finish) cut.complete(Unit) else {
                        for (sample in audio) check(sample == expected[position++])
                    }
                    return "word $position"
                }
                override fun close() { if (!warmup) closed++ }
            }
        }
        val loader = object : WhisperModelLoader {
            override suspend fun load(languageCode: String, cellularDownloadAllowed: Boolean, progress: (EnginePreparationProgress) -> Unit) =
                WhisperLoadedModel(passes)
        }
        val engine = OnDeviceWhisperEngine("test", loader, passDispatcher = Dispatchers.IO)
        engine.prepare("he") {}
        warmup = false
        val tokens = withTimeout(20000) {
            engine.stream("he", flow {
                emit(expected.copyOfRange(0, 416000))
                blocked.await()
                emit(expected.copyOfRange(416000, 448000))
                resume.countDown()
                cut.await()
                emit(expected.copyOfRange(448000, expected.size))
            }).toList()
        }
        assertEquals(expected.size, position)
        assertTrue(closed >= 2)
        assertEquals(closed, tokens.count { it.isFinal })
        assertEquals("word ${expected.size}", tokens.last().text)
        engine.release()
    }
}
