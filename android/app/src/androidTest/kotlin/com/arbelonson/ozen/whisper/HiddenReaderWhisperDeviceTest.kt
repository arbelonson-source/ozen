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
import java.util.UUID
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

    @Test
    fun aHebrewGuestBeforeAndAfterTheReaderKeepsBothCaptions() = runBlocking {
        hebrewGuestAroundReader(newWords = false)
    }

    @Test
    fun newReaderWordsStayHiddenBetweenHebrewGuests() = runBlocking {
        // Train on the first 4.5 s, then play only the part the voice print has not heard.
        hebrewGuestAroundReader(newWords = true)
    }

    private suspend fun hebrewGuestAroundReader(newWords: Boolean) {
        assumeTrue("Put ${model.name} in ${context.filesDir.path}", model.isFile)
        fun clip(name: String): FloatArray {
            val audio = DeviceClips.asset(name)
            val gain = 0.5f / audio.maxOf { kotlin.math.abs(it) }
            for (i in audio.indices) audio[i] *= gain
            return audio
        }
        val guest = clip("02.wav")
        val recording = clip("01.wav")
        val enrollment = if (newWords) recording.copyOf(72_000) else recording
        val reader = if (newWords) recording.copyOfRange(72_000, recording.size) else recording
        val gaps = if (newWords) listOf(475, 2_075, 1_525) else listOf(475, 1_440, 2_075)
        val turns = listOf(guest, reader, guest)
        val input = FloatArray(turns.sumOf { it.size } + gaps.sum() * 16)
        val room = Random(ClipAudio.ROOM_SEED)
        var cursor = 0
        val readings = turns.mapIndexed { index, samples ->
            // Skip the original nine intervening readings' room noise for the full clip.
            if (index == 1 && !newWords) repeat(18_460 * 16) { room.nextFloat() }
            repeat(gaps[index] * 16) { input[cursor++] = (room.nextFloat() * 2 - 1) * ClipAudio.ROOM_PEAK }
            val start = cursor
            samples.copyInto(input, cursor)
            cursor += samples.size
            start until cursor
        }
        assertEquals(if (newWords) 1_120 else 560, readings[1].first % ClipAudio.CHUNK)
        listen(enrollment, input, hidden = true, readings = readings, language = UILanguage.Hebrew,
            expectShown = true, visibleReadings = setOf(0, 2))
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
        visibleReadings: Set<Int>? = null,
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
        val owners = mutableMapOf<UUID, Int>()
        val ambiguous = mutableListOf<String>()
        val observed = object : TranscriptionEngine by whisper {
            override fun stream(languageCode: String, audio: Flow<FloatArray>) = whisper.stream(languageCode, audio).onEach {
                if (visibleReadings != null) {
                    val start = checkNotNull(it.speechStartSample)
                    val end = checkNotNull(it.speechEndSample)
                    val owner = readings.indices.singleOrNull { i -> start <= readings[i].last && readings[i].first < end }
                    if (owner == null || (start + end) / 2 !in readings[owner] || owners.getOrPut(it.utteranceID) { owner } != owner) {
                        ambiguous.add("$start..$end")
                    }
                }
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
        val shown = mutableSetOf<Int>()
        val matched = mutableSetOf<Int>()
        pipeline.onLineSplit = { head, tail -> owners[tail] = owners[head] ?: -1 }
        pipeline.onCaptionsChanged = { pipeline.segments.forEach { shown += owners[it.id] ?: -1 } }
        pipeline.onKeywordHits = { hits, line -> if (hits.isNotEmpty()) matched += owners[line.id] ?: -1 }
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
            if (visibleReadings != null) {
                assertEquals("Live captions before Stop", visibleReadings, shown)
                assertEquals("Keyword alerts before Stop", visibleReadings, matched)
            }
            pipeline.stop()
            if (visibleReadings != null) {
                assertTrue("Ambiguous speech bounds or changing turn: $ambiguous", ambiguous.isEmpty())
                assertEquals("Caption in a live update by turn", visibleReadings, shown)
                assertTrue("An unsettled line survived Stop", pipeline.segments.all { it.isSettled })
                assertEquals("Committed turns", visibleReadings, pipeline.segments.map { owners[it.id] ?: -1 }.toSet())
                assertEquals("Keyword matches by turn", visibleReadings, matched)
            }
            assertEquals("Caption in a live update", expectShown, shown.isNotEmpty())
            assertEquals("Saved line", expectShown, pipeline.committedLineCount > 0)
            assertEquals("Keyword match", expectShown, matched.isNotEmpty())
        } finally {
            pipeline.close()
            scorer.close()
        }
    }
}
