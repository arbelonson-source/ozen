package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest

@OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
class HiddenVoiceSilenceTest {
    @Test
    fun `a guest followed by a mostly quiet window still counts as one voice sample`() = runTest {
        val audio = FakeAudioCapturer()
        val engine = FakeEngine()
        val windows = mutableListOf<FloatArray>()
        val guest = object : SpeakerEmbedding {
            override val embeddingLength = 512
            override fun embed(samples: FloatArray, sampleRate: Double): FloatArray {
                windows.add(samples.copyOf())
                return FloatArray(512).apply { this[1] = 1f }
            }
        }
        val pipeline = captionPipeline(audio, { engine }, guest, audioWatchdog = AudioStallWatchdog.disabled)
        val reader = SpeakerProfile(name = "Dana", embedding = FloatArray(512).apply { this[0] = 1f }, hidden = true)
        pipeline.start(AppSettings.default.apply { speakerProfiles = listOf(reader) })
        testScheduler.runCurrent()
        val text = "I can help"
        engine.emit(TranscriptToken(UUID.randomUUID(), text, true, virtualNow(),
            speechStartSample = 0, speechEndSample = 11_200))
        testScheduler.runCurrent()
        repeat(7) { audio.push(FloatArray(1_600) { 0.25f }) }
        repeat(8) { audio.push(FloatArray(1_600) { 0.0004f }) }
        testScheduler.runCurrent()
        pipeline.stop()
        assertContentEquals(FloatArray(24_000) { 0.25f }, windows.single())
        assertEquals(text, pipeline.segments.single().text)
    }

    @Test
    fun `a short reply after a long pause keeps its words at stop`() = runTest {
        val audio = FakeAudioCapturer()
        val engine = FakeEngine()
        val pipeline = captionPipeline(audio, { engine }, audioWatchdog = AudioStallWatchdog.disabled)
        val reader = SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        pipeline.start(AppSettings.default.apply { speakerProfiles = listOf(reader) })
        testScheduler.runCurrent()
        audio.push(FloatArray(16_000))
        audio.push(FloatArray(6_400) { 0.5f })
        testScheduler.runCurrent()
        val words = "I can help"
        engine.emit(TranscriptToken(UUID.randomUUID(), words, false, virtualNow()))
        testScheduler.runCurrent()
        assertTrue(pipeline.segments.isEmpty())
        pipeline.stop()
        assertEquals(CaptionStabilizer.markingCutOff(words), pipeline.segments.single().text)
    }

    @Test
    fun `a small rise or a changing voice before a loud word cannot be trimmed as room noise`() {
        val detector = EnergyVoiceDetector()
        repeat(6) { detector.isSpeech(FloatArray(1_600) { 0.0035f }) }
        detector.isSpeech(FloatArray(1_600) { 0.016f })
        assertEquals(null, detector.roomBeforeRise(9_600))
        detector.isSpeech(FloatArray(1_600) { 0.25f })
        assertEquals(null, detector.roomBeforeRise(11_200))
    }

    @Test
    fun `quiet between readings keeps the same voice windows and only the guest appears`() = runTest {
        val audio = FakeAudioCapturer()
        val engine = FakeEngine()
        val windows = mutableListOf<FloatArray>()
        // FakeEmbedder hears a different voice if a window starts with silence.
        val voices = FakeEmbedder()
        val embedder = object : SpeakerEmbedding by voices {
            // Do not count a model-size probe on silence as live speech.
            override val embeddingLength = 3
            override fun embed(samples: FloatArray, sampleRate: Double): FloatArray? {
                windows.add(samples.copyOf())
                return voices.embed(samples, sampleRate)
            }
        }
        val pipeline = captionPipeline(audio, { engine }, embedder, audioWatchdog = AudioStallWatchdog.disabled)
        val reader = SpeakerProfile(name = "Dana", embedding = floatArrayOf(1f, 0f, 0f), hidden = true)
        val shown = mutableListOf<String>()
        pipeline.onCaptionsChanged = { shown.addAll(pipeline.segments.map { it.text }) }
        pipeline.enroll(reader)
        pipeline.start(AppSettings.default.apply { speakerProfiles = listOf(reader) })
        testScheduler.runCurrent()

        var sent = 0
        fun feed(chunk: FloatArray) {
            audio.push(chunk)
            sent += chunk.size
            testScheduler.advanceTimeBy(chunk.size / 16L)
            testScheduler.runCurrent()
        }

        fun turn(text: String, level: Float, quiet: Int = 0) {
            val id = UUID.randomUUID()
            val start = sent + quiet
            fun words(value: String, final: Boolean) {
                engine.emit(
                    TranscriptToken(id, value, final, virtualNow(), speechStartSample = start, speechEndSample = sent),
                )
                testScheduler.runCurrent()
            }
            val signal = FloatArray(quiet) { 0.0005f } + FloatArray(24_000) { level } + FloatArray(24_000) { level * 1.5f }
            for (at in signal.indices step 1_600) {
                feed(signal.copyOfRange(at, minOf(signal.size, at + 1_600)))
                if (sent - start in 16_000 until 17_600) words(text.substringBefore(' '), false)
            }
            words(text, true)
        }

        repeat(6) { feed(FloatArray(1_600) { 0.0035f }) }
        turn("Meet at noon", 0.5f)
        repeat(22) { feed(FloatArray(1_600)) }
        // Speech begins 50 ms into the next capture buffer.
        turn("Meet at noon", 0.5f, quiet = 800)
        assertTrue(shown.isEmpty(), "Reader appeared during a callback: $shown")
        assertEquals(4, windows.size)
        assertContentEquals(windows[0], windows[2])
        assertContentEquals(windows[1], windows[3])

        val guest = "I will be there"
        turn(guest, -0.5f)
        testScheduler.advanceTimeBy(5_000)
        testScheduler.runCurrent()
        assertEquals(6, pipeline.stats.tokensReceived)
        assertTrue(shown.all { guest.startsWith(it) }, "Unexpected caption: $shown")
        assertEquals(guest, pipeline.segments.single().text)
        assertEquals(1, pipeline.committedLineCount)

        // Only replies too short for a full window use the early check.
        repeat(9) { feed(FloatArray(1_600) { 0.5f }) }
        repeat(3) { feed(FloatArray(1_600) { 0.0005f }) }
        assertEquals(6, windows.size)
        repeat(3) { feed(FloatArray(1_600) { 0.0005f }) }
        assertEquals(7, windows.size)
        assertEquals(24_000, windows.last().size)
        repeat(4) { feed(FloatArray(1_600) { 0.5f }) }
        repeat(3) { feed(FloatArray(1_600) { 0.0005f }) }
        assertEquals(8, windows.size)
        assertEquals(11_200, windows.last().size)
    }
}
