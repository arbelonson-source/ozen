package com.arbelonson.ozen

import android.Manifest
import android.media.AudioManager
import android.media.AudioRecord
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AudioPermission
import com.arbelonson.ozen.core.AudioPortType
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AndroidAudioCaptureDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext

    @Before
    fun allowTheMicrophone() {
        instrumentation.uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.RECORD_AUDIO)
    }

    @Test
    fun aTapCanUseALateAnswerOrTheNextCheckWhileOneIsBlocked() {
        for (releaseFirst in listOf(true, false)) {
            val capture = AndroidAudioCapture(context)
            val release = CountDownLatch(1)
            val first = AtomicBoolean(true)
            val answers = CopyOnWriteArrayList<Boolean>()
            instrumentation.runOnMainSync {
                capture.audioMode = {
                    if (releaseFirst || first.getAndSet(false)) release.await(8, TimeUnit.SECONDS)
                    AudioManager.MODE_NORMAL
                }
                capture.silencedChanged(true)
                capture.checkMicrophone { free, _ ->
                    answers += free
                    capture.silencedChanged(false)
                }
            }
            try {
                if (releaseFirst) {
                    Thread.sleep(2_000)
                    release.countDown()
                }
                val until = System.currentTimeMillis() + 5_000
                while (answers.isEmpty() && System.currentTimeMillis() < until) Thread.sleep(50)
                assertEquals(listOf(true), answers.toList())
                release.countDown()
                Thread.sleep(200)
                assertEquals(listOf(true), answers.toList())
            } finally {
                release.countDown()
                instrumentation.runOnMainSync { capture.closeInterruptions() }
            }
        }
    }

    @Test
    fun aLateFreeAnswerCannotEndTheNextCallOrBlockTheScreen() {
        val capture = AndroidAudioCapture(context)
        val started = CountDownLatch(1)
        val answer = CountDownLatch(1)
        val mainRead = AtomicBoolean(false)
        val first = AtomicBoolean(true)
        val mode = AtomicInteger(AudioManager.MODE_IN_CALL)
        val told = CopyOnWriteArrayList<Boolean>()
        instrumentation.runOnMainSync {
            capture.audioMode = {
                if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) mainRead.set(true)
                if (first.getAndSet(false)) {
                    started.countDown()
                    answer.await(4, TimeUnit.SECONDS)
                    AudioManager.MODE_NORMAL
                } else mode.get()
            }
            capture.onInterruption = { told += it }
            capture.silencedChanged(true)
        }
        try {
            assertEquals(true, started.await(5, TimeUnit.SECONDS))
            instrumentation.runOnMainSync {
                capture.silencedChanged(false)
                capture.silencedChanged(true)
            }
            answer.countDown()
            Thread.sleep(AndroidAudioCapture.CALL_CHECK_MS * 2)
            assertEquals(false, mainRead.get())
            assertEquals(listOf(true, false, true), told.toList())
            mode.set(AudioManager.MODE_NORMAL)
            Thread.sleep(AndroidAudioCapture.CALL_CHECK_MS * 3)
            assertEquals(listOf(true, false, true, false), told.toList())
        } finally {
            answer.countDown()
            instrumentation.runOnMainSync { capture.closeInterruptions() }
        }
    }

    @Test
    fun aStoppedRecorderWaitsForTheOtherRecordingEvenInNormalMode(): Unit = runBlocking {
        val capture = AndroidAudioCapture(context)
        val other = AndroidAudioCapture(context)
        val told = CopyOnWriteArrayList<Boolean>()
        withContext(Dispatchers.Main) { other.prepareSession(null) }
        val recording = CompletableDeferred<Unit>()
        val heard = async(Dispatchers.Default) { other.startCapture().onEach { recording.complete(Unit) }.toList() }
        try {
            withTimeout(10_000) { recording.await() }
            instrumentation.runOnMainSync {
                capture.audioMode = { AudioManager.MODE_NORMAL }
                capture.onInterruption = { told += it }
                capture.silencedChanged(true)
            }
            Thread.sleep(AndroidAudioCapture.CALL_CHECK_MS * 3)
            assertEquals(listOf(true), told.toList())
        } finally {
            other.stopCapture()
            withTimeout(3_000) { heard.await() }
        }
        Thread.sleep(AndroidAudioCapture.CALL_CHECK_MS * 3)
        assertEquals(listOf(true, false), told.toList())
    }

    @Test
    fun missingEndWhileRecordingWithStaleCommunicationMode(): Unit = runBlocking {
        val capture = AndroidAudioCapture(context)
        val told = CopyOnWriteArrayList<Boolean>()
        withContext(Dispatchers.Main) { capture.prepareSession(null) }
        val recording = CompletableDeferred<Unit>()
        val heard = async(Dispatchers.Default) { capture.startCapture().onEach { recording.complete(Unit) }.toList() }
        try {
            withTimeout(10_000) { recording.await() }
            instrumentation.runOnMainSync {
                capture.audioMode = { AudioManager.MODE_IN_COMMUNICATION }
                capture.onInterruption = { told += it }
                capture.silencedChanged(true)
                capture.silencedChanged(true)
            }
            Thread.sleep(AndroidAudioCapture.CALL_CHECK_MS * 4)
            assertEquals(listOf(true, false), told.toList())
        } finally {
            capture.stopCapture()
            withTimeout(3_000) { heard.await() }
        }
    }

    @Test
    fun theBuiltInMicrophoneIsListedAndHeardInTenthsOfASecond() = runBlocking {
        val capture = AndroidAudioCapture(context)
        assertEquals(AudioPermission.Granted, capture.requestPermission())
        withContext(Dispatchers.Main) { capture.prepareSession(null) }
        val builtIn = capture.availableInputs.firstOrNull { it.portType == AudioPortType.BuiltInMic }
        assertNotNull("inputs listed: ${capture.availableInputs}", builtIn)
        assertEquals(builtIn?.uid, capture.selectedInputUID)
        val chunks = withTimeout(10_000) { capture.startCapture().take(5).toList() }
        assertEquals(List(5) { AndroidAudioCapture.CHUNK }, chunks.map { it.size })
        assertEquals(0f, capture.inputLevel)
    }

    @Test
    fun theBuiltInMicrophoneIsReportedInUseWhileCaptionsRun(): Unit = runBlocking {
        val capture = AndroidAudioCapture(context)
        withContext(Dispatchers.Main) { capture.prepareSession(null) }
        val recording = CompletableDeferred<Unit>()
        val heard = async(Dispatchers.Default) { capture.startCapture().onEach { recording.complete(Unit) }.toList() }
        withTimeout(10_000) { recording.await() }
        val deadline = System.currentTimeMillis() + 5_000
        while (capture.inputInUse == null && System.currentTimeMillis() < deadline) delay(100)
        assertEquals(AudioPortType.BuiltInMic, capture.inputInUse?.portType)
        capture.stopCapture()
        withTimeout(3_000) { heard.await() }
        assertEquals(null, capture.inputInUse)
    }

    @Test
    fun stoppingTheMicrophoneEndsTheRecording(): Unit = runBlocking {
        val capture = AndroidAudioCapture(context)
        withContext(Dispatchers.Main) { capture.prepareSession(null) }
        val recording = CompletableDeferred<Unit>()
        val heard = async(Dispatchers.Default) { capture.startCapture().onEach { recording.complete(Unit) }.toList() }
        withTimeout(10_000) { recording.await() }
        capture.stopCapture()
        withTimeout(3_000) { heard.await() }
    }

    @Test
    fun aCallThatEndsAfterTheRecordingStoppedIsStillToldEnded() {
        val capture = AndroidAudioCapture(context)
        val told = CopyOnWriteArrayList<Boolean>()
        val mode = AtomicInteger(AudioManager.MODE_IN_CALL)
        instrumentation.runOnMainSync {
            capture.onInterruption = { told += it }
            capture.audioMode = { mode.get() }
            capture.silencedChanged(true)
            capture.stopCapture()
        }
        Thread.sleep(AndroidAudioCapture.CALL_CHECK_MS * 3)
        assertEquals("told while the call is still on", listOf(true), told.toList())
        mode.set(AudioManager.MODE_NORMAL)
        val deadline = System.currentTimeMillis() + AndroidAudioCapture.CALL_CHECK_MS * 5
        while (told.size < 2 && System.currentTimeMillis() < deadline) Thread.sleep(50)
        assertEquals(listOf(true, false), told.toList())
    }

    @Test
    fun aCallThatEndsAfterTheMicrophoneFailedDuringItIsStillToldEnded(): Unit = runBlocking {
        val capture = AndroidAudioCapture(context)
        val told = CopyOnWriteArrayList<Boolean>()
        val mode = AtomicInteger(AudioManager.MODE_IN_CALL)
        val broken = AtomicBoolean(false)
        withContext(Dispatchers.Main) { capture.prepareSession(null) }
        capture.readChunk = { record, buffer -> if (broken.get()) AudioRecord.ERROR_INVALID_OPERATION else record.read(buffer, 0, buffer.size) }
        val recording = CompletableDeferred<Unit>()
        val heard = async(Dispatchers.Default) { capture.startCapture().onEach { recording.complete(Unit) }.toList() }
        withTimeout(10_000) { recording.await() }
        instrumentation.runOnMainSync {
            capture.onInterruption = { told += it }
            capture.audioMode = { mode.get() }
            capture.silencedChanged(true)
        }
        broken.set(true)
        withTimeout(3_000) { heard.await() }
        Thread.sleep(AndroidAudioCapture.CALL_CHECK_MS * 3)
        assertEquals("told while the call is still on", listOf(true), told.toList())
        mode.set(AudioManager.MODE_NORMAL)
        val deadline = System.currentTimeMillis() + AndroidAudioCapture.CALL_CHECK_MS * 5
        while (told.size < 2 && System.currentTimeMillis() < deadline) Thread.sleep(50)
        assertEquals(listOf(true, false), told.toList())
    }

    @Test
    fun silenceDuringACallBeforeAndroid10IsTheCallAndItsEndIsToldWhileRecording(): Unit = runBlocking {
        val capture = AndroidAudioCapture(context)
        val told = CopyOnWriteArrayList<Boolean>()
        val mode = AtomicInteger(AudioManager.MODE_IN_CALL)
        withContext(Dispatchers.Main) { capture.prepareSession(null) }
        val recording = CompletableDeferred<Unit>()
        val heard = async(Dispatchers.Default) { capture.startCapture().onEach { recording.complete(Unit) }.toList() }
        withTimeout(10_000) { recording.await() }
        var answer = false
        instrumentation.runOnMainSync {
            capture.sdk = 28
            capture.onInterruption = { told += it }
            capture.audioMode = { mode.get() }
            answer = capture.silenceIsCall()
        }
        assertEquals(true, answer)
        Thread.sleep(AndroidAudioCapture.CALL_CHECK_MS * 3)
        assertEquals("told while the call is still on", listOf(true), told.toList())
        mode.set(AudioManager.MODE_NORMAL)
        val deadline = System.currentTimeMillis() + AndroidAudioCapture.CALL_CHECK_MS * 5
        while (told.size < 2 && System.currentTimeMillis() < deadline) Thread.sleep(50)
        assertEquals(listOf(true, false), told.toList())
        capture.stopCapture()
        withTimeout(3_000) { heard.await() }
    }

    @Test
    fun silenceIsNotTakenForACallWithoutOneOrFromAndroid10() {
        val capture = AndroidAudioCapture(context)
        val told = CopyOnWriteArrayList<Boolean>()
        val answers = ArrayList<Boolean>()
        instrumentation.runOnMainSync {
            capture.onInterruption = { told += it }
            capture.sdk = 28
            capture.audioMode = { AudioManager.MODE_NORMAL }
            answers += capture.silenceIsCall()
            capture.sdk = 29
            capture.audioMode = { AudioManager.MODE_IN_CALL }
            answers += capture.silenceIsCall()
        }
        assertEquals(listOf(false, false), answers)
        assertEquals(emptyList<Boolean>(), told.toList())
    }
}
