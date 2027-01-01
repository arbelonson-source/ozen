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

    private fun onScreen(action: () -> Unit) = instrumentation.runOnMainSync { action() }

    private fun eventually(condition: () -> Boolean): Boolean {
        val limit = android.os.SystemClock.elapsedRealtime() + 3_500
        while (!condition() && android.os.SystemClock.elapsedRealtime() < limit) Thread.sleep(25)
        return condition()
    }

    @Test fun communicationModeWithZeros() = replacement(false)
    @Test fun blockedReadCannotVetoReplacement() = replacement(true)

    private fun replacement(block: Boolean): Unit = runBlocking {
        val audio = AndroidAudioCapture(context)
        val gate = CountDownLatch(1)
        val starts = AtomicInteger()
        val events = CopyOnWriteArrayList<Boolean>()
        withContext(Dispatchers.Main) { audio.prepareSession(null) }
        audio.audioMode = { if (block) AudioManager.MODE_NORMAL else AudioManager.MODE_IN_COMMUNICATION }
        audio.onInterruption = { events += it }
        audio.currentSilence = { true }
        audio.startRecording = { it.startRecording(); starts.incrementAndGet() }
        audio.readChunk = { _, samples ->
            if (block && starts.get() == 1) gate.await(12, TimeUnit.SECONDS)
            Thread.sleep(25)
            samples.fill(if (starts.get() > 1) 30 else 0)
            samples.size
        }
        val job = async(Dispatchers.Default) { audio.startCapture().collect {} }
        try {
            assertEquals(true, eventually { starts.get() == 1 })
            onScreen {
                audio.silencedChanged(true)
                audio.checkMicrophone { free -> if (free) audio.requestFreshRecorder() }
            }
            assertEquals(true, eventually { starts.get() >= 2 && events.lastOrNull() == false })
        } finally {
            gate.countDown()
            audio.stopCapture()
            job.cancel()
        }
    }

    @Test fun exhaustedOpeningsWarnAndClear(): Unit = runBlocking {
        val audio = AndroidAudioCapture(context)
        val gate = CountDownLatch(1)
        val calls = AtomicInteger()
        audio.stuckDelay = 300
        audio.beforeOpen = { calls.incrementAndGet(); gate.await(14, TimeUnit.SECONDS) }
        try {
            repeat(3) { index ->
                val job = async(Dispatchers.Default) { audio.startCapture().collect {} }
                assertEquals(true, eventually { calls.get() > index })
                audio.stopCapture()
                job.cancel()
            }
            assertEquals(true, eventually { audio.checksStuck })
            gate.countDown()
            assertEquals(true, eventually { !audio.checksStuck })
        } finally { gate.countDown() }
    }

    @Test fun slowChecksAreNotExhaustion() {
        val audio = AndroidAudioCapture(context)
        val gate = CountDownLatch(1)
        audio.audioMode = { gate.await(6, TimeUnit.SECONDS); AudioManager.MODE_IN_CALL }
        try {
            onScreen {
                audio.silencedChanged(true)
                repeat(3) { audio.checkMicrophone() }
            }
            assertEquals(false, audio.checksStuck)
        } finally {
            gate.countDown()
            onScreen { audio.closeInterruptions() }
        }
    }

    @Test fun silenceAlreadyPresentWhenAdopted(): Unit = runBlocking {
        val audio = AndroidAudioCapture(context)
        val events = CopyOnWriteArrayList<Boolean>()
        audio.onInterruption = { events += it }
        audio.currentSilence = { true }
        audio.audioMode = { AudioManager.MODE_IN_CALL }
        val job = async(Dispatchers.Default) { audio.startCapture().collect {} }
        try { assertEquals(true, eventually { events.firstOrNull() == true }) }
        finally { audio.closeInterruptions(); audio.stopCapture(); job.cancel() }
    }

    @Test fun closeFlowBeforeWorkerReturns() = blockedStop(false)
    @Test fun stopDoesNotJoinOnScreen() = blockedStop(true)

    private fun blockedStop(timeOnly: Boolean): Unit = runBlocking {
        val audio = AndroidAudioCapture(context)
        val gate = CountDownLatch(1)
        val entered = CountDownLatch(1)
        audio.readChunk = { _, _ -> entered.countDown(); gate.await(10, TimeUnit.SECONDS); -1 }
        val job = async(Dispatchers.Default) { audio.startCapture().collect {} }
        try {
            assertEquals(true, entered.await(5, TimeUnit.SECONDS))
            val start = android.os.SystemClock.elapsedRealtime()
            onScreen { audio.stopCapture() }
            if (timeOnly) assertEquals(true, android.os.SystemClock.elapsedRealtime() - start < 500)
            else assertEquals(true, eventually { job.isCompleted })
        } finally { gate.countDown(); job.cancel() }
    }

    @Test fun selectionDuringStartIsApplied(): Unit = runBlocking {
        val audio = AndroidAudioCapture(context)
        val gate = CountDownLatch(1)
        val entered = CountDownLatch(1)
        val applied = AtomicInteger(-1)
        val (device, input) = audio.inputs().first { it.second.portType == AudioPortType.BuiltInMic }
        withContext(Dispatchers.Main) { audio.prepareSession(null) }
        audio.startRecording = { entered.countDown(); gate.await(8, TimeUnit.SECONDS); it.startRecording() }
        audio.prefer = { _, chosen -> applied.set(chosen.id) }
        val job = async(Dispatchers.Default) { audio.startCapture().collect {} }
        try {
            assertEquals(true, entered.await(5, TimeUnit.SECONDS))
            applied.set(-1)
            onScreen { audio.selectInput(input.uid) }
            gate.countDown()
            assertEquals(true, eventually { applied.get() == device.id })
        } finally { gate.countDown(); audio.stopCapture(); job.cancel() }
    }

    private fun recordingTest(body: (AndroidAudioCapture, AtomicInteger, MutableList<Boolean>) -> Unit): Unit = runBlocking {
        val audio = AndroidAudioCapture(context)
        val starts = AtomicInteger()
        val events = CopyOnWriteArrayList<Boolean>()
        audio.startRecording = { it.startRecording(); starts.incrementAndGet() }
        audio.onInterruption = { events += it }
        audio.audioMode = { AudioManager.MODE_IN_COMMUNICATION }
        audio.currentSilence = { null }
        audio.otherRecording = { false }
        val reading = CountDownLatch(1)
        audio.readChunk = { _, samples ->
            reading.countDown()
            Thread.sleep(25)
            samples.fill(0)
            samples.size
        }
        val job = async(Dispatchers.Default) { audio.startCapture().collect {} }
        try {
            assertEquals(true, reading.await(5, TimeUnit.SECONDS))
            body(audio, starts, events)
        } finally {
            onScreen { audio.closeInterruptions(); audio.stopCapture() }
            job.cancel()
        }
    }

    @Test fun currentSoundWinsEvenWithAnotherRecorder() = recordingTest { audio, starts, events ->
        audio.otherRecording = { true }
        onScreen { audio.silencedChanged(true) }
        audio.readChunk = { _, samples -> Thread.sleep(25); samples.fill(1); samples.size }
        assertEquals(true, eventually { events.lastOrNull() == false })
        assertEquals(1, starts.get())
    }

    @Test fun secondCallRejectsReadAlreadyUnderway() = recordingTest { audio, starts, events ->
        val entered = CountDownLatch(1)
        val resume = CountDownLatch(1)
        audio.readChunk = { _, samples ->
            samples.fill(0)
            if (starts.get() == 2 && entered.count > 0) {
                entered.countDown()
                resume.await(5, TimeUnit.SECONDS)
                samples.fill(1)
            }
            Thread.sleep(25)
            samples.size
        }
        onScreen { audio.silencedChanged(true); audio.requestFreshRecorder() }
        try {
            assertEquals(true, entered.await(4, TimeUnit.SECONDS))
            audio.audioMode = { AudioManager.MODE_IN_CALL }
            onScreen { audio.silencedChanged(true) }
        } finally { resume.countDown() }
        Thread.sleep(500)
        assertEquals(listOf(true), events.toList())
    }

    @Test fun secondTapKeepsOpeningUntilSoundArrives() = recordingTest { audio, starts, events ->
        val opening = CountDownLatch(1)
        val release = CountDownLatch(1)
        audio.beforeOpen = { opening.countDown(); release.await(5, TimeUnit.SECONDS) }
        try {
            onScreen { audio.silencedChanged(true); audio.requestFreshRecorder() }
            assertEquals(true, opening.await(3, TimeUnit.SECONDS))
            onScreen { audio.requestFreshRecorder() }
            assertEquals(listOf(true), events.toList())
            audio.readChunk = { _, samples -> Thread.sleep(25); samples.fill(42); samples.size }
        } finally { release.countDown() }
        assertEquals(true, eventually { events.lastOrNull() == false })
        assertEquals(2, starts.get())
    }

    @Test fun automaticOpenRechecksButTapCanStart() = recordingTest { audio, starts, _ ->
        val busy = AtomicBoolean()
        val checks = AtomicInteger()
        audio.otherRecording = { checks.incrementAndGet(); busy.get() }
        audio.beforeOpen = { busy.set(true) }
        onScreen { audio.silencedChanged(true); audio.checkMicrophone() }
        assertEquals(true, eventually { busy.get() })
        Thread.sleep(400)
        assertEquals(1, starts.get())
        val asked = checks.get()
        onScreen { audio.checkMicrophone { free -> if (free) audio.requestFreshRecorder() } }
        assertEquals(true, eventually { starts.get() == 2 })
        assertEquals(asked, checks.get())
    }

    @Test fun threeAutomaticReplacementsThenOnlyATap() = recordingTest { audio, starts, _ ->
        val warnings = AtomicInteger()
        audio.onAttemptsSpent = { warnings.incrementAndGet() }
        onScreen { audio.silencedChanged(true) }
        Thread.sleep(16_000)
        assertEquals(4, starts.get())
        assertEquals(1, warnings.get())
        onScreen { audio.checkMicrophone { free -> if (free) audio.requestFreshRecorder() } }
        assertEquals(true, eventually { starts.get() == 5 })
    }

    @Test fun cleanReportNeedsAFollowingRead() = recordingTest { audio, starts, events ->
        val entered = CountDownLatch(1)
        val resume = CountDownLatch(1)
        audio.otherRecording = { true }
        audio.readChunk = { _, samples ->
            entered.countDown()
            resume.await(6, TimeUnit.SECONDS)
            Thread.sleep(25)
            samples.fill(0)
            samples.size
        }
        try {
            assertEquals(true, entered.await(3, TimeUnit.SECONDS))
            onScreen { audio.silencedChanged(true) }
            audio.currentSilence = { false }
            onScreen { audio.refreshInputs() }
            Thread.sleep(400)
            assertEquals(listOf(true), events.toList())
        } finally { resume.countDown() }
        assertEquals(true, eventually { events.lastOrNull() == false })
        assertEquals(1, starts.get())
    }

    @Test fun oneInputRefreshSurvivesAFullPool() {
        val audio = AndroidAudioCapture(context)
        val entered = CountDownLatch(3)
        val release = CountDownLatch(1)
        val count = AtomicInteger()
        audio.inputs = {
            count.incrementAndGet()
            entered.countDown()
            release.await(6, TimeUnit.SECONDS)
            emptyList()
        }
        try {
            onScreen { repeat(3) { audio.refreshInputs() } }
            assertEquals(true, entered.await(3, TimeUnit.SECONDS))
            onScreen { repeat(10) { audio.refreshInputs() } }
        } finally { release.countDown() }
        assertEquals(true, eventually { count.get() == 4 })
        instrumentation.waitForIdleSync()
        assertEquals(4, count.get())
    }

    @Test fun newestInputsWin() {
        val audio = AndroidAudioCapture(context)
        val device = audio.inputs().first()
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        audio.inputs = {
            if (entered.count > 0) {
                entered.countDown()
                release.await(6, TimeUnit.SECONDS)
                emptyList()
            } else listOf(device)
        }
        try {
            onScreen { audio.refreshInputs() }
            assertEquals(true, entered.await(3, TimeUnit.SECONDS))
            onScreen { audio.refreshInputs() }
            assertEquals(true, eventually { audio.selectedInputUID == device.second.uid })
        } finally { release.countDown() }
        Thread.sleep(400)
        assertEquals(device.second.uid, audio.selectedInputUID)
    }

    @Test fun waitBrieflyForStopButNeverForReader() = recordingTest { audio, starts, _ ->
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        audio.stopRecording = { entered.countDown(); release.await(5, TimeUnit.SECONDS); it.stop() }
        try {
            onScreen { audio.requestFreshRecorder() }
            assertEquals(true, entered.await(3, TimeUnit.SECONDS))
            Thread.sleep(200)
            assertEquals(1, starts.get())
            assertEquals(true, eventually { starts.get() == 2 })
        } finally { release.countDown() }
    }

    @Test fun modeNeverReadOnScreen() = recordingTest { audio, _, _ ->
        val blocked = AtomicBoolean(false)
        val queries = AtomicInteger()
        audio.audioMode = {
            if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) blocked.set(true)
            queries.incrementAndGet()
            AudioManager.MODE_NORMAL
        }
        for (sdk in listOf(26, 28)) {
            val before = queries.get()
            onScreen {
                audio.sdk = sdk
                assertEquals(true, audio.silenceIsCall())
                audio.callInProgress
            }
            assertEquals(true, eventually { queries.get() > before })
        }
        assertEquals(false, blocked.get())
    }

    @Test fun silencedReplacementNeedsRealSamples(): Unit = runBlocking {
        val audio = AndroidAudioCapture(context)
        val starts = AtomicInteger()
        val audible = AtomicBoolean(false)
        val events = CopyOnWriteArrayList<Boolean>()
        audio.onInterruption = { events += it }
        audio.audioMode = { AudioManager.MODE_IN_COMMUNICATION }
        audio.currentSilence = { true }
        audio.startRecording = { it.startRecording(); starts.incrementAndGet() }
        audio.readChunk = { _, samples ->
            Thread.sleep(30)
            samples.fill(if (audible.get()) 42 else 0)
            samples.size
        }
        val job = async(Dispatchers.Default) { audio.startCapture().collect {} }
        try {
            assertEquals(true, eventually { events.firstOrNull() == true })
            assertEquals(true, eventually { starts.get() > 1 })
            Thread.sleep(300)
            assertEquals(listOf(true), events.toList())
            audible.set(true)
            assertEquals(true, eventually { events.toList() == listOf(true, false) })
        } finally {
            audio.closeInterruptions()
            audio.stopCapture()
            job.cancel()
        }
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
                capture.checkMicrophone { free ->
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
        capture.sdk = 28
        capture.readChunk = { _, samples ->
            Thread.sleep(50)
            samples.fill(if (mode.get() == AudioManager.MODE_IN_CALL) 0 else 42)
            samples.size
        }
        withContext(Dispatchers.Main) { capture.prepareSession(null) }
        val recording = CompletableDeferred<Unit>()
        val heard = async(Dispatchers.Default) { capture.startCapture().onEach { recording.complete(Unit) }.toList() }
        withTimeout(10_000) { recording.await() }
        var answer = false
        instrumentation.runOnMainSync {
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
