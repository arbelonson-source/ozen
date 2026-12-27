package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class VoiceEvidenceTest {
    private val chunk = VoiceEvidence.CHUNK_SAMPLES

    private class Recorder(answers: List<Float?>) {
        val inputs = ArrayList<FloatArray>()
        private val answers = ArrayDeque(answers)

        fun score(input: FloatArray): Float? {
            inputs.add(input)
            return if (answers.isEmpty()) 0f else answers.removeFirst()
        }
    }

    private fun evidence(recorder: Recorder) = VoiceEvidence(recorder::score)

    private fun quiet(count: Int) = FloatArray(count) { 0.01f }

    @Test
    fun `the last unscored samples are scored only when asked, and silence there stays no voice`() {
        var calls = 0
        val evidence = VoiceEvidence { if (calls++ == 0) 0f else 0.9f }
        evidence.append(FloatArray(chunk) { 0.2f })
        evidence.append(FloatArray(100) { 0.2f })
        assertEquals(false, evidence.hasVoice(chunk + 100))
        assertEquals(true, evidence.hasVoice(chunk + 100, countUnscoredSound = true))
        assertEquals(true, evidence.hasVoice(chunk + 100, countUnscoredSound = true))
        assertEquals(2, calls)
        assertEquals(false, evidence.hasVoice(chunk, countUnscoredSound = true))
    }

    @Test
    fun `noise only - no voice`() {
        val evidence = evidence(Recorder(listOf(0.1f, 0.2f, 0.3f)))
        evidence.append(quiet(chunk * 3))
        assertEquals(false, evidence.hasVoice(chunk * 3))
    }

    @Test
    fun `one voiced chunk is enough, even at the edge of the line`() {
        val evidence = evidence(Recorder(listOf(0.1f, 0.1f, 0.9f)))
        evidence.append(quiet(chunk * 3))
        assertEquals(true, evidence.hasVoice(chunk * 3))
        assertEquals(true, evidence.hasVoice(chunk * 2 + 1))
        assertEquals(false, evidence.hasVoice(chunk * 2))
    }

    @Test
    fun `nothing scored yet, or a failed scorer, never removes a line`() {
        val fresh = evidence(Recorder(listOf(0.1f)))
        fresh.append(quiet(chunk - 1))
        assertNull(fresh.hasVoice(chunk - 1))

        val broken = evidence(Recorder(listOf(0.1f, null)))
        broken.append(quiet(chunk * 3))
        assertNull(broken.hasVoice(chunk * 3))
    }

    @Test
    fun `one failed score leaves only its own chunk unknown - the gate works again after it`() {
        val evidence = evidence(Recorder(listOf(null, 0.1f, 0.1f)))
        evidence.append(quiet(chunk * 3))
        assertNull(evidence.hasVoice(chunk * 3))
        evidence.drop(chunk)
        assertEquals(false, evidence.hasVoice(chunk * 2))
    }

    @Test
    fun `counts the voiced chunks in a stretch, following the caller's drops`() {
        val evidence = evidence(Recorder(listOf(0.1f, 0.9f, 0.8f, 0.1f)))
        evidence.append(quiet(chunk * 4))
        assertEquals(2, evidence.voicedChunks(chunk * 4))
        assertEquals(1, evidence.voicedChunks(chunk * 2))
        assertEquals(0, evidence.voicedChunks(chunk))
        evidence.drop(chunk * 2)
        assertEquals(1, evidence.voicedChunks(chunk * 2))
    }

    @Test
    fun `a chunk the scorer couldn't read, or none scored yet, leaves the count unknown`() {
        val broken = evidence(Recorder(listOf(0.9f, null)))
        broken.append(quiet(chunk * 2))
        assertNull(broken.voicedChunks(chunk * 2))

        val fresh = evidence(Recorder(emptyList()))
        fresh.append(quiet(chunk - 1))
        assertNull(fresh.voicedChunks(chunk - 1))
    }

    @Test
    fun `follows the caller dropping the start of its buffer`() {
        val evidence = evidence(Recorder(listOf(0.9f, 0.1f, 0.1f)))
        evidence.append(quiet(chunk * 3))
        assertEquals(true, evidence.hasVoice(chunk))
        evidence.drop(chunk)
        assertEquals(false, evidence.hasVoice(chunk * 2))
    }

    @Test
    fun `a short line just after a drop is judged on its own audio, not on the pause dropped with the line before`() {
        val evidence = VoiceEvidence { input ->
            (VoiceEvidence.CONTEXT_SAMPLES until input.size).count { input[it] > 0.5f }.toFloat() / VoiceEvidence.CHUNK_SAMPLES
        }
        fun loud(count: Int) = FloatArray(count) { 1f }
        fun silent(count: Int) = FloatArray(count)
        evidence.append(loud(chunk * 2) + silent(1808))
        evidence.drop(chunk * 2 + 1808)
        evidence.append(silent(1000) + loud(2200) + silent(4992))
        assertEquals(true, evidence.hasVoice(chunk * 2))
    }

    @Test
    fun `after a drop inside a chunk, the scorer sees only audio from the drop on, with the samples just before it as context`() {
        val recorder = Recorder(emptyList())
        val evidence = evidence(recorder)
        val samples = FloatArray(chunk * 3) { it.toFloat() }
        val cut = chunk + 600
        evidence.append(samples.copyOfRange(0, chunk + 1000))
        evidence.drop(cut)
        evidence.append(samples.copyOfRange(chunk + 1000, samples.size))
        assertEquals(2, recorder.inputs.size)
        val input = recorder.inputs[1]
        assertContentEquals(samples.copyOfRange(cut, cut + chunk), input.copyOfRange(input.size - chunk, input.size))
        assertContentEquals(samples.copyOfRange(cut - VoiceEvidence.CONTEXT_SAMPLES, cut), input.copyOfRange(0, VoiceEvidence.CONTEXT_SAMPLES))
    }

    @Test
    fun `the scorer sees each chunk after the end of the one before, in arrival pieces of any size`() {
        val recorder = Recorder(emptyList())
        val evidence = evidence(recorder)
        val samples = FloatArray(chunk * 2) { it.toFloat() }
        evidence.append(samples.copyOfRange(0, 1000))
        evidence.append(samples.copyOfRange(1000, samples.size))
        assertEquals(2, recorder.inputs.size)
        assertEquals(VoiceEvidence.CONTEXT_SAMPLES + chunk, recorder.inputs[0].size)
        assertTrue(recorder.inputs[0].take(VoiceEvidence.CONTEXT_SAMPLES).all { it == 0f })
        assertContentEquals(
            samples.copyOfRange(chunk - VoiceEvidence.CONTEXT_SAMPLES, chunk),
            recorder.inputs[1].copyOfRange(0, VoiceEvidence.CONTEXT_SAMPLES),
        )
        assertContentEquals(
            samples.copyOfRange(chunk, samples.size),
            recorder.inputs[1].copyOfRange(recorder.inputs[1].size - chunk, recorder.inputs[1].size),
        )
    }

    @Test
    fun `a stretch too quiet to hold speech is not scored and counts as no voice`() {
        val recorder = Recorder(emptyList())
        val evidence = evidence(recorder)
        evidence.append(FloatArray(chunk * 3))
        assertEquals(0, recorder.inputs.size)
        assertEquals(false, evidence.hasVoice(chunk * 3))
        assertEquals(0, evidence.voicedChunks(chunk * 3))
    }

    @Test
    fun `a quiet stretch does not stop the next sound from being scored with its own lead-in`() {
        val recorder = Recorder(listOf(0.9f))
        val evidence = evidence(recorder)
        evidence.append(FloatArray(chunk))
        evidence.append(quiet(chunk))
        assertEquals(1, recorder.inputs.size)
        assertEquals(true, evidence.hasVoice(chunk * 2))
        assertEquals(VoiceEvidence.CONTEXT_SAMPLES + chunk, recorder.inputs[0].size)
        assertEquals(0f, recorder.inputs[0][VoiceEvidence.CONTEXT_SAMPLES - 1])
    }

    private fun heardAround(silentChunks: IntArray): Int? {
        var heard = 0
        val scorer = FramedVoiceScorer(forget = { heard = 0 }) { floatArrayOf(if (heard++ == 0) 0.9f else 0.1f) }
        val evidence = VoiceEvidence(scorer)
        var length = 0
        evidence.append(quiet(chunk * 2))
        length += chunk * 2
        for (count in silentChunks) {
            evidence.append(FloatArray(chunk * count))
            evidence.append(quiet(chunk))
            length += chunk * (count + 1)
        }
        return evidence.voicedChunks(length)
    }

    @Test
    fun `after a long silence the voice model starts afresh`() {
        assertEquals(2, heardAround(intArrayOf(3)))
        assertEquals(2, heardAround(intArrayOf(40)))
        assertEquals(3, heardAround(intArrayOf(3, 3)))
    }

    @Test
    fun `a short silence inside a sentence keeps the voice model's memory, and short ones do not add up`() {
        assertEquals(1, heardAround(intArrayOf(1)))
        assertEquals(1, heardAround(intArrayOf(2)))
        assertEquals(1, heardAround(intArrayOf(2, 2)))
    }

    @Test
    fun `a short quiet burst in an otherwise silent window is still scored`() {
        val recorder = Recorder(listOf(0.9f))
        val evidence = evidence(recorder)
        val window = FloatArray(chunk)
        for (index in 700 until 1388) window[index] = 0.0012f
        evidence.append(window)
        assertEquals(1, recorder.inputs.size)
        assertEquals(true, evidence.hasVoice(chunk))
    }
}
