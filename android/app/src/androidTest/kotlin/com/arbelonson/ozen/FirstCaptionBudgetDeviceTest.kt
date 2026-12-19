package com.arbelonson.ozen

import android.os.SystemClock
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.EngineAvailability
import com.arbelonson.ozen.core.EnginePreparationProgress
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.ReleaseFileFetching
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.TranscriptToken
import com.arbelonson.ozen.core.TranscriptionEngine
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import java.io.File
import java.io.IOException
import java.net.URI
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

private class FirstWordEngine : TranscriptionEngine {
    override val kind = TranscriptionEngineKind.AppleSpeech

    override suspend fun prepare(languageCode: String, progress: (EnginePreparationProgress) -> Unit) = EngineAvailability.Available

    override fun stream(languageCode: String, audio: Flow<FloatArray>): Flow<TranscriptToken> = flow {
        var said = false
        audio.collect {
            if (!said) {
                said = true
                emit(TranscriptToken(UUID.randomUUID(), "hello", isFinal = true, timestamp = System.currentTimeMillis() / 1000.0))
            }
        }
    }
}

@RunWith(AndroidJUnit4::class)
class FirstCaptionBudgetDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    private fun freshSession(work: File, release: CountDownLatch): CaptionSession {
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.hasCompletedOnboarding = true
            it.engine = TranscriptionEngineKind.WhisperKit
            it.spokenLanguage = UILanguage.English
            it.allowCellularModelDownload = true
        }
        CaptionState.clear()
        return CaptionSession(
            context,
            settings,
            HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
            CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
            ClipAudio(FloatArray(16_000 * 60)),
            modelFolder = File(work, "no-model"),
            historyFolder = File(work, "history"),
        ).apply {
            appIsActive = true
            builtInEngineOverride = { FirstWordEngine() }
            modelFetcher = object : ReleaseFileFetching {
                override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
                    release.await(DOWNLOAD_HELD_SECONDS, TimeUnit.SECONDS)
                    throw IOException("the test sends no model")
                }

                override fun sha256(file: File): String = ""
            }
        }
    }

    private suspend fun secondsToFirstCaption(run: Int): Long {
        val work = File(context.cacheDir, "first-caption-budget-$run").apply { deleteRecursively(); mkdirs() }
        val release = CountDownLatch(1)
        val session = withContext(Dispatchers.Main) { freshSession(work, release) }
        try {
            val started = SystemClock.elapsedRealtime()
            withContext(Dispatchers.Main) { session.listen() }
            while (CaptionState.screen.value.lines.isEmpty() && SystemClock.elapsedRealtime() - started < GIVE_UP_MILLIS) delay(10)
            val took = SystemClock.elapsedRealtime() - started
            Log.i("OzenFirstCaption", "run $run: first caption after $took ms, phase ${CaptionState.screen.value.phase}")
            return took
        } finally {
            release.countDown()
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    @Test
    @SdkSuppress(minSdkVersion = 33)
    fun aFreshInstallWithNoModelShowsItsFirstCaptionWithinTheBudgetWhileTheModelDownloads() = runBlocking {
        val times = List(RUNS) { secondsToFirstCaption(it) }
        Log.i("OzenFirstCaption", "times in ms: $times, budget $BUDGET_MILLIS ms")
        assertTrue("the first caption on a fresh install took $times ms, budget $BUDGET_MILLIS ms", times.all { it <= BUDGET_MILLIS })
    }

    @Test
    @SdkSuppress(maxSdkVersion = 32)
    fun beforeAndroid13AFreshInstallStillDownloadsTheModelFirst() = runBlocking {
        val work = File(context.cacheDir, "first-caption-before-13").apply { deleteRecursively(); mkdirs() }
        val release = CountDownLatch(1)
        val session = withContext(Dispatchers.Main) { freshSession(work, release) }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            delay(OLD_ANDROID_WAIT_MILLIS)
            val screen = CaptionState.screen.value
            assertTrue("captions came before the download on Android 12 or older: ${screen.phase}", screen.lines.isEmpty())
            assertTrue("expected the download to be under way, saw ${screen.phase}", screen.phase is PipelinePhase.PreparingEngine)
        } finally {
            release.countDown()
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    private companion object {
        const val OLD_ANDROID_WAIT_MILLIS = 4_000L
        const val RUNS = 5
        const val BUDGET_MILLIS = 3_000L
        const val GIVE_UP_MILLIS = 10_000L
        const val DOWNLOAD_HELD_SECONDS = 120L
    }
}
