package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.ModelDownloadGate
import com.arbelonson.ozen.core.ModelDownloadRetry
import com.arbelonson.ozen.core.NetworkConditions
import com.arbelonson.ozen.core.PhoneCheckState
import com.arbelonson.ozen.core.PhoneModel
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelChoice
import com.arbelonson.ozen.core.PhoneModelDeletion
import com.arbelonson.ozen.core.PhoneModelDownloader
import com.arbelonson.ozen.core.PhoneModelEstimate
import com.arbelonson.ozen.core.PhoneModelFit
import com.arbelonson.ozen.core.PhoneModelLanguage
import com.arbelonson.ozen.core.PhoneModelPartialCleanup
import com.arbelonson.ozen.core.PhoneModelShelf
import com.arbelonson.ozen.core.PhoneModelStorage
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.PhoneSpeed
import com.arbelonson.ozen.core.ReleaseFileFetching
import com.arbelonson.ozen.core.StorageSpaceGate
import java.io.File
import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

interface PhoneModels {
    val switching: StateFlow<PhoneModelSwitch>
    val check: StateFlow<PhoneCheckState>
    val installed: StateFlow<Set<String>>
    val partial: StateFlow<Map<String, Long>>
    val captionsBusy: StateFlow<Boolean>
    val totalMemoryBytes: Long?

    fun refreshInstalled()

    /** [refreshInstalled] with the files read off the main thread. */
    suspend fun lookAgain() = refreshInstalled()

    /** Megabytes the phone lacks to hold [file], counting an unfinished download; null when it fits or is already there. */
    fun shortfallMegabytes(file: String): Int?

    fun choose(file: String, byHand: Boolean = false)

    /**
     * The spoken language changed from [previous]'s. On the model recommended
     * for it, one that can't write the new language gives way to one that
     * can, which is downloaded first: until it is on the phone and checked,
     * the model in use keeps running with its note.
     */
    fun followLanguage(previous: AppSettings) {}

    /** Like `choose`, for a model that suits the phone better: the model in use now is deleted once the new one is chosen and on the phone. */
    fun replaceWith(file: String)

    /** The size of the model in use on the phone, or null when its file is not there. */
    fun inUseBytes(): Long?

    /** The connection or the cellular switch changed: a model waiting for Wi-Fi or a connection starts now if it can. */
    fun resumeWaiting()

    /** Stops the download or the wait in progress; an unfinished file stays for the next try to carry on from. */
    fun cancelDownload() {}

    /**
     * Starts again the named model's download that gave up, on the same terms as choosing it: the Wi-Fi and mobile data setting still decides.
     * Ignored once the person has chosen something else since, so a late tap never fetches a model they did not ask for.
     */
    fun retryDownload(file: String) {}

    suspend fun delete(file: String): PhoneModelDeletion.Result

    fun runCheck(thenChooseBest: Boolean)

    /**
     * "Keep the recommended model" while the phone test runs: the model the
     * test recommends is chosen when it lands, even over one picked before,
     * and true is returned. False when no test runs.
     */
    fun followTheTest(): Boolean
}

class PhoneModelChooser(
    private val settings: SettingsHolder,
    private val modelFolder: File,
    private val fetcher: () -> ReleaseFileFetching,
    private val network: () -> NetworkConditions?,
    private val freeSpace: () -> Long?,
    private val makeRoom: (Long) -> Unit = {},
    private val scope: CoroutineScope,
    private val measure: suspend ((Float) -> Unit) -> PhoneSpeed?,
    private val applied: () -> Unit,
    override val captionsBusy: StateFlow<Boolean> = MutableStateFlow(false),
    private val totalMemory: () -> Long? = { null },
    private val io: CoroutineDispatcher = Dispatchers.IO,
    private val remove: (File) -> Boolean = { it.delete() },
    private val device: String = "",
    private val downloadStarted: () -> Unit = {},
) : PhoneModels {
    private val lock = Any()

    private val switchState = MutableStateFlow<PhoneModelSwitch>(PhoneModelSwitch.Idle)
    override val switching: StateFlow<PhoneModelSwitch> = switchState

    private val checkState = MutableStateFlow<PhoneCheckState>(PhoneCheckState.Idle)
    override val check: StateFlow<PhoneCheckState> = checkState

    private val installedState = MutableStateFlow(onDisk())
    override val installed: StateFlow<Set<String>> = installedState

    private val partialState = MutableStateFlow(leftovers())
    override val partial: StateFlow<Map<String, Long>> = partialState

    override val totalMemoryBytes: Long? get() = totalMemory()

    private var picks = 0

    private var following = false

    private var queuedForLanguage: String? = null

    private var pickedByHand = false

    private var stopDownload: AtomicBoolean? = null

    private var replaced: String? = null
    private var replacedOnceSaved: Pair<String, String>? = null

    // A download that broke off for a reason a later try can mend (the
    // connection dropped, not a file that arrived damaged) is tried again by
    // itself, so the person who left Settings does not have to come back and
    // press it. The count belongs to the file she chose: choosing starts it
    // over, a retry timer or a connection change carries it on.
    private var retryJob: Job? = null
    private var failures = 0
    private var brokeOff: String? = null

    private fun onDisk(): Set<String> = PhoneModelCatalog.all.filter { File(modelFolder, it.file).isFile }.map { it.file }.toSet()

    private fun leftovers(): Map<String, Long> = PhoneModelShelf.partials(PhoneModelStorage(modelFolder, "").list())

    // A look read off the main thread is published only while nothing newer
    // was asked for: a model deleted meanwhile would come back on the list.
    private val looks = Latest()

    override fun refreshInstalled() {
        looks.supersede()
        PhoneModelPartialCleanup.removeStale(modelFolder, System.currentTimeMillis())
        installedState.value = onDisk()
        partialState.value = leftovers()
    }

    // Published from the screens' own thread, so nothing watching is carried onto the one that read.
    override suspend fun lookAgain() = withContext(scope.coroutineContext.minusKey(Job)) {
        val newest = looks.ask()
        val (there, left) = withContext(io) {
            PhoneModelPartialCleanup.removeStale(modelFolder, System.currentTimeMillis())
            onDisk() to leftovers()
        }
        if (!newest()) return@withContext
        installedState.value = there
        partialState.value = left
    }

    override fun shortfallMegabytes(file: String): Int? {
        val model = PhoneModelCatalog.byFile(file) ?: return null
        return PhoneModelDownloader(File(modelFolder, file), model.source, fetcher()).shortfallMegabytes(freeSpace())
    }

    override fun choose(file: String, byHand: Boolean) {
        if (byHand) rememberChoiceAgainstWarning(file) else forgetHandPick()
        queuedForLanguage = null
        pickedByHand = byHand
        picks += 1
        following = false
        failures = 0
        synchronized(lock) {
            replaced = null
            replacedOnceSaved = null
        }
        start(file)
    }

    override fun followLanguage(previous: AppSettings) {
        synchronized(lock) {
            val current = settings.current.value
            val speed = current.gflopsOn(device)
            val queued = queuedForLanguage
            val running = switchState.value.runningFile
            val another = running != null && running != queued
            val stale = another && !pickedByHand && PhoneModelCatalog.byFile(running.orEmpty())?.let { PhoneModelLanguage.writes(it.variant, current.spokenLanguage) } == false
            val pending = switchState.value.pendingFile
            if (queued == null && !stale && pending != null &&
                PhoneModelCatalog.offered(current.spokenLanguage).none { it.file == pending }
            ) stopQueued()
            if (another && !stale) return
            if (queued != null || stale) stopQueued()
            else if (previous.phoneModel != PhoneModelEstimate.recommend(previous.spokenLanguage, speed, totalMemory())) return
            if (!stale && (current.phoneModel.file == current.handPickedModelFile || PhoneModelLanguage.writes(current.phoneModel.variant, current.spokenLanguage))) return
            val fitted = PhoneModelEstimate.recommend(current.spokenLanguage, speed, totalMemory())
            if (fitted == current.phoneModel) return
            choose(fitted.file)
            queuedForLanguage = fitted.file.takeIf { it != settings.current.value.phoneModel.file }
        }
    }

    private fun stopQueued() {
        queuedForLanguage = null
        stopDownload?.set(true)
        stopDownload = null
        retryJob?.cancel()
        retryJob = null
        brokeOff = null
        switchState.value = PhoneModelSwitch.Idle
    }

    override fun replaceWith(file: String) {
        queuedForLanguage = null
        pickedByHand = true
        picks += 1
        following = false
        failures = 0
        synchronized(lock) {
            replaced = settings.current.value.phoneModel.file.takeIf { it != file }
            replacedOnceSaved = null
        }
        start(file)
    }

    override fun inUseBytes(): Long? = File(modelFolder, settings.current.value.phoneModel.file).takeIf { it.isFile }?.length()

    private fun forgetHandPick() {
        if (settings.current.value.handPickedModelFile != null) settings.change { it.handPickedModelFile = null }
    }

    private fun rememberChoiceAgainstWarning(file: String) {
        val current = settings.current.value
        val model = PhoneModelCatalog.offered(current.spokenLanguage).firstOrNull { it.file == file } ?: return
        val speed = current.gflopsOn(device) ?: return
        if (PhoneModelEstimate.fit(model, speed, totalMemory()) != PhoneModelFit.KeepsUp) settings.change { it.dismissModelFit(model.variant, device) }
    }

    private fun start(file: String) {
        synchronized(lock) {
            val current = settings.current.value
            val model = PhoneModelCatalog.offered(current.spokenLanguage).firstOrNull { it.file == file }
            if (model == null) {
                if (switchState.value.pendingFile == file) stopQueued()
                return
            }
            refreshInstalled()
            stopDownload?.set(true)
            retryJob?.cancel()
            retryJob = null
            brokeOff = null
            switchState.value = PhoneModelSwitch.Idle
            // Fetched, a model the phone cannot run took the download and
            // was then refused as captions started; it stays unchosen, and
            // the model in use stays.
            if (!model.runsIn(totalMemory())) {
                switchState.value = PhoneModelSwitch.TooLittleMemory(model.file)
                return
            }
            when (PhoneModelChoice.plan(model, current.phoneModel, installedState.value)) {
                PhoneModelChoice.Plan.UseNow -> {
                    use(model)
                    removeReplaced(model)
                }
                PhoneModelChoice.Plan.DownloadFirst -> download(model)
            }
        }
    }

    override fun resumeWaiting() {
        synchronized(lock) {
            val file = switchState.value.waitingFile ?: switchState.value.retryableFile(brokeOff) ?: return
            if (ModelDownloadGate.decide(network(), settings.current.value.allowCellularModelDownload) == ModelDownloadGate.Decision.Proceed) start(file)
        }
    }

    override fun cancelDownload() {
        synchronized(lock) {
            if (switchState.value.runningFile != null) stopQueued()
        }
    }

    override fun retryDownload(file: String) {
        synchronized(lock) {
            val state = switchState.value
            val failedHere = state is PhoneModelSwitch.Failed && state.file == file
            val freshProcess = picks == 0 && state is PhoneModelSwitch.Idle && file !in installedState.value
            if (!failedHere && !freshProcess) return
            failures = 0
            start(file)
        }
    }

    override suspend fun delete(file: String): PhoneModelDeletion.Result {
        return withContext(NonCancellable) {
            val result = withContext(io) {
                synchronized(lock) {
                    if ((switchState.value as? PhoneModelSwitch.Downloading)?.file == file) {
                        PhoneModelDeletion.Result.Refused
                    } else {
                        PhoneModelDeletion(modelFolder, settings.current.value.phoneModel.file, remove).delete(file).also { freed ->
                            val state = switchState.value
                            if (freed is PhoneModelDeletion.Result.Freed && (state is PhoneModelSwitch.NotEnoughRoom || state.waitingFile == file || state.retryingFile == file)) switchState.value = PhoneModelSwitch.Idle
                            if (freed is PhoneModelDeletion.Result.Freed && state.retryingFile == file) retryJob?.cancel()
                            if (freed is PhoneModelDeletion.Result.Freed && brokeOff == file) brokeOff = null
                        }
                    }
                }
            }
            refreshInstalled()
            result
        }
    }

    private fun use(model: PhoneModel) {
        val before = settings.current.value.phoneModel
        if (queuedForLanguage == model.file) queuedForLanguage = null
        synchronized(lock) {
            settings.change {
                it.phoneModelFile = PhoneModelChoice.storedFile(it.spokenLanguage, model)
                it.whisperModelVariant = model.variant
                it.handPickedModelFile = model.file.takeIf { pickedByHand }
            }
        }
        if (before.file != model.file) applied()
    }

    private fun removeReplaced(model: PhoneModel) {
        val old = replaced ?: return
        replaced = null
        if (settings.current.value.phoneModel.file != model.file) return
        // The new choice lands on the disk first: ended in between, the app
        // would otherwise come back to the old model with its file gone.
        if (settings.waitForWrites()) {
            PhoneModelDeletion(modelFolder, model.file, remove).delete(old)
            refreshInstalled()
            return
        }
        // Not written: the file still names the old model. It goes once a
        // later write lands, unless another choice came first.
        replacedOnceSaved = old to model.file
        scope.launch {
            settings.saveFailed.first { !it }
            synchronized(lock) {
                val (waiting, file) = replacedOnceSaved ?: return@launch
                replacedOnceSaved = null
                if (settings.current.value.phoneModel.file != file) return@launch
                PhoneModelDeletion(modelFolder, file, remove).delete(waiting)
                refreshInstalled()
            }
        }
    }

    private fun removeStrayParts(model: PhoneModel) {
        val keep = setOf(model.file, settings.current.value.phoneModel.file)
        for (entry in PhoneModelStorage(modelFolder, "").list()) {
            val name = entry.name.removeSuffix(".part")
            if (name != entry.name && name !in keep) PhoneModelDownloader.ifNotDownloading(File(modelFolder, name)) { remove(File(modelFolder, entry.name)) }
        }
        refreshInstalled()
    }

    private fun download(model: PhoneModel) {
        val downloader = PhoneModelDownloader(File(modelFolder, model.file), model.source, fetcher())
        val room = downloader.shortfallMegabytes(freeSpace())
        if (room != null) {
            switchState.value = PhoneModelSwitch.NotEnoughRoom(model.file, room)
            return
        }
        val allowCellular = settings.current.value.allowCellularModelDownload
        when (ModelDownloadGate.decide(network(), allowCellular)) {
            ModelDownloadGate.Decision.Offline -> return run { switchState.value = PhoneModelSwitch.Offline(model.file) }
            ModelDownloadGate.Decision.WaitForWiFi -> return run { switchState.value = PhoneModelSwitch.WaitingForWiFi(model.file) }
            ModelDownloadGate.Decision.Proceed -> Unit
        }
        val stopped = AtomicBoolean(false)
        stopDownload = stopped
        switchState.value = PhoneModelSwitch.Downloading(model.file, 0.0)
        downloadStarted()
        scope.launch {
            var lostWiFi = false
            val outcome = withContext(io) {
                runCatching {
                    downloader.pendingMegabytes()?.let { makeRoom(StorageSpaceGate.requiredMegabytes(it) * StorageSpaceGate.BYTES_PER_MEGABYTE) }
                    downloader.download(checking = {
                        synchronized(lock) {
                            if (stopped.get()) throw IOException("stopped: another model was chosen")
                            switchState.value = PhoneModelSwitch.Downloading(model.file, 1.0, checking = true)
                        }
                    }) { fraction ->
                        if (stopped.get()) throw IOException("stopped: another model was chosen")
                        if (ModelDownloadGate.decide(network(), settings.current.value.allowCellularModelDownload) == ModelDownloadGate.Decision.WaitForWiFi) {
                            lostWiFi = true
                            throw IOException("Wi-Fi went, and downloads on cellular data are off")
                        }
                        val shown = (fraction * 100).toInt() / 100.0
                        synchronized(lock) {
                            if (!stopped.get() && (switchState.value as? PhoneModelSwitch.Downloading)?.fraction != shown) {
                                switchState.value = PhoneModelSwitch.Downloading(model.file, shown)
                            }
                        }
                    }
                }
            }
            if (stopped.get()) {
                installedState.value = onDisk()
                partialState.value = leftovers()
                return@launch
            }
            refreshInstalled()
            synchronized(lock) {
                if (stopped.get()) return@launch
                stopDownload = null
                val current = settings.current.value
                // A download can finish after the spoken language changes. Keep the file
                // for later without switching to it or retrying it in the new language.
                if (model !in PhoneModelCatalog.offered(current.spokenLanguage)) {
                    stopQueued()
                } else if (outcome.isSuccess) {
                    switchState.value = PhoneModelSwitch.Idle
                    use(model)
                    removeReplaced(model)
                    removeStrayParts(model)
                } else if (lostWiFi) {
                    switchState.value = PhoneModelSwitch.WaitingForWiFi(model.file)
                    resumeWaiting()
                } else if (ModelDownloadGate.decide(network(), current.allowCellularModelDownload) == ModelDownloadGate.Decision.Offline) {
                    switchState.value = PhoneModelSwitch.Offline(model.file)
                } else {
                    failed(model.file, outcome.exceptionOrNull(), stopped)
                }
            }
        }
    }

    private fun failed(file: String, error: Throwable?, stopped: AtomicBoolean) {
        synchronized(lock) {
            if (stopped.get()) return
            // A disk that filled up mid-download is the same answer as before
            // it started: no room, with how much more is needed. Trying again
            // by itself would only fill it again.
            if (error != null && StorageSpaceGate.isOutOfSpace(error)) {
                val model = PhoneModelCatalog.byFile(file)
                val left = model?.let { PhoneModelDownloader(File(modelFolder, file), it.source, fetcher()).pendingMegabytes() } ?: 0
                val missing = StorageSpaceGate.shortfallMegabytes(left, freeSpace()) ?: StorageSpaceGate.requiredMegabytes(left)
                switchState.value = PhoneModelSwitch.NotEnoughRoom(file, missing)
                return
            }
            if (error is PhoneModelDownloader.ChecksumMismatch) {
                switchState.value = PhoneModelSwitch.Failed(file)
                return
            }
            brokeOff = file
            failures += 1
            val seconds = ModelDownloadRetry.delaySeconds(failures)
            if (seconds == null) {
                switchState.value = PhoneModelSwitch.Failed(file)
                return
            }
            val waiting = PhoneModelSwitch.Retrying(file, seconds)
            switchState.value = waiting
            retryJob = scope.launch {
                delay(seconds * 1_000)
                synchronized(lock) {
                    if (switchState.value == waiting) {
                        retryJob = null
                        start(file)
                    }
                }
            }
        }
    }

    override fun runCheck(thenChooseBest: Boolean) {
        if (checkState.value is PhoneCheckState.Running || captionsBusy.value) return
        checkState.value = PhoneCheckState.Running(0f)
        following = false
        val before = settings.current.value
        val picksBefore = picks
        val job = scope.launch {
            val speed = measure { checkState.value = PhoneCheckState.Running(it) }
            if (speed == null) {
                checkState.value = PhoneCheckState.Failed
                // Kept during a test that could not measure: the model this
                // phone's own speed, if any, and memory recommend. A speed
                // brought over from another phone would say nothing of this one.
                if (following) settings.current.value.let { choose(PhoneModelEstimate.recommend(it.spokenLanguage, it.gflopsOn(device), totalMemory()).file) }
                return@launch
            }
            if (captionsBusy.value) {
                checkState.value = PhoneCheckState.Idle
                return@launch
            }
            settings.change { it.phoneSpeed = speed.copy(device = device) }
            checkState.value = PhoneCheckState.Idle
            val now = settings.current.value
            val untouched = picks == picksBefore && now.phoneModelFile == before.phoneModelFile && now.spokenLanguage == before.spokenLanguage
            if ((thenChooseBest && untouched) || following) choose(PhoneModelEstimate.recommend(now.spokenLanguage, speed.gflops, totalMemory()).file)
        }
        val watcher = scope.launch { captionsBusy.first { it }; job.cancel() }
        job.invokeOnCompletion {
            watcher.cancel()
            if (it != null && checkState.value is PhoneCheckState.Running) checkState.value = PhoneCheckState.Idle
        }
    }

    // Before the test lands there is no speed figure, and "Keep" chose by
    // memory alone and counted as the person's own pick, so the test's
    // answer was dropped: a slow 2 GB phone kept a 574 MB model.
    override fun followTheTest(): Boolean {
        if (checkState.value !is PhoneCheckState.Running) return false
        following = true
        pickedByHand = false
        forgetHandPick()
        return true
    }
}

private val PhoneModelSwitch.runningFile: String?
    get() = when (this) {
        is PhoneModelSwitch.Downloading -> file
        is PhoneModelSwitch.WaitingForWiFi -> file
        is PhoneModelSwitch.Offline -> file
        is PhoneModelSwitch.Retrying -> file
        else -> null
    }

private val PhoneModelSwitch.pendingFile: String?
    get() = waitingFile ?: retryingFile ?: (this as? PhoneModelSwitch.Failed)?.file

private val PhoneModelSwitch.retryingFile: String?
    get() = (this as? PhoneModelSwitch.Retrying)?.file

private fun PhoneModelSwitch.retryableFile(brokeOff: String?): String? = when (this) {
    is PhoneModelSwitch.Retrying -> file
    is PhoneModelSwitch.Failed -> file.takeIf { it == brokeOff }
    else -> null
}

private val PhoneModelSwitch.waitingFile: String?
    get() = when (this) {
        is PhoneModelSwitch.WaitingForWiFi -> file
        is PhoneModelSwitch.Offline -> file
        else -> null
    }
