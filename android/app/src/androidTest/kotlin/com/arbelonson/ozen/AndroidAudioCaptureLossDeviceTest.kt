package com.arbelonson.ozen

import android.Manifest
import android.media.AudioRecord
import android.os.Handler
import android.os.Looper
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AndroidAudioCaptureLossDeviceTest {
    @Test
    fun aFailedReadBelongsToTheCaptureThatStartedIt(): Unit = runBlocking {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        instrumentation.uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.RECORD_AUDIO)
        val capture = AndroidAudioCapture(context)
        val told = CompletableDeferred<String>()
        val main = Handler(Looper.getMainLooper())
        withContext(Dispatchers.Main) {
            capture.prepareSession(null)
            capture.onCaptureLost = { told.complete("original") }
            capture.readChunk = { _, _ ->
                main.post { capture.onCaptureLost = { told.complete("replacement") } }
                AudioRecord.ERROR_INVALID_OPERATION
            }
        }
        try {
            withTimeout(10_000) {
                withContext(Dispatchers.Default) { capture.startCapture().toList() }
                assertEquals("original", told.await())
            }
        } finally {
            capture.stopCapture()
        }
    }
}
