package com.arbelonson.ozen.core

import java.io.File
import kotlin.math.sqrt
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

/**
 * How long after someone stops talking the finished line comes out of the
 * on-device engine.
 *
 * The five clips of scripts/model-release/clips are streamed in 100 ms
 * frames, as the phone's microphone delivers them, each followed by 1.5 s of
 * quiet, in virtual time. The model is stood in for by a pass that takes
 * 0.05 s and the voice check by the clip's own loudness, so what is timed is
 * the engine's own waiting: the pause, the pad and the hand-over to the
 * model. The time a real model takes depends on the phone and is not in it.
 *
 * Measured 2026-12-20: median 0.85 s, worst 0.99 s. The budget is 1.3 s,
 * 0.45 s over the median. This runs in virtual time, so it hardly varies from
 * machine to machine; the headroom is for small, deliberate changes to the
 * frame size or the pass cadence, while a longer pause or an extra wait
 * before the pass is a change of a quarter second or more, and fails.
 */
class FinalLineDelayTest {
    private companion object {
        val CLIPS = listOf("00.wav", "01.wav", "02.wav", "03.wav", "04.wav")
        const val RATE = 16_000
        const val FRAME = 160
        const val LOUDEST_FRAME_RMS = 0.1f
        const val QUIET_AFTER_SECONDS = 1.5
        const val PASS_MILLISECONDS = 50L
        const val MEDIAN_BUDGET_SECONDS = 1.3
    }

    private class Passes : WhisperPasses {
        override val specialTokenBegin = 50_000

        override fun tokenize(text: String): List<Int> = text.map { it.code } + 50_300

        override suspend fun run(audio: FloatArray, options: WhisperPassOptions): List<WhisperSegment> {
            delay(PASS_MILLISECONDS)
            val tokens = listOf(WhisperToken(100, " hello", 0.9f), WhisperToken(101, " there", 0.9f))
            return listOf(WhisperSegment("hello there", 0f, tokens, null))
        }
    }

    private class Loader(private val passes: WhisperPasses) : WhisperModelLoader {
        override suspend fun load(languageCode: String, cellularDownloadAllowed: Boolean, progress: (EnginePreparationProgress) -> Unit) =
            WhisperLoadedModel(passes)
    }

    private fun frameLoudness(audio: FloatArray): List<Float> =
        (0 until audio.size / FRAME).map { number ->
            var sum = 0.0
            for (i in number * FRAME until (number + 1) * FRAME) sum += audio[i] * audio[i]
            sqrt(sum / FRAME).toFloat()
        }

    private fun readClip(name: String): FloatArray {
        val root = File(System.getProperty("ozen.fixtures")).parentFile.parentFile
        val bytes = File(root, "scripts/model-release/clips/$name").readBytes()
        assertEquals(RATE, java.nio.ByteBuffer.wrap(bytes).order(java.nio.ByteOrder.LITTLE_ENDIAN).getInt(24), name)
        val data = java.nio.ByteBuffer.wrap(bytes, 44, bytes.size - 44).order(java.nio.ByteOrder.LITTLE_ENDIAN).asShortBuffer()
        val audio = FloatArray(data.remaining()) { data.get().toFloat() / 32768f }
        val scale = LOUDEST_FRAME_RMS / frameLoudness(audio).max()
        return FloatArray(audio.size) { audio[it] * scale }
    }

    private suspend fun TestScope.delayAfter(name: String): Double {
        val audio = readClip(name)
        val speechEnd = (frameLoudness(audio).indexOfLast { it >= 0.1f * LOUDEST_FRAME_RMS } + 1) * FRAME / RATE.toDouble()
        val dispatcher: CoroutineDispatcher = StandardTestDispatcher(testScheduler)
        val engine = OnDeviceWhisperEngine(
            modelName = "fake-model",
            loader = Loader(Passes()),
            voiceScorerFactory = { { window: FloatArray -> if (frameLoudness(window).any { it >= 0.1f * LOUDEST_FRAME_RMS }) 0.9f else 0f } },
            timeSource = testScheduler.timeSource,
            wallClockSeconds = { testScheduler.currentTime / 1000.0 },
            passDispatcher = dispatcher,
        )
        assertEquals(EngineAvailability.Available, engine.prepare("he") {})
        val samples = audio + FloatArray((QUIET_AFTER_SECONDS * RATE).toInt())
        val begin = testScheduler.currentTime
        val chunks = flow {
            for (start in samples.indices step 1_600) {
                delay(100)
                emit(samples.copyOfRange(start, minOf(start + 1_600, samples.size)))
            }
        }
        var lastFinalAt = -1L
        engine.stream("he", chunks).collect { if (it.isFinal) lastFinalAt = testScheduler.currentTime }
        assertTrue(lastFinalAt >= 0, "$name: no finished line")
        val streamEnded = testScheduler.currentTime
        assertTrue(lastFinalAt < streamEnded, "$name: the last line came only when the stream ended")
        return (lastFinalAt - begin) / 1000.0 - speechEnd
    }

    @Test
    fun the_median_wait_for_a_finished_line_stays_in_budget() = runTest {
        val delays = CLIPS.map { delayAfter(it) }.sorted()
        val median = delays[delays.size / 2]
        println("FINAL-LINE-DELAY android median ${"%.2f".format(median)} s, worst ${"%.2f".format(delays.last())} s, all ${delays.map { "%.2f".format(it) }}")
        assertTrue(median <= MEDIAN_BUDGET_SECONDS, "median $median s is over $MEDIAN_BUDGET_SECONDS s: $delays")
    }
}
