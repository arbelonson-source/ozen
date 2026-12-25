package com.arbelonson.ozen.core

import java.util.UUID
import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.delay
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runTest

/**
 * A cloud engine that fails hands the phone's model the speech it never
 * finished, as the home computer does (CloudReplayTests on the iPhone).
 */
class CloudReplayTest {
    private class Rig(val captions: CaptionPipeline, val audio: FakeAudioCapturer, val cloud: FakeEngine, val phone: FakeEngine)

    private fun TestScope.rig(): Rig {
        val cloud = FakeEngine(kind = TranscriptionEngineKind.Cloud)
        val phone = FakeEngine(kind = TranscriptionEngineKind.WhisperKit)
        val audio = FakeAudioCapturer()
        val captions = captionPipeline(
            audio = audio,
            engineFactory = { if (it.engine == TranscriptionEngineKind.Cloud) cloud else phone },
            embedder = FakeEmbedder(),
            recovery = AutoRecoveryPolicy.disabled(),
        )
        return Rig(captions, audio, cloud, phone)
    }

    private fun cloudSettings(): AppSettings {
        val settings = AppSettings.default
        settings.engine = TranscriptionEngineKind.Cloud
        return settings
    }

    private suspend fun Rig.said(seconds: Double, level: Float) {
        val received = captions.stats.audioSecondsReceived
        repeat((seconds * 10).toInt()) { audio.push(FloatArray(1_600) { i -> if (i % 2 == 0) level else -level }) }
        assertTrue(eventually { captions.stats.audioSecondsReceived >= received + seconds - 0.01 })
    }

    private suspend fun Rig.fail(kind: EngineUnavailability.Kind) {
        cloud.endStream(throwing = EngineUnavailability(kind, "gone"))
        assertTrue(eventually { captions.isCoveringForCloud && captions.phase == PipelinePhase.Listening })
    }

    private fun TestScope.line(text: String) =
        TranscriptToken(utteranceID = UUID.randomUUID(), text = text, isFinal = true, timestamp = virtualNow())

    @Test
    fun `a cloud that finished line A and fails in the middle of line B - the phone hears B and not A again`() = runTest {
        for (kind in listOf(EngineUnavailability.Kind.NoInternet, EngineUnavailability.Kind.CloudKeyNeeded, EngineUnavailability.Kind.CloudOutOfCredit)) {
            val rig = rig()
            rig.captions.start(cloudSettings())
            assertEquals(PipelinePhase.Listening, rig.captions.phase)
            rig.said(3.0, 0.1f)
            rig.cloud.emit(line("line A is done"))
            assertTrue(eventually { rig.captions.segments.size == 1 })
            rig.said(6.0, 0.2f)
            rig.fail(kind)
            rig.audio.push(FloatArray(1_600) { 0.5f })
            assertTrue(eventually { rig.phone.samplesSeen.any { it == 0.5f } }, "$kind")

            val heard = rig.phone.samplesSeen
            val live = heard.indexOfFirst { it == 0.5f }
            assertEquals(96_000, heard.take(live).count { abs(it) == 0.2f }, "$kind")
            assertTrue(heard.take(live).count { abs(it) == 0.1f } <= 32_000, "$kind")
            rig.phone.emit(line("line B is done"))
            assertTrue(eventually { rig.captions.segments.size == 2 }, "$kind")
            assertEquals(listOf("line A is done", "line B is done"), rig.captions.segments.map { it.text }, "$kind")
        }
    }

    /**
     * The cloud hears [cutOff], fails, and the phone writes [rewritten], a line
     * each. The lines a name was told in, and the pipeline.
     */
    private suspend fun TestScope.afterAFailure(
        cutOff: String, rewritten: List<String>, liveAfter: Double = 0.0, positions: Boolean = false,
    ): Pair<List<String>, CaptionPipeline> {
        val rig = rig()
        rig.phone.reportsSpeechPositions = positions
        val settings = cloudSettings()
        settings.keywordAlerts = listOf(KeywordAlert(phrase = "Dana"))
        val told = mutableListOf<String>()
        rig.captions.onKeywordHits = { hits, line -> hits.forEach { _ -> told.add(line.text) } }
        rig.captions.start(settings)
        rig.said(1.0, 0.2f)
        rig.cloud.emit(line(cutOff).copy(isFinal = false))
        assertTrue(eventually { rig.captions.segments.size == 1 })
        rig.said(1.0, 0.2f)
        rig.fail(EngineUnavailability.Kind.NoInternet)
        rig.audio.push(FloatArray(1_600) { 0.5f })
        assertTrue(eventually { rig.phone.samplesSeen.any { it == 0.5f } })
        val replayed = rig.phone.samplesSeen.indexOfFirst { it == 0.5f }
        rewritten.forEachIndexed { index, words ->
            if (index > 0 && liveAfter > 0) {
                val before = rig.phone.samplesSeen.size
                rig.said(liveAfter, 0.3f)
                assertTrue(eventually { rig.phone.samplesSeen.size >= before + (liveAfter * 16_000).toInt() })
            }
            val heard = rig.captions.stats.tokensReceived
            val token = line(words)
            rig.phone.emit(if (positions) token.copy(speechStartSample = index * replayed, speechEndSample = (index + 1) * replayed) else token)
            assertTrue(eventually { rig.captions.stats.tokensReceived == heard + 1 })
        }
        assertEquals(rewritten, rig.captions.segments.map { it.text })
        return told to rig.captions
    }

    @Test
    fun `a name told before the cloud failed is not told again when the phone rewrites the line`() = runTest {
        val (told, captions) = afterAFailure("tell Dana to", listOf("please tell Dana to come"))
        assertEquals(listOf("tell Dana to"), told)
        val hit = captions.keywordHits.single()
        assertEquals(captions.segments.single().id, hit.segmentID)
        assertEquals(2, hit.match.wordIndex)
        assertEquals(setOf(hit.segmentID), captions.keywordHitSegmentIDs)
        captions.stop()
    }

    @Test
    fun `a name the line did not say before the failure, or says once more, is told`() = runTest {
        for ((cutOff, rewritten, wanted) in listOf(
            Triple("tell her to", listOf("tell Dana to come"), listOf("tell Dana to come")),
            Triple("tell Dana to", listOf("tell Dana to come now Dana"), listOf("tell Dana to", "tell Dana to come now Dana")),
            Triple("tell Dana to", listOf("tell her to come", "Dana come", "Dana"), listOf("tell Dana to", "Dana")),
        )) {
            val (told, captions) = afterAFailure(cutOff, rewritten)
            assertEquals(wanted, told, "$rewritten")
            captions.stop()
        }
    }

    @Test
    fun `a live call after the replay is told, also when the replay never wrote the name`() = runTest {
        for (positions in listOf(false, true)) {
            val (told, captions) = afterAFailure(
                "tell Dana to", listOf("tell her to come", "Dana come here"),
                liveAfter = if (positions) 0.0 else 9.0, positions = positions,
            )
            assertEquals(listOf("tell Dana to", "Dana come here"), told, "$positions")
            captions.stop()
        }
    }

    @Test
    fun `a failure with nothing finished replays at most the replay window`() = runTest {
        val rig = rig()
        rig.captions.start(cloudSettings())
        rig.said(40.0, 0.2f)
        rig.fail(EngineUnavailability.Kind.NoInternet)
        rig.audio.push(FloatArray(1_600) { 0.5f })
        assertTrue(eventually { rig.phone.samplesSeen.size >= 1_600 + 320_000 })
        delay(100)

        assertEquals(320_000 + 1_600, rig.phone.samplesSeen.size)
    }

    @Test
    fun `a line that ended before the replay window is not taken off the start of a new one`() = runTest {
        val rig = rig()
        rig.captions.start(cloudSettings())
        rig.said(0.1, 0f)
        rig.cloud.emit(line("hello there"))
        assertTrue(eventually { rig.captions.segments.size == 1 })
        rig.said(40.0, 0.2f)
        rig.fail(EngineUnavailability.Kind.NoInternet)
        assertTrue(eventually { rig.phone.samplesSeen.size >= 320_000 })
        rig.phone.emit(line("hello there now"))
        assertTrue(eventually { rig.captions.segments.size == 2 })
        assertEquals("hello there now", rig.captions.segments.last().text)
    }
}
