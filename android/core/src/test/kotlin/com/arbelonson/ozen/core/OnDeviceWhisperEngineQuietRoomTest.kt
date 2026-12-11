package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

class OnDeviceWhisperEngineQuietRoomTest {
    private class CountingPasses : WhisperPasses {
        override val specialTokenBegin = 50_000
        var passes = 0

        override fun tokenize(text: String): List<Int> = text.map { it.code } + 50_300

        override suspend fun run(audio: FloatArray, options: WhisperPassOptions): List<WhisperSegment> {
            passes += 1
            val tokens = listOf(WhisperToken(100, " hello", 0.9f), WhisperToken(101, " there", 0.9f))
            return listOf(WhisperSegment("hello there", 0f, tokens, null))
        }
    }

    private class Loader(private val passes: WhisperPasses) : WhisperModelLoader {
        override suspend fun load(languageCode: String, cellularDownloadAllowed: Boolean, progress: (EnginePreparationProgress) -> Unit) =
            WhisperLoadedModel(passes)
    }

    private fun audio(amplitude: Float, seconds: Int): Flow<FloatArray> = flow {
        repeat(seconds * 10) {
            delay(100)
            emit(FloatArray(1_600) { if (it % 2 == 0) amplitude else -amplitude })
        }
    }

    private class Counts(val passes: Int, val voiceChecks: Int)

    private suspend fun TestScope.minute(amplitude: Float): Counts {
        val passes = CountingPasses()
        var voiceChecks = 0
        val dispatcher: CoroutineDispatcher = StandardTestDispatcher(testScheduler)
        val engine = OnDeviceWhisperEngine(
            modelName = "fake-model",
            loader = Loader(passes),
            voiceScorerFactory = { { _: FloatArray -> voiceChecks += 1; 0.9f } },
            timeSource = testScheduler.timeSource,
            wallClockSeconds = { testScheduler.currentTime / 1000.0 },
            passDispatcher = dispatcher,
        )
        assertEquals(EngineAvailability.Available, engine.prepare("he") {})
        passes.passes = 0
        voiceChecks = 0
        engine.stream("he", audio(amplitude, 60)).toList()
        return Counts(passes.passes, voiceChecks)
    }

    @Test
    fun a_minute_of_a_silent_room_runs_no_whisper_pass_and_no_voice_check() = runTest {
        val counts = minute(0f)
        println("QUIET-ROOM-COUNTS silence passes=${counts.passes} voiceChecks=${counts.voiceChecks}")
        assertEquals(0, counts.passes)
        assertEquals(0, counts.voiceChecks)
    }

    @Test
    fun a_minute_of_speech_still_runs_passes_and_voice_checks() = runTest {
        val counts = minute(0.2f)
        println("QUIET-ROOM-COUNTS speech passes=${counts.passes} voiceChecks=${counts.voiceChecks}")
        assertTrue(counts.passes > 20, "passes ${counts.passes}")
        assertTrue(counts.voiceChecks > 200, "voice checks ${counts.voiceChecks}")
    }
}
