package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.receiveAsFlow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout

class OnDeviceWhisperEngineUndecodedSpeechTest {
    private class HeldPasses(private val open: CompletableDeferred<Unit>, private val entered: CompletableDeferred<Unit>) : WhisperPasses {
        @Volatile var holding = false
        override val specialTokenBegin = 50_000

        override fun tokenize(text: String): List<Int> = text.map { it.code } + 50_300

        override suspend fun run(audio: FloatArray, options: WhisperPassOptions): List<WhisperSegment> {
            if (holding) {
                entered.complete(Unit)
                open.await()
            }
            val tokens = listOf(WhisperToken(100, " hello", 0.9f), WhisperToken(101, " there", 0.9f))
            return listOf(WhisperSegment("hello there", 0f, tokens, null))
        }
    }

    private class Loader(private val passes: WhisperPasses) : WhisperModelLoader {
        override suspend fun load(languageCode: String, cellularDownloadAllowed: Boolean, progress: (EnginePreparationProgress) -> Unit) =
            WhisperLoadedModel(passes)
    }

    private fun chunk(amplitude: Float) = FloatArray(1_600) { if (it % 2 == 0) amplitude else -amplitude }

    private suspend fun waitUntil(condition: () -> Boolean) {
        withTimeout(15_000) { while (!condition()) delay(20) }
    }

    @Test
    fun `intake reports new speech during the silence sleep`() = runTest {
        val passes = HeldPasses(CompletableDeferred(), CompletableDeferred())
        val engine = OnDeviceWhisperEngine("fake-model", Loader(passes), passDispatcher = StandardTestDispatcher(testScheduler))
        assertEquals(EngineAvailability.Available, engine.prepare("he") {})
        val audio = Channel<FloatArray>(Channel.UNLIMITED)
        val lines = backgroundScope.launch { engine.stream("he", audio.receiveAsFlow()).toList() }
        testScheduler.runCurrent()
        assertFalse(engine.hasUndecodedSpeech)
        audio.send(chunk(0.003f))
        testScheduler.runCurrent()
        assertTrue(engine.hasUndecodedSpeech, "missing speech before the decoder wakes")
        lines.cancel()
    }

    @Test
    fun `speech that is captured but not yet decoded is reported until its line is finished`() = runBlocking {
        val open = CompletableDeferred<Unit>()
        val entered = CompletableDeferred<Unit>()
        val passes = HeldPasses(open, entered)
        val engine = OnDeviceWhisperEngine("fake-model", Loader(passes), passDispatcher = Dispatchers.Default)
        assertEquals(EngineAvailability.Available, engine.prepare("he") {})
        passes.holding = true
        assertFalse(engine.hasUndecodedSpeech, "nothing was heard yet")
        val audio = Channel<FloatArray>(Channel.UNLIMITED)
        val lines = CoroutineScope(Dispatchers.Default).launch { engine.stream("he", audio.receiveAsFlow()).toList() }
        try {
            repeat(20) { audio.send(chunk(0.2f)) }
            withTimeout(15_000) { entered.await() }
            assertTrue(engine.hasUndecodedSpeech, "the pass was still running over speech")

            open.complete(Unit)
            repeat(20) { audio.send(chunk(0f)) }
            waitUntil { !engine.hasUndecodedSpeech }
            audio.close()
            withTimeout(15_000) { lines.join() }
            assertFalse(engine.hasUndecodedSpeech, "a finished stream holds no speech")
        } finally {
            open.complete(Unit)
            audio.close()
            lines.cancel()
        }
    }
}
