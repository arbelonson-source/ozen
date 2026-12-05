package com.arbelonson.ozen.whisper

import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.DeviceClips
import com.arbelonson.ozen.core.EngineAvailability
import com.arbelonson.ozen.core.OnDeviceWhisperEngine
import java.io.File
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.flow.toList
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
    fun base() = transcribeEveryClip("ggml-base")

    @Test
    fun small() = transcribeEveryClip("ggml-small")

    @Test
    fun ozen() = transcribeEveryClip("ggml-ozen")

    private fun transcribeEveryClip(prefix: String) = runBlocking {
        val model = context.filesDir.listFiles { file -> file.name.startsWith(prefix) && file.name.endsWith(".bin") }?.minByOrNull { it.name }
        assumeTrue("put a $prefix*.bin model in ${context.filesDir.path}", model != null)
        val refs = assets.open("refs.jsonl").bufferedReader().readLines().filter { it.isNotBlank() }.map { JSONObject(it) }
        val scorer = checkNotNull(SileroVoiceScorer.fromAssets(context)) { "the voice model did not load" }
        val threads = Runtime.getRuntime().availableProcessors().coerceIn(1, 4)
        val engine = OnDeviceWhisperEngine(
            modelName = model!!.name,
            loader = ModelFileLoader(model, context.applicationInfo.nativeLibraryDir, threads),
            voiceScorerFactory = {
                scorer.reset()
                val score: (FloatArray) -> Float? = { input -> scorer.score(input) }
                score
            },
        )
        try {
            assertEquals(EngineAvailability.Available, engine.prepare("he") {})
            for (ref in refs) {
                val audio = DeviceClips.asset(ref.getString("file")) + FloatArray(16_000)
                val chunks = flow {
                    for (start in audio.indices step 1_600) {
                        emit(audio.copyOfRange(start, minOf(start + 1_600, audio.size)))
                        delay(100)
                    }
                }
                val tokens = withTimeout(900_000) { engine.stream("he", chunks).toList() }
                tokens.forEach { Log.i("OzenWerTok", JSONObject().put("file", ref.getString("file")).put("final", it.isFinal).put("text", it.text).toString()) }
                val text = tokens.filter { it.isFinal }.joinToString(" ") { it.text }.trim()
                val line = JSONObject().put("model", model.name).put("language", "he").put("file", ref.getString("file")).put("text", text).toString()
                results.appendText(line + "\n")
                Log.i("OzenWer", line)
            }
        } finally {
            engine.release()
            scorer.close()
        }
    }
}
