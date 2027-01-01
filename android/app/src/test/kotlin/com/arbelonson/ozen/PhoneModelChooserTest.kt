package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.ModelFitWatch
import com.arbelonson.ozen.core.NetworkConditions
import com.arbelonson.ozen.core.PhoneCheckState
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelDeletion
import com.arbelonson.ozen.core.PhoneModelDownloader
import com.arbelonson.ozen.core.PhoneModelEstimate
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.PhoneSpeed
import com.arbelonson.ozen.core.ReleaseFileFetching
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.StorageSpaceGate
import com.arbelonson.ozen.core.UILanguage
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.net.URI
import java.nio.file.Files
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent

@OptIn(ExperimentalCoroutinesApi::class)
class PhoneModelChooserTest {
    private val folder = Files.createTempDirectory("ozen-chooser").toFile()
    private val models = File(folder, "models").also { it.mkdirs() }
    private var savesRefused = false
    private val settingsStore = SettingsStore(File(folder, "ozen-settings.json"))
    private val settings = SettingsHolder(settingsStore) { next ->
        if (savesRefused) throw IOException("No space left on device")
        settingsStore.saveTakingUp(next)
    }
    private val scope = TestScope()
    private var applied = 0
    private var network: NetworkConditions? = NetworkConditions.wifi
    private var free: Long? = 100_000_000_000
    private var measured: PhoneSpeed? = PhoneSpeed(300.0, 4, 1.0)
    private var corrupt = false
    private var measureCalls = 0
    private var testTakes = 0L
    private var duringTest: () -> Unit = {}
    private val busy = MutableStateFlow(false)
    private val fetched = ArrayList<String>()
    private val starts = ArrayList<Long>()
    private var cutAt: Long? = null
    private var whenReceived: () -> Unit = {}
    private var afterStopped: () -> Unit = {}
    private val roomAsked = ArrayList<Pair<Long, Int>>()
    private var breaksLeft = 0
    private var downloadsStarted = 0
    private var whenHashing: () -> Unit = {}
    private var diskFull = false
    private var memory: Long? = null

    private val fetcher = object : ReleaseFileFetching {
        override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
            val model = PhoneModelCatalog.all.first { model -> model.source.files.any { it.url == url } }
            fetched += model.file
            starts += from
            if (diskFull) throw IOException("write failed: ENOSPC (No space left on device)")
            if (breaksLeft != 0) {
                if (breaksLeft > 0) breaksLeft -= 1
                RandomAccessFile(appendingTo, "rw").use { it.setLength(1_000_000) }
                throw IOException("connection reset")
            }
            val end = cutAt ?: model.source.files.first { it.url == url }.bytes
            RandomAccessFile(appendingTo, "rw").use { it.setLength(if (corrupt) 10 else end) }
            whenReceived()
            try {
                received(end - from)
            } catch (stopped: IOException) {
                afterStopped()
                throw stopped
            }
        }

        override fun sha256(file: File): String {
            whenHashing()
            return PhoneModelCatalog.all.flatMap { it.source.files }.first { it.bytes == file.length() }.sha256
        }
    }

    private val chooser = PhoneModelChooser(
        settings = settings,
        modelFolder = models,
        fetcher = { fetcher },
        network = { network },
        freeSpace = { free },
        makeRoom = { bytes -> roomAsked += bytes to fetched.size },
        scope = scope,
        measure = { progress ->
            measureCalls += 1
            progress(0.5f)
            duringTest()
            delay(testTakes)
            measured
        },
        applied = { applied += 1 },
        captionsBusy = busy,
        totalMemory = { memory },
        io = StandardTestDispatcher(scope.testScheduler),
        device = "Pixel 7",
        downloadStarted = { downloadsStarted += 1 },
    )

    @AfterTest
    fun removeFolder() {
        folder.deleteRecursively()
    }

    private fun have(file: String) = File(models, file).writeBytes(ByteArray(4))

    private fun saved(): AppSettings {
        settings.waitForWrites()
        return SettingsHolder(SettingsStore(File(folder, "ozen-settings.json"))).current.value
    }

    @Test
    fun `before anything is on the phone a choice is made at once, with nothing downloaded until captions start`() {
        chooser.choose("ggml-small-q5_1.bin")
        assertEquals("ggml-small-q5_1.bin", saved().phoneModelFile)
        assertEquals("small", saved().whisperModelVariant)
        assertEquals(1, applied)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        assertTrue(fetched.isEmpty())
    }

    @Test
    fun `with captions running on a model that is on the phone, another is downloaded first and the old one stays until it is ready`() {
        have("ggml-ozen-a3-q5_0.bin")
        chooser.choose("ggml-base-q5_1.bin")
        assertNull(saved().phoneModelFile)
        assertEquals(0, applied)
        assertEquals(PhoneModelSwitch.Downloading("ggml-base-q5_1.bin", 0.0), chooser.switching.value)
        scope.runCurrent()
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        assertEquals(1, applied)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        assertTrue("ggml-base-q5_1.bin" in chooser.installed.value)
    }

    @Test
    fun `a model already on the phone is switched to at once without downloading`() {
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-small-q5_1.bin")
        chooser.choose("ggml-small-q5_1.bin")
        assertEquals("ggml-small-q5_1.bin", saved().phoneModelFile)
        assertEquals(1, applied)
        assertTrue(fetched.isEmpty())
    }

    @Test
    fun `choosing the recommended model again is stored as no choice`() {
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-small-q5_1.bin")
        chooser.choose("ggml-small-q5_1.bin")
        chooser.choose("ggml-ozen-a3-q5_0.bin")
        assertNull(saved().phoneModelFile)
        assertEquals("ozen-turbo-hebrew-a3-8bit", saved().whisperModelVariant)
        assertEquals(2, applied)
    }

    @Test
    fun `a model the spoken language is not offered cannot be chosen`() {
        settings.change { it.spokenLanguage = UILanguage.English }
        chooser.choose("ggml-ozen-a3-q5_0.bin")
        chooser.choose("ggml-gone.bin")
        assertNull(saved().phoneModelFile)
        assertEquals(0, applied)
    }

    @Test
    fun `without room the download does not start, says how much is missing, and the old model stays`() {
        have("ggml-ozen-a3-q5_0.bin")
        free = 100_000_000
        chooser.choose("ggml-base-q5_1.bin")
        val state = chooser.switching.value as PhoneModelSwitch.NotEnoughRoom
        assertEquals("ggml-base-q5_1.bin", state.file)
        assertTrue(state.megabytes > 0)
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
        assertNull(saved().phoneModelFile)
    }

    @Test
    fun `before a switch downloads, room is asked for once, for the whole model with its margin, ahead of the first byte`() {
        have("ggml-ozen-a3-q5_0.bin")
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        val model = PhoneModelCatalog.all.first { it.file == "ggml-base-q5_1.bin" }
        val megabytes = (model.bytes + StorageSpaceGate.BYTES_PER_MEGABYTE - 1) / StorageSpaceGate.BYTES_PER_MEGABYTE
        assertEquals(listOf((StorageSpaceGate.requiredMegabytes(megabytes.toInt()) * StorageSpaceGate.BYTES_PER_MEGABYTE) to 0), roomAsked)
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
    }

    @Test
    fun `no room is asked for when the phone is too full to start the download`() {
        have("ggml-ozen-a3-q5_0.bin")
        free = 100_000_000
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertTrue(roomAsked.isEmpty())
    }

    @Test
    fun `on the phone plan with cellular downloads off it waits for Wi-Fi, and offline it says so`() {
        have("ggml-ozen-a3-q5_0.bin")
        network = NetworkConditions.cellular
        chooser.choose("ggml-base-q5_1.bin")
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), chooser.switching.value)
        network = NetworkConditions.offline
        chooser.choose("ggml-base-q5_1.bin")
        assertEquals(PhoneModelSwitch.Offline("ggml-base-q5_1.bin"), chooser.switching.value)
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
    }

    @Test
    fun `while the finished download is being checked the Settings state says so, at full length`() {
        have("ggml-ozen-a3-q5_0.bin")
        var seen: PhoneModelSwitch? = null
        whenHashing = { seen = chooser.switching.value }
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Downloading("ggml-base-q5_1.bin", 1.0, checking = true), seen)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
    }

    @Test
    fun `a disk that fills up during a download says there is no room, and does not try again by itself`() {
        have("ggml-ozen-a3-q5_0.bin")
        diskFull = true
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        val state = chooser.switching.value as PhoneModelSwitch.NotEnoughRoom
        assertEquals("ggml-base-q5_1.bin", state.file)
        assertTrue(state.megabytes > 0)
        scope.advanceTimeBy(30 * 60 * 1000L)
        scope.runCurrent()
        assertEquals(1, fetched.size)
        assertEquals(state, chooser.switching.value)
        assertNull(saved().phoneModelFile)
    }

    @Test
    fun `a download that arrives damaged fails and leaves the old model chosen`() {
        have("ggml-ozen-a3-q5_0.bin")
        corrupt = true
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Failed("ggml-base-q5_1.bin"), chooser.switching.value)
        assertNull(saved().phoneModelFile)
        assertEquals(0, applied)
        assertFalse(File(models, "ggml-base-q5_1.bin").exists())
    }

    @Test
    fun `the phone test saves its speed, shows its progress, and can pick the best model for this phone`() {
        chooser.runCheck(thenChooseBest = false)
        assertEquals(PhoneCheckState.Running(0f), chooser.check.value)
        scope.runCurrent()
        assertEquals(PhoneCheckState.Idle, chooser.check.value)
        assertEquals(PhoneSpeed(300.0, 4, 1.0, device = "Pixel 7"), saved().phoneSpeed)
        assertNull(saved().phoneModelFile)
        measured = PhoneSpeed(12.0, 2, 2.0)
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, saved().phoneModelFile)
        assertEquals(12.0, saved().phoneSpeed!!.gflops)
    }

    @Test
    fun `choosing by hand a model the phone is behind on remembers it, so it is never offered back`() {
        settings.change { it.phoneSpeed = PhoneSpeed(60.0, 4, 1.0) }
        chooser.choose("ggml-large-v3-turbo-q5_0.bin", byHand = true)
        assertEquals(listOf(ModelFitWatch.dismissalKey("large-v3-v20240930_626MB", "Pixel 7")), saved().modelFitDismissed)
    }

    @Test
    fun `choosing by hand against a check made on another phone remembers nothing`() {
        settings.change { it.phoneSpeed = PhoneSpeed(60.0, 4, 1.0, device = "Galaxy S10") }
        chooser.choose("ggml-large-v3-turbo-q5_0.bin", byHand = true)
        assertEquals(emptyList(), saved().modelFitDismissed)
    }

    @Test
    fun `choosing by hand a model that keeps up, or choosing without a hand, remembers nothing`() {
        settings.change { it.phoneSpeed = PhoneSpeed(900.0, 4, 1.0) }
        chooser.choose("ggml-large-v3-turbo-q5_0.bin", byHand = true)
        settings.change { it.phoneSpeed = PhoneSpeed(60.0, 4, 2.0) }
        chooser.choose("ggml-ozen-a3-q5_0.bin")
        assertEquals(emptyList(), saved().modelFitDismissed)
    }

    @Test
    fun `a phone test that cannot measure says it failed and saves nothing`() {
        measured = null
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertEquals(PhoneCheckState.Failed, chooser.check.value)
        assertNull(saved().phoneSpeed)
        assertNull(saved().phoneModelFile)
    }

    @Test
    fun `the phone test does not start while captions are listening, so it cannot slow them or read a busy phone as slow`() {
        busy.value = true
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertEquals(0, measureCalls)
        assertEquals(PhoneCheckState.Idle, chooser.check.value)
        assertNull(saved().phoneSpeed)
        assertNull(saved().phoneModelFile)
    }

    @Test
    fun `a phone test running when captions start is stopped and saves nothing`() {
        testTakes = 10_000
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertEquals(1, measureCalls)
        scope.advanceTimeBy(3_000)
        busy.value = true
        scope.advanceTimeBy(20_000)
        assertEquals(PhoneCheckState.Idle, chooser.check.value)
        assertNull(saved().phoneSpeed)
        assertNull(saved().phoneModelFile)
    }

    @Test
    fun `changing the spoken language during the phone test keeps the automatic choice from being applied`() {
        measured = PhoneSpeed(12.0, 2, 2.0)
        duringTest = { settings.change { it.spokenLanguage = UILanguage.English } }
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertEquals(12.0, saved().phoneSpeed!!.gflops)
        assertNull(saved().phoneModelFile)
        assertEquals(0, applied)
    }

    @Test
    fun `picking the default model during the phone test keeps the automatic choice from replacing it`() {
        measured = PhoneSpeed(12.0, 2, 2.0)
        duringTest = { chooser.choose(PhoneModelCatalog.OZEN_HEBREW_FILE) }
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertNull(saved().phoneModelFile)
    }

    @Test
    fun `a model picked during the phone test is kept too`() {
        measured = PhoneSpeed(12.0, 2, 2.0)
        duringTest = { chooser.choose("ggml-small-q5_1.bin") }
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertEquals("ggml-small-q5_1.bin", saved().phoneModelFile)
    }

    @Test
    fun `keeping the recommended model during the phone test leaves the choice to the test, which picks what a slow 2 GB phone can run`() {
        memory = 1_850_000_000
        measured = PhoneSpeed(20.0, 4, 2.0)
        testTakes = 10_000
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertTrue(chooser.followTheTest())
        assertTrue(fetched.isEmpty())
        scope.advanceTimeBy(20_000)
        scope.runCurrent()
        assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, saved().phoneModelFile)
    }

    @Test
    fun `keeping the recommended model during the phone test replaces a model picked by hand before it`() {
        measured = PhoneSpeed(20.0, 4, 2.0)
        testTakes = 10_000
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        chooser.choose("ggml-small-q5_1.bin", byHand = true)
        assertTrue(chooser.followTheTest())
        scope.advanceTimeBy(20_000)
        scope.runCurrent()
        assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, saved().phoneModelFile)
    }

    @Test
    fun `a model picked by hand after keeping the recommended one during the phone test stays the choice`() {
        measured = PhoneSpeed(20.0, 4, 2.0)
        testTakes = 10_000
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertTrue(chooser.followTheTest())
        chooser.choose("ggml-small-q5_1.bin", byHand = true)
        scope.advanceTimeBy(20_000)
        scope.runCurrent()
        assertEquals("ggml-small-q5_1.bin", saved().phoneModelFile)
    }

    @Test
    fun `keeping the recommended model during a phone test that fails chooses the one recommended without a speed figure`() {
        memory = 1_850_000_000
        measured = null
        testTakes = 10_000
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertTrue(chooser.followTheTest())
        scope.advanceTimeBy(20_000)
        scope.runCurrent()
        assertEquals(PhoneCheckState.Failed, chooser.check.value)
        assertEquals(PhoneModelEstimate.recommend(UILanguage.Hebrew, null, 1_850_000_000).file, saved().phoneModelFile)
    }

    @Test
    fun `keeping the recommended model during a phone test that fails goes by this phone's memory, not by a speed measured on another phone`() {
        memory = 1_850_000_000
        settings.change { it.phoneSpeed = PhoneSpeed(1_000.0, 8, 1.0, device = "Galaxy S10") }
        measured = null
        testTakes = 10_000
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertTrue(chooser.followTheTest())
        scope.advanceTimeBy(20_000)
        scope.runCurrent()
        assertEquals(PhoneCheckState.Failed, chooser.check.value)
        assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, saved().phoneModelFile)
    }

    @Test
    fun `a model this phone has too little memory for in all is not downloaded or chosen, the model in use stays and the list says why under its row, while a phone with the memory gets it`() {
        memory = 1_850_000_000
        have("ggml-ozen-a3-q5_0.bin")
        chooser.choose("ggml-ivrit-large-v3-turbo.bin", byHand = true)
        scope.runCurrent()
        assertTrue(fetched.isEmpty(), "downloaded: $fetched")
        assertNull(saved().phoneModelFile)
        assertEquals("ggml-ivrit-large-v3-turbo.bin", chooser.switching.value.fileOrNull)
        assertEquals(0, applied)

        memory = 2_600_000_000
        chooser.choose("ggml-ivrit-large-v3-turbo.bin", byHand = true)
        scope.runCurrent()
        assertEquals(listOf("ggml-ivrit-large-v3-turbo.bin"), fetched)
        assertEquals("ggml-ivrit-large-v3-turbo.bin", saved().phoneModelFile)
    }

    @Test
    fun `a model this phone has too little memory for in all is not switched to even when its file is on the phone`() {
        memory = 1_850_000_000
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-ivrit-large-v3-turbo.bin")
        chooser.choose("ggml-ivrit-large-v3-turbo.bin", byHand = true)
        scope.runCurrent()
        assertNull(saved().phoneModelFile)
        assertEquals(0, applied)
    }

    @Test
    fun `with no phone test running, keeping the recommended model is left to the caller and nothing waits for a test`() {
        assertFalse(chooser.followTheTest())
        measured = PhoneSpeed(12.0, 2, 2.0)
        chooser.runCheck(thenChooseBest = false)
        scope.runCurrent()
        assertNull(saved().phoneModelFile)
    }

    @Test
    fun `a result that arrives just as captions start is thrown away, not saved or acted on`() {
        measured = PhoneSpeed(12.0, 2, 2.0)
        duringTest = { busy.value = true }
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertEquals(PhoneCheckState.Idle, chooser.check.value)
        assertNull(saved().phoneSpeed)
        assertNull(saved().phoneModelFile)
    }

    private fun waitingOnCellular(file: String = "ggml-base-q5_1.bin") {
        have("ggml-ozen-a3-q5_0.bin")
        network = NetworkConditions.cellular
        chooser.choose(file)
    }

    private fun stopTheDownloadHalfWayWhenWiFiGoes() {
        cutAt = 1_000_000
        whenReceived = { network = NetworkConditions.cellular }
    }

    private fun letTheDownloadFinish() {
        cutAt = null
        whenReceived = {}
    }

    @Test
    fun `a model waiting for Wi-Fi is downloaded and chosen when Wi-Fi comes back`() {
        waitingOnCellular()
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), chooser.switching.value)
        chooser.resumeWaiting()
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), chooser.switching.value)
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        assertEquals(PhoneModelSwitch.Downloading("ggml-base-q5_1.bin", 0.0), chooser.switching.value)
        scope.runCurrent()
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        assertEquals(1, applied)
    }

    @Test
    fun `a model waiting for a connection is downloaded when one comes back`() {
        have("ggml-ozen-a3-q5_0.bin")
        network = NetworkConditions.offline
        chooser.choose("ggml-base-q5_1.bin")
        assertEquals(PhoneModelSwitch.Offline("ggml-base-q5_1.bin"), chooser.switching.value)
        chooser.resumeWaiting()
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
        assertEquals(PhoneModelSwitch.Offline("ggml-base-q5_1.bin"), chooser.switching.value)
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        assertEquals(1, applied)
    }

    @Test
    fun `a download stopped because Wi-Fi went carries on from the part already there when it is back`() {
        have("ggml-ozen-a3-q5_0.bin")
        stopTheDownloadHalfWayWhenWiFiGoes()
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), chooser.switching.value)
        assertEquals(1_000_000L, File(models, "ggml-base-q5_1.bin.part").length())
        assertNull(saved().phoneModelFile)
        letTheDownloadFinish()
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals(listOf(0L, 1_000_000L), starts)
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
    }

    @Test
    fun `allowing cellular downloads while a model waits for Wi-Fi starts it on cellular`() {
        waitingOnCellular()
        settings.change { it.allowCellularModelDownload = true }
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals(NetworkConditions.cellular, network)
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
    }

    @Test
    fun `a model chosen after the wait began is not replaced by the one that was waiting`() {
        waitingOnCellular()
        have("ggml-small-q5_1.bin")
        chooser.choose("ggml-small-q5_1.bin")
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
        assertEquals("ggml-small-q5_1.bin", saved().phoneModelFile)
        assertEquals(1, applied)
    }

    @Test
    fun `with nothing waiting a returning connection does nothing, and a second call does not download twice`() {
        have("ggml-ozen-a3-q5_0.bin")
        chooser.resumeWaiting()
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        network = NetworkConditions.cellular
        chooser.choose("ggml-base-q5_1.bin")
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        chooser.resumeWaiting()
        scope.runCurrent()
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
    }

    @Test
    fun `a connection change that still cannot download does not stop the phone test from choosing its model`() {
        waitingOnCellular("ggml-small-q5_1.bin")
        measured = PhoneSpeed(12.0, 2, 2.0)
        duringTest = { chooser.resumeWaiting() }
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi(PhoneModelCatalog.LIVE_HEBREW_FILE), chooser.switching.value)
        assertTrue(fetched.isEmpty())
    }

    @Test
    fun `a connection that returns during the phone test does not stop it from choosing its model`() {
        waitingOnCellular("ggml-small-q5_1.bin")
        measured = PhoneSpeed(12.0, 2, 2.0)
        duringTest = {
            network = NetworkConditions.wifi
            chooser.resumeWaiting()
        }
        chooser.runCheck(thenChooseBest = true)
        scope.runCurrent()
        assertEquals(PhoneModelCatalog.LIVE_HEBREW_FILE, saved().phoneModelFile)
    }

    @Test
    fun `a download that loses every connection waits for one and carries on from the part already there`() {
        have("ggml-ozen-a3-q5_0.bin")
        cutAt = 1_000_000
        whenReceived = {
            network = NetworkConditions.offline
            throw IOException("the connection dropped")
        }
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Offline("ggml-base-q5_1.bin"), chooser.switching.value)
        letTheDownloadFinish()
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals(listOf(0L, 1_000_000L), starts)
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
    }

    @Test
    fun `a model the spoken language no longer offers is not downloaded when Wi-Fi comes back`() {
        have("ggml-ozen-a3-q5_0.bin")
        network = NetworkConditions.cellular
        chooser.choose("ggml-ivrit-large-v3-turbo.bin")
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-ivrit-large-v3-turbo.bin"), chooser.switching.value)
        settings.change { it.spokenLanguage = UILanguage.English }
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
        assertNull(saved().phoneModelFile)
        assertEquals(0, applied)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
    }

    @Test
    fun `deleting the unfinished download of the waiting model ends the wait`() {
        have("ggml-ozen-a3-q5_0.bin")
        stopTheDownloadHalfWayWhenWiFiGoes()
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), chooser.switching.value)
        letTheDownloadFinish()
        var result: PhoneModelDeletion.Result? = null
        scope.launch { result = chooser.delete("ggml-base-q5_1.bin") }
        scope.runCurrent()
        assertEquals(PhoneModelDeletion.Result.Freed(1_000_000), result)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
        assertNull(saved().phoneModelFile)
    }

    @Test
    fun `Wi-Fi back just as the unfinished download of the waiting model is deleted does not fetch it again`() {
        have("ggml-ozen-a3-q5_0.bin")
        stopTheDownloadHalfWayWhenWiFiGoes()
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), chooser.switching.value)
        letTheDownloadFinish()
        val connection = scope.launch(Dispatchers.Unconfined) {
            chooser.partial.collect { left ->
                if (left.isEmpty()) {
                    network = NetworkConditions.wifi
                    chooser.resumeWaiting()
                }
            }
        }
        scope.launch { chooser.delete("ggml-base-q5_1.bin") }
        scope.runCurrent()
        connection.cancel()
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
        assertNull(saved().phoneModelFile)
    }

    @Test
    fun `the room a model lacks is what the download would say, and none for a model already on the phone`() {
        free = 100_000_000
        val base = PhoneModelCatalog.byFile("ggml-base-q5_1.bin")!!
        val expected = StorageSpaceGate.shortfallMegabytes(base.megabytes, free)
        assertTrue(expected != null)
        assertEquals(expected, chooser.shortfallMegabytes("ggml-base-q5_1.bin"))
        assertNull(chooser.shortfallMegabytes("ggml-gone.bin"))
        have("ggml-base-q5_1.bin")
        assertNull(chooser.shortfallMegabytes("ggml-base-q5_1.bin"))
        free = 100_000_000_000
        assertNull(chooser.shortfallMegabytes("ggml-small-q5_1.bin"))
    }

    @Test
    fun `deleting a model clears the no room note`() {
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-small-q5_1.bin")
        free = 100_000_000
        chooser.choose("ggml-base-q5_1.bin")
        assertTrue(chooser.switching.value is PhoneModelSwitch.NotEnoughRoom)
        scope.launch { chooser.delete("ggml-small-q5_1.bin") }
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
    }

    @Test
    fun `deleting another model leaves the wait for this one`() {
        waitingOnCellular()
        have("ggml-small-q5_1.bin")
        var result: PhoneModelDeletion.Result? = null
        scope.launch { result = chooser.delete("ggml-small-q5_1.bin") }
        scope.runCurrent()
        assertEquals(PhoneModelDeletion.Result.Freed(4), result)
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), chooser.switching.value)
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
    }

    @Test
    fun `Wi-Fi back before the stopped download has reported is not missed`() {
        have("ggml-ozen-a3-q5_0.bin")
        stopTheDownloadHalfWayWhenWiFiGoes()
        afterStopped = {
            network = NetworkConditions.wifi
            chooser.resumeWaiting()
            letTheDownloadFinish()
            afterStopped = {}
        }
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(listOf("ggml-base-q5_1.bin", "ggml-base-q5_1.bin"), fetched)
        assertEquals(listOf(0L, 1_000_000L), starts)
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
    }

    @Test
    fun `a download that failed is not started again by a returning connection`() {
        have("ggml-ozen-a3-q5_0.bin")
        corrupt = true
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Failed("ggml-base-q5_1.bin"), chooser.switching.value)
        corrupt = false
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
        assertEquals(PhoneModelSwitch.Failed("ggml-base-q5_1.bin"), chooser.switching.value)
    }

    @Test
    fun `cancelling during the wait between tries stops the download for good and keeps the part already there`() {
        have("ggml-ozen-a3-q5_0.bin")
        breaksLeft = 1
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Retrying("ggml-base-q5_1.bin", 15), chooser.switching.value)
        chooser.cancelDownload()
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        scope.advanceTimeBy(10_000_000)
        scope.runCurrent()
        assertEquals(listOf(0L), starts)
        assertEquals(1_000_000L, File(models, "ggml-base-q5_1.bin.part").length())
        assertNull(saved().phoneModelFile)
    }

    @Test
    fun `cancelling with nothing downloading changes nothing`() {
        have("ggml-ozen-a3-q5_0.bin")
        chooser.cancelDownload()
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
    }

    @Test
    fun `trying again after a failed download fetches the model again and uses it`() {
        have("ggml-ozen-a3-q5_0.bin")
        corrupt = true
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Failed("ggml-base-q5_1.bin"), chooser.switching.value)
        corrupt = false
        chooser.retryDownload("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(listOf("ggml-base-q5_1.bin", "ggml-base-q5_1.bin"), fetched)
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
    }

    @Test
    fun `trying again after a failure still waits for Wi-Fi when mobile data is not allowed`() {
        have("ggml-ozen-a3-q5_0.bin")
        corrupt = true
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Failed("ggml-base-q5_1.bin"), chooser.switching.value)
        settings.change { it.allowCellularModelDownload = false }
        network = NetworkConditions.cellular
        chooser.retryDownload("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), chooser.switching.value)
        assertEquals(1, fetched.size)
    }

    @Test
    fun `trying again when nothing failed does nothing`() {
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-small-q5_1.bin")
        chooser.choose("ggml-small-q5_1.bin")
        chooser.retryDownload("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(emptyList<String>(), fetched)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
    }

    @Test
    fun `trying again for a model the person has since moved on from does not download it`() {
        have("ggml-ozen-a3-q5_0.bin")
        corrupt = true
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Failed("ggml-base-q5_1.bin"), chooser.switching.value)
        chooser.choose("ggml-small-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Failed("ggml-small-q5_1.bin"), chooser.switching.value)
        corrupt = false
        chooser.retryDownload("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(listOf("ggml-base-q5_1.bin", "ggml-small-q5_1.bin"), fetched)
        assertEquals(PhoneModelSwitch.Failed("ggml-small-q5_1.bin"), chooser.switching.value)
    }

    @Test
    fun `trying again after another model was switched to does not download the failed one`() {
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-small-q5_1.bin")
        corrupt = true
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        chooser.choose("ggml-small-q5_1.bin")
        corrupt = false
        chooser.retryDownload("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
        assertEquals("ggml-small-q5_1.bin", saved().phoneModelFile)
    }

    @Test
    fun `trying again in a fresh process, with no choice made in it yet, downloads the model the notice named`() {
        have("ggml-ozen-a3-q5_0.bin")
        chooser.retryDownload("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
    }

    @Test
    fun `cancelling a download that has begun writing shows the part it left and lets it be deleted`() {
        have("ggml-ozen-a3-q5_0.bin")
        whenReceived = { chooser.cancelDownload() }
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        assertTrue("ggml-base-q5_1.bin" in chooser.partial.value)
        assertNull(saved().phoneModelFile)
    }

    private fun hebrewOnSmall() {
        have("ggml-small-q5_1.bin")
        settings.change {
            it.spokenLanguage = UILanguage.Hebrew
            it.phoneModelFile = "ggml-small-q5_1.bin"
            it.whisperModelVariant = "small"
        }
    }

    @Test
    fun `a language change ends an unavailable model's retry before the timer fires`() {
        hebrewOnSmall()
        val file = PhoneModelCatalog.OZEN_HEBREW_FILE
        breaksLeft = 1
        chooser.choose(file, byHand = true)
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Retrying(file, 15), chooser.switching.value)
        speak(UILanguage.English)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        scope.advanceTimeBy(15_000)
        scope.runCurrent()
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        assertEquals(listOf(file), fetched)
        assertEquals(1_000_000L, File(models, "$file.part").length())
        assertEquals("small", saved().phoneModel.variant)
        assertEquals(0, applied)
    }

    @Test
    fun `a Hebrew-only model stops waiting for Wi-Fi as soon as English is selected`() {
        hebrewOnSmall()
        network = NetworkConditions.cellular
        val file = PhoneModelCatalog.OZEN_HEBREW_FILE
        chooser.choose(file, byHand = true)
        assertEquals(PhoneModelSwitch.WaitingForWiFi(file), chooser.switching.value)
        speak(UILanguage.English)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        assertTrue(fetched.isEmpty())
    }

    @Test
    fun `a Hebrew-only download that breaks after English is selected never enters the retry wait`() {
        hebrewOnSmall()
        val file = PhoneModelCatalog.OZEN_HEBREW_FILE
        cutAt = 1_000_000
        whenReceived = {
            speak(UILanguage.English)
            throw IOException("connection reset")
        }
        chooser.choose(file, byHand = true)
        scope.runCurrent()
        assertEquals(listOf(file), fetched)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        assertEquals("small", saved().phoneModel.variant)
        assertEquals(0, applied)
    }

    @Test
    fun `an offered model picked by hand still retries after a language change`() {
        hebrewOnSmall()
        val file = "ggml-base-q5_1.bin"
        breaksLeft = 1
        chooser.choose(file, byHand = true)
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Retrying(file, 15), chooser.switching.value)
        speak(UILanguage.Arabic)
        assertEquals(PhoneModelSwitch.Retrying(file, 15), chooser.switching.value)
        scope.advanceTimeBy(15_000)
        scope.runCurrent()
        assertEquals(listOf(0L, 1_000_000L), starts)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        assertEquals(file, saved().phoneModel.file)
        assertEquals(1, applied)
    }

    @Test
    fun `a failed download for the old language cannot keep offering a dead retry`() {
        hebrewOnSmall()
        val file = PhoneModelCatalog.OZEN_HEBREW_FILE
        corrupt = true
        chooser.choose(file, byHand = true)
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Failed(file), chooser.switching.value)
        speak(UILanguage.English)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        chooser.retryDownload(file)
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        assertEquals(listOf(file), fetched)
        assertEquals("small", saved().phoneModel.variant)
        assertEquals(0, applied)
    }

    private fun runOutTheWaits() {
        for (seconds in listOf(15L, 30L, 60L, 120L, 300L, 600L)) {
            scope.advanceTimeBy(seconds * 1_000)
            scope.runCurrent()
        }
    }

    @Test
    fun `a download that breaks off waits, then carries on from the part already there and the model is used`() {
        have("ggml-ozen-a3-q5_0.bin")
        breaksLeft = 1
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Retrying("ggml-base-q5_1.bin", 15), chooser.switching.value)
        assertEquals(1_000_000L, File(models, "ggml-base-q5_1.bin.part").length())
        scope.advanceTimeBy(14_999)
        scope.runCurrent()
        assertEquals(listOf(0L), starts)
        assertNull(saved().phoneModelFile)
        scope.advanceTimeBy(1)
        scope.runCurrent()
        assertEquals(listOf(0L, 1_000_000L), starts)
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        assertEquals(1, applied)
    }

    @Test
    fun `a download that always breaks off is tried six more times with growing waits, then fails and stays failed`() {
        have("ggml-ozen-a3-q5_0.bin")
        breaksLeft = -1
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        for (seconds in listOf(15L, 30L, 60L, 120L, 300L, 600L)) {
            assertEquals(PhoneModelSwitch.Retrying("ggml-base-q5_1.bin", seconds), chooser.switching.value)
            scope.advanceTimeBy(seconds * 1_000)
            scope.runCurrent()
        }
        assertEquals(PhoneModelSwitch.Failed("ggml-base-q5_1.bin"), chooser.switching.value)
        assertEquals(7, fetched.size)
        scope.advanceTimeBy(10_000_000)
        scope.runCurrent()
        assertEquals(7, fetched.size)
        assertNull(saved().phoneModelFile)
    }

    @Test
    fun `choosing another model during the wait cancels the retry`() {
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-small-q5_1.bin")
        breaksLeft = 1
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertTrue(chooser.switching.value is PhoneModelSwitch.Retrying)
        chooser.choose("ggml-small-q5_1.bin")
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        runOutTheWaits()
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
        assertEquals("ggml-small-q5_1.bin", saved().phoneModelFile)
    }

    @Test
    fun `trying again by hand during the wait replaces the pending retry instead of adding to it`() {
        have("ggml-ozen-a3-q5_0.bin")
        breaksLeft = -1
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        scope.advanceTimeBy(10_000)
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Retrying("ggml-base-q5_1.bin", 15), chooser.switching.value)
        assertEquals(2, fetched.size)
        scope.advanceTimeBy(5_000)
        scope.runCurrent()
        assertEquals(2, fetched.size)
        scope.advanceTimeBy(10_000)
        scope.runCurrent()
        assertEquals(3, fetched.size)
    }

    @Test
    fun `deleting the model during the wait cancels the retry`() {
        have("ggml-ozen-a3-q5_0.bin")
        breaksLeft = 1
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertTrue(chooser.switching.value is PhoneModelSwitch.Retrying)
        scope.launch { chooser.delete("ggml-base-q5_1.bin") }
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        runOutTheWaits()
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
        assertFalse(File(models, "ggml-base-q5_1.bin.part").exists())
    }

    @Test
    fun `a connection change during the wait starts the retry at once`() {
        have("ggml-ozen-a3-q5_0.bin")
        breaksLeft = 1
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Retrying("ggml-base-q5_1.bin", 15), chooser.switching.value)
        chooser.resumeWaiting()
        assertEquals(PhoneModelSwitch.Downloading("ggml-base-q5_1.bin", 0.0), chooser.switching.value)
        scope.runCurrent()
        assertEquals(listOf(0L, 1_000_000L), starts)
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        scope.advanceTimeBy(1_000_000)
        scope.runCurrent()
        assertEquals(2, fetched.size)
    }

    @Test
    fun `a connection change after the last try starts one more, and choosing again starts the count over`() {
        have("ggml-ozen-a3-q5_0.bin")
        breaksLeft = -1
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        runOutTheWaits()
        assertEquals(PhoneModelSwitch.Failed("ggml-base-q5_1.bin"), chooser.switching.value)
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals(8, fetched.size)
        assertEquals(PhoneModelSwitch.Failed("ggml-base-q5_1.bin"), chooser.switching.value)
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Retrying("ggml-base-q5_1.bin", 15), chooser.switching.value)
        breaksLeft = 0
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
    }

    @Test
    fun `a retry that comes due while Wi-Fi is gone waits for Wi-Fi instead of retrying on a timer`() {
        have("ggml-ozen-a3-q5_0.bin")
        breaksLeft = 1
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Retrying("ggml-base-q5_1.bin", 15), chooser.switching.value)
        network = NetworkConditions.cellular
        scope.advanceTimeBy(15_000)
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), chooser.switching.value)
        assertEquals(1, fetched.size)
    }

    @Test
    fun `the service is asked for when a download starts`() {
        have("ggml-ozen-a3-q5_0.bin")
        chooser.choose("ggml-base-q5_1.bin")
        assertEquals(1, downloadsStarted)
        scope.runCurrent()
        network = NetworkConditions.cellular
        chooser.choose("ggml-small-q5_1.bin")
        assertEquals(1, downloadsStarted)
    }

    private fun onPhone(file: String) = File(models, file).isFile

    @Test
    fun `replacing the model in use with one that must download keeps it during the download and deletes it after`() {
        have("ggml-ozen-a3-q5_0.bin")
        chooser.replaceWith("ggml-base-q5_1.bin")
        assertTrue(onPhone("ggml-ozen-a3-q5_0.bin"))
        scope.runCurrent()
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        assertFalse(onPhone("ggml-ozen-a3-q5_0.bin"))
        assertEquals(setOf("ggml-base-q5_1.bin"), chooser.installed.value)
    }

    @Test
    fun `replacing the model in use with one already on the phone deletes the old one at once`() {
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-small-q5_1.bin")
        chooser.replaceWith("ggml-small-q5_1.bin")
        assertEquals("ggml-small-q5_1.bin", saved().phoneModelFile)
        assertFalse(onPhone("ggml-ozen-a3-q5_0.bin"))
        assertEquals(setOf("ggml-small-q5_1.bin"), chooser.installed.value)
    }

    @Test
    fun `replacing the model in use keeps the old one while the new choice cannot be written`() {
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-small-q5_1.bin")
        savesRefused = true
        chooser.replaceWith("ggml-small-q5_1.bin")
        assertTrue(settings.saveFailed.value)
        assertTrue(onPhone("ggml-ozen-a3-q5_0.bin"), "the settings file still names the old model")
        assertTrue(onPhone("ggml-small-q5_1.bin"))
        savesRefused = false
        settings.change {}
        settings.waitForWrites()
        scope.runCurrent()
        assertEquals("ggml-small-q5_1.bin", saved().phoneModelFile)
        assertFalse(onPhone("ggml-ozen-a3-q5_0.bin"), "once a later write lands the old model goes")
    }

    @Test
    fun `an old model kept by a failed write stays when another model is chosen before a write lands`() {
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-small-q5_1.bin")
        have("ggml-base-q5_1.bin")
        savesRefused = true
        chooser.replaceWith("ggml-small-q5_1.bin")
        chooser.choose("ggml-base-q5_1.bin")
        savesRefused = false
        settings.change {}
        settings.waitForWrites()
        scope.runCurrent()
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        assertTrue(onPhone("ggml-ozen-a3-q5_0.bin"))
        assertTrue(onPhone("ggml-small-q5_1.bin"))
    }

    @Test
    fun `a replacing download that fails for good keeps the old model`() {
        have("ggml-ozen-a3-q5_0.bin")
        breaksLeft = -1
        chooser.replaceWith("ggml-base-q5_1.bin")
        scope.runCurrent()
        runOutTheWaits()
        assertEquals(PhoneModelSwitch.Failed("ggml-base-q5_1.bin"), chooser.switching.value)
        assertTrue(onPhone("ggml-ozen-a3-q5_0.bin"))
    }

    @Test
    fun `choosing the old model back, or another one, while a replacing download waits keeps the old model`() {
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-small-q5_1.bin")
        breaksLeft = 1
        chooser.replaceWith("ggml-base-q5_1.bin")
        scope.runCurrent()
        chooser.choose("ggml-ozen-a3-q5_0.bin")
        runOutTheWaits()
        assertTrue(onPhone("ggml-ozen-a3-q5_0.bin"))
        breaksLeft = 1
        chooser.replaceWith("ggml-base-q5_1.bin")
        scope.runCurrent()
        chooser.choose("ggml-small-q5_1.bin")
        runOutTheWaits()
        assertEquals("ggml-small-q5_1.bin", saved().phoneModelFile)
        assertTrue(onPhone("ggml-ozen-a3-q5_0.bin"))
        assertTrue(onPhone("ggml-small-q5_1.bin"))
    }

    @Test
    fun `a replacing download that waited for Wi-Fi deletes the old model once it arrives`() {
        have("ggml-ozen-a3-q5_0.bin")
        network = NetworkConditions.cellular
        chooser.replaceWith("ggml-base-q5_1.bin")
        assertTrue(chooser.switching.value is PhoneModelSwitch.WaitingForWiFi)
        assertTrue(onPhone("ggml-ozen-a3-q5_0.bin"))
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        assertFalse(onPhone("ggml-ozen-a3-q5_0.bin"))
    }

    @Test
    fun `a plain choice keeps the old model`() {
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-small-q5_1.bin")
        chooser.choose("ggml-small-q5_1.bin")
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        assertTrue(onPhone("ggml-ozen-a3-q5_0.bin"))
        assertTrue(onPhone("ggml-small-q5_1.bin"))
    }

    @Test
    fun `a finished download deletes the unfinished downloads of other models but not whole models`() {
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-small-q5_1.bin")
        have("ggml-large-v3-turbo-q5_0.bin.part")
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
        assertFalse(onPhone("ggml-large-v3-turbo-q5_0.bin.part"))
        assertTrue(onPhone("ggml-ozen-a3-q5_0.bin"))
        assertTrue(onPhone("ggml-small-q5_1.bin"))
        assertTrue(chooser.partial.value.isEmpty())
    }

    @Test
    fun `an unfinished download is kept while the download that finished is of another model failing`() {
        have("ggml-ozen-a3-q5_0.bin")
        have("ggml-large-v3-turbo-q5_0.bin.part")
        corrupt = true
        chooser.choose("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertTrue(onPhone("ggml-large-v3-turbo-q5_0.bin.part"))
    }

    @Test
    fun `a finished download leaves alone the unfinished download another download is still writing`() {
        have("ggml-ozen-a3-q5_0.bin")
        val turbo = PhoneModelCatalog.all.first { it.file == "ggml-large-v3-turbo-q5_0.bin" }
        val writing = CountDownLatch(1)
        val release = CountDownLatch(1)
        val slow = object : ReleaseFileFetching {
            override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
                RandomAccessFile(appendingTo, "rw").use { it.setLength(1_000_000) }
                writing.countDown()
                release.await(10, TimeUnit.SECONDS)
                throw IOException("connection reset")
            }

            override fun sha256(file: File): String = ""
        }
        val other = thread { runCatching { PhoneModelDownloader(File(models, turbo.file), turbo.source, slow).download {} } }
        try {
            assertTrue(writing.await(10, TimeUnit.SECONDS))
            chooser.choose("ggml-base-q5_1.bin")
            scope.runCurrent()
            assertEquals("ggml-base-q5_1.bin", saved().phoneModelFile)
            assertTrue(onPhone("ggml-large-v3-turbo-q5_0.bin.part"))
        } finally {
            release.countDown()
            other.join(10_000)
        }
    }

    @Test
    fun `opening the model page removes an unfinished download untouched for over a week and keeps a recent one`() {
        have("ggml-large-v3-turbo-q5_0.bin.part")
        have("ggml-small-q5_1.bin.part")
        File(models, "ggml-large-v3-turbo-q5_0.bin.part").setLastModified(System.currentTimeMillis() - 8L * 24 * 60 * 60 * 1000)
        chooser.refreshInstalled()
        assertFalse(onPhone("ggml-large-v3-turbo-q5_0.bin.part"))
        assertTrue(onPhone("ggml-small-q5_1.bin.part"))
        assertEquals(setOf("ggml-small-q5_1.bin"), chooser.partial.value.keys)
    }

    private fun speak(language: UILanguage) {
        val previous = settings.current.value
        settings.change { it.spokenLanguage = language }
        chooser.followLanguage(previous)
    }

    private fun slowEnglishPhoneOnBase() {
        have("ggml-base-q5_1.bin")
        settings.change {
            it.spokenLanguage = UILanguage.English
            it.phoneSpeed = PhoneSpeed(5.0, 4, 1.0, "Pixel 7")
            it.phoneModelFile = "ggml-base-q5_1.bin"
            it.whisperModelVariant = "base"
        }
    }

    @Test
    fun `a model queued for the new language takes over once a connection comes back and it is checked`() {
        slowEnglishPhoneOnBase()
        network = NetworkConditions.offline
        speak(UILanguage.Arabic)
        assertEquals("base", saved().phoneModel.variant)
        assertEquals(PhoneModelSwitch.Offline("ggml-small-q5_1.bin"), chooser.switching.value)
        assertEquals(0, applied)
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals(listOf("ggml-small-q5_1.bin"), fetched)
        assertEquals("small", saved().phoneModel.variant)
        assertEquals("small", saved().whisperModelVariant)
        assertEquals(1, applied)
    }

    @Test
    fun `a model queued for a language is dropped when the language changes back`() {
        slowEnglishPhoneOnBase()
        network = NetworkConditions.offline
        speak(UILanguage.Arabic)
        speak(UILanguage.English)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
        assertEquals("base", saved().phoneModel.variant)
    }

    @Test
    fun `a model already on the phone takes over at once`() {
        slowEnglishPhoneOnBase()
        have("ggml-small-q5_1.bin")
        speak(UILanguage.Arabic)
        assertEquals("small", saved().phoneModel.variant)
        assertEquals(1, applied)
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
    }

    private fun slowEnglishPhoneMovingToBase(byHand: Boolean) {
        have("ggml-large-v3-turbo-q5_0.bin")
        settings.change {
            it.spokenLanguage = UILanguage.English
            it.phoneSpeed = PhoneSpeed(5.0, 4, 1.0, "Pixel 7")
        }
        network = NetworkConditions.offline
        chooser.choose("ggml-base-q5_1.bin", byHand)
    }

    @Test
    fun `a switch still running for the old language gives way to a model that can write the new one`() {
        slowEnglishPhoneMovingToBase(byHand = false)
        speak(UILanguage.Arabic)
        assertEquals(PhoneModelSwitch.Offline("ggml-small-q5_1.bin"), chooser.switching.value)
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        scope.runCurrent()
        assertEquals(listOf("ggml-small-q5_1.bin"), fetched)
        assertEquals("small", saved().phoneModel.variant)
    }

    @Test
    fun `a Hebrew-only model that arrives after the language changed leaves the model in use`() {
        have("ggml-small-q5_1.bin")
        settings.change {
            it.spokenLanguage = UILanguage.Hebrew
            it.phoneModelFile = "ggml-small-q5_1.bin"
            it.whisperModelVariant = "small"
            it.handPickedModelFile = it.phoneModelFile
        }
        whenReceived = { if (settings.current.value.spokenLanguage == UILanguage.Hebrew) speak(UILanguage.English) }
        chooser.choose("ggml-ozen-a3-q5_0.bin", byHand = true)
        scope.runCurrent()
        assertEquals(listOf("ggml-ozen-a3-q5_0.bin"), fetched)
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        val restored = saved()
        assertEquals(UILanguage.English, restored.spokenLanguage)
        assertEquals("ggml-small-q5_1.bin", restored.phoneModel.file)
        assertEquals("ggml-small-q5_1.bin", restored.handPickedModelFile)
        assertEquals("small", restored.whisperModelVariant)
        assertEquals(0, applied)
        assertTrue("ggml-ozen-a3-q5_0.bin" in chooser.installed.value)
    }

    @Test
    fun `a model picked by hand and still on its way stays picked when the language changes`() {
        slowEnglishPhoneMovingToBase(byHand = true)
        speak(UILanguage.Arabic)
        assertEquals(PhoneModelSwitch.Offline("ggml-base-q5_1.bin"), chooser.switching.value)
    }

    @Test
    fun `an installed model picked by hand is not replaced when the language changes`() {
        slowEnglishPhoneOnBase()
        chooser.choose("ggml-base-q5_1.bin", byHand = true)
        speak(UILanguage.Arabic)
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, chooser.switching.value)
        assertTrue(fetched.isEmpty())
        assertEquals("base", saved().phoneModel.variant)
    }

    @Test
    fun `a refused pick leaves the model picked by hand still counted as picked by hand`() {
        memory = 1_000_000_000
        slowEnglishPhoneOnBase()
        chooser.choose("ggml-base-q5_1.bin", byHand = true)
        chooser.choose("ggml-large-v3-turbo-q5_0.bin", byHand = true)
        assertEquals(PhoneModelSwitch.TooLittleMemory("ggml-large-v3-turbo-q5_0.bin"), chooser.switching.value)
        speak(UILanguage.Arabic)
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
        assertEquals("base", saved().phoneModel.variant)
    }

    private fun afterRestart(owner: CoroutineScope = scope): Pair<SettingsHolder, PhoneModelChooser> {
        settings.waitForWrites()
        val reopened = SettingsHolder(SettingsStore(File(folder, "ozen-settings.json")))
        return reopened to PhoneModelChooser(
            settings = reopened,
            modelFolder = models,
            fetcher = { fetcher },
            network = { network },
            freeSpace = { free },
            scope = owner,
            measure = { measured },
            applied = { applied += 1 },
            totalMemory = { memory },
            io = StandardTestDispatcher(scope.testScheduler),
            device = "Pixel 7",
        )
    }

    private fun waitForPickedModel() {
        settings.change { it.hasCompletedOnboarding = true }
        have(PhoneModelCatalog.OZEN_HEBREW_FILE)
        network = NetworkConditions.cellular
        chooser.choose("ggml-base-q5_1.bin", byHand = true)
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), chooser.switching.value)
    }

    @Test
    fun `a replacement survives restart and removes the old file only after the switch is saved`() {
        val old = PhoneModelCatalog.OZEN_HEBREW_FILE
        val lighter = "ggml-base-q5_1.bin"
        settings.change { it.hasCompletedOnboarding = true }
        have(old)
        network = NetworkConditions.cellular
        chooser.replaceWith(lighter)
        scope.runCurrent()
        val (reopened, restarted) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi(lighter), restarted.switching.value)
        assertTrue(fetched.isEmpty())
        whenHashing = {
            assertTrue(onPhone(old))
            assertEquals(old, reopened.current.value.phoneModel.file)
        }
        network = NetworkConditions.wifi
        restarted.resumeWaiting()
        scope.runCurrent()
        assertTrue(reopened.waitForWrites())
        assertEquals(listOf(lighter), fetched)
        assertEquals(lighter, saved().phoneModel.file)
        assertFalse(onPhone(old))
    }

    @Test
    fun `a hand pick survives a restart and waits for a known unmetered connection before switching`() {
        waitForPickedModel()
        network = null
        val (reopened, restarted) = afterRestart()
        scope.runCurrent()
        val file = "ggml-base-q5_1.bin"
        for (connection in listOf(null, NetworkConditions.cellular, NetworkConditions.offline, NetworkConditions(true, isConstrained = true))) {
            network = connection
            restarted.resumeWaiting()
            scope.runCurrent()
            assertEquals(PhoneModelSwitch.WaitingForWiFi(file), restarted.switching.value)
            assertTrue(fetched.isEmpty())
            assertEquals(PhoneModelCatalog.OZEN_HEBREW_FILE, reopened.current.value.phoneModel.file)
        }
        whenHashing = { assertEquals(PhoneModelCatalog.OZEN_HEBREW_FILE, reopened.current.value.phoneModel.file) }
        network = NetworkConditions.wifi
        restarted.resumeWaiting()
        restarted.resumeWaiting()
        scope.runCurrent()
        assertTrue(reopened.waitForWrites())
        assertEquals(listOf(file), fetched)
        assertEquals(file, reopened.current.value.handPickedModelFile)
        assertEquals(file, reopened.current.value.phoneModel.file)
        assertTrue(onPhone(PhoneModelCatalog.OZEN_HEBREW_FILE))
        assertEquals(PhoneModelSwitch.Idle, restarted.switching.value)
        assertEquals(1, applied)
    }

    @Test
    fun `reset settings cannot revive an old wait even when the default model is still installed`() {
        waitForPickedModel()
        val (_, eligible) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), eligible.switching.value)
        settings.change { it.hasCompletedOnboarding = false }
        network = NetworkConditions.wifi
        val (reset, restarted) = afterRestart()
        scope.runCurrent()
        assertFalse(reset.current.value.hasCompletedOnboarding)
        assertEquals(PhoneModelSwitch.Idle, restarted.switching.value)
        settings.change { it.hasCompletedOnboarding = true }
        val (_, again) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, again.switching.value)
        assertTrue(fetched.isEmpty())
        assertEquals(0, applied)
    }

    @Test
    fun `a partial file without a confirmed picker choice never starts a download`() {
        settings.change { it.hasCompletedOnboarding = true }
        have(PhoneModelCatalog.OZEN_HEBREW_FILE)
        have("ggml-base-q5_1.bin.part")
        val (_, restarted) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, restarted.switching.value)
        assertTrue(fetched.isEmpty())
    }

    @Test
    fun `a restored Wi-Fi wait cannot use an earlier mobile data permission`() {
        waitForPickedModel()
        settings.change { it.allowCellularModelDownload = true }
        val (reopened, restarted) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), restarted.switching.value)
        reopened.change { it.allowCellularModelDownload = false }
        restarted.resumeWaiting()
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
        assertNull(reopened.current.value.phoneModelFile)
    }

    @Test
    fun `a restored pick still needs Wi-Fi for connection retries after the last timer`() {
        waitForPickedModel()
        settings.change { it.allowCellularModelDownload = true }
        breaksLeft = -1
        network = NetworkConditions.wifi
        val (reopened, restarted) = afterRestart()
        scope.runCurrent()
        runOutTheWaits()
        val file = "ggml-base-q5_1.bin"
        assertEquals(PhoneModelSwitch.Failed(file), restarted.switching.value)
        assertEquals(7, fetched.size)
        breaksLeft = 0
        for (connection in listOf(NetworkConditions.cellular, null)) {
            network = connection
            restarted.resumeWaiting()
            scope.runCurrent()
            assertEquals(7, fetched.size)
            assertNull(reopened.current.value.phoneModelFile)
        }
        network = NetworkConditions.wifi
        restarted.resumeWaiting()
        scope.runCurrent()
        assertTrue(reopened.waitForWrites())
        assertEquals(8, fetched.size)
        assertEquals(file, reopened.current.value.phoneModel.file)
    }

    @Test
    fun `closing the caption session immediately after Stop cannot revive the pick`() {
        waitForPickedModel()
        val session = CoroutineScope(StandardTestDispatcher(scope.testScheduler))
        val (_, restarted) = afterRestart(session)
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), restarted.switching.value)
        restarted.cancelDownload()
        session.cancel()
        network = NetworkConditions.wifi
        val (_, again) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, again.switching.value)
        assertTrue(fetched.isEmpty())
        assertEquals(0, applied)
    }

    @Test
    fun `a hand pick resumes on the Wi-Fi already reported before the chooser reopened`() {
        waitForPickedModel()
        network = NetworkConditions.wifi
        val (reopened, _) = afterRestart()
        scope.runCurrent()
        assertTrue(reopened.waitForWrites())
        assertEquals(listOf("ggml-base-q5_1.bin"), fetched)
        assertEquals("ggml-base-q5_1.bin", reopened.current.value.phoneModel.file)
    }

    @Test
    fun `a restored pick checks the connection again before fetching the first byte`() {
        waitForPickedModel()
        val (reopened, restarted) = afterRestart()
        scope.runCurrent()
        network = NetworkConditions.wifi
        restarted.resumeWaiting()
        network = NetworkConditions.cellular
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), restarted.switching.value)
        assertNull(reopened.current.value.phoneModelFile)
    }

    @Test
    fun `Stop on reopening retires the waiting pick before the next process`() {
        waitForPickedModel()
        network = NetworkConditions.wifi
        val (_, restarted) = afterRestart()
        restarted.cancelDownload()
        scope.runCurrent()
        val (_, again) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, again.switching.value)
        assertTrue(fetched.isEmpty())
        assertEquals(0, applied)
    }

    @Test
    fun `a deleted partial model is not recreated after a restart`() {
        val part = File(models, "ggml-base-q5_1.bin.part")
        part.writeBytes(ByteArray(4))
        waitForPickedModel()
        assertTrue(part.delete())
        network = NetworkConditions.wifi
        val (_, restarted) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, restarted.switching.value)
        assertTrue(fetched.isEmpty())
    }

    private fun waitOnStalePart(): File {
        val part = File(models, "ggml-base-q5_1.bin.part")
        part.writeBytes(ByteArray(4))
        waitForPickedModel()
        assertTrue(part.setLastModified(System.currentTimeMillis() - 8L * 24 * 60 * 60 * 1000))
        return part
    }

    @Test
    fun `a restored pick whose stale partial is cleared downloads again from the start`() {
        val part = waitOnStalePart()
        network = NetworkConditions.wifi
        val (reopened, _) = afterRestart()
        scope.runCurrent()
        assertFalse(part.exists())
        assertTrue(reopened.waitForWrites())
        assertEquals(listOf(0L), starts)
        assertEquals("ggml-base-q5_1.bin", reopened.current.value.phoneModel.file)
    }

    @Test
    fun `clearing a stale partial on mobile data keeps the pick waiting for Wi-Fi through another restart`() {
        val part = waitOnStalePart()
        settings.change { it.allowCellularModelDownload = true }
        val (_, restarted) = afterRestart()
        scope.runCurrent()
        restarted.refreshInstalled()
        restarted.resumeWaiting()
        scope.runCurrent()
        assertFalse(part.exists())
        val (_, again) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), again.switching.value)
        assertTrue(fetched.isEmpty())
        network = NetworkConditions.wifi
        again.resumeWaiting()
        scope.runCurrent()
        assertEquals(listOf(0L), starts)
    }

    @Test
    fun `a look at the files before the saved pick is read leaves its stale partial for the pick`() {
        val part = waitOnStalePart()
        network = NetworkConditions.wifi
        val (_, restarted) = afterRestart()
        restarted.refreshInstalled()
        assertTrue(part.exists())
        scope.runCurrent()
        assertFalse(part.exists())
        assertEquals(listOf(0L), starts)
    }

    private fun restoredPickThatGaveUp(): Pair<SettingsHolder, PhoneModelChooser> {
        File(models, "ggml-base-q5_1.bin.part").writeBytes(ByteArray(4))
        waitForPickedModel()
        breaksLeft = -1
        network = NetworkConditions.wifi
        val reopened = afterRestart()
        scope.runCurrent()
        runOutTheWaits()
        assertEquals(PhoneModelSwitch.Failed("ggml-base-q5_1.bin"), reopened.second.switching.value)
        assertEquals(7, fetched.size)
        breaksLeft = 0
        network = NetworkConditions.cellular
        return reopened
    }

    @Test
    fun `trying again by hand after a restored pick gave up uses mobile data when it is allowed`() {
        val (reopened, restarted) = restoredPickThatGaveUp()
        reopened.change { it.allowCellularModelDownload = true }
        restarted.resumeWaiting()
        scope.runCurrent()
        assertEquals(7, fetched.size)
        restarted.retryDownload("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertTrue(reopened.waitForWrites())
        assertEquals(8, fetched.size)
        assertEquals("ggml-base-q5_1.bin", reopened.current.value.phoneModel.file)
    }

    @Test
    fun `trying again by hand after a restored pick gave up waits for Wi-Fi when mobile data is off`() {
        val (reopened, restarted) = restoredPickThatGaveUp()
        reopened.change { it.allowCellularModelDownload = false }
        restarted.retryDownload("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-base-q5_1.bin"), restarted.switching.value)
        assertEquals(7, fetched.size)
    }

    @Test
    fun `trying again after the partial of a restored pick was cleared does not fetch it`() {
        val (reopened, restarted) = restoredPickThatGaveUp()
        reopened.change { it.allowCellularModelDownload = true }
        scope.launch { restarted.delete("ggml-base-q5_1.bin") }
        scope.runCurrent()
        restarted.retryDownload("ggml-base-q5_1.bin")
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, restarted.switching.value)
        assertEquals(7, fetched.size)
    }

    @Test
    fun `deleting a restored partial download also forgets the pick on disk`() {
        waitForPickedModel()
        val file = "ggml-base-q5_1.bin"
        File(models, "$file.part").writeBytes(ByteArray(4))
        val (_, restarted) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi(file), restarted.switching.value)
        scope.launch { assertEquals(PhoneModelDeletion.Result.Freed(4), restarted.delete(file)) }
        scope.runCurrent()
        network = NetworkConditions.wifi
        val (_, again) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, again.switching.value)
        assertTrue(fetched.isEmpty())
    }

    @Test
    fun `only the last hand pick survives and a missing old model never selects the unchecked pick`() {
        waitForPickedModel()
        chooser.choose("ggml-small-q5_1.bin", byHand = true)
        scope.runCurrent()
        val (reopened, restarted) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi("ggml-small-q5_1.bin"), restarted.switching.value)
        File(models, PhoneModelCatalog.OZEN_HEBREW_FILE).delete()
        network = NetworkConditions.wifi
        restarted.resumeWaiting()
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
        assertEquals(PhoneModelSwitch.Idle, restarted.switching.value)
        assertEquals(PhoneModelCatalog.OZEN_HEBREW_FILE, reopened.current.value.phoneModel.file)
        assertEquals(0, applied)
    }

    private fun waitForMultilingualModel(byHand: Boolean = true): String {
        hebrewOnSmall()
        settings.change { it.hasCompletedOnboarding = true }
        network = NetworkConditions.cellular
        val file = "ggml-base-q5_1.bin"
        chooser.choose(file, byHand)
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi(file), chooser.switching.value)
        return file
    }

    private fun chooseEnglish(holder: SettingsHolder, models: PhoneModelChooser) {
        EngineSettings(
            holder,
            CloudKeyStore(File(folder, "cloud-keys"), ReversingCipher()),
            HomeServerCodeStore(File(folder, "home-server-code"), ReversingCipher(), holder),
            checkHomeComputer = { error("No server needed") },
            scope = scope,
            followLanguage = models::followLanguage,
        ) {}.chooseSpokenLanguage(UILanguage.English)
    }

    @Test
    fun `changing language keeps a manual Wi-Fi wait through a restart`() {
        val file = waitForMultilingualModel()
        chooseEnglish(settings, chooser)
        scope.runCurrent()
        val (reopened, restarted) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi(file), restarted.switching.value)
        assertTrue(fetched.isEmpty())
        assertEquals("small", reopened.current.value.phoneModel.variant)
        network = NetworkConditions.wifi
        restarted.resumeWaiting()
        scope.runCurrent()
        assertTrue(reopened.waitForWrites())
        assertEquals(listOf(file), fetched)
        assertEquals(file, reopened.current.value.handPickedModelFile)
        assertEquals(UILanguage.English, reopened.current.value.spokenLanguage)
    }

    @Test
    fun `changing language after restoring a manual Wi-Fi wait still switches once checked`() {
        val file = waitForMultilingualModel()
        val (reopened, restarted) = afterRestart()
        scope.runCurrent()
        chooseEnglish(reopened, restarted)
        assertEquals(PhoneModelSwitch.WaitingForWiFi(file), restarted.switching.value)
        assertTrue(fetched.isEmpty())
        network = NetworkConditions.wifi
        restarted.resumeWaiting()
        scope.runCurrent()
        assertTrue(reopened.waitForWrites())
        assertEquals(listOf(file), fetched)
        assertEquals(file, reopened.current.value.phoneModel.file)
        assertEquals(file, reopened.current.value.handPickedModelFile)
        assertEquals(1, applied)
    }

    @Test
    fun `changing language cannot promote an automatic wait to a manual pick on reopening`() {
        waitForMultilingualModel(byHand = false)
        chooseEnglish(settings, chooser)
        scope.runCurrent()
        network = NetworkConditions.wifi
        val (reopened, restarted) = afterRestart()
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.Idle, restarted.switching.value)
        assertTrue(fetched.isEmpty())
        assertNull(reopened.current.value.handPickedModelFile)
    }

    @Test
    fun `an ineligible hand pick is forgotten if the language changed before reopening`() {
        val file = "ggml-small-q5_1.bin"
        have(file)
        settings.change {
            it.hasCompletedOnboarding = true
            it.phoneModelFile = file
        }
        network = NetworkConditions.cellular
        chooser.choose(PhoneModelCatalog.OZEN_HEBREW_FILE, byHand = true)
        scope.runCurrent()
        assertEquals(PhoneModelSwitch.WaitingForWiFi(PhoneModelCatalog.OZEN_HEBREW_FILE), chooser.switching.value)
        settings.change { it.spokenLanguage = UILanguage.English }
        network = NetworkConditions.wifi
        val (reopened, restarted) = afterRestart()
        scope.runCurrent()
        assertTrue(fetched.isEmpty())
        assertEquals(PhoneModelSwitch.Idle, restarted.switching.value)
        assertEquals(file, reopened.current.value.phoneModel.file)
    }

    private fun modelAfterRestartInArabic(): String {
        val (reopened, restarted) = afterRestart()
        val previous = reopened.current.value
        reopened.change { it.spokenLanguage = UILanguage.Arabic }
        restarted.followLanguage(previous)
        scope.runCurrent()
        reopened.waitForWrites()
        return reopened.current.value.phoneModel.variant
    }

    @Test
    fun `a model picked by hand is still not replaced when the language changes after a restart`() {
        slowEnglishPhoneOnBase()
        chooser.choose("ggml-base-q5_1.bin", byHand = true)
        assertEquals("base", modelAfterRestartInArabic())
        assertTrue(fetched.isEmpty())
    }

    @Test
    fun `a model picked by hand and downloaded is still not replaced after a restart`() {
        have("ggml-small-q5_1.bin")
        settings.change {
            it.spokenLanguage = UILanguage.English
            it.phoneSpeed = PhoneSpeed(5.0, 4, 1.0, "Pixel 7")
            it.phoneModelFile = "ggml-small-q5_1.bin"
            it.whisperModelVariant = "small"
        }
        chooser.choose("ggml-base-q5_1.bin", byHand = true)
        scope.runCurrent()
        assertEquals("base", modelAfterRestartInArabic())
    }

    @Test
    fun `a refused pick keeps the earlier pick made by hand, also after a restart`() {
        memory = 1_000_000_000
        slowEnglishPhoneOnBase()
        chooser.choose("ggml-base-q5_1.bin", byHand = true)
        chooser.choose("ggml-large-v3-turbo-q5_0.bin", byHand = true)
        assertEquals(PhoneModelSwitch.TooLittleMemory("ggml-large-v3-turbo-q5_0.bin"), chooser.switching.value)
        assertEquals("base", modelAfterRestartInArabic())
        assertTrue(fetched.isEmpty())
    }

    @Test
    fun `a later automatic pick forgets the pick made by hand, also after a restart`() {
        slowEnglishPhoneOnBase()
        chooser.choose("ggml-base-q5_1.bin", byHand = true)
        chooser.choose("ggml-base-q5_1.bin", byHand = false)
        modelAfterRestartInArabic()
        assertEquals(listOf("ggml-small-q5_1.bin"), fetched)
    }

    @Test
    fun `keeping the recommended model during the phone test forgets the pick made by hand`() {
        slowEnglishPhoneOnBase()
        chooser.choose("ggml-base-q5_1.bin", byHand = true)
        testTakes = 10_000
        chooser.runCheck(thenChooseBest = false)
        scope.runCurrent()
        assertTrue(chooser.followTheTest())
        modelAfterRestartInArabic()
        assertEquals(listOf("ggml-small-q5_1.bin"), fetched)
    }

    @Test
    fun `keeping the recommended model also unmarks a download picked by hand that is still on its way`() {
        slowEnglishPhoneMovingToBase(byHand = true)
        testTakes = 10_000
        chooser.runCheck(thenChooseBest = false)
        scope.runCurrent()
        assertTrue(chooser.followTheTest())
        busy.value = true
        scope.runCurrent()
        network = NetworkConditions.wifi
        chooser.resumeWaiting()
        scope.runCurrent()
        settings.waitForWrites()
        assertEquals("base", saved().phoneModel.variant)
        assertNull(saved().handPickedModelFile)
    }
}
