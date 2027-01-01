package com.arbelonson.ozen

import android.Manifest
import android.media.AudioRecord
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AndroidAudioCaptureRestartDeviceTest {
    @Test
    fun aBlockedStartDoesNotHoldTheScreenOrReplaceTheNextRecorder(): Unit = runBlocking {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        instrumentation.uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.RECORD_AUDIO)
        val capture = AndroidAudioCapture(context)
        withContext(Dispatchers.Main) { capture.prepareSession(null) }
        val entered = CompletableDeferred<Unit>()
        val release = CountDownLatch(1)
        val onMain = AtomicBoolean(false)
        val oldRecord = AtomicReference<AudioRecord>()
        capture.startRecording = { record ->
            if (oldRecord.compareAndSet(null, record)) {
                onMain.set(android.os.Looper.myLooper() == android.os.Looper.getMainLooper())
                entered.complete(Unit)
                release.await(8, TimeUnit.SECONDS)
            }
            record.startRecording()
        }
        val old = async(Dispatchers.Main) { capture.startCapture().take(1).toList() }
        try {
            withTimeout(10_000) { entered.await() }
            assertEquals(false, onMain.get())
            withTimeout(3_000) {
                withContext(Dispatchers.Main) { capture.stopCapture() }
                assertEquals(1, capture.startCapture().take(1).toList().size)
            }
            release.countDown()
            assertTrue(withTimeout(5_000) { old.await() }.isEmpty())
        } finally {
            release.countDown()
            old.cancel()
            capture.stopCapture()
        }
    }

    @Test
    fun aReadThatOutlivesStopCannotResumeOrCloseTheNewRecording(): Unit = runBlocking {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        val context = instrumentation.targetContext
        instrumentation.uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.RECORD_AUDIO)
        val capture = AndroidAudioCapture(context)
        withContext(Dispatchers.Main) { capture.prepareSession(null) }
        val first = AtomicReference<AudioRecord>()
        val blocked = CompletableDeferred<Unit>()
        val releaseOld = CountDownLatch(1)
        val staleReads = AtomicInteger()
        val firstNewChunk = AtomicBoolean(true)
        val listening = CompletableDeferred<Unit>()
        val continueNew = CountDownLatch(1)
        capture.readChunk = { record, buffer ->
            when {
                first.compareAndSet(null, record) -> {
                    blocked.complete(Unit)
                    if (releaseOld.await(20, TimeUnit.SECONDS)) buffer.size else AudioRecord.ERROR_INVALID_OPERATION
                }
                first.get() === record -> {
                    staleReads.incrementAndGet()
                    AudioRecord.ERROR_INVALID_OPERATION
                }
                firstNewChunk.getAndSet(false) -> {
                    buffer.fill(8192)
                    buffer.size
                }
                continueNew.await(10, TimeUnit.SECONDS) -> record.read(buffer, 0, buffer.size)
                else -> AudioRecord.ERROR_INVALID_OPERATION
            }
        }

        try {
            val old = async(Dispatchers.Default) { capture.startCapture().toList() }
            withTimeout(10_000) { blocked.await() }
            capture.stopCapture()
            withTimeout(3_000) {
                while (first.get().recordingState != AudioRecord.RECORDSTATE_STOPPED) kotlinx.coroutines.delay(10)
            }
            val stopped = first.get().recordingState
            val fresh = async(Dispatchers.Default) {
                capture.startCapture().onEach { listening.complete(Unit) }.take(2).toList()
            }
            withTimeout(10_000) { listening.await() }
            val level = capture.inputLevel
            assertTrue(level > 0f)

            releaseOld.countDown()
            val late = withTimeout(5_000) { old.await() }
            assertEquals("the retired recorder read again", 0, staleReads.get())
            assertTrue("a chunk was delivered after stop", late.isEmpty())
            assertEquals(AudioRecord.RECORDSTATE_STOPPED, stopped)
            assertEquals(level, capture.inputLevel)
            continueNew.countDown()
            assertEquals(2, withTimeout(5_000) { fresh.await() }.size)
        } finally {
            releaseOld.countDown()
            continueNew.countDown()
            capture.stopCapture()
        }
    }
}
