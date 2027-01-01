package com.arbelonson.ozen

import android.app.NotificationManager
import android.media.AudioManager
import androidx.test.ext.junit.runners.AndroidJUnit4
import java.io.File
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.AudioPermission
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.StoppedCaptionsNotice
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.whisper.PreferencesMarkerStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ServiceRestartDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val app = context.applicationContext as OzenApplication
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val before: AppSettings = app.settings.current.value.copy()
    private val heavy = "ggml-ivrit-large-v3-turbo.bin"

    @Before
    fun setUp() {
        app.settings.change {
            it.hasCompletedOnboarding = true
            it.engine = TranscriptionEngineKind.WhisperKit
            it.spokenLanguage = UILanguage.Hebrew
            it.phoneModelFile = heavy
            it.notifyWhenInBackground = true
        }
        manager.cancelAll()
        waitUntil { stoppedNotice() == null }
        assertNull("a previous session left a notification", stoppedNotice())
        app.captions.appIsActive = false
    }

    @After
    fun restore() {
        PreferencesMarkerStore(app).clear()
        app.captions.checkLoadMarker()
        app.captions.dismissLoadCrash()
        app.settings.change {
            it.engine = before.engine
            it.spokenLanguage = before.spokenLanguage
            it.phoneModelFile = before.phoneModelFile
            it.notifyWhenInBackground = before.notifyWhenInBackground
        }
        manager.cancelAll()
        waitUntil { stoppedNotice() == null }
        assertNull("the notification was still active after cleanup", stoppedNotice())
    }

    private fun stoppedNotice() = manager.activeNotifications.firstOrNull { it.tag == StoppedCaptionsNotice.IDENTIFIER }

    @Test
    fun stuckOutsideAnInterruptionAppearsAtFifteenSecondsAndClears(): Unit = runBlocking {
        val work = File(context.cacheDir, "blocked-audio").apply { mkdirs() }
        val audio = AndroidAudioCapture(context)
        val entered = java.util.concurrent.atomic.AtomicInteger()
        val release = java.util.concurrent.CountDownLatch(1)
        audio.beforeOpen = {
            entered.incrementAndGet()
            release.await(30, java.util.concurrent.TimeUnit.SECONDS)
        }
        lateinit var session: CaptionSession
        instrumentation.runOnMainSync {
            session = CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                audio,
                historyFolder = File(work, "history"),
            )
        }
        val stuck = PhasePresentation.MicrophoneReply.Stuck
        try {
            repeat(3) { index ->
                val job = async(Dispatchers.Default) { audio.startCapture().collect {} }
                waitUntil { entered.get() > index }
                assertEquals(index + 1, entered.get())
                audio.stopCapture()
                job.cancel()
            }
            Thread.sleep(14_000)
            assertFalse(CaptionState.screen.value.microphoneReply == stuck)
            waitUntil { CaptionState.screen.value.microphoneReply == stuck }
            val screen = CaptionState.screen.value
            assertEquals(stuck, screen.microphoneReply)
            assertFalse(screen.interruptedBySystem)
            assertEquals(screen.copy(microphoneReply = null).status.title, screen.status.title)
            val failed = screen.copy(phase = PipelinePhase.Failed(PipelineFailure(PipelineFailure.Kind.AudioSessionFailed, "")))
            assertTrue(failed.status.detail != failed.copy(microphoneReply = null).status.detail)
            release.countDown()
            waitUntil { CaptionState.screen.value.microphoneReply == null }
            assertNull(CaptionState.screen.value.microphoneReply)
        } finally {
            release.countDown()
            instrumentation.runOnMainSync { session.close() }
        }
    }

    @Test fun blockedServiceDoesNotTakeAwayPause() {
        val screen = CaptionScreenState(phase = PipelinePhase.Listening)
        assertEquals(screen.status.action, screen.copy(microphoneReply = PhasePresentation.MicrophoneReply.Stuck).status.action)
    }

    @Test fun soundAlertsDuringCallKeepServiceAndCancelCaptionTap() = waitingAlerts(stopDuringCall = true)
    @Test fun soundAlertsResumeWithoutCaptions() = waitingAlerts(stopDuringCall = false)

    @Test fun parkedAlertsKeepTheirServiceUntilTheOtherRecorderLeaves() =
        waitingAlerts(stopDuringCall = false, park = true)

    @Test fun parkedRoomAlertsDoNotAuthorizeCaptionsAfterSharing() {
        val source = context.getSharedPreferences("ozen-caption-source", 0)
        source.edit().putBoolean("playback", true).commit()
        try {
            waitingAlerts(stopDuringCall = false, park = true, afterSharing = true)
        } finally {
            source.edit().remove("playback").remove("microphone-notice").commit()
        }
    }

    private fun waitingAlerts(stopDuringCall: Boolean, park: Boolean = false, afterSharing: Boolean = false) {
        instrumentation.uiAutomation.grantRuntimePermission(context.packageName, android.Manifest.permission.RECORD_AUDIO)
        val work = File(context.cacheDir, "waiting-alerts").apply { mkdirs() }
        val audio = AndroidAudioCapture(context)
        audio.audioMode = { AudioManager.MODE_IN_CALL }
        lateinit var session: CaptionSession
        instrumentation.runOnMainSync {
            val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
            settings.change { it.soundAlerts = it.soundAlerts.copy(isEnabled = true) }
            session = CaptionSession(
                context, settings,
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                audio, historyFolder = File(work, "history"),
            )
            audio.silencedChanged(true)
            if (afterSharing) {
                session.listen(afterRestart = true)
            } else {
                session.listen()
                session.listenForSoundsOnly()
            }
        }
        try {
            waitUntil { session.pipeline.soundsOnlyWaitsForCall }
            assertTrue(session.pipeline.soundsOnlyWaitsForCall)
            assertNull(CaptionState.screen.value.microphoneReply)
            if (stopDuringCall) {
                Thread.sleep(5_300)
            } else {
                audio.audioMode = { AudioManager.MODE_NORMAL }
                val busy = java.util.concurrent.atomic.AtomicBoolean()
                if (park) audio.beforeOpen = { busy.set(true) }
                audio.otherRecording = { busy.get() }
                audio.readChunk = { _, samples -> Thread.sleep(100); samples.fill(50); samples.size }
                instrumentation.runOnMainSync { audio.checkMicrophone() }
                if (park) {
                    waitUntil { audio.waitingForMicrophone }
                    assertTrue(audio.waitingForMicrophone)
                    assertTrue(session.pipeline.soundsOnlyChosen)
                    assertFalse(ServiceKeepAlive.ends(CaptionState.screen.value))
                    audio.beforeOpen = {}
                    busy.set(false)
                }
                waitUntil { !CaptionState.screen.value.interruptedBySystem }
                assertFalse(CaptionState.screen.value.interruptedBySystem)
                assertTrue(session.pipeline.isListeningForSoundsOnly)
                assertEquals(PipelinePhase.Idle, session.pipeline.phase)
                if (afterSharing) {
                    assertTrue(audio.needsCaptionSource)
                    assertTrue(CaptionState.screen.value.needsCaptionSource)
                    assertFalse(audio.capturingPlayback)
                }
            }
            assertFalse(ServiceKeepAlive.ends(CaptionState.screen.value))
            instrumentation.runOnMainSync { session.stopFromNotification() }
            assertFalse(session.pipeline.soundsOnlyWaitsForCall)
            assertTrue(ServiceKeepAlive.ends(CaptionState.screen.value))
        } finally { instrumentation.runOnMainSync { session.close() } }
    }

    @Test
    fun tapWhileCallHoldsMicrophoneAnswersImmediately() {
        val work = File(context.cacheDir, "call-retry").apply { mkdirs() }
        val audio = AndroidAudioCapture(context)
        var mode = AudioManager.MODE_IN_CALL
        audio.audioMode = { mode }
        lateinit var session: CaptionSession
        lateinit var before: String
        lateinit var after: CaptionScreenState
        instrumentation.runOnMainSync {
            session = CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                audio,
                historyFolder = File(work, "history"),
            )
            audio.silencedChanged(true)
            before = CaptionState.screen.value.status.title
            session.listen()
            after = CaptionState.screen.value
        }
        try {
            assertFalse("pending start lost its foreground service", ServiceKeepAlive.ends(after))
            assertTrue(after.status.title, before != after.status.title)
            assertTrue(after.interruptedBySystem)
            assertEquals(PipelinePhase.Idle, after.phase)
            waitUntil { CaptionState.screen.value.status.title != after.status.title }
            val busy = CaptionState.screen.value
            assertTrue(busy.status.title != after.status.title)
            assertTrue(busy.interruptedBySystem)
            assertEquals(PipelinePhase.Idle, busy.phase)
            assertTrue("busy must release the idle service", ServiceKeepAlive.ends(busy))
            instrumentation.runOnMainSync {
                session.listen()
                after = CaptionState.screen.value
                mode = AudioManager.MODE_NORMAL
                audio.silencedChanged(false)
                mode = AudioManager.MODE_IN_CALL
                audio.silencedChanged(true)
            }
            assertTrue(after.status.title != busy.status.title)
            Thread.sleep(500)
            assertTrue(CaptionState.screen.value.interruptedBySystem)
            assertEquals(PipelinePhase.Idle, CaptionState.screen.value.phase)
            instrumentation.runOnMainSync { mode = AudioManager.MODE_NORMAL }
            waitUntil { !CaptionState.screen.value.interruptedBySystem }
            assertFalse(CaptionState.screen.value.interruptedBySystem)
        } finally {
            instrumentation.runOnMainSync {
                audio.silencedChanged(false)
                session.close()
            }
        }
    }

    @Test
    fun aRestartAfterTheAppWasEndedDuringModelLoadDoesNotListenAndTellsHerCaptionsStopped() {
        PreferencesMarkerStore(app).write("loading $heavy")
        app.captions.checkLoadMarker()
        assertFalse(app.captions.mayStartCaptions())
        val listen = app.captions.resumeAfterRestart()
        assertFalse(listen)
        assertEquals("the next start would not know the model didn't load", "loading $heavy", PreferencesMarkerStore(app).read())
        assertEquals(PipelinePhase.Idle, app.captions.pipeline.phase)
        val until = System.currentTimeMillis() + 5_000
        while (stoppedNotice() == null && System.currentTimeMillis() < until) Thread.sleep(100)
        assertTrue("no stopped-captions notice", stoppedNotice() != null)

        app.captions.appIsActive = true
        val gone = System.currentTimeMillis() + 5_000
        while (stoppedNotice() != null && System.currentTimeMillis() < gone) Thread.sleep(100)
        assertNull("the notice stayed with the app open", stoppedNotice())
        app.captions.appIsActive = false
        Thread.sleep(1_000)
        assertNull("the notice came back after the app was left", stoppedNotice())
    }

    @Test
    fun aRestartSpeaksTheChosenAppLanguageNotTheDefaultOfAFreshProcess() {
        val languageBefore = Localization.language
        app.settings.change { it.appLanguage = AppLanguage.English }
        Localization.language = UILanguage.Hebrew
        try {
            PreferencesMarkerStore(app).clear()
            app.captions.checkLoadMarker()
            assertTrue(app.captions.resumeAfterRestart())
            assertEquals(UILanguage.English, Localization.language)
        } finally {
            Localization.language = languageBefore
            app.settings.change { it.appLanguage = before.appLanguage }
        }
    }

    @Test
    fun aRestartAfterTheAppWasEndedWhileListeningListensAndPostsNoNotice() {
        PreferencesMarkerStore(app).clear()
        app.captions.checkLoadMarker()
        assertTrue(app.captions.mayStartCaptions())
        assertTrue(app.captions.resumeAfterRestart())
        assertNull(stoppedNotice())
    }

    @Test
    fun aRestartRefusedBecauseTheMicrophonePermissionWasTurnedOffSaysSoInTheNoticeAndOnTheScreen() {
        PreferencesMarkerStore(app).clear()
        app.captions.checkLoadMarker()
        val work = File(context.cacheDir, "mic-revoked-test").apply { deleteRecursively(); mkdirs() }
        val denied = object : AudioCapturing by AndroidAudioCapture(context) {
            override suspend fun requestPermission() = AudioPermission.Denied
        }
        val languageBefore = Localization.language
        Localization.language = UILanguage.English
        var session: CaptionSession? = null
        instrumentation.runOnMainSync {
            session = CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                denied,
                historyFolder = File(work, "history"),
            ).also { it.microphoneGranted = { false } }
        }
        val captions = session!!
        try {
            instrumentation.runOnMainSync { captions.foregroundRefused(SecurityException("the microphone permission is off")) }
            val until = System.currentTimeMillis() + 5_000
            while (stoppedNotice() == null && System.currentTimeMillis() < until) Thread.sleep(100)
            val body = stoppedNotice()?.notification?.extras?.getCharSequence(android.app.Notification.EXTRA_TEXT)?.toString()
            assertEquals("Ozen doesn’t have permission to listen. Open the app to fix it.", body)

            instrumentation.runOnMainSync { captions.appIsActive = true }
            val shown = System.currentTimeMillis() + 5_000
            while (captions.pipeline.phase.failure == null && System.currentTimeMillis() < shown) Thread.sleep(100)
            // The screen is told after the phase changes, in the same turn of the main thread.
            instrumentation.runOnMainSync {}
            assertEquals(PipelineFailure.Kind.MicrophonePermissionDenied, captions.pipeline.phase.failure?.kind)
            assertEquals("No microphone access", CaptionState.screen.value.status.title)
        } finally {
            Localization.language = languageBefore
            instrumentation.runOnMainSync {
                captions.appIsActive = false
                captions.close()
            }
        }
    }

    private fun withMicrophoneOffSession(granted: Boolean = false, body: (CaptionSession) -> Unit) {
        PreferencesMarkerStore(app).clear()
        app.captions.checkLoadMarker()
        val work = File(context.cacheDir, "mic-off-once-test").apply { deleteRecursively(); mkdirs() }
        val denied = object : AudioCapturing by AndroidAudioCapture(context) {
            override suspend fun requestPermission() = AudioPermission.Denied
        }
        val languageBefore = Localization.language
        Localization.language = UILanguage.English
        var session: CaptionSession? = null
        instrumentation.runOnMainSync {
            session = CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                denied,
                historyFolder = File(work, "history"),
            ).also { it.microphoneGranted = { granted } }
        }
        val captions = session!!
        try {
            body(captions)
        } finally {
            Localization.language = languageBefore
            instrumentation.runOnMainSync {
                captions.appIsActive = false
                captions.close()
            }
        }
    }

    private fun waitUntil(what: () -> Boolean) {
        val until = System.currentTimeMillis() + 5_000
        while (!what() && System.currentTimeMillis() < until) Thread.sleep(100)
    }

    @Test
    fun theMicrophoneNoticeIsNotPostedASecondTimeAfterSheOpenedTheAppAndSawTheRedScreen() {
        withMicrophoneOffSession { captions ->
            instrumentation.runOnMainSync { captions.foregroundRefused(SecurityException("the microphone permission is off")) }
            waitUntil { stoppedNotice() != null }
            assertTrue(stoppedNotice() != null)

            instrumentation.runOnMainSync { captions.appIsActive = true }
            waitUntil { captions.pipeline.phase.failure != null }
            assertEquals(PipelineFailure.Kind.MicrophonePermissionDenied, captions.pipeline.phase.failure?.kind)
            manager.cancelAll()

            instrumentation.runOnMainSync { captions.appIsActive = false }
            Thread.sleep(2_000)
            assertNull(stoppedNotice())
        }
    }

    // The captions publish at every word, and each publish asked whether the
    // microphone is allowed (a call into the system on Android 8 to 10) and
    // twice for the phone's audio mode. The first counts only after a refused
    // restart, the second only while something holds the captions.
    @Test
    fun aWordChecksPermissionOrTheModeSnapshotOnlyWhenItMatters() {
        PreferencesMarkerStore(app).clear()
        app.captions.checkLoadMarker()
        val work = File(context.cacheDir, "per-word-test").apply { deleteRecursively(); mkdirs() }
        val audio = AndroidAudioCapture(context)
        var modeAsked = 0
        audio.modeSnapshot = {
            modeAsked += 1
            false
        }
        var permissionAsked = 0
        var session: CaptionSession? = null
        instrumentation.runOnMainSync {
            session = CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))).apply {
                    // This fake refusal measures permission reads. It must not
                    // post a real notice that the next restart test can see.
                    change { it.notifyWhenInBackground = false }
                },
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                audio,
                historyFolder = File(work, "history"),
            ).also {
                it.microphoneGranted = {
                    permissionAsked += 1
                    true
                }
            }
        }
        val captions = session!!
        val words = { count: Int -> instrumentation.runOnMainSync { repeat(count) { captions.pipeline.onCaptionsChanged?.invoke() } } }
        try {
            instrumentation.runOnMainSync {
                captions.appIsActive = true
                permissionAsked = 0
                modeAsked = 0
            }
            words(100)
            assertEquals("asked of the system for 100 words: the microphone permission, the audio mode", listOf(0, 0), listOf(permissionAsked, modeAsked))

            instrumentation.runOnMainSync { audio.onInterruption?.invoke(true) }
            modeAsked = 0
            words(1)
            assertTrue("an interruption no longer asks whether it is a call", modeAsked > 0)
            instrumentation.runOnMainSync { audio.onInterruption?.invoke(false) }

            instrumentation.runOnMainSync { captions.foregroundRefused(SecurityException("the phone refused the service")) }
            permissionAsked = 0
            words(1)
            assertTrue("a refused restart no longer asks whether the microphone is allowed", permissionAsked > 0)
        } finally {
            instrumentation.runOnMainSync {
                captions.appIsActive = false
                captions.close()
            }
        }
    }

    // Each word worked out why captions stopped twice, once for the
    // listening record and once for the stopped-captions notice, and during
    // an interruption each time asked the system for the phone's audio mode.
    @Test
    fun aWordDuringAnInterruptionWorksOutWhyCaptionsStoppedOnce() {
        PreferencesMarkerStore(app).clear()
        app.captions.checkLoadMarker()
        val work = File(context.cacheDir, "stopped-cause-test").apply { deleteRecursively(); mkdirs() }
        val audio = AndroidAudioCapture(context)
        var modeAsked = 0
        audio.modeSnapshot = {
            modeAsked += 1
            false
        }
        var session: CaptionSession? = null
        instrumentation.runOnMainSync {
            session = CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                audio,
                historyFolder = File(work, "history"),
            )
        }
        val captions = session!!
        try {
            instrumentation.runOnMainSync {
                captions.appIsActive = true
                audio.onInterruption?.invoke(true)
            }
            instrumentation.runOnMainSync {
                modeAsked = 0
                repeat(100) { captions.pipeline.onCaptionsChanged?.invoke() }
            }
            assertEquals("the audio mode asked for 100 words during an interruption", 100, modeAsked)
        } finally {
            instrumentation.runOnMainSync {
                audio.onInterruption?.invoke(false)
                captions.appIsActive = false
                captions.close()
            }
        }
    }

    @Test
    fun aRefusalThatArrivesWhileTheAppIsOnScreenWithTheMicrophoneAllowedIsToldAtOnce() {
        withMicrophoneOffSession(granted = true) { captions ->
            instrumentation.runOnMainSync { captions.appIsActive = true }
            instrumentation.runOnMainSync { captions.foregroundRefused(SecurityException("the phone refused the service")) }
            waitUntil { stoppedNotice() != null }
            assertTrue(stoppedNotice() != null)
        }
    }
}
