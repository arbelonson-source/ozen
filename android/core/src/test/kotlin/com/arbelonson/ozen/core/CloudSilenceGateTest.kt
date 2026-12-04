package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class CloudSilenceGateTest {
    private val chunk = 800

    private fun feed(pieces: CloudAudioFrames, seconds: Double, level: Float, from: Int = 0): List<FloatArray> {
        val count = (seconds * CloudSpeechEngine.SAMPLE_RATE / chunk).toInt()
        val sent = ArrayList<FloatArray>()
        for (index in 0 until count) {
            sent += pieces.add(FloatArray(chunk) { if (level == 0f) 0f else level * (if ((from + index * chunk + it) % 2 == 0) 1f else -1f) })
        }
        return sent
    }

    private fun samples(sent: List<FloatArray>) = sent.sumOf { it.size }

    @Test
    fun `a minute of silence sends almost nothing`() {
        val pieces = CloudAudioFrames()
        val sent = feed(pieces, 60.0, 0.0002f)
        assertTrue(samples(sent) < 0.03 * 60 * CloudSpeechEngine.SAMPLE_RATE, "sent ${samples(sent)} samples")
        assertTrue(sent.isNotEmpty())
    }

    @Test
    fun `speech after a long silence arrives whole with a short lead-in`() {
        val pieces = CloudAudioFrames()
        feed(pieces, 12.0, 0.0f)
        val sent = feed(pieces, 1.0, 0.2f)
        val loud = sent.flatMap { it.toList() }.filter { it != 0f }
        assertEquals(CloudSpeechEngine.SAMPLE_RATE, loud.size)
        val leadIn = samples(sent) - loud.size
        assertTrue(leadIn >= CloudSpeechEngine.SAMPLE_RATE * 3 / 10, "lead-in $leadIn")
        assertTrue(leadIn <= CloudSpeechEngine.SAMPLE_RATE * 2, "lead-in $leadIn")
    }

    @Test
    fun `the audio after the speech keeps going long enough for the service to end the sentence`() {
        val pieces = CloudAudioFrames()
        feed(pieces, 1.0, 0.2f)
        val after = feed(pieces, 10.0, 0.0f)
        assertTrue(samples(after) >= 2 * CloudSpeechEngine.SAMPLE_RATE)
        assertTrue(samples(after) < 2.5 * CloudSpeechEngine.SAMPLE_RATE)
    }

    @Test
    fun `a pause between two sentences does not clip the second one`() {
        val pieces = CloudAudioFrames()
        feed(pieces, 1.0, 0.2f)
        feed(pieces, 8.0, 0.0f)
        val second = feed(pieces, 1.0, 0.2f)
        assertEquals(CloudSpeechEngine.SAMPLE_RATE, second.flatMap { it.toList() }.count { it != 0f })
    }

    @Test
    fun `quiet speech at the level the phone's own detection still hears opens the gate whole`() {
        val pieces = CloudAudioFrames()
        feed(pieces, 12.0, 0.0f)
        val sent = feed(pieces, 1.0, 0.0012f)
        assertEquals(CloudSpeechEngine.SAMPLE_RATE, sent.flatMap { it.toList() }.count { it != 0f })
        assertTrue(0.0012f >= EnergyVoiceDetector().absoluteThreshold)
    }

    @Test
    fun `speech a little under the phone's own detection line still opens the gate`() {
        val pieces = CloudAudioFrames()
        feed(pieces, 12.0, 0.0f)
        val sent = feed(pieces, 1.0, 0.0007f)
        assertEquals(CloudSpeechEngine.SAMPLE_RATE, sent.flatMap { it.toList() }.count { it != 0f })
    }

    @Test
    fun `a word inside a second of mostly silence opens the gate`() {
        val pieces = CloudAudioFrames()
        feed(pieces, 12.0, 0.0f)
        val chunk = FloatArray(CloudSpeechEngine.SAMPLE_RATE)
        for (index in 6_000 until 8_400) chunk[index] = if (index % 2 == 0) 0.0012f else -0.0012f
        val sent = pieces.add(chunk)
        assertEquals(2_400, sent.flatMap { it.toList() }.count { it != 0f })
    }

    @Test
    fun `speech that starts in the last few milliseconds still goes with its lead-in`() {
        val pieces = CloudAudioFrames()
        feed(pieces, 12.0, 0.0f)
        assertTrue(pieces.add(FloatArray(400) { if (it % 2 == 0) 0.2f else -0.2f }).isEmpty())
        val last = pieces.finish()!!
        assertTrue(last.size >= 800 + CloudSpeechEngine.SAMPLE_RATE * 3 / 10, "size ${last.size}")
        assertTrue(last.size <= CloudAudioFrames.LONGEST)
        assertEquals(400, last.count { it != 0f })
        assertEquals(0.2f, last[last.size - 800])
    }

    @Test
    fun `the keepalive and the lead-in keep the order the audio came in`() {
        val pieces = CloudAudioFrames()
        val sent = ArrayList<FloatArray>()
        for (index in 0..100) sent += pieces.add(FloatArray(chunk) { 0.0001f + index * 0.000003f })
        sent += pieces.add(FloatArray(chunk) { if (it % 2 == 0) 0.2f else -0.2f })
        val order = sent.map { Math.abs(it[0]) }
        assertEquals(order.sorted(), order)
        assertEquals(0.2f, order.last())
    }

    @Test
    fun `a quiet end of the conversation drops the silent rest`() {
        val pieces = CloudAudioFrames()
        feed(pieces, 12.0, 0.0f)
        pieces.add(FloatArray(300))
        assertContentEquals(null, pieces.finish())
    }
}
