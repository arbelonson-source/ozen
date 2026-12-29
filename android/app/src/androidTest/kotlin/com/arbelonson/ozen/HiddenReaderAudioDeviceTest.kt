package com.arbelonson.ozen

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.CaptionPipeline
import com.arbelonson.ozen.core.EngineAvailability
import com.arbelonson.ozen.core.EnginePreparationProgress
import com.arbelonson.ozen.core.KeywordAlert
import com.arbelonson.ozen.core.SpeakerProfile
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.TranscriptToken
import com.arbelonson.ozen.core.TranscriptionEngine
import com.arbelonson.ozen.core.TranscriptionEngineKind
import java.util.UUID
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class HiddenReaderAudioDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val phrase = "Avi is coming tomorrow"
    private val now = 1_000.0

    private inner class SameWords(private val totalSamples: Int) : TranscriptionEngine {
        override val kind = TranscriptionEngineKind.WhisperKit
        override val reportsSpeechPositions = true

        override suspend fun prepare(languageCode: String, progress: (EnginePreparationProgress) -> Unit) = EngineAvailability.Available

        override fun stream(languageCode: String, audio: Flow<FloatArray>) = flow {
            val id = UUID.randomUUID()
            var end = 0
            audio.collect { samples ->
                end += samples.size
                if (end == ClipAudio.CHUNK || end == totalSamples) {
                    val final = end == totalSamples
                    emit(TranscriptToken(id, if (final) phrase else "Avi is", final, now, speechStartSample = 0, speechEndSample = end))
                }
            }
        }
    }

    @Test
    fun aHiddenReaderNeverFlashesOrAlertsButAGuestSayingTheSameWordsDoes() = runBlocking {
        val reader = DeviceClips.asset("speakerA_clip1.wav").copyOfRange(0, 24_000) +
            DeviceClips.asset("speakerA_clip2.wav").copyOfRange(0, 24_000)
        val guest = DeviceClips.asset("speakerB_clip1.wav").copyOfRange(0, 24_000)
        listen(reader, reader, hidden = true)
        listen(reader, guest + guest, hidden = false)
    }

    private suspend fun listen(reader: FloatArray, speech: FloatArray, hidden: Boolean) = coroutineScope {
        val audio = ClipAudio(speech, after = FloatArray(ClipAudio.CHUNK))
        val pipeline = CaptionPipeline(this, audio, { SameWords(speech.size) }, CamPlusPlusEmbedder(context), now = { now })
        val shown = mutableListOf<TranscriptSegment>()
        val alerts = mutableListOf<TranscriptSegment>()
        pipeline.onCaptionsChanged = { shown.addAll(pipeline.segments) }
        pipeline.onKeywordHits = { _, line -> alerts.add(line) }
        try {
            val print = checkNotNull(pipeline.embeddingInBackground(reader + reader, keepModel = true))
            val dana = SpeakerProfile(name = "Dana", embedding = print, hidden = true)
            pipeline.enroll(dana)
            val before = pipeline.speakerClusters.single().sampleCount
            pipeline.start(AppSettings.default.apply {
                languageCode = "en"
                speakerProfiles = listOf(dana)
                keywordAlerts = listOf(KeywordAlert(phrase = "Avi"))
            })
            withTimeout(30_000) {
                // Trimming quiet at the start can move the last voice check
                // into the first buffer after playback. Wait for its result.
                while (pipeline.stats.tokensReceived < 2 || pipeline.stats.audioChunksReceived * ClipAudio.CHUNK <= speech.size ||
                    pipeline.pendingLineIDs().isNotEmpty()
                ) delay(10)
            }
            if (hidden) assertEquals(before + 2, pipeline.speakerClusters.single().sampleCount)
            pipeline.commitStaleSegments(now + 10)
            assertEquals(if (hidden) 0 else 1, pipeline.committedLineCount)
        } finally {
            pipeline.close()
        }
        if (hidden) {
            assertTrue("Reader appeared in a caption callback: $shown", shown.isEmpty())
            assertTrue("Reader triggered an alert: $alerts", alerts.isEmpty())
        } else {
            assertTrue("No guest caption: $shown", shown.any { it.isCommitted && it.text == phrase })
            assertEquals(phrase, alerts.single().text)
        }
    }
}
