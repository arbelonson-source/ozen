package com.arbelonson.ozen.whisper

import com.arbelonson.ozen.core.*
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.flow

private fun samples(file: File): FloatArray {
    val data = ByteBuffer.wrap(file.readBytes()).order(ByteOrder.LITTLE_ENDIAN)
    data.position(12)
    while (data.int != 0x61746164) {
        val size = data.int
        data.position(data.position() + size + (size and 1))
    }
    return FloatArray(data.int / 2) { data.short / 32768f }
}

fun main(args: Array<String>) = runBlocking {
    val (path, count, mode, dir) = args
    val threads = count.toInt()
    val clips = File(dir).listFiles()!!.filter { it.extension == "wav" }.sorted()
    check(clips.size == 36)
    val model = checkNotNull(WhisperModel.load(path, File("lib").absolutePath))
    println("CPU " + WhisperCpp.systemInfo())
    println(File("/proc/self/maps").readLines().first { "libggml-cpu-" in it })
    val once = WhisperCppPasses(model, threads)
    if (mode == "wer") {
        val vad = SileroVoiceScorer(WhisperCpp.vadLoad("android/app/src/main/assets/silero-v6.2.0-ggml.bin").also { check(it != 0L) })
        val loader = object : WhisperModelLoader {
            override suspend fun load(languageCode: String, cellularDownloadAllowed: Boolean,
                                      progress: (EnginePreparationProgress) -> Unit) =
                WhisperLoadedModel(WhisperFallbackPasses(once))
        }
        val engine = OnDeviceWhisperEngine(path, loader, voiceScorerFactory = {
            vad.reset()
            vad.framed()
        }, finishedLineMinimumWindowSeconds = 0.0)
        check(engine.prepare("he") {} == EngineAvailability.Available)
        for (clip in clips) {
            val audio = samples(clip) + FloatArray(16000)
            val tokens = mutableListOf<String>()
            engine.stream("he", flow {
                for (i in audio.indices step 1600) {
                    emit(audio.copyOfRange(i, minOf(i + 1600, audio.size)))
                    delay(100)
                }
            }).collect { if (it.isFinal) tokens.add(it.text) }
            File(clip.name + ".out").writeText(tokens.joinToString(" "))
            println("finished ${clip.name}")
        }
        engine.release()
        vad.close()
    } else {
        val speech = clips.take(10).map(::samples).reduce { a, b -> a + b }
        val cases = listOf(3, 8, 20).flatMap { seconds -> listOf(false, true).map { seconds to it } }
        for ((seconds, final) in listOf(3 to false) + cases) {
            val audio = SpeechGain.normalized(speech.copyOfRange(0, seconds * 16000))
            val options = if (final) WhisperPassOptions.final("he") else
                WhisperPassOptions.live("he").copy(maxTokens = WhisperKitDecodeRoom.livePassTokens(seconds.toDouble()))
            val frames = WhisperAudioContext.frames(audio.size, final)
            val start = System.nanoTime()
            val result = once.once(audio, options, 0f, false)
            val wall = (System.nanoTime() - start) / 1e6
            val rss = File("/proc/self/status").readLines().first { it.startsWith("VmHWM:") }.split(Regex("\\s+"))[1]
            println("PASS $path $threads $mode $seconds $frames $wall $rss ${result.sumOf { it.tokens.size }}")
        }
    }
    model.close()
}
