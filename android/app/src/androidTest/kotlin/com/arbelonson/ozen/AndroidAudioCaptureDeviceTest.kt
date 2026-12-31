package com.arbelonson.ozen

import android.Manifest
import android.media.AudioManager
import android.media.AudioRecord
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AudioPermission
import com.arbelonson.ozen.core.AudioPortType
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.onEach
import kotlinx.coroutines.flow.take
import kotlinx.coroutines.flow.toList
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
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
    fun aPieceSaysWhenItWasRecordedAlsoOnAPhoneThatDoesNotTell(): Unit = runBlocking {
        for (tells in listOf(true, false)) {
            val capture = AndroidAudioCapture(context)
            if (!tells) capture.recorderClock = { null }
            withContext(Dispatchers.Main) { capture.prepareSession(null) }
            val heard = withTimeout(20_000) {
                capture.startTaggedCapture().map { it.beganNanos to System.nanoTime() }.take(30).toList()
            }
            capture.stopCapture()
            if (!tells) assertNull(heard.first().first)
            val told = heard.mapNotNull { (began, now) -> began?.let { it to now } }
            assertTrue("$tells: only ${told.size} of 30 said it", told.size >= 15)
            assertTrue("$tells: later than it was read", told.all { (began, now) -> now - began >= 90_000_000 })
            assertTrue("$tells: seconds old", told.all { (began, now) -> now - began < 3_000_000_000 })
            assertTrue("$tells: went back", told.zipWithNext().all { (one, next) -> next.first >= one.first })
        }
    }

    @Test
    fun aCallThatBeganInAnOzenCallIsOverAlsoWhenThePhonesSoundIsHeardAgain() {
        val capture = AndroidAudioCapture(context)
        val told = CopyOnWriteArrayList<Boolean>()
        instrumentation.runOnMainSync {
            capture.onInterruption = { told += it }
            capture.phoneSound.begin(null)
            capture.silencedChanged(true)
            assertEquals(emptyList<Boolean>(), told.toList())
            capture.microphoneOnly = true
            capture.silencedChanged(true)
            capture.microphoneOnly = false
            capture.silencedChanged(false)
        }
        assertEquals(listOf(true, false), told.toList())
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
