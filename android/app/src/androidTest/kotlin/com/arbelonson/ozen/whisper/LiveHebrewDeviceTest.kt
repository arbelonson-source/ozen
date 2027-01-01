package com.arbelonson.ozen.whisper

import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.HTTPFileFetcher
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelDownloader
import com.arbelonson.ozen.core.SpeechGain
import com.arbelonson.ozen.core.WhisperPassOptions
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.system.measureNanoTime
import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class LiveHebrewDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val folder = context.filesDir

    @Test
    fun sameWordsAsPython() = runBlocking {
        val clips = folder.resolve("wer-clips")
        val cases = clips.resolve("refs.jsonl").readLines().map { line ->
            val row = JSONObject(line)
            val name = row.getString("id").substringAfterLast('-')
            readWav(clips.resolve("out-$name.wav")) to row.getString("text")
        }
        assertTrue(cases.size >= 3)
        val seconds = cases.sumOf { it.first.size } / 16000.0
        for (threads in listOf(2, 4)) {
            for (variant in listOf("zipformer-he", "small")) {
                val model = PhoneModelCatalog.all.single { it.variant == variant }
                val file = folder.resolve(model.file)
                val download = PhoneModelDownloader(file, model.source, HTTPFileFetcher())
                assertTrue(download.installed)
                val loader = ModelFileLoader(file, context.applicationInfo.nativeLibraryDir, threads, download)
                val before = rss()
                val loaded = loader.load("he", false) {}
                try {
                    val final = WhisperPassOptions.final("he")
                    val inputs = if (model.isHebrewOnly) cases else cases.map { (audio, text) -> SpeechGain.normalized(audio) to text }
                    loaded.passes.run(inputs.first().first, final)
                    var peak = rss()
                    var elapsed = 0L
                    for ((samples, expected) in inputs) {
                        var text: String
                        elapsed += measureNanoTime {
                            var preview = ""
                            if (model.isHebrewOnly) {
                                preview = loaded.passes.run(samples.copyOf(samples.size / 2), WhisperPassOptions.live("he")).joinToString("") { it.text }
                            }
                            text = loaded.passes.run(samples, final).joinToString("") { it.text }
                            assertTrue(text.startsWith(preview))
                        }
                        if (model.isHebrewOnly) assertEquals(expected, text)
                        peak = maxOf(peak, rss())
                    }
                    Log.i("OzenSpeed", "$variant threads=$threads audio=$seconds ratio=${elapsed / 1e9 / seconds} rssKiB=$peak before=$before")
                } finally {
                    loaded.release()
                }
            }
        }
    }

    private fun rss() = File("/proc/self/status").readLines().first { it.startsWith("VmRSS:") }.filter(Char::isDigit).toLong()

    private fun readWav(file: File): FloatArray {
        val bytes = ByteBuffer.wrap(file.readBytes()).order(ByteOrder.LITTLE_ENDIAN)
        var offset = 12
        while (offset + 8 <= bytes.limit()) {
            val id = String(ByteArray(4) { bytes.get(offset + it) }, Charsets.US_ASCII)
            val size = bytes.getInt(offset + 4)
            if (id == "data") return FloatArray(size / 2) { bytes.getShort(offset + 8 + it * 2) / 32768f }
            offset += 8 + size + (size and 1)
        }
        error("no data chunk in ${file.name}")
    }
}
