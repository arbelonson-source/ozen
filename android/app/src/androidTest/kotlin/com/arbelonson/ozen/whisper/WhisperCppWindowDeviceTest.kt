package com.arbelonson.ozen.whisper

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.DeviceClips
import com.arbelonson.ozen.core.WhisperPassOptions
import java.io.File
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class WhisperCppWindowDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    @Test
    fun aShortLineIsHeardTheSameAfterALongerOne() {
        val file = File(context.filesDir, "ggml-base-q5_1.bin")
        assumeTrue("put ${file.name} in ${context.filesDir.path}", file.isFile)
        val model = checkNotNull(WhisperModel.load(file.path, context.applicationInfo.nativeLibraryDir)) { "the model did not load" }
        try {
            val passes = WhisperCppPasses(model, Runtime.getRuntime().availableProcessors().coerceIn(1, 4))
            val spoken = DeviceClips.asset("ask-not.wav")
            val short = spoken.copyOf(minOf(spoken.size, 5 * 16_000 + 8_000))
            val options = WhisperPassOptions.final("en").copy(maxTokens = 60)
            fun heard(audio: FloatArray, with: WhisperPassOptions) = runBlocking { passes.once(audio, with, 0f, false) }
                .flatMap { it.tokens }.map { it.id to it.probability }

            val first = heard(short, options)
            assertTrue("nothing heard", first.isNotEmpty())
            heard(spoken, options.copy(fullWindow = true))
            assertEquals(first, heard(short, options))
        } finally {
            model.close()
        }
    }
}
