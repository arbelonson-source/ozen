package com.arbelonson.ozen

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.EngineAvailability
import com.arbelonson.ozen.core.EnginePreparationProgress
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.TranscriptToken
import com.arbelonson.ozen.core.TranscriptionEngine
import com.arbelonson.ozen.core.TranscriptionEngineKind
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ListeningRestartDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext
    private val app = context.applicationContext as OzenApplication
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val notifyBefore = app.settings.current.value.notifyWhenInBackground
    private val now = 1_800_000_000.0
    private val resumed = ArrayList<Context>()

    private class Store(private var value: String?) : ListeningRecordStore {
        override fun read(): String? = value

        override fun write(value: String) {
            this.value = value
        }

        override fun clear() {
            value = null
        }
    }

    private fun live() = Store(ListeningCut.encode(ListeningCut.Record(now - 7_200, now - 3_600, 1)))

    private fun noticesUp(): Int = manager.activeNotifications.count { it.notification.extras.getString(Notification.EXTRA_TITLE) == ListeningRestart.Notice(now).title() }

    @Before
    fun setUp() {
        app.settings.change { it.notifyWhenInBackground = true }
        manager.cancelAll()
    }

    @After
    fun restore() {
        manager.cancelAll()
        app.settings.change { it.notifyWhenInBackground = notifyBefore }
    }

    @Test
    fun listeningLeftOnBeforeAndroid11IsTakenUpAgainWithoutANotice() {
        ListeningRestart.tell(context, live(), now, sdk = 29) { resumed += it }
        assertEquals(1, resumed.size)
        Thread.sleep(500)
        assertEquals(0, noticesUp())
    }

    @Test
    fun fromAndroid11TheNoticeIsPostedAndNothingStarts() {
        ListeningRestart.tell(context, live(), now, sdk = 30) { resumed += it }
        assertEquals(0, resumed.size)
        waitFor { noticesUp() == 1 }
        assertEquals(1, noticesUp())
    }

    @Test
    fun captionsResumingAfterTwoDaysClearTheRestartWarningEvenWithoutACard() = checkResuming(soundsOnly = false)

    @Test
    fun soundsResumingAfterTwoDaysClearTheRestartWarningEvenWithoutACard() = checkResuming(soundsOnly = true)

    private class ListeningEngine : TranscriptionEngine {
        override val kind = TranscriptionEngineKind.AppleSpeech

        override suspend fun prepare(languageCode: String, progress: (EnginePreparationProgress) -> Unit) = EngineAvailability.Available

        override fun stream(languageCode: String, audio: Flow<FloatArray>): Flow<TranscriptToken> = flow { audio.collect {} }
    }

    private fun checkResuming(soundsOnly: Boolean) = runBlocking {
        val at = System.currentTimeMillis() / 1_000.0
        val stopped = at - 2 * 86_400
        val records = Store(ListeningCut.encode(ListeningCut.Record(stopped - 60, stopped, 1)))
        ListeningRestart.tell(context, records, at, sdk = 30)
        waitFor { noticesUp() == 1 }
        assertEquals(1, noticesUp())
        val key = manager.activeNotifications.single { it.notification.extras.getString(Notification.EXTRA_TITLE) == ListeningRestart.Notice(at).title() }.key
        fun warningShowing() = manager.activeNotifications.any { it.key == key }
        val settings = app.settings.current.value.copy().apply {
            engine = TranscriptionEngineKind.AppleSpeech
            soundAlerts = soundAlerts.copy(isEnabled = true)
        }
        val session = withContext(Dispatchers.Main) {
            CaptionSession(
                context, app.settings, app.homeServerCode, app.cloudKeys, ClipAudio(FloatArray(0)),
                historyFolder = File(context.cacheDir, "restart-history"),
                listeningRecords = records,
                soundsOnlyChoice = object : SoundsOnlyStore { override var chosen = false },
            ).apply { builtInEngineOverride = { ListeningEngine() } }
        }
        try {
            assertNull(session.listeningCut.value)
            assertTrue(warningShowing())
            withContext(Dispatchers.Main) {
                if (soundsOnly) {
                    session.pipeline.listenForSoundsOnly(settings)
                    assertTrue(session.pipeline.isListeningForSoundsOnly)
                } else {
                    session.pipeline.start(settings)
                    assertEquals(PipelinePhase.Listening, session.pipeline.phase)
                }
            }
            waitFor { !warningShowing() }
            assertFalse(warningShowing())
        } finally {
            withContext(Dispatchers.Main) { session.close() }
        }
    }

    @Test
    fun listeningPausedByHandIsNotTakenUpAgainBeforeAndroid11AndTheNoticeIsPosted() {
        ListeningRestart.tell(context, live(), now, sdk = 29, pausedByHand = { true }) { resumed += it }
        assertEquals(0, resumed.size)
        waitFor { noticesUp() == 1 }
        assertEquals(1, noticesUp())
    }

    @Test
    fun listeningStoppedBeforeTheRestartIsNotTakenUp() {
        ListeningRestart.tell(context, Store(null), now, sdk = 29) { resumed += it }
        assertEquals(0, resumed.size)
        assertEquals(0, noticesUp())
    }

    @Test
    fun aStartThePhoneRefusesFallsBackToTheNotice() {
        ListeningRestart.tell(context, live(), now, sdk = 29) { throw IllegalStateException("refused") }
        waitFor { noticesUp() == 1 }
        assertEquals(1, noticesUp())
    }

    @Test
    fun aRestartRefusedBecauseListeningWasPausedByHandEndsTheServiceWithoutOzenCrashing() {
        val hand = PreferencesHandPauseStore(context)
        val pausedBefore = hand.pausedAt
        hand.pausedAt = System.currentTimeMillis()
        val journal = File(context.filesDir, CaptionSession.JOURNAL_FILE)
        val refusals = { journal.takeIf { it.exists() }?.readLines()?.count { it.endsWith("Captions not started again: they were paused by hand") } ?: 0 }
        val before = refusals()
        try {
            ListeningService.resumeAfterRestart(context)
            waitFor(10_000) { refusals() > before }
            assertTrue("the restart never reached the service", refusals() > before)
            waitFor { !ListeningService.running }
            Thread.sleep(2_000)
            assertFalse("the service stayed up after the refused restart", ListeningService.running)
        } finally {
            hand.pausedAt = pausedBefore
        }
    }

    private fun waitFor(millis: Long = 3_000, done: () -> Boolean) {
        val deadline = System.currentTimeMillis() + millis
        while (!done() && System.currentTimeMillis() < deadline) Thread.sleep(50)
    }
}
