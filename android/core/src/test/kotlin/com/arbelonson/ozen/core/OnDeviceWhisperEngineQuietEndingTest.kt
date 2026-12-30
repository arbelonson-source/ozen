package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.math.sqrt
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.onCompletion
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

private const val RATE = 16_000
private const val CHUNK = 1_600
private const val LOUD = 0.2f
private const val SOFT = 0.0008f

private class TailPasses(private val passMillis: Long) : WhisperPasses {
    override val specialTokenBegin = 50_000

    override fun tokenize(text: String): List<Int> = text.map { it.code } + 50_300

    override suspend fun run(audio: FloatArray, options: WhisperPassOptions): List<WhisperSegment> {
        delay(passMillis)
        val tokens = listOf(WhisperToken(100, " hello", 0.9f), WhisperToken(101, " there", 0.9f))
        return listOf(WhisperSegment("hello there", 0f, tokens))
    }
}

private class TailLoader(private val passes: WhisperPasses) : WhisperModelLoader {
    override suspend fun load(languageCode: String, cellularDownloadAllowed: Boolean, progress: (EnginePreparationProgress) -> Unit) =
        WhisperLoadedModel(passes)
}

private fun hears(voiced: (List<Float>) -> Boolean) = FramedVoiceScorer { input ->
    val frames = input.drop(VoiceEvidence.CONTEXT_SAMPLES).chunked(VoiceEvidence.FRAME_SAMPLES)
    FloatArray(frames.size) { if (voiced(frames[it])) 0.9f else 0f }
}

private fun hearsSoftSpeech() = hears { frame -> sqrt(frame.map { it * it }.average()) > 0.0006 }

private fun sound(vararg parts: Pair<Float, Double>): Flow<FloatArray> = flow {
    for ((amplitude, seconds) in parts) {
        repeat(Math.round(seconds * 10).toInt()) {
            delay(100)
            emit(FloatArray(CHUNK) { amplitude })
        }
    }
}

private fun loud(seconds: Double) = LOUD to seconds
private fun soft(seconds: Double) = SOFT to seconds
private fun silence(seconds: Double) = 0f to seconds

private class Line(val endSeconds: Double, val atSeconds: Double)

private suspend fun TestScope.lines(
    vararg parts: Pair<Float, Double>,
    scorer: ((FloatArray) -> Float?)? = hearsSoftSpeech(),
    passMillis: Long = 0L,
    stallMillis: Long = 0L,
): List<Line> {
    val engine = OnDeviceWhisperEngine(
        modelName = "fake-model",
        loader = TailLoader(TailPasses(passMillis)),
        voiceScorerFactory = { scorer },
        timeSource = testScheduler.timeSource,
        wallClockSeconds = { testScheduler.currentTime / 1000.0 },
        passDispatcher = StandardTestDispatcher(testScheduler),
    )
    assertEquals(EngineAvailability.Available, engine.prepare("he") {})
    val begun = testScheduler.currentTime
    val lines = ArrayList<Line>()
    val input = sound(*parts).onCompletion { delay(stallMillis) }
    engine.stream("he", input).collect {
        if (it.isFinal) lines.add(Line(it.speechEndSample!!.toDouble() / RATE, (testScheduler.currentTime - begun) / 1000.0))
    }
    return lines
}

private fun ends(lines: List<Line>) = lines.map { it.endSeconds }

class OnDeviceWhisperEngineQuietEndingTest {
    @Test
    fun soft_words_after_a_comma_are_in_the_line_with_the_words_before_it() = runTest {
        val lines = lines(silence(0.6), loud(1.5), soft(1.5), silence(2.0))
        assertEquals(1, lines.size, "lines ending at ${ends(lines)} s")
        assertTrue(lines[0].endSeconds in 3.6..4.2, "the line ended at ${lines[0].endSeconds} s; the voice stops at 3.6 s")
    }

    @Test
    fun a_soft_last_word_waiting_for_a_voice_score_stays_in_the_line() = runTest {
        val line = lines(loud(1.5), silence(0.6), soft(0.8), silence(1.5)).single()
        assertTrue(line.endSeconds in 2.9..3.3, "the voice stops at 2.9 s, the line ended at ${line.endSeconds} s")
    }

    @Test
    fun a_stalled_microphone_cannot_hold_a_line_until_the_stream_closes() = runTest {
        val line = lines(loud(1.5), silence(0.6), soft(0.2), stallMillis = 2_000).single()
        assertTrue(line.atSeconds < 3.3, "the microphone stalled at 2.3 s, the line finished at ${line.atSeconds} s")
    }

    @Test
    fun an_unscored_chunk_of_silence_does_not_delay_the_line() = runTest {
        val parts = arrayOf(loud(1.5), silence(1.5))
        val ordinary = lines(*parts, scorer = null).single()
        val checked = lines(*parts).single()
        assertEquals(ordinary.endSeconds, checked.endSeconds)
        assertEquals(ordinary.atSeconds, checked.atSeconds)
    }

    @Test
    fun soft_words_the_stop_came_right_after_are_in_the_line() = runTest {
        val lines = lines(silence(0.6), loud(1.5), soft(0.6))
        assertEquals(1, lines.size, "lines ending at ${ends(lines)} s")
        assertTrue(lines[0].endSeconds >= 2.55, "the line ended at ${lines[0].endSeconds} s; the voice stops at 2.7 s")
    }

    @Test
    fun loud_words_after_soft_ones_stay_in_one_line() = runTest {
        val lines = lines(silence(0.6), loud(1.0), soft(1.2), loud(1.0), silence(2.0))
        assertEquals(1, lines.size, "lines ending at ${ends(lines)} s")
        assertTrue(lines[0].endSeconds in 3.8..4.3, "the line ended at ${lines[0].endSeconds} s")
    }

    @Test
    fun a_voice_the_loudness_detector_never_hears_again_holds_a_line_three_seconds_and_no_longer() = runTest {
        val lines = lines(silence(0.6), loud(1.5), soft(12.0))
        assertEquals(1, lines.size, "lines ending at ${ends(lines)} s")
        assertTrue(lines[0].endSeconds in 5.2..5.5, "the line ended at ${lines[0].endSeconds} s; the loud words stop at 2.1 s")
        assertTrue(lines[0].atSeconds <= 6.5, "the line was finished after ${lines[0].atSeconds} s")
    }

    @Test
    fun a_real_pause_still_ends_the_line_when_it_did() = runTest {
        val parts = arrayOf(silence(0.6), loud(1.5), silence(1.2), loud(1.5), silence(2.0))
        val checked = lines(*parts)
        val unchecked = lines(*parts, scorer = null)
        assertEquals(2, checked.size, "lines ending at ${ends(checked)} s")
        assertEquals(ends(unchecked), ends(checked))
        assertEquals(unchecked.map { it.atSeconds }, checked.map { it.atSeconds })
    }

    @Test
    fun a_soft_voice_after_a_real_pause_does_not_stretch_the_line() = runTest {
        val lines = lines(silence(0.6), loud(1.5), silence(1.2), soft(1.0), silence(1.6))
        assertEquals(1, lines.size, "lines ending at ${ends(lines)} s")
        assertTrue(lines[0].endSeconds <= 2.5, "the line ended at ${lines[0].endSeconds} s")
    }

    @Test
    fun a_noise_with_no_voice_in_it_does_not_stretch_the_line() = runTest {
        val lines = lines(silence(0.6), loud(1.5), soft(3.0), silence(1.6), scorer = hears { it.last() > 0.1f })
        assertEquals(1, lines.size, "lines ending at ${ends(lines)} s")
        assertTrue(lines[0].endSeconds <= 2.5, "the line ended at ${lines[0].endSeconds} s")
    }

    @Test
    fun two_sentences_a_real_pause_apart_stay_two_lines_when_a_slow_pass_holds_both() = runTest {
        val lines = lines(silence(0.6), loud(1.5), silence(0.8), loud(1.5), silence(2.0), passMillis = 3_000L)
        assertEquals(2, lines.size, "lines ending at ${ends(lines)} s")
        assertTrue(lines[0].endSeconds <= 2.5, "the first line ended at ${lines[0].endSeconds} s; it stops at 2.1 s")
    }

    @Test
    fun a_pause_a_slow_pass_left_waiting_still_ends_the_line_after_its_soft_tail() = runTest {
        val lines = lines(silence(0.6), loud(1.5), soft(0.6), silence(1.2), loud(1.5), silence(2.0), passMillis = 3_000L)
        assertEquals(2, lines.size, "lines ending at ${ends(lines)} s")
        assertTrue(lines[0].endSeconds in 2.7..3.3, "the first line ended at ${lines[0].endSeconds} s; its voice stops at 2.7 s")
    }

    @Test
    fun two_sentences_exactly_700_ms_apart_are_two_lines() = runTest {
        val lines = lines(silence(0.6), loud(1.5), silence(0.7), loud(1.5), silence(2.0), scorer = null)
        assertEquals(2, lines.size, "lines ending at ${ends(lines)} s")
    }

    @Test
    fun a_full_buffer_after_a_slow_pass_keeps_the_soft_tail_before_a_pause() = runTest {
        val lines = lines(
            silence(0.6), loud(1.5), soft(0.6), silence(1.2), loud(28.0), silence(2.0),
            passMillis = 30_000L,
        )
        assertTrue(lines.isNotEmpty())
        assertTrue(lines.first().endSeconds in 2.7..3.3, "lines ending at ${ends(lines)} s; the first voice stops at 2.7 s")
    }
}
