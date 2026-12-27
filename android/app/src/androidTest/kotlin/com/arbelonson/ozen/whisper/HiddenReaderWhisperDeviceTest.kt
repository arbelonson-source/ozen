package com.arbelonson.ozen.whisper

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.CamPlusPlusEmbedder
import com.arbelonson.ozen.ClipAudio
import com.arbelonson.ozen.DeviceClips
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.CaptionPipeline
import com.arbelonson.ozen.core.KeywordAlert
import com.arbelonson.ozen.core.OnDeviceWhisperEngine
import com.arbelonson.ozen.core.PreviewDemand
import com.arbelonson.ozen.core.SpeakerProfile
import com.arbelonson.ozen.core.TranscriptionEngine
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import java.io.File
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class HiddenReaderWhisperDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val model = File(context.filesDir, "ggml-base-q5_1.bin")
    private val keyword = "country"

    @Test
    fun aNewPassageFromTheReaderStaysOffScreenFromTheFirstWord() = runBlocking {
        assumeTrue("Put ${model.name} in ${context.filesDir.path}", model.isFile)
        val clip = DeviceClips.asset("ask-not.wav")
        // Separate the first five seconds of enrollment from what the recognizer hears.
        val enrollment = clip.copyOfRange(0, 80_000)
        val speech = clip.copyOfRange(80_000, clip.size)
        listen(enrollment, speech, hidden = false)
        listen(enrollment, speech, hidden = true)
    }

    private suspend fun listen(enrollment: FloatArray, speech: FloatArray, hidden: Boolean) = coroutineScope {
        val scorer = checkNotNull(SileroVoiceScorer.fromAssets(context))
        val whisper = OnDeviceWhisperEngine(
            modelName = model.name,
            loader = ModelFileLoader(model, context.applicationInfo.nativeLibraryDir, download = null),
            voiceScorerFactory = { scorer.reset(); scorer.framed() },
            previewDemand = { PreviewDemand(appInFront = true, alertWordsSet = true) },
        )
        var recognized = false
        val observed = object : TranscriptionEngine by whisper {
            override fun stream(languageCode: String, audio: Flow<FloatArray>) = whisper.stream(languageCode, audio).onEach {
                if (it.isFinal && it.text.contains(keyword, ignoreCase = true)) recognized = true
            }
        }
        val audio = ClipAudio(speech)
        val pipeline = CaptionPipeline(this, audio, { observed }, CamPlusPlusEmbedder(context))
        var shown = false
        var matched = false
        pipeline.onCaptionsChanged = { if (pipeline.segments.isNotEmpty()) shown = true }
        pipeline.onKeywordHits = { hits, _ -> if (hits.isNotEmpty()) matched = true }
        try {
            val print = checkNotNull(pipeline.embeddingInBackground(enrollment, keepModel = true))
            val reader = SpeakerProfile(name = "Reader", embedding = print, hidden = hidden)
            pipeline.enroll(reader)
            withTimeout(120_000) {
                pipeline.start(AppSettings.default.apply {
                    engine = TranscriptionEngineKind.WhisperKit
                    spokenLanguage = UILanguage.English
                    phoneModelFile = model.name
                    speakerProfiles = listOf(reader)
                    keywordAlerts = listOf(KeywordAlert(phrase = keyword))
                })
                while (!audio.fedAll || whisper.intakeSamples < speech.size + 32_000 || whisper.hasUndecodedSpeech ||
                    !recognized || pipeline.pendingLineIDs().isNotEmpty()
                ) {
                    check(pipeline.phase.isListening)
                    delay(50)
                }
            }
            assertTrue("Whisper must recognize the keyword before filtering", recognized)
            assertTrue(pipeline.stats.tokensReceived > 0)
            pipeline.stop()
            assertEquals("Caption in a live update", !hidden, shown)
            assertEquals("Saved line", !hidden, pipeline.committedLineCount > 0)
            assertEquals("Keyword match", !hidden, matched)
        } finally {
            pipeline.close()
            scorer.close()
        }
    }
}
