package com.arbelonson.ozen.whisper

import com.arbelonson.ozen.core.CellularDownloadStopped
import com.arbelonson.ozen.core.ConnectionCutOff
import com.arbelonson.ozen.core.EnginePreparationProgress
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.ModelDownloadGate
import com.arbelonson.ozen.core.NetworkConditions
import com.arbelonson.ozen.core.PhoneModelDownloader
import com.arbelonson.ozen.core.StorageSpaceGate
import com.arbelonson.ozen.core.WhisperFallbackPasses
import com.arbelonson.ozen.core.WhisperLoadedModel
import com.arbelonson.ozen.core.WhisperModelLoader
import java.io.File
import java.io.IOException
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.concurrent.thread
import kotlin.coroutines.cancellation.CancellationException
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class ModelFileLoader(
    private val file: File,
    private val libraryDir: String,
    private val threads: Int = PhoneSpeedMeter.engineThreads(),
    private val download: PhoneModelDownloader? = null,
    private val network: () -> NetworkConditions? = { null },
    private val freeBytes: () -> Long? = { null },
    private val makeRoom: (Long) -> Unit = {},
    /** The model list's name for the model, which the status line shows while it downloads and is set up. */
    private val variant: String? = null,
    private val marker: ModelLoadMarker? = null,
    private val keepAwake: (Duration?) -> Unit = {},
    /** The least total memory the model runs in ([com.arbelonson.ozen.core.PhoneModel.leastRamBytes]), checked against [totalMemory] before it downloads or loads. */
    private val leastMemoryBytes: Long? = null,
    /** The phone's total memory, or null when unknown. */
    private val totalMemory: () -> Long? = { null },
    private val backupAllowed: (String) -> Boolean = { true },
    private val open: (path: String, libraryDir: String) -> WhisperModel? = { path, libraryDir -> WhisperModel.load(path, libraryDir) },
) : WhisperModelLoader {
    private val installed get() = download?.installed ?: file.isFile

    override suspend fun pendingDownloadMegabytes(): Int? =
        if (installed) null else download?.let { withContext(Dispatchers.IO) { it.pendingMegabytes() } }

    override suspend fun hasModelOnPhone(): Boolean = backupAllowed(file.name) && installed

    @Volatile private var downloading: AtomicBoolean? = null

    // Told by the engine at every change of the setting, so a download that is
    // running reads the answer as it is now, not as it was when it began.
    @Volatile private var cellularNow: Boolean? = null

    override fun setCellularDownloadAllowed(allowed: Boolean) {
        cellularNow = allowed
    }

    override suspend fun cancelDownload() {
        downloading?.set(true)
    }

    override suspend fun load(
        languageCode: String,
        cellularDownloadAllowed: Boolean,
        progress: (EnginePreparationProgress) -> Unit,
    ): WhisperLoadedModel {
        refuseWithoutMemory()
        val existed = installed
        if (!existed) {
            fetch(download ?: throw EngineUnavailability(EngineUnavailability.Kind.ModelNotOnDevice, "${file.name} is not on this phone"), { cellularNow ?: cellularDownloadAllowed }, progress)
        }
        progress(EnginePreparationProgress(EnginePreparationProgress.Stage.LoadingModel, detail = variant ?: file.name))
        var opened: AutoCloseable? = null
        try {
            withContext(Dispatchers.IO) {
                marker?.begin(file.name)
                opened = if (download?.source?.companions?.isNotEmpty() == true) {
                    require(languageCode == "he")
                    if (existed) removeIfDamaged(true)
                    LiveHebrewRecognizer(file, threads)
                } else open(file.path, libraryDir)
            }
        } catch (stopped: CancellationException) {
            opened?.close()
            marker?.clear()
            throw stopped
        } catch (failed: Exception) {
            marker?.clear()
            removeIfDamaged(existed)
            throw failed
        }
        val model = opened ?: run {
            marker?.clear()
            removeIfDamaged(existed)
            throw EngineUnavailability(EngineUnavailability.Kind.ModelLoadFailed, "${file.name} did not load")
        }
        return WhisperLoadedModel(
            passes = when (model) {
                is LiveHebrewRecognizer -> model.passes
                is WhisperModel -> WhisperFallbackPasses(WhisperCppPasses(model, threads))
                else -> error("Unknown phone recognizer")
            },
            release = { thread(name = "ozen-model-release") { model.close() } },
            settled = { marker?.clear() },
        )
    }

    // whisper.cpp reads the whole file into memory and adds its buffers. A
    // phone with too little memory in all for that was sent the download,
    // then ended the app as it loaded. Free memory is not the measure: it
    // leaves out the background apps Android ends to make room, and a phone
    // that runs the model fine would be turned down at random.
    private fun refuseWithoutMemory() {
        val least = leastMemoryBytes ?: return
        val total = totalMemory() ?: return
        if (total >= least) return
        throw EngineUnavailability(
            EngineUnavailability.Kind.NotEnoughMemory,
            "${file.name} needs a phone with at least ${least / 1_000_000} MB of memory and this one has ${total / 1_000_000} MB; not downloaded or loaded",
        )
    }

    // Only a file that was on the phone before this try is checked: one just
    // downloaded was checked as it arrived. A file that matches the published
    // one is kept, and the failure stands as it was.
    private suspend fun removeIfDamaged(existed: Boolean) {
        if (!existed || download == null) return
        if (withContext(NonCancellable + Dispatchers.IO) { download.removeIfDamaged() }) {
            throw EngineUnavailability(EngineUnavailability.Kind.ModelDamaged, "${file.name} did not match the published file and was removed")
        }
    }

    private suspend fun fetch(download: PhoneModelDownloader, cellularAllowed: () -> Boolean, progress: (EnginePreparationProgress) -> Unit) {
        val stopped = AtomicBoolean(false)
        downloading = stopped
        // The listening service keeps the app up, but with the screen off the
        // processor slept between packets and hundreds of megabytes crawled.
        // It is kept up for the download and the check of the file, renewed
        // every minute against a ten-minute limit, and let go at the end.
        keepAwake(AWAKE_FOR)
        try {
            withContext(Dispatchers.IO) {
                val job = coroutineContext.job
                val renewing = launch {
                    while (true) {
                        delay(RENEW_EVERY)
                        keepAwake(AWAKE_FOR)
                    }
                }
                try {
                    // Room is asked for only when the download can start: asking
                    // clears other apps' caches.
                    if (ModelDownloadGate.decide(network(), cellularAllowed()) == ModelDownloadGate.Decision.Proceed) {
                        download.pendingMegabytes()?.let { makeRoom(StorageSpaceGate.requiredMegabytes(it) * StorageSpaceGate.BYTES_PER_MEGABYTE) }
                    }
                    var shown = -1.0
                    download.download(checking = {
                        job.ensureActive()
                        if (stopped.get()) throw IOException("stopped: another model was chosen")
                        progress(EnginePreparationProgress(EnginePreparationProgress.Stage.CheckingModel, detail = variant ?: file.name))
                    }) { fraction ->
                        job.ensureActive()
                        if (stopped.get()) throw IOException("stopped: another model was chosen")
                        if (ModelDownloadGate.decide(network(), cellularAllowed()) == ModelDownloadGate.Decision.WaitForWiFi) {
                            throw CellularDownloadStopped()
                        }
                        if (fraction - shown >= 0.001 || (fraction == 1.0 && shown < 1.0)) {
                            shown = fraction
                            progress(EnginePreparationProgress(EnginePreparationProgress.Stage.DownloadingModel, fraction = fraction, detail = variant ?: file.name))
                        }
                    }
                } finally {
                    renewing.cancel()
                }
            }
        } catch (stopped: CancellationException) {
            throw stopped
        } catch (error: Exception) {
            if (!StorageSpaceGate.isOutOfSpace(error)) {
                throw EngineUnavailability(EngineUnavailability.Kind.ModelDownloadFailed, "${file.name}: $error", connectionLost = ConnectionCutOff.isCutOff(error))
            }
            val left = download.pendingMegabytes()
            val missing = left?.let { StorageSpaceGate.shortfallMegabytes(it, freeBytes()) }
            throw EngineUnavailability(EngineUnavailability.Kind.NotEnoughStorage, "${file.name}: disk full: $error", left, missing)
        } finally {
            downloading = null
            keepAwake(null)
        }
    }

    companion object {
        val AWAKE_FOR = 10.minutes
        val RENEW_EVERY = 1.minutes
    }
}
