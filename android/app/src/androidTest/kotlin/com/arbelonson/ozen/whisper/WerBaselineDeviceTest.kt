package com.arbelonson.ozen.whisper

import android.os.Bundle
import android.os.SystemClock
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.DeviceClips
import com.arbelonson.ozen.core.EngineAvailability
import com.arbelonson.ozen.core.OnDeviceWhisperEngine
import com.arbelonson.ozen.core.WhisperResultFilter
import java.io.File
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class WerBaselineDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val assets = InstrumentationRegistry.getInstrumentation().context.assets
    private val results = File(context.filesDir, "wer-hypotheses.jsonl")

    @Test
    fun base() = transcribeEveryClip("ggml-base-q5_1.bin")

    @Test
    fun small() = transcribeEveryClip("ggml-small-q5_1.bin")

    @Test
    fun ozen() = transcribeEveryClip("ggml-ozen-a3-q5_0.bin")

    @Test
    fun ozenPause05() = transcribeEveryClip("ggml-ozen-a3-q5_0.bin", 0.5)

    @Test
    fun ozenPause10() = transcribeEveryClip("ggml-ozen-a3-q5_0.bin", 1.0)

    @Test
    fun ozenPause13() = transcribeEveryClip("ggml-ozen-a3-q5_0.bin", 1.3, tag = "pause1.3")

    @Test
    fun ozenPad05() = transcribeEveryClip("ggml-ozen-a3-q5_0.bin", trailingPadSeconds = 0.5, tag = "pad0.5")

    @Test
    fun ozenPad07() = transcribeEveryClip("ggml-ozen-a3-q5_0.bin", trailingPadSeconds = 0.7, tag = "pad0.7")

    @Test
    fun ozenFinishedLineFullWindow() = transcribeEveryClip("ggml-ozen-a3-q5_0.bin", finishedLineFullWindow = true, tag = "finished-full")

    @Test
    fun ozenMinimumWindow15() = transcribeEveryClip("ggml-ozen-a3-q5_0.bin", minimumWindowSeconds = 15.0, tag = "min15")

    @Test
    fun ozenFinishedLineMinimum15() = transcribeEveryClip("ggml-ozen-a3-q5_0.bin", finishedLineMinimumWindowSeconds = 15.0, tag = "finished-min15")

    @Test
    fun ozenWithoutFinishedLineMinimum() = transcribeEveryClip("ggml-ozen-a3-q5_0.bin", finishedLineMinimumWindowSeconds = 0.0, tag = "no-min")

    @Test
    fun turbo() = transcribePushedClips("ggml-large-v3-turbo-q5_0.bin")

    @Test
    fun turboFinishedLineMinimum15() = transcribePushedClips("ggml-large-v3-turbo-q5_0.bin", finishedLineMinimumWindowSeconds = 15.0, tag = "finished-min15")

    @Test
    fun smallFinishedLineMinimum15() = transcribePushedClips("ggml-small-q5_1.bin", finishedLineMinimumWindowSeconds = 15.0, tag = "finished-min15")

    @Test
    fun baseFinishedLineMinimum15() = transcribePushedClips("ggml-base-q5_1.bin", finishedLineMinimumWindowSeconds = 15.0, tag = "finished-min15")

    @Test
    fun turboWithoutFinishedLineMinimum() = transcribePushedClips("ggml-large-v3-turbo-q5_0.bin", finishedLineMinimumWindowSeconds = 0.0, tag = "no-min")

    @Test
    fun smallWithoutFinishedLineMinimum() = transcribePushedClips("ggml-small-q5_1.bin", finishedLineMinimumWindowSeconds = 0.0, tag = "no-min")

    @Test
    fun baseWithoutFinishedLineMinimum() = transcribePushedClips("ggml-base-q5_1.bin", finishedLineMinimumWindowSeconds = 0.0, tag = "no-min")

    @Test
    fun ivritFinishedLineMinimum15() = transcribePushedClips("ggml-ivrit-large-v3-turbo.bin", finishedLineMinimumWindowSeconds = 15.0, tag = "finished-min15")

    @Test
    fun ivritWithoutFinishedLineMinimum() = transcribePushedClips("ggml-ivrit-large-v3-turbo.bin", finishedLineMinimumWindowSeconds = 0.0, tag = "no-min")

    @Test
    fun ozenWithoutCutoffs() = transcribeEveryClip("ggml-ozen-a3-q5_0.bin", filter = WhisperResultFilter(noSpeechThreshold = 2f, logprobThreshold = -1000f, compressionRatioThreshold = 1000f), tag = "nocutoffs")

    @Test
    fun ozenWithoutCutoffsOrVoiceCheck() = transcribeEveryClip("ggml-ozen-a3-q5_0.bin", filter = WhisperResultFilter(noSpeechThreshold = 2f, logprobThreshold = -1000f, compressionRatioThreshold = 1000f), voiceCheck = false, tag = "nocutoffs-novoice")

    private val pushedClips = File(context.filesDir, "wer-clips").takeIf { File(it, "refs.jsonl").isFile }

    private fun transcribePushedClips(fileName: String, finishedLineMinimumWindowSeconds: Double? = null, tag: String = "app") {
        assumeTrue("push the clips with OZEN_WER_CLIPS", pushedClips != null)
        transcribeEveryClip(fileName, tag = tag, finishedLineMinimumWindowSeconds = finishedLineMinimumWindowSeconds)
    }

    private fun transcribeEveryClip(fileName: String, pauseSeconds: Double = 0.7, trailingPadSeconds: Double = 0.3, filter: WhisperResultFilter = WhisperResultFilter(), voiceCheck: Boolean = true, tag: String = "app", finishedLineFullWindow: Boolean = false, minimumWindowSeconds: Double = 0.0, finishedLineMinimumWindowSeconds: Double? = null) = runBlocking {
        val model = File(context.filesDir, fileName).takeIf { it.isFile }
        assumeTrue("put $fileName in ${context.filesDir.path}", model != null)
        val refsText = pushedClips?.let { File(it, "refs.jsonl").readText() } ?: assets.open("refs.jsonl").bufferedReader().readText()
        val refs = refsText.lines().filter { it.isNotBlank() }.map { JSONObject(it) }
        val scorer = checkNotNull(SileroVoiceScorer.fromAssets(context)) { "the voice model did not load" }
        val threads = Runtime.getRuntime().availableProcessors().coerceIn(1, 4)
        val engine = OnDeviceWhisperEngine(
            modelName = model!!.name,
            loader = ModelFileLoader(model, context.applicationInfo.nativeLibraryDir, threads),
            pauseSeconds = pauseSeconds,
            trailingPadSeconds = trailingPadSeconds,
            finishedLineFullWindow = finishedLineFullWindow,
            minimumWindowSeconds = minimumWindowSeconds,
            finishedLineMinimumWindowSeconds = finishedLineMinimumWindowSeconds,
            filter = filter,
            voiceScorerFactory = {
                scorer.reset()
                val score: (FloatArray) -> Float? = { input -> scorer.score(input) }
                if (voiceCheck) score else null
            },
        )
        try {
            assertEquals(EngineAvailability.Available, engine.prepare(refs.first().optString("language", "he")) {})
            for (ref in refs) {
                val language = ref.optString("language", "he")
                val audio = (pushedClips?.let { DeviceClips.readWav(File(it, ref.getString("file"))) } ?: DeviceClips.asset(ref.getString("file"))) + FloatArray(16_000)
                var speechEndMs = -1L
                val streamStartMs = SystemClock.elapsedRealtime()
                val chunks = flow {
                    for (start in audio.indices step 1_600) {
                        if (speechEndMs < 0 && start + 1_600 >= audio.size - 16_000) speechEndMs = SystemClock.elapsedRealtime()
                        emit(audio.copyOfRange(start, minOf(start + 1_600, audio.size)))
                        delay(100)
                    }
                }
                val tokens = ArrayList<com.arbelonson.ozen.core.TranscriptToken>()
                val seenAt = ArrayList<Long>()
                withTimeout(900_000) { engine.stream(language, chunks).collect { tokens.add(it); seenAt.add(SystemClock.elapsedRealtime()) } }
                tokens.forEachIndexed { i, it -> Log.i("OzenWerTok", JSONObject().put("pause", pauseSeconds).put("variant", tag).put("file", ref.getString("file")).put("final", it.isFinal).put("text", it.text).put("pad", trailingPadSeconds).put("msAfterSpeechEnd", seenAt[i] - speechEndMs).put("msSinceStart", seenAt[i] - streamStartMs).toString()) }
                val text = tokens.filter { it.isFinal }.joinToString(" ") { it.text }.trim()
                val line = JSONObject().put("model", model.name).put("language", language).put("pause", pauseSeconds).put("pad", trailingPadSeconds).put("variant", tag).put("file", ref.getString("file")).put("text", text).toString()
                results.appendText(line + "\n")
                Log.i("OzenWer", line)
                InstrumentationRegistry.getInstrumentation().sendStatus(2, Bundle().apply { putString("ozenwer", line) })
            }
        } finally {
            engine.release()
            scorer.close()
        }
    }
}
