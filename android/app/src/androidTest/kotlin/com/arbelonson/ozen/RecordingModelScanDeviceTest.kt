package com.arbelonson.ozen

import android.net.Uri
import android.os.SystemClock
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.FileTranscription
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.UILanguage
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.cancel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class RecordingModelScanDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as OzenApplication

    @Test
    fun aSlowerLookAtThePhonesModelsDoesNotUndoANewerOne() {
        val recording = File(app.cacheDir, "model-scan-test.wav").also { DeviceClips.writeWav(it, FloatArray(16_000)) }
        val model = PhoneModelCatalog.OZEN_HEBREW_FILE
        val scope = MainScope()
        val transcriber = FileTranscriber(app, app.settings, app.captions, scope)
        val languageBefore = app.settings.current.value.languageCode
        val asked = AtomicInteger()
        val slow = CountDownLatch(1)
        val slowAnswered = CountDownLatch(1)
        val later = CountDownLatch(1)
        fun offered() = (transcriber.state.value as? FileTranscription.Ready)?.downloaded?.map { it.file }
        fun waitFor(what: String, condition: () -> Boolean) {
            val until = SystemClock.elapsedRealtime() + 30_000
            while (!condition()) {
                check(SystemClock.elapsedRealtime() < until) { "timed out waiting for $what; state ${transcriber.state.value}" }
                Thread.sleep(50)
            }
        }
        try {
            app.settings.change { it.languageCode = "he" }
            transcriber.modelsOnPhone = {
                asked.incrementAndGet()
                emptySet()
            }
            instrumentation.runOnMainSync { transcriber.open(Uri.fromFile(recording)) }
            waitFor("the ready page and its second look") { offered() != null && asked.get() == 2 }
            transcriber.modelsOnPhone = {
                asked.incrementAndGet()
                slow.await(20, TimeUnit.SECONDS)
                slowAnswered.countDown()
                emptySet()
            }
            instrumentation.runOnMainSync { transcriber.chooseLanguage(UILanguage.Hebrew) }
            waitFor("the slow look to start") { asked.get() == 3 }
            transcriber.modelsOnPhone = { setOf(model) }
            instrumentation.runOnMainSync { transcriber.chooseLanguage(UILanguage.Hebrew) }
            waitFor("the model the newer look found") { offered() == listOf(model) }
            slow.countDown()
            assertTrue(slowAnswered.await(10, TimeUnit.SECONDS))
            SystemClock.sleep(1_000)
            // The page is built at once on what is known, before the next look answers.
            transcriber.modelsOnPhone = {
                later.await(20, TimeUnit.SECONDS)
                setOf(model)
            }
            instrumentation.runOnMainSync { transcriber.chooseLanguage(UILanguage.Hebrew) }
            assertEquals(listOf(model), offered())
        } finally {
            slow.countDown()
            later.countDown()
            instrumentation.runOnMainSync { transcriber.close() }
            scope.cancel()
            app.settings.change { it.languageCode = languageBefore }
            recording.delete()
        }
    }
}
