package com.arbelonson.ozen.whisper

import android.os.Bundle
import android.os.SystemClock
import android.system.Os
import android.system.OsConstants
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.DeviceClips
import com.arbelonson.ozen.core.EngineAvailability
import com.arbelonson.ozen.core.OnDeviceWhisperEngine
import com.arbelonson.ozen.core.PreviewDemand
import java.io.File
import kotlin.random.Random
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CpuCostDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val clips = File(context.filesDir, "wer-clips")

    @Test
    fun base() = measure("ggml-base-q5_1.bin")

    @Test
    fun small() = measure("ggml-small-q5_1.bin")

    @Test
    fun ozen() = measure("ggml-ozen-a3-q5_0.bin")

    @Test
    fun turbo() = measure("ggml-large-v3-turbo-q5_0.bin")

    private fun measure(fileName: String) = runBlocking {
        val model = File(context.filesDir, fileName)
        val speech = clips.listFiles { file -> file.name.endsWith(".wav") }.orEmpty().sortedBy { it.name }
        assumeTrue("put $fileName and the clips on the phone", model.isFile && speech.isNotEmpty())
        val scorer = checkNotNull(SileroVoiceScorer.fromAssets(context)) { "the voice model did not load" }
        val threads = PhoneSpeedMeter.engineThreads()
        var inFront = true
        val engine = OnDeviceWhisperEngine(
            modelName = fileName,
            loader = ModelFileLoader(model, context.applicationInfo.nativeLibraryDir, threads),
            voiceScorerFactory = {
                scorer.reset()
                val score: (FloatArray) -> Float? = { input -> scorer.score(input) }
                score
            },
            previewDemand = { PreviewDemand(appInFront = inFront) },
        )
        val random = Random(7)
        fun room(samples: Int) = FloatArray(samples) { (random.nextFloat() - 0.5f) * 0.006f }
        var talk = FloatArray(0)
        for (file in speech) {
            if (talk.size >= SPEECH_SECONDS * RATE) break
            talk += DeviceClips.readWav(file) + room(RATE)
        }
        try {
            assertEquals(EngineAvailability.Available, engine.prepare("he") {})
            val cases = listOf(
                Triple("speech", talk, SPEECH_SECONDS),
                Triple("away", talk, SPEECH_SECONDS),
                Triple("silence", room(RATE * SILENCE_SECONDS), SILENCE_SECONDS),
            )
            for ((kind, audio, seconds) in cases) {
                inFront = kind != "away"
                var cpuBefore = 0.0
                var cpu = 0.0
                var startedMs = 0L
                var wallMs = 0L
                val chunks = flow {
                    delay(5_000)
                    cpuBefore = processCpuSeconds()
                    startedMs = SystemClock.elapsedRealtime()
                    for (index in 0 until seconds * 10) {
                        val start = index * CHUNK % audio.size
                        emit(audio.copyOfRange(start, minOf(start + CHUNK, audio.size)))
                        delay(maxOf(0L, startedMs + (index + 1) * 100L - SystemClock.elapsedRealtime()))
                    }
                    cpu = processCpuSeconds() - cpuBefore
                    wallMs = SystemClock.elapsedRealtime() - startedMs
                }
                var lines = 0
                var previews = 0
                engine.stream("he", chunks).collect { if (it.isFinal) lines++ else previews++ }
                val line = JSONObject().put("model", fileName).put("kind", kind).put("threads", threads)
                    .put("cpuSeconds", cpu).put("wallSeconds", wallMs / 1000.0).put("cpuPerMinute", cpu * 60_000 / wallMs)
                    .put("cpuWithFlushSeconds", processCpuSeconds() - cpuBefore)
                    .put("lines", lines).put("previews", previews).put("tallySoFar", engine.diagnosticsSummary()).toString()
                Log.i("OzenCpu", line)
                InstrumentationRegistry.getInstrumentation().sendStatus(2, Bundle().apply { putString("ozencpu", line) })
            }
        } finally {
            engine.release()
            scorer.close()
        }
    }

    private fun processCpuSeconds(): Double {
        val fields = File("/proc/self/stat").readText().substringAfterLast(") ").split(" ")
        return (fields[11].toLong() + fields[12].toLong()).toDouble() / Os.sysconf(OsConstants._SC_CLK_TCK)
    }

    private companion object {
        const val RATE = 16_000
        const val CHUNK = 1_600
        const val SPEECH_SECONDS = 180
        const val SILENCE_SECONDS = 120
    }
}
