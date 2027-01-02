package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.CloudHTTP
import com.arbelonson.ozen.core.CloudKeyCheck
import com.arbelonson.ozen.core.CloudProvider
import com.arbelonson.ozen.core.CloudSpeech
import com.arbelonson.ozen.core.HomeServer
import com.arbelonson.ozen.core.HomeServerCheck
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelChoice
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.UrlConnectionCloudHTTP
import com.arbelonson.ozen.core.tr
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

class EngineSettings(
    private val settings: SettingsHolder,
    private val cloudKeys: CloudKeyStore,
    private val homeServerCode: HomeServerCodeStore,
    private val checkHomeComputer: suspend () -> HomeServerCheck,
    private val scope: CoroutineScope,
    private val io: CoroutineDispatcher = Dispatchers.IO,
    private val http: CloudHTTP = UrlConnectionCloudHTTP(),
    private val followLanguage: (AppSettings) -> Unit = {},
    private val restartIfRunning: () -> Unit,
) {
    private var beamRestart: Job? = null

    val engines = listOf(TranscriptionEngineKind.WhisperKit, TranscriptionEngineKind.HomeServer, TranscriptionEngineKind.Cloud)

    val chosenEngine: TranscriptionEngineKind
        get() = settings.current.value.engine.let { if (it == TranscriptionEngineKind.AppleSpeech) TranscriptionEngineKind.WhisperKit else it }

    private val cloudIsTheEngine get() = settings.current.value.engine == TranscriptionEngineKind.Cloud

    private val homeComputerIsTheEngine get() = settings.current.value.engine == TranscriptionEngineKind.HomeServer

    private val provider get() = settings.current.value.cloudProvider

    fun chooseEngine(kind: TranscriptionEngineKind) {
        if (settings.current.value.engine == kind) return
        settings.change { it.engine = kind }
        restart()
    }

    /** Every engine is told the language, so captions running on any of them start again in the new one. */
    fun chooseSpokenLanguage(language: UILanguage) {
        val previous = settings.current.value
        if (previous.spokenLanguage == language) return
        settings.change {
            // As on the iPhone: on the old language's recommended model, the
            // new one's comes along (its "may be misheard" cutoffs, and the
            // name saved with each conversation); one chosen by hand stays.
            val followsPhoneModel = it.whisperModelVariant == it.phoneModel.variant
            val picked = it.phoneModel.takeIf { model -> model.file == it.handPickedModelFile && model in PhoneModelCatalog.offered(language) }
            it.spokenLanguage = language
            if (picked != null) it.phoneModelFile = PhoneModelChoice.storedFile(language, picked)
            if (followsPhoneModel) it.whisperModelVariant = it.phoneModel.variant
        }
        followLanguage(previous)
        restart()
    }

    fun chooseCloudService(service: CloudProvider) {
        if (provider == service) return
        settings.change { it.cloudProvider = service }
        forgetKeyCheck()
        if (cloudIsTheEngine) restart()
    }

    fun chooseCloudModel(model: String) {
        if (settings.current.value.cloudModel == model) return
        settings.change { it.cloudModel = model }
        if (cloudIsTheEngine) restart()
    }

    /** What the Keystore held when last looked at, so drawing Settings never opens it on the main thread. */
    val cloudKeysHeld = MutableStateFlow<Set<CloudProvider>>(emptySet())

    val pairingCodeHeld = MutableStateFlow(false)

    /**
     * A pairing code is saved for this computer but would not open when Settings last looked
     * (the key store did not answer). Not shown as a saved, working code, yet Test connection
     * is still offered for it, and its answer says why.
     */
    val pairingCodeUnopened = MutableStateFlow(false)

    /** Services whose key the last delete could not remove, until a delete, a save or a new pairing settles it. */
    val cloudKeyDeleteFailed = MutableStateFlow<Set<CloudProvider>>(emptySet())

    val pairingCodeDeleteFailed = MutableStateFlow(false)

    private val credentialWork = Mutex()
    private val pairingState = Any()
    private val addressSaves = Mutex()

    private val keyCheckState = MutableStateFlow<CloudKeyCheck?>(null)

    /** What trying the saved key at its service showed, for the key row under the field; null until a reply. */
    val cloudKeyCheck: StateFlow<CloudKeyCheck?> = keyCheckState.asStateFlow()

    private val keyCheckGeneration = AtomicInteger()

    private fun forgetKeyCheck(): Int {
        val generation = keyCheckGeneration.incrementAndGet()
        keyCheckState.value = null
        return generation
    }

    suspend fun loadKeyState() = credentialWork.withLock {
        val pairingAtStart = computerPairings.value
        val target = settings.current.value
        val held = withContext(io) { CloudProvider.entries.filter { cloudKeys.hasKey(it) }.toSet() to (homeServerCode.read() != null) }
        val unopened = !held.second && withContext(io) { homeServerCode.keptFor(target) }
        cloudKeysHeld.value = held.first
        // A scanned link can finish outside credentialWork while Settings
        // is looking up the previous code after a rotation.
        synchronized(pairingState) {
            if (computerPairings.value != pairingAtStart) return@synchronized
            pairingCodeHeld.value = held.second
            pairingCodeUnopened.value = unopened
        }
    }

    fun hasCloudKey(): Boolean = provider in cloudKeysHeld.value

    fun cloudSoundAcknowledged(): Boolean = provider in settings.current.value.cloudSoundAcknowledged

    fun acknowledgeCloud(service: CloudProvider) {
        if (service in settings.current.value.cloudSoundAcknowledged) return
        settings.change { it.cloudSoundAcknowledged = it.cloudSoundAcknowledged + service }
    }

    suspend fun saveCloudKey(draft: String): Boolean {
        return withContext(NonCancellable) {
            val key = CloudKeyCheck.cleanedKey(draft) ?: return@withContext false
            if (!cloudSoundAcknowledged()) return@withContext false
            val service = provider
            var generation = 0
            credentialWork.withLock {
                if (!withContext(io) { cloudKeys.save(key, service) }) return@withContext false
                cloudKeysHeld.value = cloudKeysHeld.value + service
                cloudKeyDeleteFailed.value = cloudKeyDeleteFailed.value - service
                generation = forgetKeyCheck()
            }
            checkSavedKey(service, key, generation)
            if (cloudIsTheEngine) restart()
            true
        }
    }

    /**
     * After the app starts again a saved key has no check yet: it is checked
     * once when the cloud section shows, so a key the service refuses says
     * so instead of reading as a green "Key saved on the phone".
     */
    suspend fun checkSavedKeyIfUnchecked() {
        if (keyCheckState.value != null) return
        val service = provider
        val generation = keyCheckGeneration.get()
        val key = withContext(io) { cloudKeys.read(service) } ?: return
        checkSavedKey(service, key, generation)
    }

    private fun checkSavedKey(service: CloudProvider, key: String, generation: Int) {
        scope.launch {
            val result = CloudKeyCheck.result(service, key, http)
            val stillSaved = withContext(io) { cloudKeys.read(service) == key }
            if (generation == keyCheckGeneration.get() && provider == service && stillSaved) keyCheckState.value = result
        }
    }

    /** False when the key could not be removed from the phone: it then stays marked as held, so Settings can say so. */
    suspend fun deleteCloudKey(): Boolean {
        return withContext(NonCancellable) {
            val service = provider
            val removed = credentialWork.withLock {
                val removed = withContext(io) { cloudKeys.remove(service) }
                if (removed) {
                    cloudKeysHeld.value = cloudKeysHeld.value - service
                    forgetKeyCheck()
                }
                cloudKeyDeleteFailed.value = if (removed) cloudKeyDeleteFailed.value - service else cloudKeyDeleteFailed.value + service
                removed
            }
            if (removed && cloudIsTheEngine) restart()
            removed
        }
    }

    /**
     * Whether the address reached the disk. An unchanged address counts as saved unless the last write failed, then it is written again.
     * Off the main thread: it waits for the disk, as do the writes still on their way.
     * One at a time, in the order asked, so a second press can't be overtaken by the first.
     */
    suspend fun saveHomeComputerAddress(draft: String, id: UUID? = settings.current.value.homeServerCodeId): Boolean = withContext(NonCancellable) {
        val stored = addressSaves.withLock { withContext(io) { storeHomeComputerAddress(draft, id) } }
        if (stored.changed && homeComputerIsTheEngine) restart()
        stored.written
    }

    private class AddressStored(val written: Boolean, val changed: Boolean)

    private fun storeHomeComputerAddress(draft: String?, id: UUID?): AddressStored = homeServerCode.editAddress {
        settings.waitForWrites()
        if (draft == null && !settings.saveFailed.value) return@editAddress AddressStored(written = true, changed = false)
        if (settings.current.value.homeServerCodeId != id) return@editAddress AddressStored(written = false, changed = false)
        writeAddress(draft ?: settings.current.value.homeServerAddress)
    }

    private fun writeAddress(draft: String): AddressStored {
        val address = draft.trim()
        if (settings.current.value.homeServerAddress == address) {
            if (!settings.saveFailed.value) return AddressStored(written = true, changed = false)
            return AddressStored(written = reachedDisk(settings.changeAndSave {}), changed = false)
        }
        val saved = settings.changeAndSave {
            it.homeServerAddress = address
            it.homeServerCertificatePin = null
        }
        return AddressStored(written = reachedDisk(saved), changed = true)
    }

    // Its own save, or one another change made right after it: that one
    // wrote all the settings, this address with them. The shared flag alone
    // could be another change's failure after this save went through. That
    // other change's write may still be on its way, so it is waited for.
    private fun reachedDisk(saved: Boolean): Boolean {
        if (saved) return true
        settings.waitForWrites()
        return !settings.saveFailed.value
    }

    fun hasPairingCode(): Boolean = pairingCodeHeld.value

    suspend fun savePairingCode(draft: String, target: AppSettings = settings.current.value): Boolean {
        return withContext(NonCancellable) {
            val stored = storePairingCode(draft, target)
            if (stored && homeComputerIsTheEngine) restart()
            stored
        }
    }

    private suspend fun storePairingCode(draft: String, target: AppSettings, address: String? = null): Boolean {
        val code = draft.trim()
        if (code.isEmpty()) return false
        credentialWork.withLock {
            if (!withContext(io) { homeServerCode.saveManual(target, address, code) }) return false
            pairingCodeHeld.value = true
            pairingCodeUnopened.value = false
            pairingCodeDeleteFailed.value = false
        }
        return true
    }

    /** A replacement code belongs to a different request. Leave its saved and failure indicators alone. */
    suspend fun deletePairingCode(id: UUID? = settings.current.value.homeServerCodeId): Boolean {
        return withContext(NonCancellable) {
            val removed = credentialWork.withLock {
                withContext(io) {
                    homeServerCode.remove(id) { deleted ->
                        if (deleted) {
                            pairingCodeHeld.value = false
                            pairingCodeUnopened.value = false
                        }
                        pairingCodeDeleteFailed.value = !deleted
                    }
                }
            }
            if (removed && homeComputerIsTheEngine) restart()
            removed
        }
    }

    fun chooseBeam(beam: Int) {
        val chosen = beam.coerceIn(AppSettings.homeServerBeamRange)
        if (settings.current.value.homeServerBeam == chosen) return
        settings.change { it.homeServerBeam = chosen }
        beamRestart?.cancel()
        if (!homeComputerIsTheEngine) return
        beamRestart = scope.launch {
            delay(BEAM_SETTLE_MILLIS)
            if (homeComputerIsTheEngine) restartIfRunning()
        }
    }

    /** Counts pairings from a computer's link, so an open Settings shows the code they saved. */
    val computerPairings = MutableStateFlow(0)

    /** A new computer paired from its code: captions start again on it. */
    fun pairedWithAComputer() {
        synchronized(pairingState) {
            pairingCodeHeld.value = true
            pairingCodeUnopened.value = false
            pairingCodeDeleteFailed.value = false
            computerPairings.value += 1
        }
        restart()
    }

    /**
     * As on the iPhone, a restart carries the current beam too: one still
     * settling from the slider would only reconnect a second time.
     */
    private fun restart() {
        beamRestart?.cancel()
        beamRestart = null
        restartIfRunning()
    }

    fun canTestConnection(addressDraft: String, codeDraft: String, codeSaved: Boolean): Boolean {
        val saved = settings.current.value.homeServerAddress
        val address = HomeServer.url(saved) != null || HomeServer.unsavedAddress(addressDraft, saved) != null
        return address && (codeSaved || codeDraft.isNotBlank())
    }

    /**
     * What `storeHomeComputerEntries` kept: whether the typed code reached the disk, whether captions were started again,
     * whether the address is on the disk (false when the phone could not write it, so it would revert after a relaunch),
     * and whether a typed code was kept (false when it could not be saved).
     */
    class EntriesStored(val codeStored: Boolean, val restarted: Boolean, val addressKept: Boolean = true, val codeKept: Boolean = true)

    // A link can commit after the last frame was drawn but before the close or test action runs.
    private suspend fun storeHomeComputerEntries(addressDraft: String, pairingCodeDraft: String, target: AppSettings): EntriesStored =
        withContext(NonCancellable) {
            val now = settings.current.value
            if (target.homeServerCodeId != now.homeServerCodeId) {
                // A scan replaced the computer, so the typed address is meant to go; a code saved for the same computer is not.
                val sameComputer = now.homeServerAddress == target.homeServerAddress &&
                    now.homeServerCertificatePin == target.homeServerCertificatePin
                val typedAddress = HomeServer.unsavedAddress(addressDraft, now.homeServerAddress) != null
                return@withContext EntriesStored(codeStored = false, restarted = false, addressKept = !(sameComputer && typedAddress))
            }
            val address = HomeServer.unsavedAddress(addressDraft, target.homeServerAddress)
            val typedCode = pairingCodeDraft.isNotBlank()
            var codeStored = false
            val stored = addressSaves.withLock {
                if (typedCode) codeStored = storePairingCode(pairingCodeDraft, target, address)
                when {
                    codeStored -> AddressStored(written = true, changed = true)
                    typedCode && address != null -> AddressStored(written = false, changed = false)
                    else -> withContext(io) { storeHomeComputerAddress(address, target.homeServerCodeId) }
                }
            }
            val restarted = stored.changed && homeComputerIsTheEngine
            if (restarted) restart()
            EntriesStored(codeStored, restarted, stored.written, codeKept = codeStored || !typedCode)
        }

    /**
     * Stores a typed code and address, restarts captions once for them, then tries the connection.
     * An empty draft means use the saved address. Settings disables Test for a cleared field.
     * Null for an invalid edit or when the typed code could not be saved: the computer saved before would be tested instead,
     * and a "Connected" would suggest the new pairing works, so Settings only says the code wasn't saved.
     */
    suspend fun testConnection(
        addressDraft: String,
        pairingCodeDraft: String = "",
        target: AppSettings = settings.current.value,
        stillCurrent: () -> Boolean = { true },
        onStored: (EntriesStored) -> Unit = {},
    ): HomeServerCheck? {
        if (addressDraft.isNotEmpty() && HomeServer.url(addressDraft) == null) return null
        val stored = storeHomeComputerEntries(addressDraft, pairingCodeDraft, target)
        if (stillCurrent()) onStored(stored)
        if (!stored.codeKept) return null
        val check = checkHomeComputer()
        // A saved code that would not open may open by now, and the test may just have used it:
        // read it again so the row shows it as saved (with Delete code) once it opens.
        if (pairingCodeUnopened.value) loadKeyState()
        return check
    }

    /** False when a typed key or the address could not be stored, so Settings can stay open and say so instead of closing on it. */
    suspend fun saveUnsavedEntries(
        cloudKeyDraft: String,
        addressDraft: String,
        pairingCodeDraft: String,
        target: AppSettings = settings.current.value,
        onStored: (EntriesStored) -> Unit = {},
        onKeyKept: (Boolean) -> Unit = {},
    ): Boolean {
        val stored = storeHomeComputerEntries(addressDraft, pairingCodeDraft, target)
        onStored(stored)
        val keyKept = CloudKeyCheck.cleanedKey(cloudKeyDraft) == null || saveCloudKey(cloudKeyDraft)
        onKeyKept(keyKept)
        return keyKept && stored.addressKept && stored.codeKept
    }

    companion object {
        const val BEAM_SETTLE_MILLIS = 1_000L

        fun cloudModelName(model: String): String =
            if (model == CloudSpeech.FAST_MODEL) tr("מהיר (Gemini Flash Lite)", "Fast (Gemini Flash Lite)") else tr("מדויק יותר, קצת יותר איטי (Gemini Flash)", "More accurate, a bit slower (Gemini Flash)")

        fun beamDescription(beam: Int): String {
            val top = AppSettings.homeServerBeamRange.last
            return when {
                beam <= 1 -> tr("1 מתוך %1, הכי מהיר", "1 of %1, fastest", listOf("$top"))
                beam == AppSettings.default.homeServerBeam -> tr("%1 מתוך %2, הרגיל", "%1 of %2, usual", listOf("$beam", "$top"))
                beam >= top -> tr("%1 מתוך %1, הכי איטי", "%1 of %1, slowest", listOf("$top"))
                else -> tr("%1 מתוך %2", "%1 of %2", listOf("$beam", "$top"))
            }
        }
    }
}
