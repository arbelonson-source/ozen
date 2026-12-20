package com.arbelonson.ozen

import android.os.SystemClock
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.EnginePreparationProgress
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.ReleaseFileFetching
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import java.io.File
import java.io.FileOutputStream
import java.net.URI
import java.security.MessageDigest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

private class SlowLink(private val folder: File, private val bytesPerSecond: Long) : ReleaseFileFetching {
    override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
        val source = File(folder, url.path.substringAfterLast('/'))
        source.inputStream().use { input ->
            input.skip(from)
            FileOutputStream(appendingTo, true).use { output ->
                val chunk = ByteArray(CHUNK)
                while (true) {
                    val count = input.read(chunk)
                    if (count < 0) break
                    output.write(chunk, 0, count)
                    received(count.toLong())
                    Thread.sleep(count * 1_000L / bytesPerSecond)
                }
            }
        }
    }

    override fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val chunk = ByteArray(CHUNK)
            while (true) {
                val count = input.read(chunk)
                if (count < 0) break
                digest.update(chunk, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private companion object {
        const val CHUNK = 256 * 1024
    }
}

@RunWith(AndroidJUnit4::class)
class StarterModelDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext

    private fun session(work: File, language: UILanguage, chosenFile: String?, clip: FloatArray): CaptionSession {
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.hasCompletedOnboarding = true
            it.engine = TranscriptionEngineKind.WhisperKit
            it.spokenLanguage = language
            it.phoneModelFile = chosenFile
            it.allowCellularModelDownload = true
        }
        CaptionState.clear()
        return CaptionSession(
            context,
            settings,
            HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
            CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
            ClipAudio(clip),
            modelFolder = File(work, "models").apply { mkdirs() },
            historyFolder = File(work, "history"),
        ).apply {
            appIsActive = true
            pipeline.builtInCoversFirstDownload = false
            modelFetcher = SlowLink(context.filesDir, LINK_BYTES_PER_SECOND)
        }
    }

    private suspend fun <T> main(block: () -> T): T = withContext(Dispatchers.Main) { block() }

    private fun finishedLines() = CaptionState.screen.value.lines.filter { it.isFinal }

    private suspend fun waitFor(millis: Long, check: () -> Boolean): Long? {
        val started = SystemClock.elapsedRealtime()
        while (SystemClock.elapsedRealtime() - started < millis) {
            if (main(check)) return SystemClock.elapsedRealtime() - started
            delay(50)
        }
        return null
    }

    @Test
    fun aFreshInstallCaptionsWithBaseOnceItArrivesThenHandsOverToTheChosenModelAtAPause() = runBlocking {
        val work = File(context.cacheDir, "starter-model").apply { deleteRecursively(); mkdirs() }
        val clip = DeviceClips.asset("ask-not.wav")
        val session = main { session(work, UILanguage.English, SMALL, clip) }
        try {
            main { session.listen() }
            val baseFile = File(work, "models/$BASE")
            val first = waitFor(FIRST_CAPTION_MILLIS) { CaptionState.screen.value.lines.isNotEmpty() }
                ?: throw AssertionError("no caption within $FIRST_CAPTION_MILLIS ms: ${main { session.pipeline.phase }}")
            val fromBase = main { session.pipeline.coversWithStarter && session.pipeline.activeSettings?.phoneModel?.file == BASE }
            assertTrue("the first caption did not come from Base", fromBase)
            assertTrue("Base was not on the phone", baseFile.isFile)
            Log.i(TAG, "first caption $first ms after Start at 25 Mbit/s, Base ${baseFile.length()} bytes, Small downloading behind it")

            var before = emptyList<CaptionLine>()
            val handedOver = waitFor(HANDOVER_MILLIS) {
                if (session.pipeline.coversWithStarter) before = finishedLines()
                session.pipeline.builtInHandOvers == 1 && session.pipeline.phase == PipelinePhase.Listening
            } ?: throw AssertionError("never handed over to Small: ${main { session.pipeline.phase }}")
            Log.i(TAG, "handed over to Small ${first + handedOver} ms after Start")
            val after = main { finishedLines() }
            assertEquals(SMALL, main { session.pipeline.activeSettings?.phoneModel?.file })
            assertFalse(main { session.pipeline.coversWithStarter })
            assertTrue("no finished caption was kept across the handover", before.isNotEmpty())
            assertEquals("a finished line was lost or changed at the handover", before.map { it.text }, after.take(before.size).map { it.text })
            assertEquals("a line shows twice after the handover", after.size, after.map { it.id }.distinct().size)
            val repeated = after.drop(before.size).map { it.text }.filter { it in before.map { line -> line.text } }
            assertTrue("a line from before the handover came again after it: $repeated", repeated.isEmpty())
            delay(2_000)
            val later = main { finishedLines().map { it.text } }
            assertEquals("a finished line was lost or doubled after the handover", after.map { it.text }, later.take(after.size))
        } finally {
            main {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    @Test
    fun withoutTheStarterTheFirstCaptionWaitsForTheWholeChosenDownload() = runBlocking {
        val work = File(context.cacheDir, "starter-model-before").apply { deleteRecursively(); mkdirs() }
        val session = main { session(work, UILanguage.English, SMALL, DeviceClips.asset("ask-not.wav")).also { it.pipeline.starterCoversFirstDownload = false } }
        try {
            main { session.listen() }
            val first = waitFor(FIRST_CAPTION_MILLIS) { CaptionState.screen.value.lines.isNotEmpty() }
                ?: throw AssertionError("no caption within $FIRST_CAPTION_MILLIS ms: ${main { session.pipeline.phase }}")
            Log.i(TAG, "without the starter, first caption $first ms after Start at 25 Mbit/s")
            assertFalse(main { session.pipeline.coversWithStarter })
            assertEquals(SMALL, main { session.pipeline.activeSettings?.phoneModel?.file })
            assertTrue(File(work, "models/$SMALL").isFile)
            assertFalse("Base was downloaded with the starter off", File(work, "models/$BASE").exists())
        } finally {
            main {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    @Test
    fun hebrewKeepsTheDownloadScreenAndDownloadsNoStarter() = runBlocking {
        val work = File(context.cacheDir, "starter-model-hebrew").apply { deleteRecursively(); mkdirs() }
        val session = main { session(work, UILanguage.Hebrew, null, FloatArray(16_000 * 30)) }
        try {
            main { session.listen() }
            waitFor(HEBREW_WAIT_MILLIS) {
                (CaptionState.screen.value.phase as? PipelinePhase.PreparingEngine)?.progress?.stage == EnginePreparationProgress.Stage.DownloadingModel
            } ?: throw AssertionError("the download screen never showed: ${main { session.pipeline.phase }}")
            assertFalse(main { session.pipeline.coversWithStarter })
            assertFalse(main { session.pipeline.isCoveringForCloud })
            assertTrue(main { CaptionState.screen.value.lines.isEmpty() })
            assertFalse("a starter was downloaded for Hebrew", File(work, "models/$BASE").exists())
        } finally {
            main {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    private companion object {
        const val TAG = "OzenStarterModel"
        const val BASE = "ggml-base-q5_1.bin"
        const val SMALL = "ggml-small-q5_1.bin"
        const val FIRST_CAPTION_MILLIS = 240_000L
        const val HANDOVER_MILLIS = 600_000L
        const val HEBREW_WAIT_MILLIS = 60_000L
        const val LINK_BYTES_PER_SECOND = 3_125_000L
    }
}
