package com.arbelonson.ozen.core

import java.io.IOException
import java.lang.management.ManagementFactory
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import kotlin.math.exp
import kotlin.math.ln
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertIs
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

private const val RATE = 16_000
private const val CHUNK = 1_600
private const val SPECIAL_BEGIN = 50_000
private const val LOUD = 0.2f

private val threadMemory = ManagementFactory.getThreadMXBean() as com.sun.management.ThreadMXBean

private class Call(val index: Int, val startedAtMs: Long, val samples: Int, val peak: Float, val options: WhisperPassOptions) {
    val isFinal get() = options.isFinal
    val seconds get() = samples.toDouble() / RATE
}

private class FakeWhisperPasses(private val now: () -> Long) : WhisperPasses {
    override val specialTokenBegin = SPECIAL_BEGIN
    val calls = ArrayList<Call>()
    var passMillis: (WhisperPassOptions) -> Long = { 0L }
    var reply: (Call) -> List<WhisperSegment> = { hello }
    var afterPass: () -> Unit = {}
    var active = 0
    var mostActive = 0

    override fun tokenize(text: String): List<Int> = text.map { it.code } + 50_300

    override suspend fun run(audio: FloatArray, options: WhisperPassOptions): List<WhisperSegment> {
        val call = Call(calls.size, now(), audio.size, audio.maxOfOrNull { kotlin.math.abs(it) } ?: 0f, options)
        calls.add(call)
        active += 1
        mostActive = maxOf(mostActive, active)
        try {
            delay(passMillis(options))
            afterPass()
            return reply(call)
        } finally {
            active -= 1
        }
    }

    fun live() = calls.filter { !it.isFinal }
    fun finals() = calls.filter { it.isFinal }
}

private class FakeLoader(private val passes: FakeWhisperPasses, private val failure: Exception? = null) : WhisperModelLoader {
    var loads = 0
    override suspend fun load(languageCode: String, cellularDownloadAllowed: Boolean, progress: (EnginePreparationProgress) -> Unit): WhisperLoadedModel {
        loads += 1
        failure?.let { throw it }
        return WhisperLoadedModel(passes)
    }
}

private fun words(vararg w: Pair<String, Float>, first: Int = 100) =
    w.mapIndexed { index, (text, probability) -> WhisperToken(first + index, " $text", probability) }

private fun segment(text: String, tokens: List<WhisperToken>, noSpeech: Float = 0f, temperature: Float? = null) =
    WhisperSegment(text, noSpeech, tokens, temperature)

private val hello = listOf(segment("hello there friend", words("hello" to 0.9f, "there" to 0.9f, "friend" to 0.9f)))

private fun chunk(amplitude: Float) = FloatArray(CHUNK) { amplitude }

private fun audioOf(vararg parts: Pair<Float, Double>): Flow<FloatArray> = flow {
    for ((amplitude, seconds) in parts) {
        repeat(Math.round(seconds * 10).toInt()) {
            delay(100)
            emit(chunk(amplitude))
        }
    }
}

private fun speech(seconds: Double) = LOUD to seconds
private fun silence(seconds: Double) = 0f to seconds

private class Rig(val engine: OnDeviceWhisperEngine, val passes: FakeWhisperPasses)

private suspend fun TestScope.rig(
    scorer: ((FloatArray) -> Float?)? = null,
    scorerFactory: () -> ((FloatArray) -> Float?)? = { scorer },
    heat: DeviceHeat = DeviceHeat.Nominal,
    lowPower: Boolean = false,
    onFit: (Int, Double, Boolean) -> Unit = { _, _, _ -> },
): Rig {
    val passes = FakeWhisperPasses { testScheduler.currentTime }
    val dispatcher: CoroutineDispatcher = StandardTestDispatcher(testScheduler)
    val engine = OnDeviceWhisperEngine(
        modelName = "fake-model",
        loader = FakeLoader(passes),
        voiceScorerFactory = scorerFactory,
        heat = { heat },
        lowPowerMode = { lowPower },
        onFitMeasurement = onFit,
        timeSource = testScheduler.timeSource,
        wallClockSeconds = { testScheduler.currentTime / 1000.0 },
        passDispatcher = dispatcher,
    )
    assertEquals(EngineAvailability.Available, engine.prepare("he") {})
    passes.calls.clear()
    return Rig(engine, passes)
}

private fun Rig.stream(vararg parts: Pair<Float, Double>) = engine.stream("he", audioOf(*parts))

class OnDeviceWhisperEngineTest {
    @Test
    fun a_voice_check_that_cannot_be_made_leaves_the_captions_as_they_are_without_it() = runTest {
        val without = rig().stream(speech(3.0), silence(1.0)).toList()
        assertTrue(without.isNotEmpty(), "the stream without a voice check gave no captions")
        listOf(IOException("No space left on device"), IllegalStateException("model refused")).forEach { failure ->
            val rig = rig(scorerFactory = { throw failure })
            val tokens = rig.stream(speech(3.0), silence(1.0)).toList()
            assertEquals(without.map { it.text }, tokens.map { it.text }, "after ${failure.message}")
        }
    }

    @Test
    fun nothing_but_silence_never_runs_the_model_and_ends_the_stream_without_captions() = runTest {
        val rig = rig()
        val tokens = rig.stream(silence(5.0)).toList()
        assertTrue(tokens.isEmpty())
        assertTrue(rig.passes.calls.isEmpty())
    }

    @Test
    fun silence_before_speech_keeps_only_half_a_second_of_lead_in_audio() = runTest {
        val rig = rig()
        rig.stream(silence(3.0), speech(2.0)).toList()
        val first = rig.passes.calls.first()
        assertTrue(first.samples >= 8_000, "the lead-in should still be there, was ${first.samples}")
        assertTrue(first.samples <= 8_000 + RATE + 2 * CHUNK, "three seconds of silence leaked into the first pass: ${first.samples}")
    }

    @Test
    fun a_pause_of_seven_tenths_of_a_second_after_speech_ends_the_line_with_a_final_pass() = runTest {
        val rig = rig()
        // 4.3 s is exactly 100 of the detector's 43 ms readings, so the
        // speech ends where a reading ends and all 0.7 s of the pause is
        // read as silence.
        val tokens = rig.stream(speech(4.3), silence(0.7), speech(2.0)).toList()
        val finals = rig.passes.finals()
        assertEquals(2, finals.size)
        assertEquals(68_800 + 4_800, finals[0].samples)
        assertTrue(finals[0].startedAtMs in 5_000..5_099, "the final pass started at ${finals[0].startedAtMs} ms")
        assertEquals(2, tokens.count { it.isFinal })
    }

    @Test
    fun a_pause_shorter_than_seven_tenths_of_a_second_does_not_end_the_line() = runTest {
        val rig = rig()
        rig.stream(speech(2.0), silence(0.6), speech(2.0)).toList()
        val finals = rig.passes.finals()
        assertEquals(1, finals.size)
        assertEquals(73_600, finals[0].samples)
    }

    @Test
    fun three_sentences_said_while_slow_passes_run_come_back_as_three_lines() = runTest {
        val rig = rig()
        rig.passes.passMillis = { 2_000L }
        val tokens = rig.stream(
            silence(0.6), speech(1.0), silence(1.0), speech(1.0), silence(1.0), speech(1.0), silence(1.6),
        ).toList()
        val finals = rig.passes.finals()
        assertEquals(3, finals.size, "final passes over ${finals.map { it.seconds }} s")
        assertTrue(finals.all { it.seconds <= 2.5 }, "a final line ran into the next sentence: ${finals.map { it.seconds }} s")
        assertEquals(3, tokens.filter { it.isFinal }.map { it.utteranceID }.toSet().size)
    }

    @Test
    fun more_than_two_finished_sentences_waiting_on_a_slow_phone_share_one_line() = runTest {
        val rig = rig()
        rig.passes.passMillis = { 4_000L }
        val sentences = Array(5) { listOf(speech(1.0), silence(0.8)) }.flatMap { it }
        rig.stream(silence(0.6), *sentences.toTypedArray(), silence(1.0)).toList()
        val finals = rig.passes.finals()
        assertEquals(2, finals.size, "final passes over ${finals.map { it.seconds }} s")
        assertTrue(finals[0].seconds <= 2.0, "the first line, waiting alone with one more, ran ${finals[0].seconds} s")
        assertTrue(finals[1].seconds >= 4 * 1.8 - 0.8, "the four sentences left waiting got ${finals[1].seconds} s")
    }

    @Test
    fun a_line_still_being_spoken_at_the_length_cap_is_cut_at_the_quietest_point_and_the_rest_starts_the_next_line() = runTest {
        val rig = rig()
        val dip = 245
        val parts = arrayOf(speech(dip * 0.1), 0.05f to 0.1, speech(30.0 - dip * 0.1 - 0.1))
        val tokens = rig.stream(*parts).toList()
        val finals = rig.passes.finals()
        assertEquals(2, finals.size)
        assertTrue(finals[0].samples in dip * CHUNK..(dip + 1) * CHUNK, "cut at ${finals[0].samples}, the quiet chunk is ${dip * CHUNK}..${(dip + 1) * CHUNK}")
        assertEquals(30 * RATE - finals[0].samples, finals[1].samples)
        val lines = tokens.filter { it.isFinal }
        assertEquals(lines[0].utteranceID, lines[1].continuesAfterCut)
        assertEquals(2, tokens.count { it.isFinal })
        assertTrue(tokens.filter { it.isFinal }.map { it.utteranceID }.toSet().size == 2)
    }

    @Test
    fun a_stretch_the_voice_scorer_heard_no_voice_in_never_reaches_the_model() = runTest {
        val rig = rig(scorer = { 0f })
        val tokens = rig.stream(speech(1.5), silence(1.5)).toList()
        assertTrue(rig.passes.calls.isEmpty(), "the model ran ${rig.passes.calls.size} times")
        assertTrue(tokens.isEmpty())
        val summary = rig.engine.diagnosticsSummary()!!
        assertTrue(Regex("skipped with no voice [1-9]").containsMatchIn(summary), summary)
    }

    @Test
    fun the_same_audio_does_reach_the_model_when_the_voice_scorer_hears_a_voice() = runTest {
        val rig = rig(scorer = { 0.9f })
        val tokens = rig.stream(speech(1.5), silence(1.5)).toList()
        assertTrue(rig.passes.calls.isNotEmpty())
        assertTrue(tokens.last().isFinal)
    }

    @Test
    fun a_line_carries_the_voiced_chunks_its_own_pass_heard_and_a_final_that_falls_back_to_the_shown_text_carries_none() = runTest {
        val voiced = rig(scorer = { 0.9f })
        val heard = voiced.stream(speech(2.0), silence(1.0), speech(1.0)).toList()
        val firstLine = heard.filter { it.utteranceID == heard.first().utteranceID }
        assertTrue(firstLine.all { (it.voicedChunks ?: 0) >= 2 }, firstLine.map { it.voicedChunks }.toString())
        assertTrue(firstLine.last().isFinal)

        val fallingBack = rig(scorer = { 0.9f })
        var finals = 0
        fallingBack.passes.reply = { call -> if (call.isFinal && finals++ == 0) emptyList() else hello }
        val shown = fallingBack.stream(speech(2.0), silence(1.0), speech(1.0)).toList()
        val first = shown.filter { it.utteranceID == shown.first().utteranceID }
        assertEquals("hello there friend", first.last().text)
        assertTrue(first.last().isFinal)
        assertEquals(null, first.last().voicedChunks)
        assertTrue(first.dropLast(1).all { (it.voicedChunks ?: 0) >= 2 }, first.map { it.voicedChunks }.toString())
    }

    @Test
    fun a_stretch_with_no_voice_is_still_finished_when_captions_are_stopping() = runTest {
        val rig = rig(scorer = { 0f })
        val tokens = rig.stream(speech(1.0)).toList()
        assertEquals(1, rig.passes.finals().size)
        assertEquals("hello there friend", tokens.last().text)
    }

    @Test
    fun a_noise_after_a_pause_that_the_voice_scorer_heard_no_voice_in_is_not_a_second_line_when_captions_stop() = runTest {
        var scored = 0
        val rig = rig(scorerFactory = { { if (scored++ < 8) 0.9f else 0f } })
        val tokens = rig.stream(speech(2.0), silence(1.0), speech(0.6)).toList()
        assertEquals(1, tokens.map { it.utteranceID }.toSet().size, tokens.map { it.text }.toString())
        assertEquals(1, rig.passes.finals().size)
    }

    @Test
    fun a_short_word_in_the_last_unscored_chunk_after_a_shown_line_is_still_captioned_when_captions_stop() = runTest {
        var scored = 0
        val rig = rig(scorerFactory = { { if (scored++ < 9) 0.9f else 0f } })
        val tokens = rig.stream(speech(2.0), silence(1.2), speech(0.1)).toList()
        assertEquals(2, tokens.map { it.utteranceID }.toSet().size, tokens.map { it.text }.toString())
        assertEquals(2, rig.passes.finals().size)
    }

    @Test
    fun speech_after_a_pause_that_the_voice_scorer_heard_a_voice_in_is_its_own_line_when_captions_stop() = runTest {
        val rig = rig(scorer = { 0.9f })
        val tokens = rig.stream(speech(2.0), silence(1.0), speech(0.6)).toList()
        assertEquals(2, tokens.map { it.utteranceID }.toSet().size, tokens.map { it.text }.toString())
        assertEquals(2, rig.passes.finals().size)
    }

    @Test
    fun a_final_pass_that_comes_back_empty_keeps_the_shown_text_and_its_confidence() = runTest {
        val rig = rig()
        rig.passes.reply = { call -> if (call.isFinal) emptyList() else hello }
        val tokens = rig.stream(speech(2.0), silence(1.0)).toList()
        val last = tokens.last()
        val live = tokens.last { !it.isFinal }
        assertTrue(last.isFinal)
        assertEquals("hello there friend", last.text)
        assertEquals(live.confidence, last.confidence)
        assertTrue(last.confidence != null)
        assertTrue(last.uncertainWords.isEmpty())
    }

    @Test
    fun a_failed_pass_is_retried_once_after_250_ms_on_the_same_window() = runTest {
        val rig = rig()
        rig.passes.reply = { call -> if (call.index == 0) throw IllegalStateException("busy") else hello }
        val tokens = rig.stream(speech(2.0)).toList()
        val calls = rig.passes.calls
        assertEquals(250L, calls[1].startedAtMs - calls[0].startedAtMs)
        assertEquals(calls[0].samples, calls[1].samples)
        assertEquals(calls[0].isFinal, calls[1].isFinal)
        assertTrue(tokens.isNotEmpty())
    }

    @Test
    fun a_second_failure_ends_the_stream_with_that_error() = runTest {
        val rig = rig()
        rig.passes.reply = { call -> if (call.index < 2) throw IllegalStateException("failure ${call.index}") else hello }
        val failure = assertFailsWith<IllegalStateException> { rig.stream(speech(2.0)).toList() }
        assertEquals("failure 1", failure.message)
        assertEquals(2, rig.passes.calls.size)
    }

    @Test
    fun live_passes_are_no_more_frequent_than_the_cadence_allows_for_the_measured_pass_time() = runTest {
        val rig = rig()
        rig.passes.passMillis = { 1_000L }
        rig.stream(speech(12.0)).toList()
        val starts = rig.passes.live().map { it.startedAtMs }
        assertTrue(starts.size >= 4, "only ${starts.size} live passes")
        for ((before, after) in starts.zipWithNext()) {
            assertTrue(after - before >= 1_500, "passes $before ms and $after ms apart, a 1 s pass rests 1.5 s at most")
        }
    }

    @Test
    fun live_passes_on_a_cool_phone_with_fast_passes_come_every_six_tenths_of_a_second() = runTest {
        val rig = rig()
        rig.stream(speech(6.0)).toList()
        val gaps = rig.passes.live().map { it.startedAtMs }.zipWithNext().map { (a, b) -> b - a }
        assertTrue(gaps.size >= 5)
        assertTrue(gaps.all { it in 600..750 }, "gaps $gaps")
    }

    @Test
    fun a_hot_phone_runs_live_passes_no_more_often_than_every_second_and_a_half() = runTest {
        val rig = rig(heat = DeviceHeat.Serious)
        rig.stream(speech(8.0)).toList()
        val gaps = rig.passes.live().map { it.startedAtMs }.zipWithNext().map { (a, b) -> b - a }
        assertTrue(gaps.isNotEmpty())
        assertTrue(gaps.all { it >= 1_500 }, "gaps $gaps")
    }

    @Test
    fun low_power_mode_runs_live_passes_no_more_often_than_every_one_point_two_seconds() = runTest {
        val rig = rig(lowPower = true)
        rig.stream(speech(8.0)).toList()
        val gaps = rig.passes.live().map { it.startedAtMs }.zipWithNext().map { (a, b) -> b - a }
        assertTrue(gaps.isNotEmpty())
        assertTrue(gaps.all { it >= 1_200 }, "gaps $gaps")
    }

    @Test
    fun twenty_live_passes_on_a_cool_phone_report_how_long_they_took() = runTest {
        val reports = ArrayList<Pair<Int, Double>>()
        val rig = rig(onFit = { count, seconds, _ -> reports.add(count to seconds) })
        rig.passes.passMillis = { 400L }
        rig.stream(speech(30.0)).toList()
        assertTrue(rig.passes.live().size > 20, "only ${rig.passes.live().size} live passes ran")
        assertEquals(20, reports.first().first)
        assertEquals(8.0, reports.first().second, 0.05)
    }

    @Test
    fun a_stream_that_keeps_running_reports_again_every_twenty_more_passes() = runTest {
        val reports = ArrayList<Pair<Int, Double>>()
        val rig = rig(onFit = { count, seconds, _ -> reports.add(count to seconds) })
        rig.passes.passMillis = { 400L }
        rig.stream(speech(60.0)).toList()
        val ran = rig.passes.live().size
        assertTrue(ran >= 40, "only $ran live passes ran")
        assertEquals((1..ran / 20).map { it * 20 }, reports.map { it.first })
    }

    @Test
    fun a_pass_whose_heat_changed_while_it_ran_is_not_counted() = runTest {
        val reports = ArrayList<Pair<Int, Double>>()
        var hot = true
        val passes = FakeWhisperPasses { testScheduler.currentTime }
        val engine = OnDeviceWhisperEngine(
            modelName = "fake-model",
            loader = FakeLoader(passes),
            heat = { if (hot) DeviceHeat.Serious else DeviceHeat.Nominal },
            onFitMeasurement = { count, seconds, _ -> reports.add(count to seconds) },
            timeSource = testScheduler.timeSource,
            wallClockSeconds = { testScheduler.currentTime / 1000.0 },
            passDispatcher = StandardTestDispatcher(testScheduler),
        )
        engine.prepare("he") {}
        passes.passMillis = { 400L }
        passes.afterPass = { hot = !hot }
        engine.stream("he", audioOf(speech(120.0))).toList()
        engine.release()
        assertTrue(passes.live().size > 20)
        assertTrue(reports.isEmpty(), "$reports")
    }

    @Test
    fun nineteen_live_passes_report_nothing_until_the_engine_is_let_go() = runTest {
        val reports = ArrayList<Pair<Int, Double>>()
        val rig = rig(onFit = { count, seconds, _ -> reports.add(count to seconds) })
        rig.passes.passMillis = { 400L }
        rig.stream(speech(8.0)).toList()
        assertTrue(rig.passes.live().size in 5..19)
        assertTrue(reports.isEmpty())
    }

    @Test
    fun passes_taken_hot_are_never_reported_and_battery_saver_ones_never_as_normal() = runTest {
        for ((heat, lowPower) in listOf(DeviceHeat.Serious to false, DeviceHeat.Critical to false, DeviceHeat.Nominal to true)) {
            val reports = ArrayList<Triple<Int, Double, Boolean>>()
            val rig = rig(heat = heat, lowPower = lowPower, onFit = { count, seconds, saver -> reports.add(Triple(count, seconds, saver)) })
            rig.passes.passMillis = { 400L }
            rig.stream(speech(120.0)).toList()
            rig.engine.release()
            assertTrue(rig.passes.live().size > 20)
            assertTrue(reports.none { !it.third }, "$heat $lowPower reported as normal $reports")
            assertEquals(lowPower, reports.isNotEmpty(), "$heat $lowPower reported $reports")
        }
    }

    @Test
    fun twenty_live_passes_in_battery_saver_report_once_as_low_power() = runTest {
        val reports = ArrayList<Triple<Int, Double, Boolean>>()
        val rig = rig(lowPower = true, onFit = { count, seconds, lowPower -> reports.add(Triple(count, seconds, lowPower)) })
        rig.passes.passMillis = { 400L }
        rig.stream(speech(30.0)).toList()
        val ran = rig.passes.live().size
        assertTrue(ran in 21..39, "$ran live passes ran")
        assertEquals(1, reports.size, "$reports")
        assertEquals(20, reports.single().first)
        assertEquals(8.0, reports.single().second, 0.05)
        assertTrue(reports.single().third)
    }

    @Test
    fun twenty_live_passes_outside_battery_saver_report_as_normal() = runTest {
        val reports = ArrayList<Triple<Int, Double, Boolean>>()
        val rig = rig(onFit = { count, seconds, lowPower -> reports.add(Triple(count, seconds, lowPower)) })
        rig.passes.passMillis = { 400L }
        rig.stream(speech(30.0)).toList()
        assertEquals(1, reports.size, "$reports")
        assertEquals(20, reports.single().first)
        assertEquals(false, reports.single().third)
    }

    @Test
    fun a_pass_where_battery_saver_changed_while_it_ran_counts_in_neither_tally() = runTest {
        val reports = ArrayList<Triple<Int, Double, Boolean>>()
        var saver = true
        val passes = FakeWhisperPasses { testScheduler.currentTime }
        val engine = OnDeviceWhisperEngine(
            modelName = "fake-model",
            loader = FakeLoader(passes),
            lowPowerMode = { saver },
            onFitMeasurement = { count, seconds, lowPower -> reports.add(Triple(count, seconds, lowPower)) },
            timeSource = testScheduler.timeSource,
            wallClockSeconds = { testScheduler.currentTime / 1000.0 },
            passDispatcher = StandardTestDispatcher(testScheduler),
        )
        engine.prepare("he") {}
        passes.passMillis = { 400L }
        passes.afterPass = { saver = !saver }
        engine.stream("he", audioOf(speech(120.0))).toList()
        engine.release()
        assertTrue(passes.live().size > 20)
        assertTrue(reports.isEmpty(), "$reports")
    }

    @Test
    fun nineteen_battery_saver_passes_report_nothing_and_saving_reports_the_twentieth_onward_once() = runTest {
        val reports = ArrayList<Triple<Int, Double, Boolean>>()
        val rig = rig(lowPower = true, onFit = { count, seconds, lowPower -> reports.add(Triple(count, seconds, lowPower)) })
        rig.passes.passMillis = { 400L }
        rig.stream(speech(8.0)).toList()
        assertTrue(rig.passes.live().size in 5..19)
        rig.engine.saveFitMeasurement()
        assertTrue(reports.isEmpty(), "$reports")
        rig.stream(speech(30.0)).toList()
        val first = reports.size
        rig.engine.saveFitMeasurement()
        rig.engine.saveFitMeasurement()
        assertEquals(first + 1, reports.size, "$reports")
        assertTrue(reports.all { it.third })
    }

    @Test
    fun saving_reports_the_battery_saver_passes_before_the_normal_ones() = runTest {
        val reports = ArrayList<Triple<Int, Double, Boolean>>()
        var saver = true
        val passes = FakeWhisperPasses { testScheduler.currentTime }
        val engine = OnDeviceWhisperEngine(
            modelName = "fake-model",
            loader = FakeLoader(passes),
            lowPowerMode = { saver },
            onFitMeasurement = { count, seconds, lowPower -> reports.add(Triple(count, seconds, lowPower)) },
            timeSource = testScheduler.timeSource,
            wallClockSeconds = { testScheduler.currentTime / 1000.0 },
            passDispatcher = StandardTestDispatcher(testScheduler),
        )
        engine.prepare("he") {}
        passes.passMillis = { 400L }
        engine.stream("he", audioOf(speech(30.0))).toList()
        saver = false
        engine.stream("he", audioOf(speech(30.0))).toList()
        val before = reports.size
        assertEquals(listOf(true, false), reports.map { it.third }, "$reports")
        engine.saveFitMeasurement()
        assertEquals(before + 2, reports.size, "$reports")
        assertEquals(listOf(true, false), reports.takeLast(2).map { it.third }, "$reports")
        engine.saveFitMeasurement()
        assertEquals(before + 2, reports.size, "$reports")
    }

    @Test
    fun letting_the_engine_go_reports_the_passes_since_the_twentieth() = runTest {
        val reports = ArrayList<Pair<Int, Double>>()
        val rig = rig(onFit = { count, seconds, _ -> reports.add(count to seconds) })
        rig.passes.passMillis = { 400L }
        rig.stream(speech(30.0)).toList()
        val liveRan = rig.passes.live().size
        rig.engine.release()
        assertEquals(2, reports.size)
        assertEquals(liveRan, reports.last().first)
        assertEquals(liveRan * 0.4, reports.last().second, 0.05)
        rig.engine.release()
        assertEquals(2, reports.size)
    }

    @Test
    fun a_pass_that_needed_a_retry_is_not_counted() = runTest {
        val reports = ArrayList<Pair<Int, Double>>()
        val rig = rig(onFit = { count, seconds, _ -> reports.add(count to seconds) })
        rig.passes.passMillis = { 400L }
        var failed = false
        rig.passes.reply = { call ->
            if (!call.isFinal && call.index == 3 && !failed) {
                failed = true
                throw IllegalStateException("busy")
            }
            hello
        }
        rig.stream(speech(30.0)).toList()
        val recorded = rig.passes.live().size - 1
        rig.engine.release()
        assertTrue(recorded > 20, "only $recorded live passes ran")
        assertEquals(recorded - 1, reports.last().first)
    }

    @Test
    fun saving_the_fit_timing_reports_the_counted_passes_once_without_letting_the_engine_go() = runTest {
        val reports = ArrayList<Pair<Int, Double>>()
        val rig = rig(onFit = { count, seconds, _ -> reports.add(count to seconds) })
        rig.passes.passMillis = { 400L }
        rig.stream(speech(30.0)).toList()
        val liveRan = rig.passes.live().size
        assertEquals(1, reports.size)
        rig.engine.saveFitMeasurement()
        assertEquals(2, reports.size)
        assertEquals(liveRan, reports.last().first)
        rig.engine.saveFitMeasurement()
        assertEquals(2, reports.size)
    }

    @Test
    fun a_live_pass_that_used_all_its_token_room_is_dropped() = runTest {
        val rig = rig()
        val loop = segment("ba ba ba", (0 until 200).map { WhisperToken(100 + it, " ba$it", 0.9f) })
        rig.passes.reply = { call -> if (call.isFinal) hello else listOf(loop) }
        val tokens = rig.stream(speech(3.0)).toList()
        assertTrue(rig.passes.live().isNotEmpty())
        assertTrue(tokens.none { !it.isFinal }, "a pass that filled its room reached the screen")
        assertEquals(1, tokens.size)
    }

    @Test
    fun live_passes_are_capped_to_the_token_room_for_their_window_and_final_passes_are_not() = runTest {
        val rig = rig()
        rig.stream(speech(2.0)).toList()
        assertTrue(rig.passes.live().isNotEmpty())
        for (call in rig.passes.live()) {
            assertEquals(WhisperKitDecodeRoom.livePassTokens(call.seconds), call.options.maxTokens)
            assertEquals(0, call.options.temperatureFallbackCount)
        }
        val final = rig.passes.finals().single()
        assertEquals(null, final.options.maxTokens)
        assertEquals(0, final.options.temperatureFallbackCount)
        assertEquals("he", final.options.language)
    }

    @Test
    fun a_short_line_with_nothing_on_screen_yet_keeps_its_final_retries() = runTest {
        val brief = rig()
        brief.stream(speech(0.6)).toList()
        assertTrue(brief.passes.live().isEmpty())
        assertEquals(2, brief.passes.finals().single().options.temperatureFallbackCount)

        val blank = rig()
        blank.passes.reply = { call -> if (call.isFinal) hello else emptyList() }
        blank.stream(speech(2.0)).toList()
        assertTrue(blank.passes.live().isNotEmpty())
        assertEquals(2, blank.passes.finals().single().options.temperatureFallbackCount)
    }

    @Test
    fun uncertain_words_come_only_from_final_passes() = runTest {
        val rig = rig()
        val unsure = listOf(
            segment(
                "alpha beta gamma delta",
                words("alpha" to 0.95f, "beta" to 0.05f, "gamma" to 0.9f, "delta" to 0.9f),
            ),
        )
        rig.passes.reply = { unsure }
        val tokens = rig.stream(speech(2.0)).toList()
        val live = tokens.filter { !it.isFinal }
        assertTrue(live.isNotEmpty())
        assertTrue(live.all { it.uncertainWords.isEmpty() }, "live words ${live.map { it.uncertainWords }}")
        assertEquals(listOf("beta"), tokens.last { it.isFinal }.uncertainWords)
    }

    @Test
    fun an_unsure_hebrew_word_split_across_pieces_in_the_middle_of_a_letter_is_found_whole() = runTest {
        val rig = rig()
        val bytes = " שלום".toByteArray(Charsets.UTF_8)
        val pieces = listOf(bytes.copyOfRange(0, 4), bytes.copyOfRange(4, bytes.size))
        val hebrew = segment(
            "שלום עולם טוב מאוד",
            listOf(
                WhisperToken(101, pieces[0], 0.05f, false),
                WhisperToken(102, pieces[1], 0.05f, false),
                WhisperToken(103, " עולם", 0.9f),
                WhisperToken(104, " טוב", 0.9f),
                WhisperToken(105, " מאוד", 0.9f),
            ),
        )
        rig.passes.reply = { listOf(hebrew) }
        val tokens = rig.stream(speech(2.0)).toList()
        assertEquals(listOf("שלום"), tokens.last { it.isFinal }.uncertainWords)
    }

    @Test
    fun confidence_describes_only_the_accepted_segments() = runTest {
        val rig = rig()
        val good = segment("hello there friend", words("hello" to 0.9f, "there" to 0.9f, "friend" to 0.9f))
        val rejected = segment("noise noise", words("noise" to 0.1f, "other" to 0.1f, first = 200), noSpeech = 0.9f)
        rig.passes.reply = { listOf(good, rejected) }
        val tokens = rig.stream(speech(2.0)).toList()
        val expected = exp(3 * ln(0.9f) / 4)
        assertTrue(tokens.isNotEmpty())
        for (token in tokens) {
            assertEquals("hello there friend", token.text)
            assertEquals(expected, token.confidence!!, 1e-4f)
        }
    }

    @Test
    fun a_retried_decode_caps_the_confidence() = runTest {
        val rig = rig()
        val retried = segment("hello there friend", words("hello" to 0.99f, "there" to 0.99f, "friend" to 0.99f), temperature = 0.2f)
        rig.passes.reply = { listOf(retried) }
        val tokens = rig.stream(speech(2.0)).toList()
        assertTrue(tokens.all { it.confidence!! <= CaptionConfidence.RETRIED_LINE })
    }

    @Test
    fun the_names_prompt_is_encoded_with_a_leading_space_without_special_tokens() = runTest {
        val rig = rig()
        rig.engine.setVocabulary(listOf("Avi", "Ruti"))
        rig.stream(speech(1.5)).toList()
        val expected = " Avi, Ruti.".map { it.code }
        assertTrue(rig.passes.calls.isNotEmpty())
        for (call in rig.passes.calls) assertEquals(expected, call.options.promptTokens)
    }

    @Test
    fun no_vocabulary_means_no_prompt() = runTest {
        val rig = rig()
        rig.stream(speech(1.5)).toList()
        assertTrue(rig.passes.calls.all { it.options.promptTokens == null })
    }

    @Test
    fun the_names_prompt_shrinks_the_longest_line() = runTest {
        val plain = rig()
        plain.stream(speech(30.0)).toList()
        val plainFirst = plain.passes.finals().first().samples
        val plainRoom = (WhisperKitDecodeRoom.longestLineSeconds(0, 28.0) * RATE).toInt()
        assertEquals(412_235, plainRoom)
        assertTrue(plainFirst > plainRoom - 2 * RATE && plainFirst <= plainRoom, "without names the line ran $plainFirst samples")

        val named = rig()
        named.engine.setVocabulary(listOf("Avraham Cohen", "Shoshana Levi", "Yehonatan Peretz", "Michal Katz"))
        named.stream(speech(30.0)).toList()
        val prompt = named.passes.finals().first().options.promptTokens!!
        assertTrue(prompt.size > 40, "prompt of ${prompt.size} tokens")
        val longest = (WhisperKitDecodeRoom.longestLineSeconds(prompt.size, 28.0) * RATE).toInt()
        val namedFirst = named.passes.finals().first().samples
        assertTrue(namedFirst <= longest, "with names the line ran $namedFirst samples, the room is $longest")
        assertTrue(namedFirst > longest - 2 * RATE, "the cut went back more than the two seconds of look-back: $namedFirst of $longest")
        assertTrue(namedFirst < 20 * RATE)
    }

    @Test
    fun every_line_gets_a_new_utterance_id_after_a_final_pass() = runTest {
        val rig = rig()
        val tokens = rig.stream(speech(2.0), silence(1.0), speech(2.0), silence(1.0), speech(1.0)).toList()
        val lines = tokens.groupBy { it.utteranceID }
        assertEquals(3, lines.size)
        for (line in lines.values) {
            assertEquals(1, line.count { it.isFinal })
            assertTrue(line.last().isFinal)
        }
        val order = tokens.map { it.utteranceID }.distinct()
        assertEquals(3, order.size)
    }

    @Test
    fun the_stream_ends_when_the_audio_finishes_and_the_last_line_is_final() = runTest {
        val rig = rig()
        val tokens = rig.stream(speech(3.0)).toList()
        assertTrue(tokens.isNotEmpty())
        assertTrue(tokens.last().isFinal)
        assertTrue(testScheduler.currentTime >= 3_000)
        assertEquals(1, tokens.count { it.isFinal })
    }

    @Test
    fun the_stream_does_not_end_while_the_audio_is_still_coming() = runTest {
        val rig = rig()
        var ended = false
        val job = launch {
            rig.stream(speech(2.0), silence(20.0)).toList()
            ended = true
        }
        delay(10_000)
        assertTrue(!ended)
        job.join()
        assertTrue(ended)
    }

    @Test
    fun quiet_speech_is_brought_up_to_a_common_level_before_it_reaches_the_model() = runTest {
        val rig = rig()
        rig.stream(speech(1.5)).toList()
        assertTrue(rig.passes.calls.isNotEmpty())
        for (call in rig.passes.calls) assertEquals(0.5f, call.peak, 1e-5f)
    }

    @Test
    fun a_loop_of_one_repeated_token_is_thrown_away_by_its_compression_ratio() = runTest {
        val rig = rig()
        val loop = segment("ba ba ba ba ba ba ba ba ba ba ba ba ba ba ba ba ba ba ba ba", (0 until 20).map { WhisperToken(300, " ba", 0.9f) })
        rig.passes.reply = { listOf(loop) }
        val tokens = rig.stream(speech(1.5)).toList()
        assertTrue(rig.passes.calls.isNotEmpty())
        assertTrue(tokens.isEmpty(), "shown: ${tokens.map { it.text }}")
    }

    @Test
    fun the_compression_ratio_is_over_the_word_token_numbers() = runTest {
        val repeated = segment("x", (0 until 40).map { WhisperToken(300, " ba", 0.9f) })
        val varied = segment("x", (0 until 40).map { WhisperToken(300 + it * 37, " w$it", 0.9f) })
        val special = segment("x", listOf(WhisperToken(SPECIAL_BEGIN + 1, "<|t|>", 0.9f, true)))
        assertTrue(WhisperPassScoring.compressionRatio(repeated, SPECIAL_BEGIN) > 10f)
        assertTrue(WhisperPassScoring.compressionRatio(varied, SPECIAL_BEGIN) < 2.4f)
        assertEquals(0f, WhisperPassScoring.compressionRatio(special, SPECIAL_BEGIN))
    }

    @Test
    fun a_stream_started_while_another_is_still_running_waits_for_it() = runTest {
        val rig = rig()
        rig.passes.passMillis = { 300L }
        val first = launch { rig.stream(speech(2.0)).toList() }
        val second = launch { rig.stream(speech(2.0)).toList() }
        first.join()
        second.join()
        assertEquals(1, rig.passes.mostActive)
        assertTrue(rig.passes.calls.size > 4)
    }

    @Test
    fun streaming_before_the_model_is_prepared_fails_as_not_prepared() = runTest {
        val passes = FakeWhisperPasses { testScheduler.currentTime }
        val engine = OnDeviceWhisperEngine("fake-model", FakeLoader(passes), passDispatcher = StandardTestDispatcher(testScheduler))
        assertFailsWith<OnDeviceWhisperEngine.NotPrepared> { engine.stream("he", audioOf(speech(1.0))).toList() }
    }

    @Test
    fun preparing_warms_the_model_up_once_with_a_second_of_silence_and_is_instant_the_second_time() = runTest {
        val passes = FakeWhisperPasses { testScheduler.currentTime }
        val loader = FakeLoader(passes)
        val stages = ArrayList<EnginePreparationProgress.Stage>()
        val engine = OnDeviceWhisperEngine("fake-model", loader, passDispatcher = StandardTestDispatcher(testScheduler))
        assertEquals(EngineAvailability.Available, engine.prepare("he") { stages.add(it.stage) })
        assertEquals(EngineAvailability.Available, engine.prepare("he") { stages.add(it.stage) })
        assertEquals(1, loader.loads)
        assertEquals(listOf(EnginePreparationProgress.Stage.WarmingUp), stages)
        val warmup = passes.calls.single()
        assertEquals(RATE, warmup.samples)
        assertEquals(0f, warmup.peak)
        assertTrue(!warmup.isFinal)
    }

    @Test
    fun a_failed_warm_up_does_not_make_the_model_unavailable() = runTest {
        val passes = FakeWhisperPasses { testScheduler.currentTime }
        passes.reply = { throw IllegalStateException("cold") }
        val engine = OnDeviceWhisperEngine("fake-model", FakeLoader(passes), passDispatcher = StandardTestDispatcher(testScheduler))
        assertEquals(EngineAvailability.Available, engine.prepare("he") {})
    }

    @Test
    fun a_loader_that_reports_why_it_cannot_load_gives_that_reason() = runTest {
        val passes = FakeWhisperPasses { testScheduler.currentTime }
        val why = EngineUnavailability(EngineUnavailability.Kind.NotEnoughStorage, "disk full", missingMegabytes = 120)
        val engine = OnDeviceWhisperEngine("fake-model", FakeLoader(passes, why), passDispatcher = StandardTestDispatcher(testScheduler))
        val result = engine.prepare("he") {}
        assertIs<EngineAvailability.Unavailable>(result)
        assertEquals(EngineUnavailability.Kind.NotEnoughStorage, result.why.kind)
        assertEquals(120, result.why.missingMegabytes)
    }

    @Test
    fun any_other_load_failure_is_a_model_load_failure_naming_the_model() = runTest {
        val passes = FakeWhisperPasses { testScheduler.currentTime }
        val engine = OnDeviceWhisperEngine("fake-model", FakeLoader(passes, RuntimeException("bad file")), passDispatcher = StandardTestDispatcher(testScheduler))
        val result = engine.prepare("he") {}
        assertIs<EngineAvailability.Unavailable>(result)
        assertEquals(EngineUnavailability.Kind.ModelLoadFailed, result.why.kind)
        assertTrue(result.why.detail.contains("fake-model") && result.why.detail.contains("bad file"))
    }

    @Test
    fun the_diagnostics_summary_names_the_model_and_counts_the_passes() = runTest {
        val rig = rig()
        rig.stream(speech(2.0)).toList()
        val summary = rig.engine.diagnosticsSummary()!!
        assertTrue(summary.startsWith("fake-model: live passes ${rig.passes.live().size}"), summary)
        assertTrue(summary.contains("final passes 1 (0 empty)"), summary)
    }

    // The app collects the captions on its main thread, which also draws
    // the screen; the voice check is a model run four times a second.
    @Test
    fun the_voice_check_runs_off_the_thread_that_collects_the_captions() {
        val made = ConcurrentHashMap.newKeySet<Thread>()
        val collector = Executors.newSingleThreadExecutor { Thread(it, "captions-collector").also(made::add) }.asCoroutineDispatcher()
        val scoredOn = ConcurrentHashMap.newKeySet<Thread>()
        val scorer = { _: FloatArray ->
            scoredOn += Thread.currentThread()
            0.9f
        }
        val engine = OnDeviceWhisperEngine("fake-model", FakeLoader(FakeWhisperPasses { System.currentTimeMillis() }), voiceScorerFactory = { scorer })
        try {
            runBlocking(collector) {
                assertEquals(EngineAvailability.Available, engine.prepare("he") {})
                engine.stream("he", audioOf(speech(1.0), silence(0.5))).toList()
            }
        } finally {
            collector.close()
        }
        assertTrue(scoredOn.isNotEmpty(), "the voice check never ran")
        assertTrue(scoredOn.none { it in made }, "the voice check ran on the captions' thread: ${scoredOn.map { it.name }}")
    }

    // The audio a stream takes in is kept in a buffer of 30 s, about
    // 1.9 MB, and it was made on the thread that collects the captions,
    // the app's main thread, at every start of captions. The voice check
    // is got ready for the stream there too. A stream too short for any
    // pass costs that thread next to nothing now.
    @Test
    fun a_stream_gets_its_audio_buffer_and_voice_check_ready_off_the_thread_that_collects_the_captions() {
        assertTrue(threadMemory.isThreadAllocatedMemorySupported && threadMemory.isThreadAllocatedMemoryEnabled)
        val made = ConcurrentHashMap.newKeySet<Thread>()
        val collector = Executors.newSingleThreadExecutor { Thread(it, "captions-collector").also(made::add) }.asCoroutineDispatcher()
        val readiedOn = ConcurrentHashMap.newKeySet<Thread>()
        val engine = OnDeviceWhisperEngine(
            "fake-model",
            FakeLoader(FakeWhisperPasses { System.currentTimeMillis() }),
            voiceScorerFactory = {
                readiedOn += Thread.currentThread()
                null
            },
        )
        val start = try {
            runBlocking(collector) {
                assertEquals(EngineAvailability.Available, engine.prepare("he") {})
                engine.stream("he", flow { emit(chunk(0f)) }).toList()
                bytesHere { engine.stream("he", flow { emit(chunk(0f)) }).toList() }
            }
        } finally {
            collector.close()
        }
        assertTrue(readiedOn.isNotEmpty(), "the voice check was never got ready")
        assertTrue(readiedOn.none { it in made }, "the voice check was got ready on the captions' thread")
        val buffer = 30L * RATE * Float.SIZE_BYTES
        assertTrue(start < buffer / 8, "starting a stream allocated $start bytes on the captions' thread; the 30 s buffer is $buffer")
    }

    // Every pass copies the line's audio and brings it up to a common
    // level: on a long line megabytes and tens of milliseconds, every
    // 0.6 s or so, on the thread that also draws the screen. What a stream
    // costs that thread whatever the length of the line drops out between
    // a short line and a long one.
    @Test
    fun each_pass_gets_its_audio_ready_off_the_thread_that_collects_the_captions() {
        assertTrue(threadMemory.isThreadAllocatedMemorySupported && threadMemory.isThreadAllocatedMemoryEnabled)
        val collector = Executors.newSingleThreadExecutor { Thread(it, "captions-collector") }.asCoroutineDispatcher()
        val engine = OnDeviceWhisperEngine("fake-model", FakeLoader(FakeWhisperPasses { System.currentTimeMillis() }))
        val line = { seconds: Int -> flow { repeat(seconds * 10) { emit(chunk(LOUD)) } } }
        val finished = ArrayList<List<String>>()
        val (short, long) = try {
            runBlocking(collector) {
                assertEquals(EngineAvailability.Available, engine.prepare("he") {})
                engine.stream("he", line(LONG_LINE_SECONDS)).toList()
                val short = bytesHere { finished += engine.stream("he", line(SHORT_LINE_SECONDS)).toList().filter { it.isFinal }.map { it.text } }
                val long = bytesHere { finished += engine.stream("he", line(LONG_LINE_SECONDS)).toList().filter { it.isFinal }.map { it.text } }
                short to long
            }
        } finally {
            collector.close()
        }
        assertEquals(List(2) { listOf("hello there friend") }, finished)
        val more = (LONG_LINE_SECONDS - SHORT_LINE_SECONDS) * RATE * Float.SIZE_BYTES.toLong()
        assertTrue(
            long - short < more / 4,
            "the captions' thread allocated $long bytes over a line of $LONG_LINE_SECONDS s, against $short over one of " +
                "$SHORT_LINE_SECONDS s: ${long - short} more, for $more bytes more audio",
        )
    }

    // Checking a pass's segments (each one cleaned up, normalised and held
    // against the lists of what Whisper writes on silence) is about half a
    // megabyte for a 40-word line, and it was done three times a pass: the
    // text twice and the segments once. Everything here runs on the test's
    // one thread, so all a pass costs is counted wherever it runs.
    @Test
    fun each_pass_checks_its_segments_once() = runTest {
        assertTrue(threadMemory.isThreadAllocatedMemorySupported && threadMemory.isThreadAllocatedMemoryEnabled)
        val rig = rig()
        val line = segment(FORTY_WORDS, words("line" to 0.9f))
        val word = segment("שלום", words("שלום" to 0.9f))
        val filter = WhisperResultFilter().forSpeech("he")
        val check = { segment: WhisperSegment -> filter.acceptedText(listOf(WhisperSegmentSummary(segment.text, 0f, -0.1f, 1f))) }
        repeat(20) { check(line) + check(word) }
        val once = (bytesHere { repeat(20) { check(line) } } - bytesHere { repeat(20) { check(word) } }) / 20
        suspend fun cost(reply: WhisperSegment): Pair<Long, Int> {
            rig.passes.reply = { listOf(reply) }
            rig.stream(speech(6.0), silence(1.0)).toList()
            val before = rig.passes.calls.size
            var finals: List<String> = emptyList()
            val bytes = bytesHere { finals = rig.stream(speech(6.0), silence(1.0)).toList().filter { it.isFinal }.map { it.text } }
            assertEquals(listOf(reply.text), finals)
            return bytes to rig.passes.calls.size - before
        }
        val (wordBytes, wordPasses) = cost(word)
        val (lineBytes, linePasses) = cost(line)
        assertEquals(wordPasses, linePasses)
        val perPass = (lineBytes - wordBytes) / linePasses
        assertTrue(
            perPass < once * 3 / 2,
            "a pass of a 40-word line allocated $perPass bytes more than a pass of one word, over $linePasses passes; " +
                "checking those 40 words once is $once",
        )
    }

    // Working out what a pass shows (each segment's scores, its words the
    // model was unsure of, the checks above) is the rest of a pass's work
    // after the model, and it ran on the thread that also draws the screen.
    @Test
    fun each_pass_works_out_what_to_show_off_the_thread_that_collects_the_captions() {
        assertTrue(threadMemory.isThreadAllocatedMemorySupported && threadMemory.isThreadAllocatedMemoryEnabled)
        val made = ConcurrentHashMap.newKeySet<Thread>()
        val collector = Executors.newSingleThreadExecutor { Thread(it, "captions-collector").also(made::add) }.asCoroutineDispatcher()
        val readOn = ConcurrentHashMap.newKeySet<Thread>()
        val token = WhisperToken(100, " line", 0.9f)
        val tokens = object : AbstractList<WhisperToken>() {
            override val size = 1

            override fun get(index: Int): WhisperToken {
                readOn += Thread.currentThread()
                return token
            }
        }
        val line = segment(FORTY_WORDS, tokens)
        val word = segment("שלום", words("שלום" to 0.9f))
        val passes = FakeWhisperPasses { System.currentTimeMillis() }
        val engine = OnDeviceWhisperEngine("fake-model", FakeLoader(passes))
        val audio = flow { repeat(60) { emit(chunk(LOUD)) } }
        val finished = ArrayList<List<String>>()
        val (wordBytes, lineBytes) = try {
            runBlocking(collector) {
                assertEquals(EngineAvailability.Available, engine.prepare("he") {})
                suspend fun bytes(reply: WhisperSegment): Long {
                    passes.reply = { listOf(reply) }
                    engine.stream("he", audio).toList()
                    return bytesHere { finished += engine.stream("he", audio).toList().filter { it.isFinal }.map { it.text } }
                }
                bytes(word) to bytes(line)
            }
        } finally {
            collector.close()
        }
        assertEquals(listOf(listOf("שלום"), listOf(FORTY_WORDS)), finished)
        assertTrue(readOn.isNotEmpty(), "the pass's tokens were never read")
        assertTrue(readOn.none { it in made }, "the pass's tokens were read on the captions' thread")
        val filter = WhisperResultFilter().forSpeech("he")
        val summary = listOf(WhisperSegmentSummary(FORTY_WORDS, 0f, -0.1f, 1f))
        repeat(20) { filter.acceptedText(summary) }
        val once = bytesHere { filter.acceptedText(summary) }
        assertTrue(
            lineBytes - wordBytes < once,
            "the captions' thread allocated ${lineBytes - wordBytes} bytes more over a line of 40 words than over one of one " +
                "word; checking those 40 words once is $once",
        )
    }

    private inline fun bytesHere(work: () -> Unit): Long {
        val before = threadMemory.currentThreadAllocatedBytes
        work()
        return threadMemory.currentThreadAllocatedBytes - before
    }

    private companion object {
        const val SHORT_LINE_SECONDS = 2
        const val LONG_LINE_SECONDS = 20
        const val FORTY_WORDS = "אני חושב שבשבוע הבא נלך יחד לשוק הגדול ונקנה ירקות טריים לארוחת ערב משפחתית עם סבתא וסבא " +
            "והדודים שמגיעים מחיפה אחרי הצהריים כי כולם רוצים לראות את התינוקת החדשה שנולדה בשבוע שעבר בבית החולים " +
            "ליד הים ביום שישי אחרי העבודה."
    }
}
