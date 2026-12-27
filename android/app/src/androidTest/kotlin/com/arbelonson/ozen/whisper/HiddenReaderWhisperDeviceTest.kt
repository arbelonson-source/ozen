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
import java.util.Random
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class HiddenReaderWhisperDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val model = File(context.filesDir, "ggml-base-q5_1.bin")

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

    @Test
    fun tenReadingsStayHiddenAcrossPauses() = runBlocking {
        // A 2.2-second pause falls between the voice model's 1.5-second windows.
        repeatedReadings(List(10) { if (it == 0) 0 else 2_200 })
    }

    @Test
    fun tenReadingsStartingInsideMicrophoneBuffersStayHidden() = runBlocking {
        repeatedReadings(listOf(475, 1_375, 2_110, 1_830, 3_200, 1_640, 2_250, 2_810, 1_210, 2_050))
    }

    @Test
    fun repeatedHebrewWithRoomNoiseAndPausesStaysOffScreen() = runBlocking {
        assumeTrue("Put ${model.name} in ${context.filesDir.path}", model.isFile)
        for (file in listOf("00.wav", "01.wav")) {
            val clip = DeviceClips.asset(file)
            val gain = 0.5f / clip.maxOf { kotlin.math.abs(it) }
            for (i in clip.indices) clip[i] *= gain
            if (file == "01.wav") {
                val other = DeviceClips.asset("speakerB_clip1.wav").copyOf(24_000)
                listen(other + other + other + other, clip, hidden = true, language = UILanguage.Hebrew, expectShown = true)
            }
            val noise = Random(ClipAudio.ROOM_SEED)
            val gap = FloatArray(35_200) { (noise.nextFloat() * 2 - 1) * ClipAudio.ROOM_PEAK }
            val readings = List(3) {
                val start = it * (clip.size + gap.size)
                start until start + clip.size
            }
            listen(clip, clip + gap + clip + gap + clip, hidden = true, readings = readings, language = UILanguage.Hebrew)
        }
    }

    private suspend fun repeatedReadings(pausesMillis: List<Int>) {
        assumeTrue("Put ${model.name} in ${context.filesDir.path}", model.isFile)
        val clip = DeviceClips.asset("ask-not.wav")
        val enrollment = clip.copyOfRange(0, 80_000)
        val passage = clip.copyOfRange(80_000, clip.size)
        val gaps = pausesMillis.map { it * 16 }
        val speech = FloatArray(gaps.size * passage.size + gaps.sum())
        val room = Random(ClipAudio.ROOM_SEED)
        var cursor = 0
        val readings = gaps.map { gap ->
            repeat(gap) { speech[cursor++] = (room.nextFloat() * 2f - 1f) * ClipAudio.ROOM_PEAK }
            val start = cursor
            passage.copyInto(speech, cursor)
            cursor += passage.size
            start until cursor
        }
        listen(enrollment, speech, hidden = true, readings = readings)
    }

    private suspend fun listen(
        enrollment: FloatArray,
        speech: FloatArray,
        hidden: Boolean,
        readings: List<IntRange> = listOf(speech.indices),
        language: UILanguage = UILanguage.English,
        expectShown: Boolean = !hidden,
    ) = coroutineScope {
        val keyword = if (language == UILanguage.Hebrew) "של" else "country"
        val scorer = checkNotNull(SileroVoiceScorer.fromAssets(context))
        val whisper = OnDeviceWhisperEngine(
            modelName = model.name,
            loader = ModelFileLoader(model, context.applicationInfo.nativeLibraryDir, download = null),
            voiceScorerFactory = { scorer.reset(); scorer.framed() },
            previewDemand = { PreviewDemand(appInFront = true, alertWordsSet = true) },
        )
        var finals = 0
        val recognized = mutableSetOf<Int>()
        val observed = object : TranscriptionEngine by whisper {
            override fun stream(languageCode: String, audio: Flow<FloatArray>) = whisper.stream(languageCode, audio).onEach {
                if (!it.isFinal) return@onEach
                finals++
                // The Hebrew recognizer can split the same reading into different words.
                val recognizedWords = if (language == UILanguage.Hebrew) it.text.isNotBlank() else it.text.contains(keyword, ignoreCase = true)
                if (recognizedWords) {
                    // A split line cannot stand in for a missed reading.
                    val middle = (checkNotNull(it.speechStartSample) + checkNotNull(it.speechEndSample)) / 2
                    recognized += readings.indexOfFirst { range -> middle in range }
                }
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
            val playbackMillis = speech.size * 1_000L / 16_000
            val completed = withTimeoutOrNull(120_000L + 2 * playbackMillis) {
                pipeline.start(AppSettings.default.apply {
                    engine = TranscriptionEngineKind.WhisperKit
                    spokenLanguage = language
                    phoneModelFile = model.name
                    speakerProfiles = listOf(reader)
                    keywordAlerts = listOf(KeywordAlert(phrase = keyword))
                })
                while (!audio.fedAll || whisper.intakeSamples < speech.size + 32_000 || whisper.hasUndecodedSpeech ||
                    finals < readings.size || finals != whisper.finalsYielded || pipeline.pendingLineIDs().isNotEmpty()
                ) {
                    check(pipeline.phase.isListening)
                    delay(50)
                }
                true
            }
            check(completed == true) {
                "Audio sent=${audio.fedAll}, received=${whisper.intakeSamples}, decoding=${whisper.hasUndecodedSpeech}, " +
                    "finals=$finals/${whisper.finalsYielded}, readings=$recognized, pending=${pipeline.pendingLineIDs().size}"
            }
            assertEquals("Whisper must recognize each reading before filtering", readings.indices.toSet(), recognized)
            assertTrue(pipeline.stats.tokensReceived >= readings.size)
            pipeline.stop()
            assertEquals("Caption in a live update", expectShown, shown)
            assertEquals("Saved line", expectShown, pipeline.committedLineCount > 0)
            assertEquals("Keyword match", expectShown, matched)
        } finally {
            pipeline.close()
            scorer.close()
        }
    }
}
