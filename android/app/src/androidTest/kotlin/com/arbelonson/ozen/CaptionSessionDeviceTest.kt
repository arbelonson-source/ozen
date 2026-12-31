package com.arbelonson.ozen

import android.Manifest
import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.PowerManager
import android.os.StrictMode
import android.os.SystemClock
import android.util.Log
import android.view.accessibility.AccessibilityEvent
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AlertVibration
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.AwaySoundRecord
import com.arbelonson.ozen.core.BackupModelStatus
import com.arbelonson.ozen.core.BatteryWarning
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.HistoryRetention
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.NetworkConditions
import com.arbelonson.ozen.core.OnDeviceWhisperEngine
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.ProblemAudioStore
import com.arbelonson.ozen.core.ReleaseFileFetching
import com.arbelonson.ozen.core.SavedSegment
import com.arbelonson.ozen.core.SavedSpeaker
import com.arbelonson.ozen.core.SessionJournal
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.core.StoppedCaptionsNotice
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.TranscriptSessionRecord
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.WhisperModelCatalog
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.WordFixes
import com.arbelonson.ozen.core.tr
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.lang.ref.WeakReference
import java.net.URI
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread
import kotlin.math.PI
import kotlin.math.sin
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CaptionSessionDeviceTest {
    private val context = InstrumentationRegistry.getInstrumentation().targetContext

    @Test
    fun aRecordedLectureBecomesCaptionsOnTheScreenThroughTheWholeApp() = runBlocking {
        val folder = File(context.filesDir, "device-test")
        val clip = File(folder, "clip.wav")
        val reference = File(folder, "clip.txt")
        val model = File(context.filesDir, CaptionSession.MODEL_FILE)
        assumeTrue(
            "put clip.wav and clip.txt in ${folder.path} and the model at ${model.path}",
            clip.exists() && reference.exists() && model.exists(),
        )
        val work = File(context.cacheDir, "caption-session-test").apply { deleteRecursively(); mkdirs() }
        val samples = DeviceClips.readWav(clip)
        val audio = ClipAudio(samples, after = roomTone(samples))
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                audio,
                historyFolder = File(work, "history"),
            )
        }
        val started = SystemClock.elapsedRealtime()
        withContext(Dispatchers.Main) { session.listen() }
        val said = reference.readText()
        while (SystemClock.elapsedRealtime() - started < 600_000) {
            delay(1_000)
            val now = CaptionState.screen.value
            if (now.phase is PipelinePhase.Failed) break
            val finished = now.lines.filter { it.isFinal }.joinToString(" ") { it.text }
            if (audio.fedAll && DeviceClips.wordErrorRate(said, finished) < 0.35) break
        }
        val seconds = (SystemClock.elapsedRealtime() - started) / 1000.0
        withContext(Dispatchers.Main) { session.close() }
        val screen = CaptionState.screen.value
        val heard = screen.lines.filter { it.isFinal }.joinToString(" ") { it.text }
        val wrong = DeviceClips.wordErrorRate(said, heard)
        Log.i("OzenSession", "%.1f s, phase %s, %d lines, %.0f%% words wrong | %s".format(seconds, screen.phase, screen.lines.size, wrong * 100, heard))
        assertTrue("the pipeline stopped: ${screen.phase}", screen.phase !is PipelinePhase.Failed)
        assertTrue("%.0f%% of the words wrong: $heard".format(wrong * 100), wrong < 0.35)
        val history = TranscriptHistoryStore(File(work, "history"))
        val conversation = history.listSummaries().single()
        assertNotNull("captions stopped, so the conversation has an end", conversation.endedAt)
        val kept = history.load(conversation.id)!!.segments.joinToString(" ") { it.text }
        assertTrue("History kept: $kept", DeviceClips.wordErrorRate(said, kept) < 0.35)
    }

    @Test
    fun aConversationCutOffMinutesBeforeTheAppOpenedIsOfferedUntilTakenAwayAndOneFromHoursAgoIsNot() = runBlocking {
        val work = File(context.cacheDir, "recent-conversation-test").apply { deleteRecursively(); mkdirs() }
        val history = TranscriptHistoryStore(File(work, "history"))
        val now = System.currentTimeMillis() / 1_000.0
        fun saved(text: String, endedAt: Double) = TranscriptSessionRecord(
            startedAt = endedAt - 60,
            endedAt = endedAt,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = null,
            inputName = null,
            segments = listOf(SavedSegment(UUID.randomUUID(), text, null, null, endedAt - 60, true)),
        ).also { history.save(it) }
        saved("From this morning", now - 3 * 3_600)
        val cutOff = saved("The doctor said twice a day", now - 120)
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, SettingsHolder(SettingsStore(File(work, "settings.json"))), HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()), CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)), modelFolder = File(work, "no-model"), historyFolder = File(work, "history"))
        }
        try {
            val offered = withTimeoutOrNull(5_000) { CaptionState.screen.first { it.recentConversation != null } }?.recentConversation
            assertEquals(cutOff.id, offered?.id)
            withContext(Dispatchers.Main) { session.dismissRecentConversation() }
            assertNull(CaptionState.screen.value.recentConversation)

            withContext(Dispatchers.Main) { session.loadRecentConversation() }
            assertEquals(cutOff.id, withTimeoutOrNull(5_000) { CaptionState.screen.first { it.recentConversation != null } }?.recentConversation?.id)
            withContext(Dispatchers.Main) { session.savedConversations.delete(cutOff.id) }
            assertNull(CaptionState.screen.value.recentConversation)

            val another = saved("The bus leaves at four", now - 60)
            withContext(Dispatchers.Main) { session.loadRecentConversation() }
            assertEquals(another.id, withTimeoutOrNull(5_000) { CaptionState.screen.first { it.recentConversation != null } }?.recentConversation?.id)
            withContext(Dispatchers.Main) {
                session.loadRecentConversation()
                session.dismissRecentConversation()
            }
            delay(1_000)
            assertNull("taken away while it was being looked for", CaptionState.screen.value.recentConversation)
            withContext(Dispatchers.Main) { session.loadRecentConversation() }
            assertEquals(another.id, withTimeoutOrNull(5_000) { CaptionState.screen.first { it.recentConversation != null } }?.recentConversation?.id)
            withContext(Dispatchers.Main) { session.clearCaptions() }
            assertNull(CaptionState.screen.value.recentConversation)
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
        }
    }

    // History deletes on its own thread, while the caption screen is drawn
    // on the main thread at every word. The screen was changed from
    // History's thread in the middle of whatever the main thread was doing
    // with it, and a word landing meanwhile could close the app.
    @Test
    fun aConversationDeletedInHistoryChangesTheCaptionScreenOnlyOnTheMainThread() = runBlocking {
        val work = File(context.cacheDir, "history-thread-test").apply { deleteRecursively(); mkdirs() }
        val history = TranscriptHistoryStore(File(work, "history"))
        val now = System.currentTimeMillis() / 1_000.0
        val cutOff = TranscriptSessionRecord(
            startedAt = now - 180,
            endedAt = now - 120,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = null,
            inputName = null,
            segments = listOf(SavedSegment(UUID.randomUUID(), "The doctor said twice a day", null, null, now - 180, true)),
        ).also { history.save(it) }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, SettingsHolder(SettingsStore(File(work, "settings.json"))), HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()), CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)), modelFolder = File(work, "no-model"), historyFolder = File(work, "history"))
        }
        val mainFree = CountDownLatch(1)
        try {
            assertEquals(cutOff.id, withTimeoutOrNull(5_000) { CaptionState.screen.first { it.recentConversation != null } }?.recentConversation?.id)
            val mainBusy = CountDownLatch(1)
            Handler(Looper.getMainLooper()).post {
                mainBusy.countDown()
                mainFree.await(10, TimeUnit.SECONDS)
            }
            assertTrue(mainBusy.await(5, TimeUnit.SECONDS))
            val deleting = thread(name = "history") { session.savedConversations.delete(cutOff.id) }
            deleting.join(1_000)
            val offeredMeanwhile = CaptionState.screen.value.recentConversation?.id
            mainFree.countDown()
            deleting.join(10_000)
            assertEquals("History's thread changed the caption screen while the main thread was busy", cutOff.id, offeredMeanwhile)
            assertFalse("the delete never finished", deleting.isAlive)
            assertNull(CaptionState.screen.value.recentConversation)
            assertTrue(history.listSummaries().isEmpty())
        } finally {
            mainFree.countDown()
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
        }
    }

    // History names a conversation on its own thread, and the saving warning
    // the name changed was put on the caption screen from there: read,
    // copied and written back while the main thread did the same at every
    // word, so one of the two changes could be lost.
    @Test
    fun aConversationNamedInHistoryChangesTheCaptionScreenOnlyOnTheMainThread() = runBlocking {
        val work = File(context.cacheDir, "history-name-thread-test").apply {
            File(this, "history").setWritable(true)
            deleteRecursively()
            mkdirs()
        }
        val folder = File(work, "history")
        val now = System.currentTimeMillis() / 1_000.0
        val dinner = TranscriptSessionRecord(
            startedAt = now - 7_200,
            endedAt = now - 7_140,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = null,
            inputName = null,
            segments = listOf(SavedSegment(UUID.randomUUID(), "The doctor said twice a day", null, null, now - 7_200, true)),
        ).also { TranscriptHistoryStore(folder).save(it) }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, SettingsHolder(SettingsStore(File(work, "settings.json"))), HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()), CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)), modelFolder = File(work, "no-model"), historyFolder = folder)
        }
        val mainFree = CountDownLatch(1)
        try {
            withContext(Dispatchers.Main) {}
            assertFalse(CaptionState.screen.value.savingTrouble)
            assertTrue(folder.setWritable(false))
            val mainBusy = CountDownLatch(1)
            Handler(Looper.getMainLooper()).post {
                mainBusy.countDown()
                mainFree.await(10, TimeUnit.SECONDS)
            }
            assertTrue(mainBusy.await(5, TimeUnit.SECONDS))
            var kept = true
            val naming = thread(name = "history") { kept = session.savedConversations.rename(dinner.id, "Dinner") }
            naming.join(1_000)
            val warnedMeanwhile = CaptionState.screen.value.savingTrouble
            mainFree.countDown()
            naming.join(10_000)
            assertFalse("History's thread changed the caption screen while the main thread was busy", warnedMeanwhile)
            assertFalse("the name never finished", naming.isAlive)
            assertFalse("the phone refused the name", kept)
            assertTrue(CaptionState.screen.value.savingTrouble)
        } finally {
            mainFree.countDown()
            folder.setWritable(true)
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
        }
    }

    @Test
    fun aDamagedSettingsFilePutsTheResetNoticeOnTheCaptionScreenAndDismissingItOutlastsASave(): Unit = runBlocking {
        val work = File(context.cacheDir, "reset-notice-test-${UUID.randomUUID()}").apply { mkdirs() }
        var session: CaptionSession? = null
        try {
            val file = File(work, "settings.json").apply { writeText("{not json") }
            val store = SettingsStore(file)
            val settings = SettingsHolder(store)
            val opened = withContext(Dispatchers.Main) {
                CaptionState.clear()
                CaptionSession(
                    context,
                    settings,
                    HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                    CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                    ClipAudio(FloatArray(0)),
                    modelFolder = File(work, "no-model"),
                    historyFolder = File(work, "history"),
                    journalFile = File(work, "journal.log"),
                    problemAudioFolder = File(work, "problem-audio"),
                    awaySoundStore = AwaySoundInMemory(),
                ).also { session = it }
            }
            assertTrue(store.damagedCopy.exists())
            val shown = withTimeoutOrNull(5_000) { CaptionState.screen.first { it.savingTrouble && it.savingTroubleReset } }
            assertNotNull("the reset notice never reached the caption screen", shown)
            assertFalse(shown!!.savingTroubleUnreadable)

            withContext(Dispatchers.Main) { opened.dismissSavingTrouble() }
            assertFalse(CaptionState.screen.value.savingTrouble)

            assertTrue(settings.changeAndSave { it.speechRate = 0.5f })
            InstrumentationRegistry.getInstrumentation().waitForIdleSync()
            assertTrue(file.exists())
            assertFalse(CaptionState.screen.value.savingTrouble)
        } finally {
            withContext(Dispatchers.Main) {
                session?.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    @Test
    fun aBatteryRunningLowWhileTheMicrophoneListensPutsUpTheWarningAndChargingTakesItDown() = runBlocking {
        val work = File(context.cacheDir, "battery-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = "127.0.0.1:9"
        }
        val code = HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()).apply { save("code-for-the-test") }
        val shell = { command: String ->
            ParcelFileDescriptor.AutoCloseInputStream(InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command)).use { it.readBytes() }
        }
        val buzzed = CopyOnWriteArrayList<AlertVibration>()
        val before = Buzz.play
        Buzz.play = { _, vibration, _ -> buzzed += vibration }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, settings, code, CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(16_000 * 120)), modelFolder = File(work, "no-model"), historyFolder = File(work, "history"))
                .also { it.appIsActive = true }
        }
        try {
            shell("dumpsys battery unplug")
            shell("dumpsys battery set level 15")
            delay(1_000)
            assertNull("warned before anything listened", CaptionState.screen.value.battery)
            withContext(Dispatchers.Main) { session.listen() }
            val listening = withTimeoutOrNull(60_000) {
                while (!withContext(Dispatchers.Main) { session.pipeline.isListeningForSoundsOnly }) delay(100)
                true
            }
            assertNotNull("never listened for sounds alone: ${CaptionState.screen.value.phase}", listening)
            shell("dumpsys battery set level 14")
            val warned = withTimeoutOrNull(10_000) { CaptionState.screen.first { it.battery == BatteryWarning.Low(14) } }?.battery
            assertEquals("the banner should follow the level", BatteryWarning.Low(14), warned)
            assertEquals("buzzed $buzzed", listOf(CaptionSession.BATTERY_BUZZ), buzzed.filter { it == CaptionSession.BATTERY_BUZZ })
            delay(12_000)
            assertEquals("the warning went while the captions kept retrying: ${CaptionState.screen.value.phase}", warned, CaptionState.screen.value.battery)
            shell("dumpsys battery set ac 1")
            assertNotNull("charging left the warning up", withTimeoutOrNull(10_000) { CaptionState.screen.first { it.battery == null } })
        } finally {
            Buzz.play = before
            shell("dumpsys battery reset")
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
        }
    }

    @Test
    fun theHomeComputersBackupDownloadsToThePhoneSaysHowFarItGotPicksUpAfterAFailureAndThenIsReady(): Unit = runBlocking {
        val work = File(context.cacheDir, "backup-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = "127.0.0.1:9"
            it.spokenLanguage = UILanguage.English
            it.allowCellularModelDownload = true
        }
        val source = WhisperModelCatalog.phoneModelSource(UILanguage.English)!!
        val half = source.bytes / 2
        val halfway = CountDownLatch(1)
        val goOn = CountDownLatch(1)
        val starts = CopyOnWriteArrayList<Long>()
        val fetcher = object : ReleaseFileFetching {
            override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
                starts += from
                if (from == 0L) {
                    RandomAccessFile(appendingTo, "rw").use { it.setLength(half) }
                    received(half)
                    throw IOException("the connection dropped halfway")
                }
                halfway.countDown()
                goOn.await(30, TimeUnit.SECONDS)
                RandomAccessFile(appendingTo, "rw").use { it.setLength(source.bytes) }
                received(source.bytes - from)
            }

            override fun sha256(file: File): String = source.sha256
        }
        val models = File(work, "models")
        val session = withContext(Dispatchers.Main) {
            CaptionSession(context, settings, HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()), CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)), modelFolder = models, historyFolder = File(work, "history"))
                .also { it.modelFetcher = fetcher }
        }
        try {
            withContext(Dispatchers.Main) { session.refreshBackup() }
            assertNotNull("never looked: ${session.backupStatus.value}", withTimeoutOrNull(10_000) { session.backupStatus.first { it == BackupModelStatus.Missing(575) } })

            withContext(Dispatchers.Main) { session.downloadBackup() }
            assertNotNull("never failed: ${session.backupStatus.value}", withTimeoutOrNull(10_000) { session.backupStatus.first { it == BackupModelStatus.Failed } })

            withContext(Dispatchers.Main) { session.downloadBackup() }
            assertTrue("the second try never started", halfway.await(10, TimeUnit.SECONDS))
            val shown = withTimeoutOrNull(5_000) { session.backupStatus.first { it == BackupModelStatus.Downloading(0.49) } }
            assertNotNull("never showed how far the first try got: ${session.backupStatus.value}", shown)
            goOn.countDown()
            assertNotNull("never ready: ${session.backupStatus.value}", withTimeoutOrNull(10_000) { session.backupStatus.first { it == BackupModelStatus.Ready } })
            assertEquals(listOf(0L, half), starts.toList())
            assertTrue(File(models, WhisperModelCatalog.phoneModelFile(UILanguage.English)).isFile)

            settings.change { it.engine = TranscriptionEngineKind.WhisperKit }
            withContext(Dispatchers.Main) { session.refreshBackup() }
            assertEquals(BackupModelStatus.NotNeeded, session.backupStatus.value)
        } finally {
            goOn.countDown()
            withContext(Dispatchers.Main) { session.close() }
            work.deleteRecursively()
        }
    }

    @Test
    fun aBackupAskedForBeforeThePhoneWasLookedAtDoesNotStartWithoutRoom(): Unit = runBlocking {
        val work = File(context.cacheDir, "backup-early-tap-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = "127.0.0.1:9"
            it.spokenLanguage = UILanguage.English
            it.allowCellularModelDownload = true
        }
        val fetched = CopyOnWriteArrayList<Long>()
        val fetcher = object : ReleaseFileFetching {
            override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
                fetched += from
                throw IOException("the phone is full")
            }

            override fun sha256(file: File): String = ""
        }
        val session = withContext(Dispatchers.Main) {
            CaptionSession(context, settings, HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()), CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)), modelFolder = File(work, "models"), historyFolder = File(work, "history"))
                .also {
                    it.modelFetcher = fetcher
                    it.freeSpace = { 1_000_000 }
                }
        }
        try {
            withContext(Dispatchers.Main) { session.downloadBackup() }
            assertNotNull("never said there is no room: ${session.backupStatus.value}", withTimeoutOrNull(10_000) { session.backupStatus.first { it is BackupModelStatus.NotEnoughRoom } })
            assertEquals("the download started anyway", emptyList<Long>(), fetched.toList())
        } finally {
            withContext(Dispatchers.Main) { session.close() }
            work.deleteRecursively()
        }
    }

    // The look made as the app came back saw room; the tap's own look, later, did not.
    @Test
    fun anEarlierLookAtTheRoomDoesNotTakeBackThatThereIsNone(): Unit = runBlocking {
        val work = File(context.cacheDir, "backup-old-look-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = "127.0.0.1:9"
            it.spokenLanguage = UILanguage.English
            it.allowCellularModelDownload = true
        }
        val looking = CountDownLatch(1)
        val answer = CountDownLatch(1)
        val answered = CountDownLatch(1)
        val session = withContext(Dispatchers.Main) {
            CaptionSession(context, settings, HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()), CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)), modelFolder = File(work, "models"), historyFolder = File(work, "history"))
                .also {
                    it.freeSpace = {
                        looking.countDown()
                        answer.await(20, TimeUnit.SECONDS)
                        answered.countDown()
                        100_000_000_000
                    }
                }
        }
        try {
            withContext(Dispatchers.Main) { session.refreshBackup() }
            assertTrue("the first look never asked for the room", looking.await(10, TimeUnit.SECONDS))
            withContext(Dispatchers.Main) {
                session.freeSpace = { 1_000_000 }
                session.downloadBackup()
            }
            assertNotNull("never said there is no room: ${session.backupStatus.value}", withTimeoutOrNull(10_000) { session.backupStatus.first { it is BackupModelStatus.NotEnoughRoom } })
            answer.countDown()
            assertTrue(answered.await(10, TimeUnit.SECONDS))
            delay(1_000)
            assertTrue("the earlier look took it back: ${session.backupStatus.value}", session.backupStatus.value is BackupModelStatus.NotEnoughRoom)
        } finally {
            answer.countDown()
            withContext(Dispatchers.Main) { session.close() }
            work.deleteRecursively()
        }
    }

    @Test
    fun theBackupDownloadStopsWhenWiFiGoesWithCellularDownloadsOffAndIsNotCalledFailed(): Unit = runBlocking {
        val work = File(context.cacheDir, "backup-wifi-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = "127.0.0.1:9"
            it.spokenLanguage = UILanguage.English
            it.allowCellularModelDownload = false
        }
        val source = WhisperModelCatalog.phoneModelSource(UILanguage.English)!!
        val tenth = source.bytes / 10
        val network = AtomicReference(NetworkConditions.wifi)
        val served = AtomicLong()
        val fetcher = object : ReleaseFileFetching {
            override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
                var at = from
                while (at < source.bytes) {
                    val next = minOf(at + tenth, source.bytes)
                    RandomAccessFile(appendingTo, "rw").use { it.setLength(next) }
                    served.set(next)
                    network.set(NetworkConditions.cellular)
                    received(next - at)
                    at = next
                }
            }

            override fun sha256(file: File): String = source.sha256
        }
        val models = File(work, "models")
        val session = withContext(Dispatchers.Main) {
            CaptionSession(context, settings, HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()), CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)), modelFolder = models, historyFolder = File(work, "history"))
                .also {
                    it.modelFetcher = fetcher
                    it.networkNow = { network.get() }
                }
        }
        try {
            withContext(Dispatchers.Main) {
                session.refreshBackup()
                session.downloadBackup()
            }
            assertNotNull("never ended: ${session.backupStatus.value}", withTimeoutOrNull(10_000) { session.backupStatus.first { it !is BackupModelStatus.Downloading } })
            assertTrue("went on over cellular data: ${served.get()} of ${source.bytes}", served.get() < source.bytes)
            assertFalse(File(models, WhisperModelCatalog.phoneModelFile(UILanguage.English)).exists())
            assertNotEquals(BackupModelStatus.Failed, session.backupStatus.value)
        } finally {
            withContext(Dispatchers.Main) { session.close() }
            work.deleteRecursively()
        }
    }

    @Test
    fun aHomeComputerThatCannotBeReachedWithNoBackupOnThePhoneOffersTheBackupOnTheStatus(): Unit = runBlocking {
        val work = File(context.cacheDir, "backup-offer-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = "127.0.0.1:9"
            it.spokenLanguage = UILanguage.English
            it.allowCellularModelDownload = true
        }
        val code = HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()).apply { save("code-for-the-test") }
        val languageBefore = Localization.language
        Localization.language = UILanguage.English
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, settings, code, CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(16_000 * 120)), modelFolder = File(work, "no-model"), historyFolder = File(work, "history"))
                .also { it.appIsActive = true }
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            val offered = withTimeoutOrNull(60_000) { CaptionState.screen.first { it.status.action == PhasePresentation.Action.OpenBackupSettings } }
            assertNotNull("never offered: ${CaptionState.screen.value.phase}, ${CaptionState.screen.value.status.detail}", offered)
            assertTrue("${offered!!.status.detail}", offered.status.detail!!.endsWith("Tap to add a backup on the phone"))
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            Localization.language = languageBefore
            work.deleteRecursively()
        }
    }

    @Test
    fun aHomeComputerThatCannotBeReachedIsCoveredByThePhonesOwnModelAndTheStatusSaysSo(): Unit = runBlocking {
        val model = File(context.filesDir, CaptionSession.MODEL_FILE)
        assumeTrue("put the model at ${model.path}", model.exists())
        val work = File(context.cacheDir, "cover-status-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = "127.0.0.1:9"
            it.spokenLanguage = UILanguage.Hebrew
        }
        val code = HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()).apply { save("code-for-the-test") }
        val languageBefore = Localization.language
        Localization.language = UILanguage.English
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, settings, code, CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(16_000 * 120)), historyFolder = File(work, "history"))
                .also { it.appIsActive = true }
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            val covering = withTimeoutOrNull(180_000) {
                CaptionState.screen.first { it.status.detail == "Can’t reach the home computer, so the phone carries on by itself · Tap to pause" }
            }
            assertNotNull("never said the phone covers: ${CaptionState.screen.value.phase}, ${CaptionState.screen.value.status.detail}", covering)
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            Localization.language = languageBefore
            work.deleteRecursively()
        }
    }

    // Coming back takes away the notification that told her of a sound heard
    // meanwhile, and its banner time is over by then: someone who unlocked
    // the phone to see what buzzed found nothing at all.
    @Test
    fun aSoundHeardWhileAwayIsShownAndReadOutOnceSheComesBack(): Unit = runBlocking {
        val work = File(context.cacheDir, "missed-sound-test").apply { deleteRecursively(); mkdirs() }
        val announced = CopyOnWriteArrayList<String>()
        val readerBefore = ScreenReader.isOn
        val announceBefore = ScreenReader.announce
        val languageBefore = Localization.language
        Localization.language = UILanguage.English
        ScreenReader.isOn = { true }
        ScreenReader.announce = { _, text -> announced += text }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, SettingsHolder(SettingsStore(File(work, "settings.json"))), HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()), CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)), modelFolder = File(work, "no-model"), historyFolder = File(work, "history"), awaySoundStore = AwaySoundInMemory())
        }
        try {
            val heardAt = System.currentTimeMillis() / 1_000.0 - 60
            val doorbell = SoundAlert(event = SoundEventCatalog.event("door_bell")!!, confidence = 0.9, timestamp = heardAt)
            withContext(Dispatchers.Main) {
                session.screenStarted()
                session.screenStopped()
                checkNotNull(session.pipeline.onSoundAlert).invoke(doorbell)
            }
            assertNull(CaptionState.screen.value.missedSound)
            withContext(Dispatchers.Main) { session.screenStarted() }
            val missed = CaptionState.screen.value.missedSound
            assertEquals(doorbell.id, missed?.alert?.id)
            assertEquals(clockTime(heardAt), missed?.at)
            val said = "Doorbell. Heard at ${clockTime(heardAt)}, while the app wasn’t on the screen"
            assertEquals(listOf(said), announced.filter { it.startsWith("Doorbell") })

            withContext(Dispatchers.Main) {
                session.dismissMissedSound()
                session.screenStopped()
                session.screenStarted()
            }
            assertNull("shown again on a later return", CaptionState.screen.value.missedSound)
            assertEquals(listOf(said), announced.filter { it.startsWith("Doorbell") })

            val smoke = SoundAlert(event = SoundEventCatalog.event("smoke_detector")!!, confidence = 0.9, timestamp = heardAt + 10)
            val dog = SoundAlert(event = SoundEventCatalog.event("dog_bark")!!, confidence = 0.9, timestamp = heardAt + 20)
            assertTrue(smoke.event.importance > dog.event.importance)
            withContext(Dispatchers.Main) {
                session.screenStopped()
                checkNotNull(session.pipeline.onSoundAlert).invoke(smoke)
                checkNotNull(session.pipeline.onSoundAlert).invoke(dog)
                session.screenStarted()
            }
            assertEquals("a dog barking after the alarm hid it", smoke.id, CaptionState.screen.value.missedSound?.alert?.id)
        } finally {
            ScreenReader.isOn = readerBefore
            ScreenReader.announce = announceBefore
            Localization.language = languageBefore
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    @Test
    fun captionsThatStopByThemselvesAndComeBackAreSaidToTheScreenReaderOnceEach(): Unit = runBlocking {
        val model = File(context.filesDir, CaptionSession.MODEL_FILE)
        assumeTrue("put the model at ${model.path}", model.exists())
        val work = File(context.cacheDir, "stop-announce-test").apply { deleteRecursively(); mkdirs() }
        val announced = CopyOnWriteArrayList<String>()
        val readerBefore = ScreenReader.isOn
        val announceBefore = ScreenReader.announce
        // Run by itself, no screen has set the app's language yet.
        val languageBefore = Localization.language
        Localization.language = UILanguage.English
        ScreenReader.isOn = { true }
        ScreenReader.announce = { _, text -> announced += text }
        val clip = ClipAudio(FloatArray(16_000 * 120))
        val busyAtFirst = object : AudioCapturing by clip {
            var tries = 0

            override suspend fun prepareSession(preferredInputUID: String?) {
                tries += 1
                if (tries == 1) error("the microphone is busy")
                clip.prepareSession(preferredInputUID)
            }
        }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                busyAtFirst,
                historyFolder = File(work, "history"),
            ).also { it.appIsActive = true }
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            val back = withTimeoutOrNull(180_000) {
                while ("Captions are back" !in announced) delay(200)
                true
            }
            assertNotNull("never said they were back: $announced, ${CaptionState.screen.value.phase}", back)
            assertEquals("said $announced", 2, announced.size)
            assertTrue("said $announced", announced[0].startsWith("Captions stopped: ") && announced[0].removePrefix("Captions stopped: ").isNotBlank())
            assertEquals("Captions are back", announced[1])
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            ScreenReader.isOn = readerBefore
            ScreenReader.announce = announceBefore
            Localization.language = languageBefore
        }
    }

    @Test
    fun twentySecondsOfSpeechWithoutAPauseShowLiveTextBeforeTheLineIsFinished() = runBlocking {
        val clip = File(File(context.filesDir, "device-test"), "clip.wav")
        val model = File(context.filesDir, CaptionSession.MODEL_FILE)
        assumeTrue("put clip.wav in device-test and the model at ${model.path}", clip.exists() && model.exists())
        val work = File(context.cacheDir, "caption-live-test").apply { deleteRecursively(); mkdirs() }
        val speech = DeviceClips.withoutPauses(DeviceClips.readWav(clip)).copyOf(20 * 16_000)
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(speech, after = roomTone(speech)),
                historyFolder = File(work, "history"),
            )
        }
        val started = SystemClock.elapsedRealtime()
        var liveAt: Long? = null
        var finishedAt: Long? = null
        val watcher = launch(Dispatchers.Default) {
            CaptionState.screen.collect { screen ->
                val now = SystemClock.elapsedRealtime() - started
                if (liveAt == null && screen.lines.any { !it.isFinal }) liveAt = now
                if (finishedAt == null && screen.lines.any { it.isFinal }) finishedAt = now
            }
        }
        withContext(Dispatchers.Main) { session.listen() }
        while (SystemClock.elapsedRealtime() - started < 180_000 && finishedAt == null) {
            delay(500)
            if (CaptionState.screen.value.phase is PipelinePhase.Failed) break
        }
        withContext(Dispatchers.Main) { session.close() }
        watcher.cancel()
        Log.i("OzenSession", "live text at %s ms, line finished at %s ms".format(liveAt, finishedAt))
        assertTrue("the pipeline stopped: ${CaptionState.screen.value.phase}", CaptionState.screen.value.phase !is PipelinePhase.Failed)
        val live = liveAt
        assertNotNull("no live text in 20 seconds of speech", live)
        assertTrue("live text at $live ms came after the line was finished at $finishedAt ms", live!! < (finishedAt ?: Long.MAX_VALUE))
    }

    @Test
    fun finishedLinesReachTheScreenReaderByThemselvesWhileTheCaptionsAreInFront(): Unit = runBlocking {
        val clip = File(File(context.filesDir, "device-test"), "clip.wav")
        val model = File(context.filesDir, CaptionSession.MODEL_FILE)
        assumeTrue("put clip.wav in device-test and the model at ${model.path}", clip.exists() && model.exists())
        val work = File(context.cacheDir, "caption-announce-test").apply { deleteRecursively(); mkdirs() }
        val announced = CopyOnWriteArrayList<String>()
        val readerBefore = ScreenReader.isOn
        val automation = InstrumentationRegistry.getInstrumentation().uiAutomation
        ScreenReader.isOn = { true }
        var listeningFrom = SystemClock.elapsedRealtime()
        automation.setOnAccessibilityEventListener { event ->
            if (event.eventType == AccessibilityEvent.TYPE_ANNOUNCEMENT && event.packageName == context.packageName) {
                val text = event.text.joinToString("")
                Log.i("OzenSession", "TalkBack got after ${SystemClock.elapsedRealtime() - listeningFrom} ms: $text")
                announced += text
            }
        }
        val speech = DeviceClips.withoutPauses(DeviceClips.readWav(clip)).copyOf(20 * 16_000)
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(speech, after = roomTone(speech)),
                historyFolder = File(work, "history"),
            ).also { it.appIsActive = true }
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            val started = SystemClock.elapsedRealtime()
            listeningFrom = started
            val ready = tr("הכתוביות מוכנות", "Captions are ready")
            fun lines() = announced.filter { it != ready }
            while (SystemClock.elapsedRealtime() - started < 180_000 && lines().isEmpty()) {
                delay(500)
                if (CaptionState.screen.value.phase is PipelinePhase.Failed) break
            }
            assertTrue("no line was announced: $announced, ${CaptionState.screen.value.phase}", lines().isNotEmpty())
            val finished = withContext(Dispatchers.Main) { session.pipeline.segments.filter { it.isCommitted }.map { it.text.trim() } }
            for (part in lines().flatMap { it.split("\n") }) {
                assertTrue("announced \"$part\", but the finished lines are $finished", finished.any { part.endsWith(it) })
            }
        } finally {
            withContext(Dispatchers.Main) { session.close() }
            ScreenReader.isOn = readerBefore
            automation.setOnAccessibilityEventListener(null)
        }
    }

    @Test
    fun aFinishedHebrewLineIsAnnouncedInHebrew(): Unit = runBlocking {
        val clip = File(File(context.filesDir, "device-test"), "clip.wav")
        val model = File(context.filesDir, CaptionSession.MODEL_FILE)
        assumeTrue("put clip.wav in device-test and the model at ${model.path}", clip.exists() && model.exists())
        assumeTrue(java.util.Locale.getDefault().language == "en")
        val work = File(context.cacheDir, "caption-announce-language-test").apply { deleteRecursively(); mkdirs() }
        val spoken = CopyOnWriteArrayList<androidx.compose.ui.text.AnnotatedString>()
        val readerBefore = ScreenReader.isOn
        val speakBefore = ScreenReader.speak
        ScreenReader.isOn = { true }
        ScreenReader.speak = { _, line -> spoken += line }
        val speech = DeviceClips.withoutPauses(DeviceClips.readWav(clip)).copyOf(20 * 16_000)
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(speech, after = roomTone(speech)),
                historyFolder = File(work, "history"),
            ).also { it.appIsActive = true }
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            val started = SystemClock.elapsedRealtime()
            fun hebrew() = spoken.firstOrNull { line -> line.text.any { it in '\u05d0'..'\u05ea' } && !line.text.startsWith("Captions") }
            while (SystemClock.elapsedRealtime() - started < 180_000 && hebrew() == null) {
                delay(500)
                if (CaptionState.screen.value.phase is PipelinePhase.Failed) break
            }
            val line = checkNotNull(hebrew()) { "no Hebrew line was announced: $spoken, ${CaptionState.screen.value.phase}" }
            val voice = line.spanStyles.firstOrNull()?.item?.localeList?.firstOrNull()?.language
            assertTrue("announced \"${line.text}\" in $voice", voice == "he" || voice == "iw")
        } finally {
            withContext(Dispatchers.Main) { session.close() }
            ScreenReader.isOn = readerBefore
            ScreenReader.speak = speakBefore
        }
    }

    @Test
    fun pairingWithTheHomeComputerTakesOverFromAPhoneWithoutItsModel(): Unit = runBlocking {
        val work = File(context.cacheDir, "caption-pairing-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        val codes = HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher(), settings)
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                settings,
                codes,
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(16_000)),
                modelFolder = File(work, "no-models"),
                historyFolder = File(work, "history"),
            )
        }
        val pairing = PairingRequests(codes).apply { onPaired = session::settingsChanged }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            val stopped = withTimeoutOrNull(30_000) { CaptionState.screen.first { it.phase.modelMissing } }
            assertNotNull("a fresh phone did not stop on its missing model: ${CaptionState.screen.value.phase}", stopped)
            withContext(Dispatchers.Main) {
                pairing.open("ozen://pair?address=wss://10.0.2.2:9&code=devicetest&pin=EqUZTsqNgJ8Ol0fkhpLbMwToY-7X9n7_oEzJ2hZACBk")
                assertTrue(pairing.acceptPending())
            }
            val tookOver = withTimeoutOrNull(30_000) {
                CaptionState.screen.first { !it.phase.modelMissing && it.phase != PipelinePhase.Idle }
            }
            assertNotNull("captions stayed stopped on the missing model after pairing", tookOver)
        } finally {
            withContext(Dispatchers.Main) { session.close() }
        }
    }

    @Test
    fun aMarkedProblemKeepsTheLastSoundOnlyWhileConversationsAreSavedAndDeleteAllTakesItToo() = runBlocking {
        val model = File(context.filesDir, CaptionSession.MODEL_FILE)
        assumeTrue("put the model at ${model.path}", model.exists())
        val work = File(context.cacheDir, "problem-sound-test").apply { deleteRecursively(); mkdirs() }
        val clips = ProblemAudioStore(File(work, "problem-audio"))
        val journal = File(work, "journal.log")
        val tone = FloatArray(32_000) { (0.1 * sin(it * 2 * PI * 440 / 16_000)).toFloat() }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(tone),
                historyFolder = File(work, "history"),
                journalFile = journal,
                problemAudioFolder = clips.directory,
            )
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            val heard = withTimeoutOrNull(120_000) {
                while (withContext(Dispatchers.Main) { session.pipeline.recentAudioSamples.isEmpty() }) delay(200)
                true
            }
            assertNotNull("no sound reached the pipeline: ${CaptionState.screen.value.phase}", heard)
            assertTrue("the sound was not kept", withContext(Dispatchers.Main) { session.markProblem() })
            val kept = clips.clips().single()
            assertTrue(SessionJournal(journal).entries().any { it.text == "  sound saved: ${kept.name}" })

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val writes = mainThreadWrites(listOf("ProblemAudioStore")) {
                    val held = session.pipeline.segments.lastOrNull()?.id ?: UUID.randomUUID()
                    assertTrue("held line lost its sound", session.markProblem(heldLine = held))
                    assertEquals(Looper.getMainLooper(), Looper.myLooper())
                }
                assertEquals("held line wrote audio on the main thread", emptyList<String>(), writes)
            }

            withContext(Dispatchers.Main) { session.savedConversations.deleteAll() }
            assertTrue("delete all left the sound behind", clips.clips().isEmpty())

            withContext(Dispatchers.Main) { session.savedConversations.switchSaving(false) }
            assertFalse("sound kept with saving conversations off", withContext(Dispatchers.Main) { session.markProblem() })
            assertTrue(clips.clips().isEmpty())
        } finally {
            withContext(Dispatchers.Main) { session.close() }
        }
    }

    @Test
    fun returningWithoutAMissedSoundDoesNotWritePreferences() {
        val name = "empty-away-sounds-${UUID.randomUUID()}"
        val backing = context.getSharedPreferences(name, Context.MODE_PRIVATE)
        var edits = 0
        val preferences = object : SharedPreferences by backing {
            override fun edit(): SharedPreferences.Editor {
                edits++
                return backing.edit()
            }
        }
        try {
            val store = PreferencesAwaySoundStore(preferences)
            store.record = null
            assertEquals("Clearing an empty store requested a write", 0, edits)
            store.record = "saved alert"
            assertEquals("saved alert", store.record)
            store.record = null
            assertNull(store.record)
            assertEquals(2, edits)
        } finally {
            context.deleteSharedPreferences(name)
        }
    }

    @Test
    fun aSoundAndAReturnDuringTheFirstReadKeepBothAlertsInOrder(): Unit = runBlocking {
        val work = File(context.cacheDir, "delayed-sounds-test").apply { deleteRecursively(); mkdirs() }
        val now = System.currentTimeMillis() / 1_000.0
        val alarm = SoundAlert(event = SoundEventCatalog.event("smoke_detector")!!, confidence = 0.9, timestamp = now - 60)
        val bell = SoundAlert(event = SoundEventCatalog.event("door_bell")!!, confidence = 0.9, timestamp = now - 10)
        val saved = AwaySoundRecord.encode(alarm)
        val ready = CompletableDeferred<Unit>()
        val store = object : AwaySoundStore {
            override var record: String? = saved
            override suspend fun loadRecord(): String? {
                ready.await()
                return record
            }
        }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context, SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)),
                modelFolder = File(work, "no-model"), historyFolder = File(work, "history"), awaySoundStore = store,
            )
        }
        try {
            withContext(Dispatchers.Main) {
                checkNotNull(session.pipeline.onSoundAlert).invoke(bell)
                session.screenStarted()
                assertEquals("Saved alerts changed before the first read finished", saved, store.record)
                assertTrue(CaptionState.screen.value.missedSounds.isEmpty())
            }
            ready.complete(Unit)
            val shown = withTimeoutOrNull(5_000) { CaptionState.screen.first { it.missedSounds.size == 2 } }
            assertEquals(listOf(alarm.id, bell.id), shown?.missedSounds?.map { it.alert.id })
            assertNull(store.record)
        } finally {
            ready.complete(Unit)
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    @Test
    fun onlyTheLatestReturnAnnouncesASoundRepeatedDuringTheFirstRead(): Unit = runBlocking {
        val work = File(context.cacheDir, "repeat-away-read-test").apply { deleteRecursively(); mkdirs() }
        val now = System.currentTimeMillis() / 1_000.0
        val old = SoundAlert(event = SoundEventCatalog.event("smoke_detector")!!, confidence = 0.9, timestamp = now - 180)
        val recent = old.copy(id = UUID.randomUUID(), timestamp = now - 60)
        val ready = CompletableDeferred<Unit>()
        val store = object : AwaySoundStore {
            override var record: String? = AwaySoundRecord.encode(old)
            override suspend fun loadRecord(): String? {
                ready.await()
                return record
            }
        }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context, SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)),
                modelFolder = File(work, "no-model"), historyFolder = File(work, "history"), awaySoundStore = store,
            )
        }
        val readerBefore = ScreenReader.isOn
        val announceBefore = ScreenReader.announce
        val holdBefore = AnnouncementHold.heldUntil
        val spoken = CopyOnWriteArrayList<String>()
        try {
            withContext(Dispatchers.Main) {
                assertTrue(session.screenStarted())
                assertTrue(session.screenStopped())
                checkNotNull(session.pipeline.onSoundAlert).invoke(recent)
                assertTrue(session.screenStarted())
                assertTrue(CaptionState.screen.value.missedSounds.isEmpty())
                ScreenReader.isOn = { true }
                ScreenReader.announce = { _, text -> spoken += text }
            }
            ready.complete(Unit)
            val shown = withTimeoutOrNull(5_000) { CaptionState.screen.first { it.missedSound?.alert?.id == recent.id } }
            withContext(Dispatchers.Main) {
                assertEquals(listOf(recent.id), shown?.missedSounds?.map { it.alert.id })
                val notes = listOf(old, recent).map { missedSoundNote(clockTime(it.timestamp)) }
                assertEquals(listOf(notes.last()), spoken.flatMap { text -> notes.filter { it in text } })
                assertNull(store.record)
            }
        } finally {
            ready.complete(Unit)
            withContext(Dispatchers.Main) {
                ScreenReader.isOn = readerBefore
                ScreenReader.announce = announceBefore
                AnnouncementHold.heldUntil = holdBefore
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    private class AwaySoundInMemory : AwaySoundStore {
        override var record: String? = null
    }

    // A sound heard while away was kept only in memory: when Android ended
    // the app meanwhile, coming back withdrew its notification and showed
    // nothing in its place (#323).
    @Test
    fun aSoundHeardWhileAwayIsStillShownWhenTheAppWasEndedMeanwhile(): Unit = runBlocking {
        val work = File(context.cacheDir, "missed-sound-kept-test").apply { deleteRecursively(); mkdirs() }
        val kept = AwaySoundInMemory()
        val languageBefore = Localization.language
        Localization.language = UILanguage.English
        fun session() = CaptionSession(context, SettingsHolder(SettingsStore(File(work, "settings.json"))), HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()), CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)), modelFolder = File(work, "no-model"), historyFolder = File(work, "history"), awaySoundStore = kept)
        val open = mutableListOf<CaptionSession>()
        try {
            val heardAt = System.currentTimeMillis() / 1_000.0 - 60
            val smoke = SoundAlert(event = SoundEventCatalog.event("smoke_detector")!!, confidence = 0.9, timestamp = heardAt)
            withContext(Dispatchers.Main) {
                CaptionState.clear()
                val ended = session().also(open::add)
                ended.screenStarted()
                ended.screenStopped()
                checkNotNull(ended.pipeline.onSoundAlert).invoke(smoke)
                ended.close()
                open.remove(ended)
                CaptionState.clear()
            }
            assertNotNull(kept.record)

            withContext(Dispatchers.Main) { session().also(open::add).screenStarted() }
            val missed = CaptionState.screen.value.missedSound
            assertEquals(smoke.id, missed?.alert?.id)
            assertEquals(clockTime(heardAt), missed?.at)
            assertNull("kept for yet another return", kept.record)
        } finally {
            Localization.language = languageBefore
            withContext(Dispatchers.Main) {
                open.forEach { it.close() }
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    @Test
    fun captionsThatStopForGoodWhileTheAppIsAwaySayItOnceInANoticeThatOpeningTheAppTakesAway(): Unit = runBlocking {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        if (Build.VERSION.SDK_INT >= 33) instrumentation.uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.POST_NOTIFICATIONS)
        val manager = context.getSystemService(NotificationManager::class.java)
        val notices = { manager.activeNotifications.filter { it.tag == StoppedCaptionsNotice.IDENTIFIER } }
        manager.cancel(StoppedCaptionsNotice.IDENTIFIER, 0)
        val work = File(context.cacheDir, "stopped-notice-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        // Stopped for good, with nothing the app retries by itself: cloud
        // captions with no key. (A phone without its model used to be the
        // case here; its download is now retried.)
        settings.change {
            it.notifyWhenInBackground = true
            it.engine = TranscriptionEngineKind.Cloud
        }
        val languageBefore = Localization.language
        Localization.language = UILanguage.English
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                settings,
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(16_000)),
                modelFolder = File(work, "no-models"),
                historyFolder = File(work, "history"),
            )
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            assertNotNull(withTimeoutOrNull(30_000) { CaptionState.screen.first { it.phase.failure?.engineUnavailability?.kind == EngineUnavailability.Kind.CloudKeyNeeded } })
            assertNotNull("never posted", withTimeoutOrNull(5_000) { while (notices().isEmpty()) delay(100) })
            assertEquals("Captions stopped", notices().single().notification.extras.getCharSequence(Notification.EXTRA_TITLE).toString())
            val body = notices().single().notification.extras.getCharSequence(Notification.EXTRA_TEXT).toString()
            assertTrue(body.startsWith("Sound alerts stopped"))
            assertTrue(body.contains("cloud transcription key"))
            val status = withContext(Dispatchers.Main) { CaptionState.screen.value.status }
            assertTrue(status.stateDetail.orEmpty().startsWith("Sound alerts stopped"))
            assertEquals(PhasePresentation.Action.OpenEngineSettings, status.action)
            assertFalse(withContext(Dispatchers.Main) { session.pipeline.isListeningForSoundsOnly })
            assertTrue("not tried again on coming back", withContext(Dispatchers.Main) { session.retriesOnReturn })

            withContext(Dispatchers.Main) { session.appIsActive = true }
            assertNotNull("never taken away", withTimeoutOrNull(5_000) { while (notices().isNotEmpty()) delay(100) })
            withContext(Dispatchers.Main) { session.appIsActive = false }
            delay(1_000)
            assertTrue("posted again after she saw it", notices().isEmpty())
            withContext(Dispatchers.Main) { session.setSoundAlerts(settings.current.value.soundAlerts.copy(isEnabled = false)) }
            val withoutAlerts = CaptionState.screen.value.status
            assertEquals(status.title, withoutAlerts.title)
            assertEquals(status.action, withoutAlerts.action)
            assertEquals("Sound alerts stopped · " + withoutAlerts.detail, status.detail)
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            manager.cancel(StoppedCaptionsNotice.IDENTIFIER, 0)
            Localization.language = languageBefore
            work.deleteRecursively()
        }
    }

    @Test
    fun comingBackToTheAppDeletesConversationsPastTheirKeepingTimeEvenWithSavingOff(): Unit = runBlocking {
        val work = File(context.cacheDir, "return-sweep-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.saveHistory = false
            it.historyRetention = HistoryRetention.Week
        }
        val history = TranscriptHistoryStore(File(work, "history"))
        val now = System.currentTimeMillis() / 1_000.0
        val conversation = { at: Double ->
            val record = TranscriptSessionRecord(
                startedAt = at,
                endedAt = at + 60,
                engine = TranscriptionEngineKind.WhisperKit,
                modelVariant = null,
                inputName = null,
                segments = listOf(SavedSegment(UUID.randomUUID(), "Said at ${at.toLong()}", null, null, at, true)),
            )
            assertTrue(history.save(record))
            record.id
        }
        val old = conversation(now - 30 * 86_400)
        val recent = conversation(now - 86_400)
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                settings,
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(16_000)),
                modelFolder = File(work, "no-models"),
                historyFolder = File(work, "history"),
            )
        }
        try {
            delay(1_000)
            assertEquals("deleted before she came back", setOf(old, recent), history.listSummaries().map { it.id }.toSet())
            withContext(Dispatchers.Main) { session.appIsActive = true }
            assertNotNull("the month-old conversation stayed", withTimeoutOrNull(5_000) { while (history.listSummaries().any { it.id == old }) delay(100); true })
            assertEquals(listOf(recent), history.listSummaries().map { it.id })
        } finally {
            withContext(Dispatchers.Main) { session.close() }
            work.deleteRecursively()
        }
    }

    @Test
    fun leavingTheAppWritesTheLinesSoFarStraightAwayNotAtTheNextAutosave() = runBlocking {
        val folder = File(context.filesDir, "device-test")
        val clip = File(folder, "clip.wav")
        val model = File(context.filesDir, CaptionSession.MODEL_FILE)
        assumeTrue("put clip.wav in ${folder.path} and the model at ${model.path}", clip.exists() && model.exists())
        val work = File(context.cacheDir, "leave-save-test").apply { deleteRecursively(); mkdirs() }
        val history = TranscriptHistoryStore(File(work, "history"))
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(DeviceClips.readWav(clip)),
                historyFolder = File(work, "history"),
            )
        }
        try {
            withContext(Dispatchers.Main) {
                session.appIsActive = true
                session.listen()
            }
            val finished = withTimeoutOrNull(300_000) { CaptionState.screen.first { screen -> screen.lines.any { it.isFinal } } }
            assertNotNull("no line was finished: ${CaptionState.screen.value.phase}", finished)
            val (said, kept) = withContext(Dispatchers.Main) {
                val said = session.pipeline.segments.filter { it.isCommitted }.map { it.text }
                session.appIsActive = false
                said to history.listSummaries().singleOrNull()?.let { history.load(it.id) }
            }
            assertNotNull("nothing written on leaving the app", kept)
            val keptLines = kept!!.segments.map { it.text }
            assertTrue("said $said, kept $keptLines", keptLines.containsAll(said))
            assertNull("captions are still running, so the conversation has no end", kept.endedAt)
        } finally {
            withContext(Dispatchers.Main) { session.close() }
            work.deleteRecursively()
        }
    }

    @Test
    fun aPhoneTooFullForItsModelDownloadsItOnComingBackOnceThereIsRoomAndNotBefore(): Unit = runBlocking {
        val work = File(context.cacheDir, "full-phone-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.spokenLanguage = UILanguage.English
            it.allowCellularModelDownload = true
        }
        val free = AtomicLong(1_000_000)
        val fetches = CopyOnWriteArrayList<Long>()
        val phases = CopyOnWriteArrayList<PipelinePhase>()
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                settings,
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(16_000)),
                modelFolder = File(work, "no-models"),
                historyFolder = File(work, "history"),
            ).apply {
                freeSpace = { free.get() }
                modelFetcher = object : ReleaseFileFetching {
                    override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
                        fetches += from
                        throw IOException("the test stops the download here")
                    }

                    override fun sha256(file: File): String = ""
                }
                val shown = pipeline.onPhaseChange
                pipeline.onPhaseChange = { phases += it; shown?.invoke(it) }
            }
        }
        val tooFull = { phase: PipelinePhase -> phase is PipelinePhase.Failed && phase.reason.engineUnavailability?.kind == EngineUnavailability.Kind.NotEnoughStorage }
        try {
            assertFalse(withContext(Dispatchers.Main) { session.retriesOnReturn })
            withContext(Dispatchers.Main) { session.listen() }
            assertNotNull("never stopped for want of room: ${CaptionState.screen.value.phase}", withTimeoutOrNull(30_000) { CaptionState.screen.first { tooFull(it.phase) } })
            assertFalse("a full phone retried the way other stops do", withContext(Dispatchers.Main) { session.retriesOnReturn })
            phases.clear()
            withContext(Dispatchers.Main) { session.appIsActive = true }
            delay(2_000)
            assertTrue("tried again with the phone still full: $phases", phases.isEmpty())
            assertTrue(fetches.isEmpty())

            withContext(Dispatchers.Main) { session.appIsActive = false }
            free.set(Long.MAX_VALUE / 4)
            withContext(Dispatchers.Main) { session.appIsActive = true }
            assertNotNull("the download did not start once there was room: $phases", withTimeoutOrNull(30_000) { while (fetches.isEmpty()) delay(100); true })
        } finally {
            withContext(Dispatchers.Main) { session.close() }
            work.deleteRecursively()
        }
    }

    @Test
    fun theBackupRowLooksAgainForRoomAsTheAppComesBack(): Unit = runBlocking {
        val work = File(context.cacheDir, "backup-room-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = "127.0.0.1:9"
            it.spokenLanguage = UILanguage.English
            it.allowCellularModelDownload = true
        }
        val free = AtomicLong(1_000_000)
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                settings,
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(16_000)),
                modelFolder = File(work, "models"),
                historyFolder = File(work, "history"),
            ).apply { freeSpace = { free.get() } }
        }
        try {
            withContext(Dispatchers.Main) {
                session.appIsActive = true
                session.refreshBackup()
            }
            assertNotNull("${session.backupStatus.value}", withTimeoutOrNull(10_000) { session.backupStatus.first { it is BackupModelStatus.NotEnoughRoom } })
            free.set(Long.MAX_VALUE / 4)
            withContext(Dispatchers.Main) {
                session.appIsActive = false
                session.appIsActive = true
            }
            assertNotNull("still short of room after she made some: ${session.backupStatus.value}", withTimeoutOrNull(10_000) { session.backupStatus.first { it is BackupModelStatus.Missing } })
        } finally {
            withContext(Dispatchers.Main) { session.close() }
            work.deleteRecursively()
        }
    }

    @Test
    fun theJournalNotesWhenThePhoneGetsHotOrSavesBatteryAsTheIPhoneDoes(): Unit = runBlocking {
        assumeTrue(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
        val shell = { command: String ->
            ParcelFileDescriptor.AutoCloseInputStream(InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command)).use { it.readBytes() }
        }
        val work = File(context.cacheDir, "heat-power-test").apply { deleteRecursively(); mkdirs() }
        val journal = File(work, "journal.log")
        val noted = { start: String -> SessionJournal(journal).entries().map { it.text }.filter { it.startsWith(start) } }
        val session = withContext(Dispatchers.Main) {
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(16_000)),
                modelFolder = File(work, "no-models"),
                historyFolder = File(work, "history"),
                journalFile = journal,
            )
        }
        try {
            delay(1_000)
            assertEquals("noted before anything changed", emptyList<String>(), noted("heat:") + noted("power:"))
            shell("cmd thermalservice override-status 3")
            assertNotNull("the heat never noted", withTimeoutOrNull(5_000) { while (noted("heat:").isEmpty()) delay(100); true })
            assertTrue(noted("heat:").toString(), noted("heat:").single().contains("thermal 3 "))
            saveBattery(shell)
            assertNotNull("battery saver never noted", withTimeoutOrNull(5_000) { while (noted("power:").isEmpty()) delay(100); true })
            assertTrue(noted("power:").toString(), noted("power:").last().contains("low power true"))
        } finally {
            withContext(Dispatchers.Main) { session.close() }
            shell("cmd power set-mode 0")
            shell("cmd thermalservice reset")
            shell("dumpsys battery reset")
            work.deleteRecursively()
        }
    }

    /**
     * Battery saver on, as she would switch it. Asked right after the
     * battery is set unplugged, Android still counted the emulator as
     * charging and refused it about one time in two, so it is asked again
     * until it is on.
     */
    private suspend fun saveBattery(shell: (String) -> ByteArray) {
        val power = context.getSystemService(PowerManager::class.java)
        shell("dumpsys battery unplug")
        withTimeoutOrNull(5_000) {
            while (!power.isPowerSaveMode) {
                shell("cmd power set-mode 1")
                delay(200)
            }
        }
    }

    @Test
    fun thePhonesModelSlowsItsLivePassesWhenThePhoneGetsHotOrSavesBatteryAsTheIPhoneDoes(): Unit = runBlocking {
        assumeTrue(Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q)
        val shell = { command: String ->
            ParcelFileDescriptor.AutoCloseInputStream(InstrumentationRegistry.getInstrumentation().uiAutomation.executeShellCommand(command)).use { it.readBytes() }
        }
        val work = File(context.cacheDir, "heat-pace-test").apply { deleteRecursively(); mkdirs() }
        val session = withContext(Dispatchers.Main) {
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(16_000)),
                modelFolder = File(work, "no-models"),
                historyFolder = File(work, "history"),
                journalFile = File(work, "journal.log"),
            )
        }
        val onPhone = AppSettings.default.copy().apply { engine = TranscriptionEngineKind.WhisperKit }
        val pace = { (session.engine(onPhone) as OnDeviceWhisperEngine).secondsBetweenLivePasses(null) }
        suspend fun settles(seconds: Double) = withTimeoutOrNull(5_000) { while (pace() != seconds) delay(100); true }
        try {
            shell("cmd thermalservice reset")
            shell("cmd power set-mode 0")
            assertNotNull("a cool phone not at the usual pace: ${pace()}", settles(0.6))
            shell("cmd thermalservice override-status 3")
            assertNotNull("a hot phone kept the pace: ${pace()}", settles(1.5))
            shell("cmd thermalservice reset")
            assertNotNull("never back to the usual pace: ${pace()}", settles(0.6))
            saveBattery(shell)
            assertNotNull("battery saver kept the pace: ${pace()}", settles(1.2))
        } finally {
            withContext(Dispatchers.Main) { session.close() }
            shell("cmd power set-mode 0")
            shell("cmd thermalservice reset")
            shell("dumpsys battery reset")
            work.deleteRecursively()
        }
    }

    @Test
    fun aClosedSessionLetsGoOfEverythingSoItCanBeFreed(): Unit = runBlocking {
        val work = File(context.cacheDir, "closed-session-test").apply { deleteRecursively(); mkdirs() }
        val closed = withContext(Dispatchers.Main) {
            val session = CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(16_000)),
                modelFolder = File(work, "no-models"),
                historyFolder = File(work, "history"),
            )
            session.close()
            WeakReference(session)
        }
        try {
            val freed = withTimeoutOrNull(15_000) {
                while (closed.get() != null) {
                    Runtime.getRuntime().gc()
                    System.runFinalization()
                    delay(200)
                }
                true
            }
            assertNotNull("a closed session was still held", freed)
        } finally {
            work.deleteRecursively()
        }
    }

    // No model on the phone: in a device test its download always fails
    // (OzenTestRunner), since every language now has one.
    // On mobile data (GitHub's emulator) the missing model waits for Wi-Fi
    // instead of failing to download: still a phone without its model.
    private val PipelinePhase.modelMissing: Boolean
        get() = this is PipelinePhase.Failed && reason.engineUnavailability?.kind in setOf(
            EngineUnavailability.Kind.ModelNotOnDevice,
            EngineUnavailability.Kind.ModelDownloadFailed,
            EngineUnavailability.Kind.WaitingForWiFi,
        )

    @Test
    fun aSmokeAlarmNearThePhoneBuzzesAndTakesTheBannerEvenWhileTheCaptionsCannotRun() = runBlocking {
        val work = File(context.cacheDir, "sound-alert-test").apply { deleteRecursively(); mkdirs() }
        val rate = 16_000
        val beep = FloatArray(rate / 2) { (0.3 * sin(2 * PI * 3_100.0 * it / rate)).toFloat() }
        val beeps = (beep + FloatArray(rate / 2)).let { it + it + it } + FloatArray(rate)
        val audio = ClipAudio(beeps + beeps + beeps + beeps)
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = "127.0.0.1:9"
        }
        val code = HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()).apply { save("code-for-the-test") }
        val buzzed = CopyOnWriteArrayList<AlertVibration>()
        val before = Buzz.play
        Buzz.play = { _, vibration, _ -> buzzed += vibration }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, settings, code, CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), audio, modelFolder = File(work, "no-model"), historyFolder = File(work, "history"))
                .also { it.appIsActive = true }
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            val started = SystemClock.elapsedRealtime()
            var firstBanner: Long? = null
            var soundsOnly = false
            while (CaptionState.screen.value.sound?.event?.identifier != "smoke_detector" && SystemClock.elapsedRealtime() - started < 60_000) {
                soundsOnly = soundsOnly || withContext(Dispatchers.Main) { session.pipeline.isListeningForSoundsOnly }
                if (firstBanner == null && CaptionState.screen.value.sound != null) firstBanner = SystemClock.elapsedRealtime()
                delay(100)
            }
            val named = SystemClock.elapsedRealtime()
            assertEquals("smoke_detector", CaptionState.screen.value.sound?.event?.identifier)
            assertTrue("the captions ran: ${CaptionState.screen.value.phase}", soundsOnly)
            assertTrue("named ${named - (firstBanner ?: named)} ms after the first banner", named - (firstBanner ?: named) < 10_000)
            withTimeoutOrNull(5_000) { while (AlertVibration.pattern(SoundEvent.Importance.Critical) !in buzzed) delay(50) }
            assertTrue("buzzed $buzzed", AlertVibration.pattern(SoundEvent.Importance.Critical) in buzzed)
        } finally {
            Buzz.play = before
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
        }
    }

    @Test
    fun aSoundMutedWhileListeningStaysQuietAndAlertsAgainOnceSwitchedBackOn() = runBlocking {
        val work = File(context.cacheDir, "sound-mute-test").apply { deleteRecursively(); mkdirs() }
        val rate = 16_000
        val beep = FloatArray(rate / 2) { (0.3 * sin(2 * PI * 3_100.0 * it / rate)).toFloat() }
        val alarm = (beep + FloatArray(rate / 2)).let { it + it + it } + FloatArray(rate)
        val audio = ClipAudio(FloatArray(6 * rate) + alarm + alarm + alarm + alarm + FloatArray(14 * rate) + alarm + alarm + alarm + alarm)
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = "127.0.0.1:9"
        }
        val code = HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()).apply { save("code-for-the-test") }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, settings, code, CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), audio, modelFolder = File(work, "no-model"), historyFolder = File(work, "history"))
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            val started = SystemClock.elapsedRealtime()
            val soundsOnly = suspend { withContext(Dispatchers.Main) { session.pipeline.isListeningForSoundsOnly } }
            while (!soundsOnly() && SystemClock.elapsedRealtime() - started < 30_000) delay(100)
            assertTrue("never listened for sounds alone: ${CaptionState.screen.value.phase}", soundsOnly())
            val sounds = settings.current.value.soundAlerts
            withContext(Dispatchers.Main) { session.setSoundAlerts(sounds.withMuted("smoke_detector", true)) }
            val muted = SystemClock.elapsedRealtime()
            val heardWhileMuted = mutableSetOf<String>()
            while (SystemClock.elapsedRealtime() - muted < 26_000) {
                CaptionState.screen.value.sound?.let { heardWhileMuted += it.event.identifier }
                delay(100)
            }
            assertFalse("a muted smoke alarm alerted", "smoke_detector" in heardWhileMuted)
            assertTrue("the alarm's beeps went unheard while muted: $heardWhileMuted", "beep" in heardWhileMuted)

            withContext(Dispatchers.Main) { session.setSoundAlerts(sounds) }
            val unmuted = SystemClock.elapsedRealtime()
            while (CaptionState.screen.value.sound?.event?.identifier != "smoke_detector" && SystemClock.elapsedRealtime() - unmuted < 40_000) delay(100)
            assertEquals("smoke_detector", CaptionState.screen.value.sound?.event?.identifier)
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
        }
    }

    @Test
    fun theCaptionsVoicePrintsKeepTwoRecordingsOfOneVoiceTogetherAndAnotherVoiceApart() = runBlocking {
        val work = File(context.cacheDir, "voice-print-test").apply { deleteRecursively(); mkdirs() }
        val session = withContext(Dispatchers.Main) {
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(0)),
                modelFolder = File(work, "no-model"),
                historyFolder = File(work, "history"),
            )
        }
        try {
            val (first, second, other) = listOf("speakerA_clip1", "speakerA_clip2", "speakerB_clip1").map { name ->
                val clip = DeviceClips.asset("$name.wav")
                val print = session.pipeline.embeddingInBackground(clip + clip + clip)
                assertNotNull("no voice print for $name", print)
                print!!
            }
            assertEquals(512, first.size)
            val threshold = AppSettings.default.speakerSimilarityThreshold
            assertTrue("one voice scored ${DeviceClips.cosine(first, second)}", DeviceClips.cosine(first, second) >= threshold)
            assertTrue("another voice scored ${DeviceClips.cosine(first, other)}", DeviceClips.cosine(first, other) < threshold)
        } finally {
            withContext(Dispatchers.Main) { session.close() }
        }
    }

    @Test
    fun aVoiceNamedOnItsLineIsSavedAndShownByThatNameAndANewSpellingRenamesThePerson() = runBlocking {
        val model = File(context.filesDir, CaptionSession.MODEL_FILE)
        assumeTrue("put the model at ${model.path}", model.exists())
        val work = File(context.cacheDir, "name-speaker-test").apply { deleteRecursively(); mkdirs() }
        val pair = DeviceClips.asset("speakerA_clip1.wav") + DeviceClips.asset("speakerA_clip2.wav")
        val turn = pair + pair + pair + FloatArray(32_000)
        // The talking outlasts the wait. No screen is in front here, so a line
        // appears only once finished, and takes the voice only if one was heard
        // just before: on a slow emulator that is long after its own sentence.
        val talking = FloatArray(turn.size * 16) { turn[it % turn.size] }
        val audio = ClipAudio(FloatArray(8_000) + talking)
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                settings,
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                audio,
                historyFolder = File(work, "history"),
            )
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            val voiced = withTimeoutOrNull(180_000) {
                var found: TranscriptSegment? = null
                while (found == null) {
                    found = withContext(Dispatchers.Main) { session.pipeline.segments.firstOrNull { it.speakerClusterID != null } }
                    if (found == null) delay(500)
                }
                found
            }
            assertNotNull("no line got a voice: ${CaptionState.screen.value.phase} ${session.pipeline.segments.map { it.text }}, voices heard ${session.pipeline.speakerClusters.size}", voiced)
            withContext(Dispatchers.Main) { session.nameSpeaker(voiced!!.id, "Dana") }
            val saved = settings.current.value.speakerProfiles
            assertEquals(listOf("Dana"), saved.map { it.name })
            assertEquals(512, saved.single().embedding.size)
            assertEquals(listOf("Dana"), withContext(Dispatchers.Main) { session.savedSpeakerNames })
            assertEquals("Dana", CaptionState.screen.value.lines.single { it.id == voiced!!.id }.speaker)

            assertEquals("Dana", withContext(Dispatchers.Main) { session.savedPersonRenamed(voiced!!.id, " Dahna ") })
            assertEquals(null, withContext(Dispatchers.Main) { session.savedPersonRenamed(voiced!!.id, "Moshe") })
            assertEquals(null, withContext(Dispatchers.Main) { session.savedPersonRenamed(voiced!!.id, "Dana") })
            withContext(Dispatchers.Main) { session.nameSpeaker(voiced!!.id, "Dahna") }
            assertEquals(listOf("Dahna"), settings.current.value.speakerProfiles.map { it.name })
            assertEquals(saved.single().id, settings.current.value.speakerProfiles.single().id)
            assertEquals("Dahna", CaptionState.screen.value.lines.single { it.id == voiced!!.id }.speaker)
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
        }
    }

    @Test
    fun aLineFinishedLongAfterItsWordsStillCarriesTheVoiceThatSaidThem() = runBlocking {
        val model = File(context.filesDir, CaptionSession.MODEL_FILE)
        assumeTrue("put the model at ${model.path}", model.exists())
        val work = File(context.cacheDir, "late-line-voice-test").apply { deleteRecursively(); mkdirs() }
        val speech = DeviceClips.asset("speakerA_clip1.wav") + DeviceClips.asset("speakerA_clip2.wav")
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(8_000) + speech, after = roomTone(speech)),
                historyFolder = File(work, "history"),
            )
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            var speechChunks = 0
            var lastSpeechAt = 0L
            var lines = emptyList<TranscriptSegment>()
            var lineAt = 0L
            withTimeoutOrNull(240_000) {
                while (lines.isEmpty() || SystemClock.elapsedRealtime() - lineAt < 30_000) {
                    withContext(Dispatchers.Main) {
                        val now = SystemClock.elapsedRealtime()
                        if (session.pipeline.stats.speechChunks != speechChunks) {
                            speechChunks = session.pipeline.stats.speechChunks
                            lastSpeechAt = now
                        }
                        if (session.pipeline.segments.size != lines.size) lineAt = now
                        lines = session.pipeline.segments.toList()
                    }
                    delay(100)
                }
            }
            val late = lineAt - lastSpeechAt
            Log.i("OzenSession", "last line %d ms after the last speech, voices %s".format(late, lines.map { it.speakerClusterID }))
            assertTrue("no line: ${CaptionState.screen.value.phase}", lines.isNotEmpty())
            assumeTrue("the line came only $late ms after the speech, too soon to test", late > 5_000)
            val voices = withContext(Dispatchers.Main) { session.pipeline.speakerClusters.map { it.id } }
            assertTrue(
                "the only person's voices $voices, lines ${lines.map { it.text to it.speakerClusterID }}, the last $late ms late",
                lines.all { it.speakerClusterID in voices },
            )
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    @Test
    fun aVoiceRecordedInSettingsIsSavedUnderItsNameAndListenedForAndOneTooShortIsNot() = runBlocking {
        val work = File(context.cacheDir, "record-speaker-test").apply { deleteRecursively(); mkdirs() }
        val first = DeviceClips.asset("speakerA_clip1.wav")
        val second = DeviceClips.asset("speakerA_clip2.wav")
        val voice = first + second + first + second
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        val session = withContext(Dispatchers.Main) {
            CaptionSession(
                context,
                settings,
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(voice),
                modelFolder = File(work, "no-model"),
                historyFolder = File(work, "history"),
            )
        }
        try {
            val progress = CopyOnWriteArrayList<Double>()
            val saved = withContext(Dispatchers.Main) { session.recordSpeaker("Dana", voice.size / 16_000.0) { progress.add(it) } }
            assertTrue("the recording was refused", saved)
            assertEquals(1.0, progress.last(), 0.0)
            assertTrue(progress.zipWithNext().all { (a, b) -> a <= b })
            val profile = settings.current.value.speakerProfiles.single()
            assertEquals("Dana", profile.name)
            assertEquals(512, profile.embedding.size)
            assertFalse(withContext(Dispatchers.Main) { session.needsNewRecording(SavedSpeaker.grouping(settings.current.value.speakerProfiles).single()) })
            assertTrue(withContext(Dispatchers.Main) { session.pipeline.speakerClusters.any { it.name == "Dana" } })
            val other = DeviceClips.asset("speakerB_clip1.wav")
            val otherPrint = session.pipeline.embeddingInBackground(other + other + other)!!
            val samePrint = session.pipeline.embeddingInBackground(second + second + second)!!
            val threshold = AppSettings.default.speakerSimilarityThreshold
            assertTrue("her own voice scored ${DeviceClips.cosine(profile.embedding, samePrint)}", DeviceClips.cosine(profile.embedding, samePrint) >= threshold)
            assertTrue("another voice scored ${DeviceClips.cosine(profile.embedding, otherPrint)}", DeviceClips.cosine(profile.embedding, otherPrint) < threshold)

            assertFalse(withContext(Dispatchers.Main) { session.recordSpeaker("Nobody", 1.0) {} })
            assertEquals(listOf("Dana"), settings.current.value.speakerProfiles.map { it.name })

            val stopped = launch(Dispatchers.Main) { session.recordSpeaker("Stopped", voice.size / 16_000.0) {} }
            delay(6_000)
            stopped.cancel()
            stopped.join()
            assertEquals(listOf("Dana"), settings.current.value.speakerProfiles.map { it.name })
            assertFalse(withContext(Dispatchers.Main) { session.pipeline.speakerClusters.any { it.name == "Stopped" } })
        } finally {
            withContext(Dispatchers.Main) { session.close() }
        }
    }

    @Test
    fun recordingsAddedFromFilesAreSavedUnderTheNameInEachFileNameAndOnesWithoutANameOrSpeechAreNot() = runBlocking {
        val work = File(context.cacheDir, "add-recordings-test").apply { deleteRecursively(); mkdirs() }
        val first = DeviceClips.asset("speakerA_clip1.wav")
        val second = DeviceClips.asset("speakerA_clip2.wav")
        val other = DeviceClips.asset("speakerB_clip1.wav")
        val files = listOf(
            "Savta 1.wav" to first + first + first,
            "Savta_2.wav" to second + second + second,
            "Yossi.wav" to other + other + other,
            "2.wav" to first + first + first,
            "Quiet.wav" to FloatArray(5 * 16_000),
        ).map { (name, samples) -> File(work, name).also { DeviceClips.writeWav(it, samples) } }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        val session = withContext(Dispatchers.Main) {
            CaptionSession(
                context,
                settings,
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(0)),
                modelFolder = File(work, "no-model"),
                historyFolder = File(work, "history"),
            )
        }
        try {
            val result = withContext(Dispatchers.Main) { session.addRecordings(files.map { Uri.fromFile(it) }) }
            assertEquals(mapOf("Savta" to 2, "Yossi" to 1), result.added)
            assertEquals(listOf("2.wav", "Quiet.wav"), result.unusable)
            val saved = settings.current.value.speakerProfiles
            assertEquals(listOf("Savta", "Savta", "Yossi"), saved.map { it.name })
            assertTrue(saved.all { it.embedding.size == 512 })
            assertEquals(setOf("Savta", "Yossi"), withContext(Dispatchers.Main) { session.pipeline.speakerClusters.mapNotNull { it.name }.toSet() })
            val threshold = AppSettings.default.speakerSimilarityThreshold
            assertTrue("her two recordings scored ${DeviceClips.cosine(saved[0].embedding, saved[1].embedding)}", DeviceClips.cosine(saved[0].embedding, saved[1].embedding) >= threshold)
            assertTrue("another voice scored ${DeviceClips.cosine(saved[0].embedding, saved[2].embedding)}", DeviceClips.cosine(saved[0].embedding, saved[2].embedding) < threshold)
        } finally {
            withContext(Dispatchers.Main) { session.close() }
        }
    }

    /**
     * The clip's own quietest tenth of a second, played on after it ends. A
     * microphone in a room never sends exact zeros, and the app takes 8 s of
     * those for a dead microphone, so a phone still catching up on the
     * lecture lost its captions to that check instead of finishing. A piece
     * counts only when at least half of it is sound, so one stray sample in
     * near silence cannot stand in for a room.
     */
    private fun roomTone(samples: FloatArray): FloatArray =
        (0..samples.size - 1_600 step 1_600)
            .map { samples.copyOfRange(it, it + 1_600) }
            .filter { chunk -> chunk.count { it != 0f } >= chunk.size / 2 }
            .minByOrNull { chunk -> chunk.sumOf { (it * it).toDouble() } } ?: FloatArray(1_600)

    private suspend fun withLoadedModel(name: String, delaySeconds: Long, body: suspend (CaptionSession) -> Unit) {
        val model = File(context.filesDir, CaptionSession.MODEL_FILE)
        assumeTrue("put the model at ${model.path}", model.exists())
        val work = File(context.cacheDir, name).apply { deleteRecursively(); mkdirs() }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(16_000 * 600)),
                historyFolder = File(work, "history"),
            ).also {
                it.appIsActive = true
                it.backgroundReleaseDelaySeconds = { delaySeconds }
            }
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            val loaded = withTimeoutOrNull(180_000) {
                while (!(session.pipeline.phase == PipelinePhase.Listening && session.pipeline.loadedModelCount == 1)) delay(200)
                true
            }
            assertNotNull("the model never loaded: ${session.pipeline.phase}", loaded)
            body(session)
        } finally {
            ListeningService.running = false
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    private suspend fun modelGivenBack(session: CaptionSession, forMillis: Long): Boolean = withTimeoutOrNull(forMillis) {
        while (session.pipeline.loadedModelCount != 0) delay(100)
        true
    } == true

    @Test
    fun theSpeechModelIsGivenBackAfterTheAppHasBeenOutOfSightWithCaptionsStopped(): Unit = runBlocking {
        withLoadedModel("background-release-test", delaySeconds = 1) { session ->
            withContext(Dispatchers.Main) {
                session.pipeline.stop()
                session.screenStarted()
                session.screenStopped()
            }
            assertTrue("the model was still loaded ${session.pipeline.loadedModelCount}", modelGivenBack(session, 8_000))
        }
    }

    @Test
    fun aMemoryWarningWhileThePhoneSaysAReplyKeepsTheSpeechModel(): Unit = runBlocking {
        withLoadedModel("memory-warning-reply-test", delaySeconds = 600) { session ->
            withContext(Dispatchers.Main) { session.refreshVoice() }
            session.voice.awaitEnglishVoice()
            withContext(Dispatchers.Main) {
                assertTrue("the phone could not say the reply", session.speak("Yes, thank you"))
                assertEquals(PipelinePhase.Paused, session.pipeline.phase)
                session.memoryShort(footprintBytes = 0)
                assertEquals("the model was let go while the phone spoke", 1, session.pipeline.loadedModelCount)
            }
        }
    }

    @Test
    fun timeThePhoneSpentAsleepCountsTowardsGivingTheSpeechModelBack(): Unit = runBlocking {
        withLoadedModel("background-release-asleep-test", delaySeconds = 600) { session ->
            val asleepMillis = AtomicLong(0)
            withContext(Dispatchers.Main) {
                session.backgroundClock = { SystemClock.elapsedRealtime() + asleepMillis.get() }
                session.pipeline.stop()
                session.screenStarted()
                session.screenStopped()
            }
            asleepMillis.set(601_000)
            assertTrue("the model was still loaded ${session.pipeline.loadedModelCount}", modelGivenBack(session, 40_000))
        }
    }

    @Test
    fun comingBackBeforeTheDelayKeepsTheSpeechModelLoaded(): Unit = runBlocking {
        withLoadedModel("background-release-back-test", delaySeconds = 4) { session ->
            withContext(Dispatchers.Main) {
                session.pipeline.stop()
                session.screenStarted()
                session.screenStopped()
            }
            delay(1_000)
            withContext(Dispatchers.Main) { session.screenStarted() }
            delay(7_000)
            assertEquals(1, session.pipeline.loadedModelCount)
        }
    }

    @Test
    fun captionsListeningWhenTheAppLeavesKeepTheSpeechModel(): Unit = runBlocking {
        withLoadedModel("background-release-listening-test", delaySeconds = 1) { session ->
            ListeningService.running = true
            withContext(Dispatchers.Main) {
                session.screenStarted()
                session.screenStopped()
            }
            delay(4_000)
            assertEquals(PipelinePhase.Listening, session.pipeline.phase)
            assertEquals(1, session.pipeline.loadedModelCount)
        }
    }

    @Test
    fun pausedCaptionsWithTheServiceStillRunningKeepTheModelUntilTheServiceEnds(): Unit = runBlocking {
        withLoadedModel("background-release-service-test", delaySeconds = 1) { session ->
            ListeningService.running = true
            withContext(Dispatchers.Main) {
                session.pipeline.pause()
                session.screenStarted()
                session.screenStopped()
            }
            delay(4_000)
            assertEquals(1, session.pipeline.loadedModelCount)
            ListeningService.running = false
            assertTrue("the model stayed loaded after the service ended", modelGivenBack(session, 8_000))
        }
    }

    private suspend fun withVoiceSession(name: String, body: suspend (CaptionSession) -> Unit) {
        val work = File(context.cacheDir, name).apply { deleteRecursively(); mkdirs() }
        val session = withContext(Dispatchers.Main) {
            CaptionSession(
                context,
                SettingsHolder(SettingsStore(File(work, "settings.json"))),
                HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()),
                CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()),
                ClipAudio(FloatArray(16_000)),
                historyFolder = File(work, "history"),
            ).also {
                it.appIsActive = true
                it.backgroundReleaseDelaySeconds = { 1 }
                it.refreshVoice()
            }
        }
        try {
            session.voice.awaitEnglishVoice()
            body(session)
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    @Test
    fun outOfSightTheAppLetsGoOfThePhonesSpeechEngineAndConnectsAgainOnReturn(): Unit = runBlocking {
        withVoiceSession("voice-rest-test") { session ->
            val voices = session.voice.installed.value
            withContext(Dispatchers.Main) {
                session.screenStarted()
                session.screenStopped()
            }
            val letGo = withTimeoutOrNull(6_000) {
                while (!session.voice.isResting) delay(100)
                true
            }
            assertNotNull("the speech engine was still held out of sight", letGo)
            withContext(Dispatchers.Main) {
                session.screenStarted()
                session.refreshVoice()
            }
            assertFalse("still let go after coming back", session.voice.isResting)
            assertEquals(voices, session.voice.installed.value)
            val said = CopyOnWriteArrayList<Boolean>()
            withContext(Dispatchers.Main) {
                session.voice.onSpeakingChanged = { said += it }
                session.voice.speak("Hello there", 0.5f)
            }
            withTimeoutOrNull(10_000) { while (said.lastOrNull() != false) delay(100) }
            assertEquals("the reply after coming back", listOf(true, false), said.toList())
        }
    }

    @Test
    fun aReplyStillBeingSaidWhenTheAppLeavesIsNotCutOff(): Unit = runBlocking {
        withVoiceSession("voice-rest-speaking-test") { session ->
            withContext(Dispatchers.Main) { session.voice.speak("Please read this sentence aloud slowly. ".repeat(20).trim(), 0.5f) }
            val speaking = withTimeoutOrNull(10_000) {
                while (!session.voice.isSpeaking) delay(100)
                true
            }
            assertNotNull("never spoke", speaking)
            withContext(Dispatchers.Main) {
                session.screenStarted()
                session.screenStopped()
            }
            delay(4_000)
            assertTrue("the reply was cut off", session.voice.isSpeaking)
            assertFalse("let go of the speech engine in the middle of a reply", session.voice.isResting)
            withContext(Dispatchers.Main) { session.voice.stop() }
            val letGo = withTimeoutOrNull(6_000) {
                while (!session.voice.isResting) delay(100)
                true
            }
            assertNotNull("the speech engine was still held once the reply ended", letGo)
        }
    }

    @Test
    fun soundAlertsOnlyChosenDuringARecordingHandOverTakesTheHandOverAway(): Unit = runBlocking {
        val work = File(context.cacheDir, "handover-sounds-only-test").apply { deleteRecursively(); mkdirs() }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, SettingsHolder(SettingsStore(File(work, "settings.json"))), HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()), CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)), modelFolder = File(work, "no-model"), historyFolder = File(work, "history"))
        }
        try {
            withContext(Dispatchers.Main) { session.listen() }
            val handedOver = withTimeoutOrNull(10_000) {
                while (!withContext(Dispatchers.Main) { session.pipeline.phase.isTransitioning.also { if (it) session.stopCaptionsForRecording() } }) delay(2)
                true
            }
            assumeTrue("the start never showed a loading phase", handedOver == true)
            val shown = withTimeoutOrNull(5_000) {
                while (!CaptionState.screen.value.pausedForRecording) delay(10)
                true
            }
            assertTrue("handed over: ${CaptionState.screen.value.phase}", shown == true)
            withContext(Dispatchers.Main) { session.listenForSoundsOnly() }
            val dropped = withTimeoutOrNull(5_000) {
                while (CaptionState.screen.value.pausedForRecording) delay(10)
                true
            }
            assertTrue("the person's own choice ends the hand-over", dropped == true)
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    @Test
    fun fixItEveryTimeWithTheListFullKeepsEverySavedFixWhileOneAlreadyListedIsStillReplaced(): Unit = runBlocking {
        val work = File(context.cacheDir, "full-word-fixes-test").apply { deleteRecursively(); mkdirs() }
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        val full = (0 until WordFixes.MAXIMUM_FIXES).map { WordFix("word$it", "Word $it") }
        settings.change { it.wordFixes = full }
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, settings, HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()), CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)), modelFolder = File(work, "no-model"), historyFolder = File(work, "history"))
        }
        try {
            withContext(Dispatchers.Main) { session.saveWordFix("aval", "Avi", everyTime = true) }
            assertEquals("the last fix in the list was dropped without a word", full, settings.current.value.wordFixes)
            assertTrue("the line's word still joins the names list", "Avi" in settings.current.value.vocabulary)
            withContext(Dispatchers.Main) { session.saveWordFix("word7", "Word Seven", everyTime = true) }
            assertEquals(listOf(WordFix("word7", "Word Seven")) + full.filter { it.heard != "word7" }, settings.current.value.wordFixes)
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
        }
    }

    // History's saving switch and its keeping time wrote the settings file,
    // and the keeping time cleared the shared copies, on the main thread: on
    // a phone slow to write the screen froze for it, and a write that stuck
    // could close the app as not responding. Both still show the choice at
    // once, and the file and the shared copies follow off the main thread.
    @Test
    fun historysSavingSwitchAndKeepingTimeWriteNoFileOnTheMainThread(): Unit = runBlocking {
        assumeTrue(Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
        val work = File(context.cacheDir, "main-thread-writes-test").apply { deleteRecursively(); mkdirs() }
        val settingsFile = File(work, "settings.json")
        val settings = SettingsHolder(SettingsStore(settingsFile))
        val shared = File(context.cacheDir, CaptionSession.SHARED_FOLDER).also { it.mkdirs() }.resolve("Conversation from Ozen.txt")
        shared.writeText("Main thread writes test")
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, settings, HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()), CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)), modelFolder = File(work, "no-model"), historyFolder = File(work, "history"))
        }
        try {
            val switching = mainThreadWrites { session.savedConversations.switchSaving(false) }
            assertFalse("the switch did not show saving off at once", settings.current.value.saveHistory)
            val keeping = mainThreadWrites { session.savedConversations.keepFor(HistoryRetention.Week) }
            assertEquals(HistoryRetention.Week, settings.current.value.historyRetention)
            assertEquals("written on the main thread", mapOf("saving switch" to emptyList<String>(), "keeping time" to emptyList()), mapOf("saving switch" to switching, "keeping time" to keeping))
            val written = withTimeoutOrNull(5_000) {
                while (SettingsStore(settingsFile).load().let { it.saveHistory || it.historyRetention != HistoryRetention.Week }) delay(50)
                true
            }
            assertNotNull("the settings file never took both choices", written)
            assertFalse("the shared copy was left behind", shared.exists())
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
            shared.delete()
        }
    }

    // A shorter keeping time chosen just as History closed was kept, but
    // History's leaving cancelled the rest: the old conversations it said
    // it would delete, and the shared copies, stayed on the phone.
    @Test
    fun aShorterKeepingTimeStillDeletesOldConversationsAndSharedCopiesWhenHistoryClosesMeanwhile(): Unit = runBlocking {
        val work = File(context.cacheDir, "keeping-time-closed-test").apply { deleteRecursively(); mkdirs() }
        val history = File(work, "history")
        val store = TranscriptHistoryStore(history)
        val longAgo = System.currentTimeMillis() / 1_000.0 - 40 * 86_400
        val old = TranscriptSessionRecord(
            startedAt = longAgo,
            endedAt = longAgo + 60,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = listOf(SavedSegment(UUID.randomUUID(), "Keeping time test from long ago", null, null, longAgo, true)),
        )
        assertTrue(store.save(old))
        val shared = File(context.cacheDir, CaptionSession.SHARED_FOLDER).also { it.mkdirs() }.resolve("Conversation from Ozen.txt")
        shared.writeText("Keeping time test")
        val settings = SettingsHolder(SettingsStore(File(work, "settings.json")))
        val session = withContext(Dispatchers.Main) {
            CaptionState.clear()
            CaptionSession(context, settings, HomeServerCodeStore(File(work, "code"), KeystoreCodeCipher()), CloudKeyStore(File(work, "cloud-keys"), KeystoreCodeCipher()), ClipAudio(FloatArray(0)), modelFolder = File(work, "no-model"), historyFolder = history)
        }
        try {
            withContext(Dispatchers.Main) {
                launch(start = CoroutineStart.UNDISPATCHED) { session.savedConversations.keepFor(HistoryRetention.Week) }.cancel()
            }
            val cleaned = withTimeoutOrNull(5_000) {
                while (store.load(old.id) != null || shared.exists()) delay(50)
                true
            }
            assertNotNull("History closing as the keeping time was saved left the old conversation or the shared copy behind", cleaned)
            assertEquals(HistoryRetention.Week, settings.current.value.historyRetention)
        } finally {
            withContext(Dispatchers.Main) {
                session.close()
                CaptionState.clear()
            }
            work.deleteRecursively()
            shared.delete()
        }
    }

    /** The selected writes the main thread made while [work] ran there, as StrictMode saw them. */
    private suspend fun mainThreadWrites(
        sources: List<String> = listOf("SettingsStore", "TranscriptHistory", "forgetSharedCopy"),
        work: suspend () -> Unit,
    ): List<String> {
        val seen = CopyOnWriteArrayList<String>()
        val before = withContext(Dispatchers.Main) {
            StrictMode.getThreadPolicy().also {
                StrictMode.setThreadPolicy(
                    StrictMode.ThreadPolicy.Builder().detectDiskWrites().penaltyListener({ it.run() }) { violation ->
                        seen += violation.stackTrace.filter { it.className.startsWith("com.arbelonson.ozen") }.joinToString(" < ") { "${it.className.substringAfterLast('.')}.${it.methodName}" }
                    }.build(),
                )
            }
        }
        try {
            withContext(Dispatchers.Main) { work() }
            // StrictMode reports what it saw after the main thread's step.
            withContext(Dispatchers.Main) {}
        } finally {
            withContext(Dispatchers.Main) { StrictMode.setThreadPolicy(before) }
        }
        return seen.filter { steps -> sources.any { it in steps } }.map { it.split(" < ").take(4).joinToString(" < ") }.distinct()
    }
}
