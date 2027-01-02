package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.CloudProvider
import com.arbelonson.ozen.core.CloudSpeech
import com.arbelonson.ozen.core.HomeServerCheck
import com.arbelonson.ozen.core.HomeServerPairing
import com.arbelonson.ozen.core.NetworkConditions
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.ReleaseFileFetching
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.PhoneSpeed
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.WhisperModelCatalog
import java.io.File
import java.io.IOException
import java.net.URI
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.coroutines.CoroutineContext
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.yield

class EngineSettingsTest {
    private val folder = Files.createTempDirectory("ozen-engine-settings").toFile()
    private val settingsFile = File(folder, "ozen-settings.json")
    private val settings = SettingsHolder(SettingsStore(settingsFile))
    private val keys = CloudKeyStore(File(folder, "cloud-keys"), ReversingCipher())
    private val codes = HomeServerCodeStore(File(folder, "home-server-code"), ReversingCipher(), settings)
    private var restarts = 0
    private var addressWhenChecked: String? = null
    private var phoneMemory: Long? = null
    private var phoneNetwork = NetworkConditions.wifi
    private val modelFolder = File(folder, "models").also { it.mkdirs() }
    private val chooser = PhoneModelChooser(
        settings = settings,
        modelFolder = modelFolder,
        fetcher = {
            object : ReleaseFileFetching {
                override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) = error("nothing is fetched here")
                override fun sha256(file: File): String = error("nothing is fetched here")
            }
        },
        network = { phoneNetwork },
        freeSpace = { 100_000_000_000 },
        scope = TestScope(),
        measure = { null },
        applied = {},
        totalMemory = { phoneMemory },
        device = "Pixel 7",
    )
    private val scope = TestScope()
    private val engineSettings = EngineSettings(
        settings,
        keys,
        codes,
        checkHomeComputer = {
            addressWhenChecked = settings.current.value.homeServerAddress
            HomeServerCheck.Connected(12)
        },
        scope = scope,
        followLanguage = { chooser.followLanguage(it) },
    ) { restarts += 1 }

    @AfterTest
    fun removeFolder() {
        folder.deleteRecursively()
    }

    @Test
    fun `a refused manual settings write keeps the working computer and its code together`() = runBlocking<Unit> {
        val file = File(folder, "paired")
        val original = checkNotNull(HomeServerPairing("wss://first.example.net", UUID.randomUUID().toString()))
        assertTrue(HomeServerCodeStore(file, ReversingCipher(), settings).pair(original))
        val refusing = SettingsHolder(SettingsStore(settingsFile)) { throw IOException() }
        val store = HomeServerCodeStore(file, ReversingCipher(), refusing)
        val editor = EngineSettings(refusing, keys, store, { HomeServerCheck.Unreachable }, scope) {}
        assertFalse(editor.saveUnsavedEntries("", "wss://typed.example.net", UUID.randomUUID().toString()))
        assertTrue(HomeServerCodeStore(file, ReversingCipher(), SettingsHolder(SettingsStore(settingsFile))).read() == original.code)
        assertEquals(original.address, refusing.current.value.homeServerAddress)
    }

    @Test
    fun `a typed code waiting for disk cannot overwrite a pairing scanned first`() = runBlocking<Unit> {
        val store = HomeServerCodeStore(File(folder, "paired"), ReversingCipher(), settings)
        val io = StandardTestDispatcher()
        val editor = EngineSettings(settings, keys, store, { HomeServerCheck.Unreachable }, scope, io) {}
        val manual = launch(start = CoroutineStart.UNDISPATCHED) {
            assertFalse(editor.savePairingCode(UUID.randomUUID().toString()))
        }
        val scanned = checkNotNull(HomeServerPairing("wss://scanned.example.net", UUID.randomUUID().toString()))
        assertTrue(store.pair(scanned))
        io.scheduler.runCurrent()
        manual.join()
        assertTrue(store.readFor(saved()) == scanned.code)
    }

    @Test
    fun `a scan after the typed address reaches disk cannot inherit the typed code`() = runBlocking<Unit> {
        val store = HomeServerCodeStore(File(folder, "paired"), ReversingCipher(), settings)
        val io = StandardTestDispatcher()
        val editor = EngineSettings(settings, keys, store, { HomeServerCheck.Unreachable }, scope, io) {}
        val manual = launch(start = CoroutineStart.UNDISPATCHED) {
            editor.saveUnsavedEntries("", "wss://typed.example.net", UUID.randomUUID().toString())
        }
        io.scheduler.runCurrent()
        assertEquals("wss://typed.example.net", saved().homeServerAddress)
        val scanned = checkNotNull(HomeServerPairing("wss://scanned.example.net", UUID.randomUUID().toString()))
        assertTrue(store.pair(scanned))
        yield()
        io.scheduler.runCurrent()
        manual.join()
        assertEquals(scanned.address, saved().homeServerAddress)
        assertTrue(store.readFor(saved()) == scanned.code)
    }

    @Test
    fun `an address typed before a code was saved elsewhere is reported as not kept`() = runBlocking<Unit> {
        val target = settings.current.value
        assertTrue(codes.save(UUID.randomUUID().toString()))
        var stored: EngineSettings.EntriesStored? = null
        assertFalse(engineSettings.saveUnsavedEntries("", "wss://typed.example.net", "", target, onStored = { stored = it }))
        assertFalse(checkNotNull(stored).addressKept)
    }

    @Test
    fun `an address typed before a scan is dropped without a warning`() = runBlocking<Unit> {
        val target = settings.current.value
        assertTrue(codes.pair(checkNotNull(HomeServerPairing("wss://scanned.example.net", UUID.randomUUID().toString()))))
        assertTrue(engineSettings.saveUnsavedEntries("", "wss://typed.example.net", "", target))
        assertEquals("wss://scanned.example.net", saved().homeServerAddress)
    }

    @Test
    fun `a code that fails to save does not report the saved address as lost`() = runBlocking<Unit> {
        val failing = HomeServerCodeStore(File(folder, "sealed"), ReversingCipher(failsToSeal = true), settings)
        val editor = EngineSettings(settings, keys, failing, { HomeServerCheck.Unreachable }, scope) {}
        var stored: EngineSettings.EntriesStored? = null
        assertFalse(editor.saveUnsavedEntries("", settings.current.value.homeServerAddress, "typedcode", onStored = { stored = it }))
        assertTrue(checkNotNull(stored).addressKept, "A failed code save was reported as a lost address")
        assertFalse(checkNotNull(stored).codeKept)
    }

    @Test
    fun `editing the entry suppresses the failed save from the old connection test`() = runBlocking<Unit> {
        val failing = HomeServerCodeStore(File(folder, "sealed"), ReversingCipher(failsToSeal = true), settings)
        val editor = EngineSettings(settings, keys, failing, { error("Unexpected connection") }, scope) {}
        var warning = false
        editor.testConnection("ws://192.168.1.21:8765", "typedcode", stillCurrent = { false }) {
            warning = !it.codeKept
        }
        assertFalse(warning)
    }

    @Test
    fun `Test connection does not test the previous computer when the typed address and code were not saved`() = runBlocking<Unit> {
        engineSettings.saveHomeComputerAddress("ws://192.168.1.20:8765")
        val failing = HomeServerCodeStore(File(folder, "sealed"), ReversingCipher(failsToSeal = true), settings)
        var checks = 0
        val editor = EngineSettings(settings, keys, failing, { checks += 1; HomeServerCheck.Connected(12) }, scope) {}
        var stored: EngineSettings.EntriesStored? = null
        val check = editor.testConnection("ws://192.168.1.21:8765", "typedcode") { stored = it }
        assertNull(check, "A check of the previous computer was shown for an unsaved pairing")
        assertEquals(0, checks)
        assertFalse(checkNotNull(stored).codeKept)
        assertEquals("ws://192.168.1.20:8765", saved().homeServerAddress)
    }

    @Test
    fun `the recommended model picked by hand stays through a change to Hebrew and back`() {
        engineSettings.chooseSpokenLanguage(UILanguage.English)
        val file = settings.current.value.phoneModel.file
        settings.change { it.handPickedModelFile = file }
        engineSettings.chooseSpokenLanguage(UILanguage.Hebrew)
        assertEquals(file, saved().phoneModel.file)
        assertEquals(saved().phoneModel.variant, saved().whisperModelVariant)
        engineSettings.chooseSpokenLanguage(UILanguage.English)
        assertEquals(file, saved().phoneModel.file)
        assertNull(saved().phoneModelFile)
    }

    private fun saved(): AppSettings {
        settings.waitForWrites()
        return SettingsHolder(SettingsStore(settingsFile)).current.value
    }

    @Test
    fun `android offers the phone's own model, the home computer and the cloud, not apple's recognizer`() {
        assertEquals(
            listOf(TranscriptionEngineKind.WhisperKit, TranscriptionEngineKind.HomeServer, TranscriptionEngineKind.Cloud),
            engineSettings.engines,
        )
    }

    @Test
    fun `choosing another engine saves it and restarts captions once, choosing the same one does nothing`() {
        engineSettings.chooseEngine(TranscriptionEngineKind.WhisperKit)
        assertEquals(0, restarts)
        engineSettings.chooseEngine(TranscriptionEngineKind.Cloud)
        assertEquals(TranscriptionEngineKind.Cloud, saved().engine)
        assertEquals(1, restarts)
    }

    @Test
    fun `choosing another spoken language saves it and restarts captions once, whatever the engine, and the same one does nothing`() {
        engineSettings.chooseSpokenLanguage(UILanguage.Hebrew)
        assertEquals(0, restarts)
        engineSettings.chooseSpokenLanguage(UILanguage.English)
        assertEquals("en", saved().languageCode)
        assertEquals(1, restarts)
        engineSettings.chooseEngine(TranscriptionEngineKind.Cloud)
        engineSettings.chooseSpokenLanguage(UILanguage.Arabic)
        assertEquals("ar", saved().languageCode)
        assertEquals(3, restarts)
    }

    @Test
    fun `a new spoken language takes its recommended model along, as on the iPhone, and a model chosen by hand stays`() {
        engineSettings.chooseSpokenLanguage(UILanguage.English)
        assertEquals(WhisperModelCatalog.recommendedVariant(UILanguage.English), saved().whisperModelVariant)
        engineSettings.chooseSpokenLanguage(UILanguage.Hebrew)
        assertEquals(WhisperModelCatalog.recommendedVariant(UILanguage.Hebrew), saved().whisperModelVariant)
        settings.change { it.whisperModelVariant = "large-v3_turbo" }
        engineSettings.chooseSpokenLanguage(UILanguage.French)
        assertEquals("large-v3_turbo", saved().whisperModelVariant)
    }

    @Test
    fun `a settings file that names apple's recognizer shows the phone's own model, which is what android runs for it`() {
        settings.change { it.engine = TranscriptionEngineKind.AppleSpeech }
        assertEquals(TranscriptionEngineKind.WhisperKit, engineSettings.chosenEngine)
        engineSettings.chooseEngine(TranscriptionEngineKind.WhisperKit)
        assertEquals(TranscriptionEngineKind.WhisperKit, saved().engine)
    }

    @Test
    fun `choosing a cloud service restarts captions only while the cloud is the engine`() {
        engineSettings.chooseCloudService(CloudProvider.Deepgram)
        assertEquals(CloudProvider.Deepgram, saved().cloudProvider)
        assertEquals(0, restarts)
        engineSettings.chooseEngine(TranscriptionEngineKind.Cloud)
        engineSettings.chooseCloudService(CloudProvider.Gemini)
        engineSettings.chooseCloudService(CloudProvider.Gemini)
        assertEquals(CloudProvider.Gemini, saved().cloudProvider)
        assertEquals(2, restarts)
    }

    @Test
    fun `choosing an openrouter model saves it and restarts captions only while the cloud is the engine`() {
        engineSettings.chooseCloudModel(CloudSpeech.FAST_MODEL)
        assertEquals(CloudSpeech.FAST_MODEL, saved().cloudModel)
        assertEquals(0, restarts)
        engineSettings.chooseEngine(TranscriptionEngineKind.Cloud)
        engineSettings.chooseCloudModel(CloudSpeech.ACCURATE_MODEL)
        engineSettings.chooseCloudModel(CloudSpeech.ACCURATE_MODEL)
        assertEquals(CloudSpeech.ACCURATE_MODEL, saved().cloudModel)
        assertEquals(2, restarts)
    }

    @Test
    fun `the openrouter models are named in the iphone's words`() {
        val names = Localization.withLanguage(UILanguage.English) { CloudSpeech.models.map { EngineSettings.cloudModelName(it) } }
        assertEquals(listOf("Fast (Gemini Flash Lite)", "More accurate, a bit slower (Gemini Flash)"), names)
    }

    @Test
    fun `a key is not saved until the person agreed to send sound to that service`() = runBlocking<Unit> {
        engineSettings.chooseCloudService(CloudProvider.Deepgram)
        assertFalse(engineSettings.saveCloudKey("dg-test-key"))
        assertFalse(engineSettings.hasCloudKey())
        assertNull(keys.read(CloudProvider.Deepgram))
    }

    @Test
    fun `closing settings saves no typed key when sound was never agreed to go to the service`() = runBlocking<Unit> {
        engineSettings.chooseCloudService(CloudProvider.Deepgram)
        engineSettings.saveUnsavedEntries(cloudKeyDraft = "dg-typed", addressDraft = "", pairingCodeDraft = "")
        assertNull(keys.read(CloudProvider.Deepgram))
        assertFalse(engineSettings.hasCloudKey())
    }

    @Test
    fun `closing settings reports a typed key the phone could not store, and nothing to store is no failure`() = runBlocking<Unit> {
        engineSettings.chooseCloudService(CloudProvider.Deepgram)
        engineSettings.acknowledgeCloud(CloudProvider.Deepgram)
        val keyFile = File(File(folder, "cloud-keys"), CloudProvider.Deepgram.keychainService)
        File(keyFile, "in-the-way").apply { parentFile?.mkdirs() }.writeText("blocks the key file")
        assertFalse(engineSettings.saveUnsavedEntries(cloudKeyDraft = "dg-typed", addressDraft = "", pairingCodeDraft = ""))
        assertTrue(engineSettings.saveUnsavedEntries(cloudKeyDraft = " ", addressDraft = "", pairingCodeDraft = ""))
        keyFile.deleteRecursively()
        assertTrue(engineSettings.saveUnsavedEntries(cloudKeyDraft = "dg-typed", addressDraft = "", pairingCodeDraft = ""))
        assertEquals("dg-typed", keys.read(CloudProvider.Deepgram))
    }

    @Test
    fun `agreeing is remembered for that service only, survives a restart, and a key saved earlier keeps working`() = runBlocking<Unit> {
        keys.save("sx-old-key", CloudProvider.Soniox)
        engineSettings.loadKeyState()
        assertTrue(engineSettings.hasCloudKey())
        engineSettings.chooseCloudService(CloudProvider.Deepgram)
        engineSettings.acknowledgeCloud(CloudProvider.Deepgram)
        assertEquals(setOf(CloudProvider.Deepgram), saved().cloudSoundAcknowledged)
        assertTrue(engineSettings.saveCloudKey("dg-key"))
        engineSettings.chooseCloudService(CloudProvider.Groq)
        assertFalse(engineSettings.saveCloudKey("gq-key"))
        assertNull(keys.read(CloudProvider.Groq))
    }

    private class WatchedCipher : CodeCipher {
        val threads = mutableListOf<Thread>()
        var opens = 0
        private val inner = ReversingCipher()

        override fun seal(plain: ByteArray): ByteArray {
            threads.add(Thread.currentThread())
            return inner.seal(plain)
        }

        override fun open(sealed: ByteArray): ByteArray {
            threads.add(Thread.currentThread())
            opens += 1
            return inner.open(sealed)
        }
    }

    @Test
    fun `saving, deleting and looking up keys happens off the calling thread`() = runBlocking<Unit> {
        val watched = WatchedCipher()
        val off = EngineSettings(settings, CloudKeyStore(File(folder, "watched-keys"), watched), HomeServerCodeStore(File(folder, "watched-code"), watched), { HomeServerCheck.Unreachable }, scope) { restarts += 1 }
        val caller = Thread.currentThread()
        off.acknowledgeCloud(CloudProvider.Soniox)
        assertTrue(off.saveCloudKey("sx-key"))
        assertTrue(off.savePairingCode("code"))
        off.loadKeyState()
        off.deleteCloudKey()
        off.deletePairingCode()
        assertTrue(watched.threads.size >= 4)
        assertTrue(watched.threads.none { it === caller })
    }

    @Test
    fun `once saved, the settings screen asks for the code without opening the keystore again`() = runBlocking<Unit> {
        val watched = WatchedCipher()
        val cached = EngineSettings(settings, keys, HomeServerCodeStore(File(folder, "watched-code"), watched), { HomeServerCheck.Unreachable }, scope) { restarts += 1 }
        assertTrue(cached.savePairingCode("code"))
        val opensAfterSave = watched.opens
        assertTrue(cached.hasPairingCode())
        assertTrue(cached.hasPairingCode())
        assertEquals(opensAfterSave, watched.opens)
        assertEquals(0, opensAfterSave)
    }

    @Test
    fun `a key is saved trimmed for the chosen service and restarts captions only while the cloud is the engine`() = runBlocking<Unit> {
        engineSettings.chooseCloudService(CloudProvider.Deepgram)
        engineSettings.acknowledgeCloud(CloudProvider.Deepgram)
        assertTrue(engineSettings.saveCloudKey("  dg-test-key \n"))
        assertEquals("dg-test-key", keys.read(CloudProvider.Deepgram))
        assertNull(keys.read(CloudProvider.Soniox))
        assertTrue(engineSettings.hasCloudKey())
        assertEquals(0, restarts)
        engineSettings.chooseEngine(TranscriptionEngineKind.Cloud)
        assertTrue(engineSettings.saveCloudKey("dg-second-key"))
        assertEquals(2, restarts)
    }

    @Test
    fun `a blank key is not saved and changes nothing`() = runBlocking<Unit> {
        engineSettings.chooseEngine(TranscriptionEngineKind.Cloud)
        keys.save("sx-test-key", CloudProvider.Soniox)
        assertFalse(engineSettings.saveCloudKey("   "))
        assertEquals("sx-test-key", keys.read(CloudProvider.Soniox))
        assertEquals(1, restarts)
    }

    @Test
    fun `a key the phone could not seal is reported and does not restart captions`() = runBlocking<Unit> {
        val failing = EngineSettings(settings, CloudKeyStore(File(folder, "cloud-keys"), ReversingCipher(failsToSeal = true)), codes, { HomeServerCheck.Unreachable }, scope) { restarts += 1 }
        failing.chooseEngine(TranscriptionEngineKind.Cloud)
        failing.acknowledgeCloud(CloudProvider.Soniox)
        assertFalse(failing.saveCloudKey("sx-test-key"))
        assertFalse(failing.hasCloudKey())
        assertEquals(1, restarts)
    }

    @Test
    fun `deleting removes only the chosen service's key and restarts captions while the cloud is the engine`() = runBlocking<Unit> {
        keys.save("sx-test-key", CloudProvider.Soniox)
        keys.save("dg-test-key", CloudProvider.Deepgram)
        engineSettings.chooseEngine(TranscriptionEngineKind.Cloud)
        engineSettings.loadKeyState()
        assertTrue(engineSettings.hasCloudKey())
        engineSettings.deleteCloudKey()
        assertNull(keys.read(CloudProvider.Soniox))
        assertEquals("dg-test-key", keys.read(CloudProvider.Deepgram))
        assertFalse(engineSettings.hasCloudKey())
        assertEquals(2, restarts)
    }

    @Test
    fun `a computer address is saved trimmed and restarts captions only while the home computer is the engine`() = runBlocking<Unit> {
        engineSettings.saveHomeComputerAddress("  ws://192.168.1.20:8765 ")
        assertEquals("ws://192.168.1.20:8765", saved().homeServerAddress)
        assertEquals(0, restarts)
        engineSettings.chooseEngine(TranscriptionEngineKind.HomeServer)
        engineSettings.saveHomeComputerAddress("ws://192.168.1.20:8765")
        assertEquals(1, restarts)
        engineSettings.saveHomeComputerAddress("wss://pc.example.net")
        assertEquals("wss://pc.example.net", saved().homeServerAddress)
        assertEquals(2, restarts)
    }

    @Test
    fun `saving an address with its own button writes the settings off the thread that pressed it`() {
        val store = SettingsStore(settingsFile)
        val writtenOn = ConcurrentHashMap.newKeySet<String>()
        val holder = SettingsHolder(store) { saving ->
            writtenOn += Thread.currentThread().name
            store.saveTakingUp(saving)
        }
        val disk = Executors.newSingleThreadExecutor { Thread(it, "settings-disk") }.asCoroutineDispatcher()
        val screen = Executors.newSingleThreadExecutor { Thread(it, "settings-screen") }.asCoroutineDispatcher()
        val onScreen = EngineSettings(holder, keys, codes, checkHomeComputer = { HomeServerCheck.Connected(12) }, scope = scope, io = disk) { restarts += 1 }
        val written = try {
            runBlocking(screen) {
                holder.change { it.engine = TranscriptionEngineKind.HomeServer }
                onScreen.saveHomeComputerAddress("wss://pc.example.net")
            }
        } finally {
            disk.close()
            screen.close()
        }
        assertTrue(written)
        assertEquals("wss://pc.example.net", saved().homeServerAddress)
        assertEquals(1, restarts)
        assertTrue(writtenOn.none { it.startsWith("settings-screen") }, "the settings were written on the screen's thread: $writtenOn")
    }

    @Test
    fun `two presses of Save keep the later address, however the disk's threads take them`() {
        val held = ArrayDeque<Runnable>()
        val lastFirst = object : CoroutineDispatcher() {
            override fun dispatch(context: CoroutineContext, block: Runnable) {
                held.addLast(block)
            }
        }
        val onDisk = EngineSettings(settings, keys, codes, checkHomeComputer = { HomeServerCheck.Connected(12) }, scope = scope, io = lastFirst) { restarts += 1 }
        runBlocking {
            val saves = listOf("wss://first.example.net", "wss://later.example.net").map { address ->
                launch(start = CoroutineStart.UNDISPATCHED) { onDisk.saveHomeComputerAddress(address) }
            }
            while (saves.any { !it.isCompleted }) {
                held.removeLastOrNull()?.run()
                yield()
            }
        }
        assertEquals("wss://later.example.net", saved().homeServerAddress)
    }

    @Test
    fun `saving an address says whether it reached the disk, and an unchanged address counts as saved`() = runBlocking<Unit> {
        assertTrue(engineSettings.saveHomeComputerAddress("wss://pc.example.net"))
        assertTrue(engineSettings.saveHomeComputerAddress(" wss://pc.example.net "))
        assertTrue(settingsFile.delete())
        assertTrue(File(settingsFile.path).mkdirs())
        File(settingsFile, "blocker").writeText("x")
        assertFalse(engineSettings.saveHomeComputerAddress("wss://other.example.net"))
        assertTrue(settings.saveFailed.value)
        assertFalse(engineSettings.saveHomeComputerAddress("wss://other.example.net"))
        assertTrue(File(settingsFile, "blocker").delete())
        assertTrue(settingsFile.delete())
        assertTrue(engineSettings.saveHomeComputerAddress("wss://other.example.net"))
        assertEquals("wss://other.example.net", saved().homeServerAddress)
    }

    @Test
    fun `an address that reached the disk is reported saved even when another change fails to save before Settings looks`() = runBlocking<Unit> {
        breakTheDisk()
        settings.change {}
        settings.waitForWrites()
        assertTrue(settings.saveFailed.value)
        mendTheDisk()
        var onDisk: String? = null
        val other = CoroutineScope(Dispatchers.Unconfined).launch {
            settings.saveFailed.first { !it }
            onDisk = saved().homeServerAddress
            breakTheDisk()
            settings.change { it.flashCameraLight = true }
        }

        val written = engineSettings.saveHomeComputerAddress("wss://pc.example.net")
        other.cancel()
        settings.waitForWrites()

        assertEquals("wss://pc.example.net", onDisk, "the address reached the disk")
        assertTrue(settings.saveFailed.value, "the other change could not be saved")
        assertTrue(written, "Settings says the address was saved")
    }

    @Test
    fun `an address whose own save failed counts as saved once the next change carries it to the disk before Settings looks`() = runBlocking<Unit> {
        var onDisk: String? = null
        val other = CoroutineScope(Dispatchers.Unconfined).launch {
            settings.saveFailed.first { it }
            mendTheDisk()
            settings.change { it.flashCameraLight = true }
            onDisk = saved().homeServerAddress
        }
        breakTheDisk()

        val written = engineSettings.saveHomeComputerAddress("wss://pc.example.net")
        other.cancel()

        assertEquals("wss://pc.example.net", onDisk, "the next change carried the address to the disk")
        assertFalse(settings.saveFailed.value)
        assertTrue(written, "Settings says the address was saved")
    }

    private fun breakTheDisk() {
        settingsFile.delete()
        assertTrue(settingsFile.mkdirs())
        File(settingsFile, "blocker").writeText("x")
    }

    private fun mendTheDisk() {
        assertTrue(File(settingsFile, "blocker").delete())
        assertTrue(settingsFile.delete())
    }

    @Test
    fun `a typed address clears the certificate pin that came with a pairing, saving the same address again keeps it`() = runBlocking<Unit> {
        val pin = "EqUZTsqNgJ8Ol0fkhpLbMwToY-7X9n7_oEzJ2hZACBk"
        settings.change {
            it.homeServerAddress = "wss://192.168.1.20:8766"
            it.homeServerCertificatePin = pin
        }
        engineSettings.saveHomeComputerAddress(" wss://192.168.1.20:8766 ")
        assertEquals(pin, saved().homeServerCertificatePin)
        engineSettings.saveHomeComputerAddress("wss://192.168.1.21:8766")
        assertEquals("wss://192.168.1.21:8766", saved().homeServerAddress)
        assertNull(saved().homeServerCertificatePin)
    }

    @Test
    fun `a pairing code is saved trimmed and restarts captions only while the home computer is the engine`() = runBlocking<Unit> {
        assertFalse(engineSettings.hasPairingCode())
        assertTrue(engineSettings.savePairingCode(" code-one "))
        assertEquals("code-one", codes.read())
        assertTrue(engineSettings.hasPairingCode())
        assertEquals(0, restarts)
        engineSettings.chooseEngine(TranscriptionEngineKind.HomeServer)
        assertFalse(engineSettings.savePairingCode("  "))
        assertEquals("code-one", codes.read())
        assertTrue(engineSettings.savePairingCode("code-two"))
        assertEquals("code-two", codes.read())
        assertEquals(2, restarts)
    }

    @Test
    fun `closing settings keeps a typed key, a working address and a code that were never saved, as the iphone does`() = runBlocking<Unit> {
        engineSettings.chooseCloudService(CloudProvider.Deepgram)
        engineSettings.acknowledgeCloud(CloudProvider.Deepgram)
        engineSettings.saveUnsavedEntries(cloudKeyDraft = " dg-typed ", addressDraft = " ws://192.168.1.20:8765 ", pairingCodeDraft = " code-typed ")
        assertEquals("dg-typed", keys.read(CloudProvider.Deepgram))
        assertEquals("ws://192.168.1.20:8765", saved().homeServerAddress)
        assertEquals("code-typed", codes.read())
    }

    @Test
    fun `closing settings with an address and a code both unsaved restarts captions on the home computer once`() = runBlocking<Unit> {
        engineSettings.chooseEngine(TranscriptionEngineKind.HomeServer)
        restarts = 0
        engineSettings.saveUnsavedEntries(cloudKeyDraft = "", addressDraft = "ws://192.168.1.20:8765", pairingCodeDraft = "code-typed")
        assertEquals("ws://192.168.1.20:8765", saved().homeServerAddress)
        assertEquals("code-typed", codes.read())
        assertEquals(1, restarts)
        engineSettings.saveUnsavedEntries(cloudKeyDraft = "", addressDraft = "", pairingCodeDraft = "code-two")
        assertEquals(2, restarts)
        engineSettings.saveUnsavedEntries(cloudKeyDraft = "", addressDraft = "ws://192.168.1.21:8765", pairingCodeDraft = "")
        assertEquals(3, restarts)
    }

    @Test
    fun `closing settings drops an address that could not connect and changes nothing for entries left as they were`() = runBlocking<Unit> {
        engineSettings.chooseEngine(TranscriptionEngineKind.HomeServer)
        engineSettings.saveHomeComputerAddress("ws://192.168.1.20:8765")
        restarts = 0
        engineSettings.saveUnsavedEntries(cloudKeyDraft = "  ", addressDraft = "ws://pc.example.net", pairingCodeDraft = "")
        engineSettings.saveUnsavedEntries(cloudKeyDraft = "", addressDraft = "ws://bad host", pairingCodeDraft = " ")
        engineSettings.saveUnsavedEntries(cloudKeyDraft = "", addressDraft = " ws://192.168.1.20:8765 ", pairingCodeDraft = "")
        assertEquals("ws://192.168.1.20:8765", saved().homeServerAddress)
        assertNull(codes.read())
        assertNull(keys.read(CloudProvider.Soniox))
        assertEquals(0, restarts)
    }

    @Test
    fun `test connection is offered once there is a code and an address that could connect, saved or typed`() = runBlocking<Unit> {
        assertFalse(engineSettings.canTestConnection(addressDraft = "ws://192.168.1.20:8765", codeDraft = " ", codeSaved = false))
        assertTrue(engineSettings.canTestConnection(addressDraft = "ws://192.168.1.20:8765", codeDraft = "code-typed", codeSaved = false))
        assertTrue(engineSettings.canTestConnection(addressDraft = "ws://192.168.1.20:8765", codeDraft = "", codeSaved = true))
        assertFalse(engineSettings.canTestConnection(addressDraft = "ws://pc.example.net", codeDraft = "code-typed", codeSaved = true))
        assertFalse(engineSettings.canTestConnection(addressDraft = "", codeDraft = "code-typed", codeSaved = true))
        engineSettings.saveHomeComputerAddress("wss://pc.example.net")
        assertTrue(engineSettings.canTestConnection(addressDraft = "ws://bad host", codeDraft = "", codeSaved = true))
        assertFalse(engineSettings.canTestConnection(addressDraft = "ws://bad host", codeDraft = "", codeSaved = false))
    }

    @Test
    fun `a saved code that would not open is not shown as saved, yet Test connection is offered, says why and keeps the code`() = runBlocking<Unit> {
        val file = File(folder, "unopened-code")
        val pairing = checkNotNull(HomeServerPairing("wss://home.example.net", "code-one"))
        assertTrue(HomeServerCodeStore(file, ReversingCipher(), settings).pair(pairing))
        val refusing = object : CodeCipher by ReversingCipher() {
            override fun open(sealed: ByteArray): ByteArray = throw IOException("the key store did not answer")
        }
        var asked = 0
        val engine = EngineSettings(settings, keys, HomeServerCodeStore(file, refusing, settings), { asked++; HomeServerCheck.CodeNotOpened }, scope) {}
        engine.loadKeyState()
        assertFalse(engine.pairingCodeHeld.value)
        assertFalse(CredentialRowState(engine.pairingCodeHeld.value, engine.pairingCodeDeleteFailed.value).showSaved)
        assertTrue(engine.pairingCodeUnopened.value)
        assertTrue(engine.canTestConnection("", "", engine.pairingCodeHeld.value || engine.pairingCodeUnopened.value))
        assertEquals(HomeServerCheck.CodeNotOpened, engine.testConnection(""))
        assertEquals(1, asked)
        assertEquals("code-one", HomeServerCodeStore(file, ReversingCipher(), settings).readFor(saved()))
        assertTrue(engine.savePairingCode("code-two"))
        assertFalse(engine.pairingCodeUnopened.value)
    }

    @Test
    fun `a saved code that opens again while Settings stays open is shown as saved after Test connection`() = runBlocking<Unit> {
        val file = File(folder, "reopened-code")
        val pairing = checkNotNull(HomeServerPairing("wss://home.example.net", "code-one"))
        assertTrue(HomeServerCodeStore(file, ReversingCipher(), settings).pair(pairing))
        var opens = false
        val flaky = object : CodeCipher by ReversingCipher() {
            override fun open(sealed: ByteArray): ByteArray =
                if (opens) ReversingCipher().open(sealed) else throw IOException("the key store did not answer")
        }
        val engine = EngineSettings(settings, keys, HomeServerCodeStore(file, flaky, settings), { HomeServerCheck.Connected(12) }, scope) {}
        engine.loadKeyState()
        assertTrue(engine.pairingCodeUnopened.value)
        engine.testConnection("")
        assertFalse(engine.pairingCodeHeld.value)
        assertTrue(engine.pairingCodeUnopened.value, "a code that still won't open lost its Test connection")
        opens = true
        assertEquals(HomeServerCheck.Connected(12), engine.testConnection(""))
        assertTrue(engine.pairingCodeHeld.value, "the code the test just used is not shown as saved")
        assertFalse(engine.pairingCodeUnopened.value)
        assertTrue(CredentialRowState(engine.pairingCodeHeld.value, engine.pairingCodeDeleteFailed.value).showSaved)
    }

    @Test
    fun `a code sealed with a key the phone no longer has offers no Test connection`() = runBlocking<Unit> {
        val file = File(folder, "lost-key-code")
        val pairing = checkNotNull(HomeServerPairing("wss://home.example.net", "code-one"))
        assertTrue(HomeServerCodeStore(file, ReversingCipher(), settings).pair(pairing))
        val keyLost = object : CodeCipher by ReversingCipher() {
            override fun open(sealed: ByteArray): ByteArray = throw javax.crypto.AEADBadTagException("sealed with a key that is gone")
        }
        val engine = EngineSettings(settings, keys, HomeServerCodeStore(file, keyLost, settings), { HomeServerCheck.Unreachable }, scope) {}
        engine.loadKeyState()
        assertFalse(engine.pairingCodeUnopened.value)
        assertFalse(engine.canTestConnection("", "", engine.pairingCodeHeld.value || engine.pairingCodeUnopened.value))
    }

    @Test
    fun `an invalid edit never tests the computer saved before`() = runBlocking<Unit> {
        engineSettings.saveHomeComputerAddress("wss://pc.example.net")
        val result = engineSettings.testConnection("ws://bad host", "new-code")
        assertNull(addressWhenChecked)
        assertNull(result)
        assertEquals("wss://pc.example.net", saved().homeServerAddress)
    }

    @Test
    fun `testing the connection first saves a typed address that could connect, so what is on screen is what gets tested`() = runBlocking {
        engineSettings.saveHomeComputerAddress("ws://192.168.1.20:8765")
        assertEquals(HomeServerCheck.Connected(12), engineSettings.testConnection(addressDraft = " ws://192.168.1.21:8765 "))
        assertEquals("ws://192.168.1.21:8765", addressWhenChecked)
        engineSettings.testConnection(addressDraft = "ws://pc.example.net")
        assertEquals("ws://192.168.1.21:8765", addressWhenChecked)
    }

    private fun blockSettingsFile() {
        assertTrue(settingsFile.delete() || !settingsFile.exists())
        assertTrue(File(settingsFile.path).mkdirs())
        File(settingsFile, "blocker").writeText("x")
    }

    @Test
    fun `testing the connection still checks, and says so, when the phone could not keep the typed address`() = runBlocking<Unit> {
        blockSettingsFile()
        var stored: EngineSettings.EntriesStored? = null
        val check = engineSettings.testConnection("ws://192.168.1.20:8765", "") { stored = it }
        assertEquals(HomeServerCheck.Connected(12), check)
        assertEquals("ws://192.168.1.20:8765", addressWhenChecked)
        assertFalse(stored!!.addressKept)
        assertTrue(File(settingsFile, "blocker").delete())
        assertTrue(settingsFile.delete())
        engineSettings.testConnection("ws://192.168.1.20:8765", "") { stored = it }
        assertTrue(stored!!.addressKept)
        assertEquals("ws://192.168.1.20:8765", saved().homeServerAddress)
    }

    @Test
    fun `closing settings reports an address the phone could not keep, tries again on the next close, and nothing typed is no failure`() = runBlocking<Unit> {
        assertTrue(engineSettings.saveUnsavedEntries("", "", ""))
        blockSettingsFile()
        var stored: EngineSettings.EntriesStored? = null
        assertFalse(engineSettings.saveUnsavedEntries("", "ws://192.168.1.20:8765", "", onStored = { stored = it }))
        assertFalse(stored!!.addressKept)
        var keyKept: Boolean? = null
        assertFalse(engineSettings.saveUnsavedEntries(" ", "ws://192.168.1.20:8765", "", onKeyKept = { keyKept = it }))
        assertEquals(true, keyKept)
        assertTrue(File(settingsFile, "blocker").delete())
        assertTrue(settingsFile.delete())
        assertTrue(engineSettings.saveUnsavedEntries("", "ws://192.168.1.20:8765", ""))
        assertEquals("ws://192.168.1.20:8765", saved().homeServerAddress)
    }

    @Test
    fun `testing the connection with an address and a code both unsaved restarts captions on the home computer once`() = runBlocking<Unit> {
        engineSettings.chooseEngine(TranscriptionEngineKind.HomeServer)
        restarts = 0
        var stored: EngineSettings.EntriesStored? = null
        val check = engineSettings.testConnection("ws://192.168.1.20:8765", " code-typed ") { stored = it }
        assertEquals(HomeServerCheck.Connected(12), check)
        assertEquals("ws://192.168.1.20:8765", addressWhenChecked)
        assertEquals("code-typed", codes.read())
        assertTrue(stored!!.codeStored)
        assertEquals(1, restarts)
        engineSettings.testConnection("ws://192.168.1.20:8765", "code-two")
        assertEquals(2, restarts)
        engineSettings.testConnection("ws://192.168.1.21:8765", "")
        assertEquals(3, restarts)
        engineSettings.testConnection("ws://192.168.1.21:8765", "")
        assertEquals(3, restarts)
    }

    @Test
    fun `the speed slider saves each step at once, kept inside the computer's range`() {
        engineSettings.chooseBeam(3)
        assertEquals(3, saved().homeServerBeam)
        engineSettings.chooseBeam(0)
        assertEquals(1, settings.current.value.homeServerBeam)
        assertEquals(1, saved().homeServerBeam)
        engineSettings.chooseBeam(9)
        assertEquals(7, settings.current.value.homeServerBeam)
        assertEquals(7, saved().homeServerBeam)
    }

    @Test
    fun `moving the slider restarts captions once, a second after it stops, and only for the home computer`() {
        engineSettings.chooseBeam(3)
        scope.advanceTimeBy(2_000)
        scope.runCurrent()
        assertEquals(0, restarts)
        engineSettings.chooseEngine(TranscriptionEngineKind.HomeServer)
        restarts = 0
        engineSettings.chooseBeam(4)
        scope.advanceTimeBy(600)
        engineSettings.chooseBeam(5)
        engineSettings.chooseBeam(5)
        scope.advanceTimeBy(999)
        scope.runCurrent()
        assertEquals(0, restarts)
        scope.advanceTimeBy(1)
        scope.runCurrent()
        assertEquals(1, restarts)
        engineSettings.chooseBeam(6)
        engineSettings.chooseEngine(TranscriptionEngineKind.Cloud)
        scope.advanceTimeBy(2_000)
        scope.runCurrent()
        assertEquals(2, restarts)
    }

    @Test
    fun `a new address, code, language or computer restarts captions once, carrying a slider still settling`() = runBlocking<Unit> {
        engineSettings.chooseEngine(TranscriptionEngineKind.HomeServer)
        val changes = listOf<suspend () -> Unit>(
            { engineSettings.saveHomeComputerAddress("wss://pc.example.com") },
            { assertTrue(engineSettings.savePairingCode("123456")) },
            { engineSettings.deletePairingCode() },
            { engineSettings.chooseSpokenLanguage(UILanguage.English) },
            { engineSettings.pairedWithAComputer() },
        )
        changes.forEachIndexed { at, change ->
            restarts = 0
            engineSettings.chooseBeam(2 + at)
            scope.advanceTimeBy(300)
            change()
            scope.advanceTimeBy(2_000)
            scope.runCurrent()
            assertEquals(1, restarts, "change $at")
        }
    }

    @Test
    fun `the slider names its steps in the iphone's words`() {
        val names = Localization.withLanguage(UILanguage.English) { (1..7).map { EngineSettings.beamDescription(it) } }
        assertEquals(listOf("1 of 7, fastest", "2 of 7", "3 of 7", "4 of 7", "5 of 7, usual", "6 of 7", "7 of 7, slowest"), names)
    }

    @Test
    fun `deleting the pairing code removes it and restarts captions only while the home computer is the engine`() = runBlocking<Unit> {
        codes.save("code-one")
        engineSettings.deletePairingCode()
        assertNull(codes.read())
        assertFalse(engineSettings.hasPairingCode())
        assertEquals(0, restarts)
        codes.save("code-two")
        engineSettings.chooseEngine(TranscriptionEngineKind.HomeServer)
        engineSettings.deletePairingCode()
        assertNull(codes.read())
        assertEquals(2, restarts)
    }

    @Test
    fun `a failed code delete still shows the warning and retry after reloading Settings`() = runBlocking<Unit> {
        var stuck = true
        val store = HomeServerCodeStore(File(folder, "stuck-code"), ReversingCipher(), delete = { !stuck && it.delete() })
        val engine = EngineSettings(settings, keys, store, { HomeServerCheck.Unreachable }, scope) {}
        fun row() = CredentialRowState(engine.pairingCodeHeld.value, engine.pairingCodeDeleteFailed.value)

        assertTrue(engine.savePairingCode("code-one"))
        assertTrue(row().showSaved)
        assertFalse(engine.deletePairingCode())
        val afterDelete = row()
        engine.loadKeyState()
        assertFalse(engine.hasPairingCode())
        assertTrue(engine.pairingCodeDeleteFailed.value)
        assertTrue(row().showDelete, "Delete code disappeared after reload")
        assertTrue(row().showWarning)
        assertFalse(afterDelete.showSaved)
        stuck = false
        assertTrue(engine.deletePairingCode())
        assertFalse(engine.pairingCodeDeleteFailed.value)
        assertFalse(row().showDelete)
        assertFalse(row().showWarning)
    }

    @Test
    fun `a failed key delete still shows the warning and retry after reloading Settings`() = runBlocking<Unit> {
        var stuck = true
        val store = CloudKeyStore(File(folder, "stuck-keys"), ReversingCipher(), delete = { !stuck && it.delete() })
        val engine = EngineSettings(settings, store, codes, { HomeServerCheck.Unreachable }, scope) {}
        val service = settings.current.value.cloudProvider
        fun row() = CredentialRowState(service in engine.cloudKeysHeld.value, service in engine.cloudKeyDeleteFailed.value)

        assertTrue(store.save("fake-key-one", service))
        engine.loadKeyState()
        assertTrue(row().showSaved)
        assertFalse(engine.deleteCloudKey())
        val afterDelete = row()
        engine.loadKeyState()
        assertFalse(engine.hasCloudKey())
        assertTrue(service in engine.cloudKeyDeleteFailed.value)
        assertTrue(row().showDelete, "Delete key disappeared after reload")
        assertTrue(row().showWarning)
        assertFalse(afterDelete.showSaved)
        stuck = false
        assertTrue(engine.deleteCloudKey())
        assertFalse(service in engine.cloudKeyDeleteFailed.value)
        assertFalse(row().showDelete)
        assertFalse(row().showWarning)
    }

    @Test
    fun `a Settings read started before Connect finishes cannot hide the newly paired code`() = runBlocking<Unit> {
        val io = StandardTestDispatcher()
        val engine = EngineSettings(settings, keys, codes, { HomeServerCheck.Unreachable }, scope, io) { restarts++ }
        assertTrue(keys.save(UUID.randomUUID().toString(), CloudProvider.Deepgram))
        val loading = launch(start = CoroutineStart.UNDISPATCHED) { engine.loadKeyState() }
        io.scheduler.runCurrent()
        yield()
        assertTrue(loading.isActive)

        // The first read found no code. Connect finishes before the follow-up
        // check of whether an unreadable code was kept for the old computer.
        val scanned = checkNotNull(HomeServerPairing("wss://scanned.example.net", UUID.randomUUID().toString()))
        assertTrue(codes.pair(scanned))
        engine.pairedWithAComputer()
        assertTrue(engine.hasPairingCode())
        io.scheduler.runCurrent()
        loading.join()

        assertTrue(loading.isCompleted && !loading.isCancelled)
        assertTrue(codes.readFor(saved()) == scanned.code)
        assertTrue(engine.hasPairingCode(), "The saved code disappeared from Settings after Connect")
        assertFalse(engine.pairingCodeUnopened.value)
        assertTrue(CloudProvider.Deepgram in engine.cloudKeysHeld.value)
        assertEquals(1, restarts)
    }

    @Test
    fun `a delete waiting behind credential work leaves a newly paired computer alone`() = runBlocking<Unit> {
        val io = StandardTestDispatcher()
        val engine = EngineSettings(settings, keys, codes, { HomeServerCheck.Unreachable }, scope, io) { restarts++ }
        assertTrue(codes.save(UUID.randomUUID().toString()))
        val loading = launch(start = CoroutineStart.UNDISPATCHED) { engine.loadKeyState() }
        var deleted = false
        val deletion = launch(start = CoroutineStart.UNDISPATCHED) { deleted = engine.deletePairingCode() }
        val scanned = checkNotNull(HomeServerPairing("wss://scanned.example.net", UUID.randomUUID().toString()))
        assertTrue(codes.pair(scanned))
        engine.pairedWithAComputer()
        val pairedRestarts = restarts
        io.scheduler.runCurrent()
        loading.join()
        yield()
        io.scheduler.runCurrent()
        deletion.join()
        assertTrue(codes.readFor(saved()) == scanned.code, "Queued delete removed the new computer's code")
        assertFalse(deleted)
        assertTrue(engine.hasPairingCode())
        assertFalse(engine.pairingCodeDeleteFailed.value)
        assertEquals(pairedRestarts, restarts)
    }

    @Test
    fun `a delayed delete failure cannot flag a new pairing code`() = runBlocking<Unit> {
        val io = StandardTestDispatcher()
        val store = HomeServerCodeStore(File(folder, "stuck-code"), ReversingCipher(), delete = { false })
        val engine = EngineSettings(settings, keys, store, { HomeServerCheck.Unreachable }, scope, io) {}
        assertTrue(store.save("code-one"))
        val deletion = launch(start = CoroutineStart.UNDISPATCHED) { assertFalse(engine.deletePairingCode()) }
        io.scheduler.runCurrent()
        assertNull(store.read())
        assertTrue(deletion.isActive)

        assertTrue(store.save("code-two"))
        engine.pairedWithAComputer()
        deletion.join()
        assertEquals("code-two", store.read())
        assertTrue(engine.hasPairingCode())
        assertFalse(engine.pairingCodeDeleteFailed.value, "Old delete failure flagged the new pairing")
    }

    @Test
    fun `a pairing code that could not be deleted is reported, stays marked as held and does not restart captions`() = runBlocking<Unit> {
        val stuck = HomeServerCodeStore(File(folder, "stuck-code"), ReversingCipher(), delete = { false })
        val engine = EngineSettings(settings, keys, stuck, { HomeServerCheck.Unreachable }, scope) { restarts += 1 }
        engine.chooseEngine(TranscriptionEngineKind.HomeServer)
        stuck.save("code-one")
        engine.loadKeyState()
        restarts = 0
        assertFalse(engine.deletePairingCode())
        assertTrue(engine.hasPairingCode())
        assertNull(stuck.read())
        assertEquals(0, restarts)
    }

    @Test
    fun `a cloud key that could not be deleted is reported and stays marked as held`() = runBlocking<Unit> {
        val stuck = CloudKeyStore(File(folder, "stuck-keys"), ReversingCipher(), delete = { false })
        val engine = EngineSettings(settings, stuck, codes, { HomeServerCheck.Unreachable }, scope) { restarts += 1 }
        stuck.save("fake-key-one", settings.current.value.cloudProvider)
        engine.loadKeyState()
        assertTrue(engine.hasCloudKey())
        assertFalse(engine.deleteCloudKey())
        assertTrue(engine.hasCloudKey())
        assertNull(stuck.read(settings.current.value.cloudProvider))
    }

    @Test
    fun `the code that could not be deleted stays flagged until a save, a pairing or a delete that works`() = runBlocking<Unit> {
        var stuck = true
        val store = HomeServerCodeStore(File(folder, "stuck-code"), ReversingCipher(), delete = { !stuck && it.delete() })
        val engine = EngineSettings(settings, keys, store, { HomeServerCheck.Unreachable }, scope) { restarts += 1 }
        store.save("code-one")
        engine.loadKeyState()
        assertFalse(engine.deletePairingCode())
        assertTrue(engine.pairingCodeDeleteFailed.value)
        assertFalse(engine.deletePairingCode())
        assertTrue(engine.pairingCodeDeleteFailed.value)
        assertTrue(engine.savePairingCode("code-two"))
        assertFalse(engine.pairingCodeDeleteFailed.value)
        assertFalse(engine.deletePairingCode())
        assertTrue(engine.pairingCodeDeleteFailed.value)
        engine.pairedWithAComputer()
        assertFalse(engine.pairingCodeDeleteFailed.value)
        assertFalse(engine.deletePairingCode())
        stuck = false
        assertTrue(engine.deletePairingCode())
        assertFalse(engine.pairingCodeDeleteFailed.value)
    }

    @Test
    fun `the key that could not be deleted stays flagged for its service through a switch of service until a save or a delete that works`() = runBlocking<Unit> {
        var stuck = true
        val stuckKeys = CloudKeyStore(File(folder, "stuck-keys"), ReversingCipher(), delete = { !stuck && it.delete() })
        val engine = EngineSettings(settings, stuckKeys, codes, { HomeServerCheck.Unreachable }, scope) { restarts += 1 }
        val first = settings.current.value.cloudProvider
        val other = CloudProvider.entries.first { it != first }
        engine.acknowledgeCloud(first)
        stuckKeys.save("fake-key-one", first)
        engine.loadKeyState()
        assertFalse(engine.deleteCloudKey())
        assertEquals(setOf(first), engine.cloudKeyDeleteFailed.value)
        engine.chooseCloudService(other)
        engine.chooseCloudService(first)
        assertEquals(setOf(first), engine.cloudKeyDeleteFailed.value)
        assertTrue(engine.saveCloudKey("fake-key-two"))
        assertEquals(emptySet(), engine.cloudKeyDeleteFailed.value)
        assertFalse(engine.deleteCloudKey())
        assertEquals(setOf(first), engine.cloudKeyDeleteFailed.value)
        stuck = false
        assertTrue(engine.deleteCloudKey())
        assertEquals(emptySet(), engine.cloudKeyDeleteFailed.value)
    }

    @Test
    fun `a pairing code the phone could not seal is reported and does not restart captions`() = runBlocking<Unit> {
        val failing = EngineSettings(settings, keys, HomeServerCodeStore(File(folder, "home-server-code"), ReversingCipher(failsToSeal = true)), { HomeServerCheck.Unreachable }, scope) { restarts += 1 }
        failing.chooseEngine(TranscriptionEngineKind.HomeServer)
        assertFalse(failing.savePairingCode("code-one"))
        assertFalse(failing.hasPairingCode())
        assertEquals(1, restarts)
    }

    @Test
    fun `a slow look at the Keystore cannot bring back a code deleted while it was looking`() = runBlocking<Unit> {
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val plain = ReversingCipher()
        val slow = object : CodeCipher {
            override fun seal(plain: ByteArray) = plainCipher.seal(plain)

            override fun open(sealed: ByteArray): ByteArray {
                entered.countDown()
                release.await(5, TimeUnit.SECONDS)
                return plainCipher.open(sealed)
            }

            val plainCipher = plain
        }
        val file = File(folder, "slow-code")
        HomeServerCodeStore(file, plain).save("code-one")
        val racing = EngineSettings(settings, keys, HomeServerCodeStore(file, slow), { HomeServerCheck.Connected(1) }, scope = scope) { }
        val load = launch(Dispatchers.IO) { racing.loadKeyState() }
        assertTrue(entered.await(5, TimeUnit.SECONDS))
        val delete = launch(Dispatchers.IO) { racing.deletePairingCode() }
        Thread.sleep(300)
        release.countDown()
        load.join()
        delete.join()
        assertFalse(racing.pairingCodeHeld.value)
        assertFalse(file.exists())
    }

    @Test
    fun `a code finished saving while its section was closed still shows as saved`() = runBlocking<Unit> {
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)
        val plain = ReversingCipher()
        val slow = object : CodeCipher {
            override fun seal(plain: ByteArray): ByteArray {
                entered.countDown()
                release.await(5, TimeUnit.SECONDS)
                return plainCipher.seal(plain)
            }

            override fun open(sealed: ByteArray) = plainCipher.open(sealed)

            val plainCipher = plain
        }
        val file = File(folder, "slow-save")
        val racing = EngineSettings(settings, keys, HomeServerCodeStore(file, slow), { HomeServerCheck.Connected(1) }, scope = scope) { }
        val save = launch(Dispatchers.IO) { racing.savePairingCode("code-one") }
        assertTrue(entered.await(5, TimeUnit.SECONDS))
        save.cancel()
        release.countDown()
        save.join()
        assertTrue(file.exists())
        assertTrue(racing.pairingCodeHeld.value)
    }

    @Test
    fun `a slow phone on the recommended Base moves to a model that can write Arabic when Arabic is chosen`() {
        engineSettings.chooseSpokenLanguage(UILanguage.English)
        settings.change {
            it.phoneSpeed = PhoneSpeed(5.0, 2, 0.0)
            it.phoneModelFile = "ggml-base-q5_1.bin"
            it.whisperModelVariant = "base"
        }
        engineSettings.chooseSpokenLanguage(UILanguage.Arabic)
        assertEquals("small", saved().phoneModel.variant)
        assertEquals("small", saved().whisperModelVariant)
    }

    @Test
    fun `choosing Arabic offline keeps the model in use until the one that can write it is on the phone`() {
        engineSettings.chooseSpokenLanguage(UILanguage.English)
        settings.change {
            it.phoneSpeed = PhoneSpeed(5.0, 2, 0.0)
            it.phoneModelFile = "ggml-base-q5_1.bin"
            it.whisperModelVariant = "base"
        }
        File(modelFolder, "ggml-base-q5_1.bin").writeBytes(ByteArray(4))
        phoneNetwork = NetworkConditions.offline
        engineSettings.chooseSpokenLanguage(UILanguage.Arabic)
        assertEquals("base", saved().phoneModel.variant)
        assertEquals("base", saved().whisperModelVariant)
        assertEquals(PhoneModelSwitch.Offline("ggml-small-q5_1.bin"), chooser.switching.value)
    }

    @Test
    fun `another phone's speed has no say in the model a new language gets`() {
        phoneMemory = 2_000_000_000
        engineSettings.chooseSpokenLanguage(UILanguage.English)
        settings.change {
            it.phoneSpeed = PhoneSpeed(200.0, 4, 0.0, "Another phone")
            it.phoneModelFile = "ggml-small-q5_1.bin"
            it.whisperModelVariant = "small"
        }
        engineSettings.chooseSpokenLanguage(UILanguage.Hindi)
        assertEquals("small", saved().phoneModel.variant)
        assertEquals("small", saved().whisperModelVariant)
    }
}
