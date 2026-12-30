package com.arbelonson.ozen.whisper

import com.arbelonson.ozen.LoadCrashLaunch
import com.arbelonson.ozen.core.EnginePreparationProgress
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.NetworkConditions
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelDownloader
import com.arbelonson.ozen.core.PhoneModelSource
import com.arbelonson.ozen.core.ReleaseFileFetching
import com.arbelonson.ozen.core.StorageSpaceGate
import com.arbelonson.ozen.core.WhisperModelCatalog
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.URI
import java.nio.file.Files
import java.security.MessageDigest
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicReference
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Duration
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout

private class ChunkedModel(private val data: ByteArray, private val pause: Long = 0) : ReleaseFileFetching {
    @Volatile var served = 0

    override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
        FileOutputStream(appendingTo, from > 0).use { out ->
            var index = from.toInt()
            while (index < data.size) {
                val end = minOf(index + 1_000, data.size)
                out.write(data, index, end - index)
                out.flush()
                served = end
                received((end - index).toLong())
                index = end
                Thread.sleep(pause)
            }
        }
    }

    override fun sha256(file: File): String = digest(file.readBytes())
}

private class Unreachable : ReleaseFileFetching {
    override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) = throw IOException("no route to host")

    override fun sha256(file: File): String = ""
}

private class FillsThePhone(private val data: ByteArray, private val room: Int) : ReleaseFileFetching {
    override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
        FileOutputStream(appendingTo, from > 0).use { it.write(data, from.toInt(), room - from.toInt()) }
        received(room - from)
        throw IOException("write failed: ENOSPC (No space left on device)")
    }

    override fun sha256(file: File): String = digest(file.readBytes())
}

private class Failing(private val error: IOException, private val data: ByteArray = ByteArray(0)) : ReleaseFileFetching {
    override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
        FileOutputStream(appendingTo, from > 0).use { it.write(data) }
        received(data.size.toLong())
        if (data.isEmpty()) throw error
    }

    override fun sha256(file: File): String = digest(file.readBytes())
}

private fun digest(data: ByteArray) = MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }

class ModelFileLoaderTest {
    private val folder = Files.createTempDirectory("ozen-loader").toFile()
    private val file = File(folder, "ggml-model.bin")
    private val data = ByteArray(50_000) { (it * 31 % 251).toByte() }
    private val source = PhoneModelSource(URI("https://example.invalid/ggml-model.bin"), data.size.toLong(), digest(data))
    private val opened = mutableListOf<String>()

    private fun loader(fetcher: ReleaseFileFetching?) = ModelFileLoader(
        file,
        "/lib",
        download = fetcher?.let { PhoneModelDownloader(file, source, it) },
    ) { path, _ ->
        opened.add(path)
        null
    }

    @AfterTest
    fun clean() {
        folder.deleteRecursively()
    }

    @Test
    fun `a model not on the phone with nowhere to download it from is a missing model, as before`() = runBlocking {
        val loader = loader(null)
        assertNull(loader.pendingDownloadMegabytes())
        val failure = assertFailsWith<EngineUnavailability> { loader.load("he", cellularDownloadAllowed = false) {} }
        assertEquals(EngineUnavailability.Kind.ModelNotOnDevice, failure.kind)
    }

    @Test
    fun `offline fallback skips only the crashed model until retry`() = runBlocking {
        val crashed = requireNotNull(PhoneModelCatalog.byFile("ggml-base-q5_1.bin"))
        val guard = LoadCrashLaunch(crashed)
        fun installed(name: String): ModelFileLoader {
            val model = File(folder, name).apply { writeBytes(data) }
            return ModelFileLoader(model, "/lib", network = { NetworkConditions.offline }, backupAllowed = guard::backupAllowed)
        }
        val marked = installed(crashed.file)
        assertFalse(marked.hasModelOnPhone())
        assertTrue(installed("ggml-small-q5_1.bin").hasModelOnPhone())
        guard.dismiss()
        assertTrue(marked.hasModelOnPhone())
    }

    @Test
    fun `only a model whose file is there is on the phone, with or without a place to fetch it from`() = runBlocking {
        assertFalse(loader(null).hasModelOnPhone())
        assertFalse(loader(ChunkedModel(data)).hasModelOnPhone())
        file.writeBytes(data)
        assertTrue(loader(null).hasModelOnPhone())
    }

    @Test
    fun `a missing model with a source is counted, downloaded with its progress shown, then opened under its own name`() = runBlocking {
        val loader = loader(ChunkedModel(data))
        assertEquals(1, loader.pendingDownloadMegabytes())
        val steps = mutableListOf<EnginePreparationProgress>()
        val failure = assertFailsWith<EngineUnavailability> { loader.load("en", cellularDownloadAllowed = true) { steps.add(it) } }
        assertEquals(EngineUnavailability.Kind.ModelLoadFailed, failure.kind)
        assertContentEquals(data, file.readBytes())
        assertEquals(listOf(file.path), opened)
        val downloading = steps.filter { it.stage == EnginePreparationProgress.Stage.DownloadingModel }
        assertTrue(downloading.size > 1)
        assertEquals(1.0, downloading.last().fraction)
        assertEquals(EnginePreparationProgress.Stage.LoadingModel, steps.last().stage)
        assertNull(loader.pendingDownloadMegabytes())
    }

    @Test
    fun `after the last byte the loader says it is checking the file, then loads it`() = runBlocking {
        val loader = loader(ChunkedModel(data))
        val steps = mutableListOf<EnginePreparationProgress>()
        assertFailsWith<EngineUnavailability> { loader.load("en", cellularDownloadAllowed = true) { steps.add(it) } }
        val stages = steps.map { it.stage }.fold(listOf<EnginePreparationProgress.Stage>()) { kept, stage -> if (kept.lastOrNull() == stage) kept else kept + stage }
        assertEquals(
            listOf(EnginePreparationProgress.Stage.DownloadingModel, EnginePreparationProgress.Stage.CheckingModel, EnginePreparationProgress.Stage.LoadingModel),
            stages,
        )
        assertEquals(file.name, steps.first { it.stage == EnginePreparationProgress.Stage.CheckingModel }.detail)
    }

    @Test
    fun `the processor is kept up while the model downloads and is checked, and let go after, so a download with the screen off does not crawl`() = runBlocking {
        val asked = CopyOnWriteArrayList<Duration?>()
        var keptWhileDownloading = false
        var keptWhileChecking = false
        val served = ChunkedModel(data)
        val watched = object : ReleaseFileFetching {
            override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
                keptWhileDownloading = asked.lastOrNull() != null
                served.fetch(url, from, appendingTo, received)
            }

            override fun sha256(file: File): String {
                keptWhileChecking = asked.lastOrNull() != null
                return served.sha256(file)
            }
        }
        val loader = ModelFileLoader(file, "/lib", download = PhoneModelDownloader(file, source, watched), keepAwake = { asked += it }) { _, _ -> null }
        assertFailsWith<EngineUnavailability> { loader.load("en", cellularDownloadAllowed = true) {} }
        assertTrue(keptWhileDownloading, "$asked")
        assertTrue(keptWhileChecking, "$asked")
        assertTrue(asked.first()!! >= 5.minutes, "$asked")
        assertNull(asked.last(), "kept up after the download: $asked")
    }

    private suspend fun downloadFailure(fetcher: ReleaseFileFetching): EngineUnavailability =
        assertFailsWith<EngineUnavailability> { loader(fetcher).load("en", cellularDownloadAllowed = true) {} }

    @Test
    fun `a download the connection cut off says so, so a starter cut off by it is tried again when the connection returns`() = runBlocking {
        val failure = downloadFailure(Failing(java.net.SocketException("Software caused connection abort")))
        assertEquals(EngineUnavailability.Kind.ModelDownloadFailed, failure.kind)
        assertTrue(failure.connectionLost, failure.detail)
        assertTrue(downloadFailure(Failing(java.net.SocketTimeoutException("Read timed out"))).connectionLost)
    }

    @Test
    fun `a download stopped because Wi-Fi went with mobile-data downloads off says the connection is lost, so the starter waits for Wi-Fi`() = runBlocking {
        val network = AtomicReference(NetworkConditions.wifi)
        val wifiGoes = object : ReleaseFileFetching {
            override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
                FileOutputStream(appendingTo, from > 0).use { it.write(data, 0, 1_000) }
                network.set(NetworkConditions.cellular)
                received(1_000)
            }

            override fun sha256(file: File): String = digest(file.readBytes())
        }
        val loader = ModelFileLoader(file, "/lib", download = PhoneModelDownloader(file, source, wifiGoes), network = { network.get() }) { _, _ -> null }
        val failure = assertFailsWith<EngineUnavailability> { loader.load("en", cellularDownloadAllowed = false) {} }
        assertEquals(EngineUnavailability.Kind.ModelDownloadFailed, failure.kind)
        assertTrue(failure.connectionLost, failure.detail)
    }

    @Test
    fun `a download that arrived damaged or that the server refused is a failed download, not a lost connection`() = runBlocking {
        val damaged = downloadFailure(Failing(IOException("unused"), data.copyOf().also { it[7] = (it[7] + 1).toByte() }))
        assertEquals(EngineUnavailability.Kind.ModelDownloadFailed, damaged.kind)
        assertFalse(damaged.connectionLost, damaged.detail)
        assertFalse(downloadFailure(Failing(IOException("HTTP 503 from example.invalid"))).connectionLost)
    }

    @Test
    fun `a download that fails lets the processor sleep again`() = runBlocking {
        val asked = CopyOnWriteArrayList<Duration?>()
        val loader = ModelFileLoader(file, "/lib", download = PhoneModelDownloader(file, source, Unreachable()), keepAwake = { asked += it }) { _, _ -> null }
        assertFailsWith<EngineUnavailability> { loader.load("en", cellularDownloadAllowed = true) {} }
        assertTrue(asked.isNotEmpty() && asked.first() != null, "never kept up: $asked")
        assertNull(asked.last(), "kept up after the failure: $asked")
    }

    @Test
    fun `the download and the set-up name the model as the model list does, not by its file`() = runBlocking {
        val loader = ModelFileLoader(file, "/lib", download = PhoneModelDownloader(file, source, ChunkedModel(data)), variant = WhisperModelCatalog.RECOMMENDED_VARIANT) { _, _ -> null }
        val steps = mutableListOf<EnginePreparationProgress>()
        assertFailsWith<EngineUnavailability> { loader.load("he", cellularDownloadAllowed = true) { steps.add(it) } }
        assertEquals(setOf(EnginePreparationProgress.Stage.DownloadingModel, EnginePreparationProgress.Stage.CheckingModel, EnginePreparationProgress.Stage.LoadingModel), steps.map { it.stage }.toSet())
        assertEquals(setOf("Ozen Turbo Hebrew"), steps.map { WhisperModelCatalog.option(it.detail ?: "")?.displayName }.toSet())
    }

    private fun failureOfLoadingWhat(on: ByteArray?): EngineUnavailability = runBlocking {
        if (on != null) file.writeBytes(on)
        assertFailsWith<EngineUnavailability> { loader(ChunkedModel(data)).load("en", cellularDownloadAllowed = true) {} }
    }

    @Test
    fun `a model file cut short after it was downloaded is removed when it fails to load, and the person is told it was damaged`() {
        val failure = failureOfLoadingWhat(data.copyOf(data.size / 2))
        assertEquals("modelDamaged", failure.kind.rawValue)
        assertFalse(file.exists())
    }

    @Test
    fun `a model file with a changed byte is removed when it fails to load`() {
        val failure = failureOfLoadingWhat(data.copyOf().also { it[100] = (it[100] + 1).toByte() })
        assertEquals("modelDamaged", failure.kind.rawValue)
        assertFalse(file.exists())
    }

    @Test
    fun `a model file that is as published is kept when it fails to load, and the failure stays a failed load`() {
        val failure = failureOfLoadingWhat(data)
        assertEquals(EngineUnavailability.Kind.ModelLoadFailed, failure.kind)
        assertTrue(file.isFile)
    }

    @Test
    fun `a model file that fails to load with nowhere to check it against is kept`() = runBlocking {
        file.writeBytes(data.copyOf(10))
        val failure = assertFailsWith<EngineUnavailability> { loader(null).load("en", cellularDownloadAllowed = true) {} }
        assertEquals(EngineUnavailability.Kind.ModelLoadFailed, failure.kind)
        assertTrue(file.isFile)
    }

    private class Marks : MarkerStore {
        val written = CopyOnWriteArrayList<String>()

        override fun read(): String? = written.lastOrNull()

        override fun write(value: String) {
            written += value
        }

        override fun clear() {}
    }

    private fun memoryLoader(total: Long?, fetcher: ChunkedModel = ChunkedModel(data), marks: MarkerStore = Marks()) = ModelFileLoader(
        file,
        "/lib",
        download = PhoneModelDownloader(file, source, fetcher),
        marker = ModelLoadMarker(marks),
        leastMemoryBytes = 1_461_000_000,
        totalMemory = { total },
    ) { path, _ ->
        opened.add(path)
        null
    }

    @Test
    fun `a model on the phone that this phone has too little memory for in all is not loaded, so Android does not end the app over it`() = runBlocking {
        file.writeBytes(data)
        val marks = Marks()
        val failure = assertFailsWith<EngineUnavailability> { memoryLoader(1_400_000_000, marks = marks).load("he", cellularDownloadAllowed = true) {} }
        assertEquals(EngineUnavailability.Kind.NotEnoughMemory, failure.kind)
        assertTrue(opened.isEmpty())
        assertTrue(marks.written.isEmpty(), "marked as loading: ${marks.written}")
        assertContentEquals(data, file.readBytes())
    }

    @Test
    fun `a model this phone has too little memory for in all is not downloaded either`() = runBlocking {
        val fetcher = ChunkedModel(data)
        val failure = assertFailsWith<EngineUnavailability> { memoryLoader(1_400_000_000, fetcher).load("he", cellularDownloadAllowed = true) {} }
        assertEquals(EngineUnavailability.Kind.NotEnoughMemory, failure.kind)
        assertEquals(0, fetcher.served)
        assertFalse(file.exists())
        assertTrue(opened.isEmpty())
    }

    @Test
    fun `a phone with the least memory the model runs in, or of unknown memory, loads it as before`() = runBlocking {
        file.writeBytes(data)
        for (total in listOf(1_461_000_000L, null)) {
            opened.clear()
            val failure = assertFailsWith<EngineUnavailability> { memoryLoader(total).load("he", cellularDownloadAllowed = true) {} }
            assertEquals(EngineUnavailability.Kind.ModelLoadFailed, failure.kind, "$total")
            assertEquals(listOf(file.path), opened, "$total")
        }
    }

    @Test
    fun `a model that was just downloaded and fails to load is not checked again`() = runBlocking {
        val failure = assertFailsWith<EngineUnavailability> { loader(ChunkedModel(data)).load("en", cellularDownloadAllowed = true) {} }
        assertEquals(EngineUnavailability.Kind.ModelLoadFailed, failure.kind)
        assertTrue(file.isFile)
    }

    @Test
    fun `a download that fails is a failed download, which can be tried again, not a missing model`() = runBlocking {
        val failure = assertFailsWith<EngineUnavailability> { loader(Unreachable()).load("en", cellularDownloadAllowed = true) {} }
        assertEquals(EngineUnavailability.Kind.ModelDownloadFailed, failure.kind)
        assertFalse(file.exists())
        assertTrue(opened.isEmpty())
    }

    @Test
    fun `a phone that fills up mid-download says there is not enough room and how much more is needed, not that the download failed`() = runBlocking {
        val loader = ModelFileLoader(file, "/lib", download = PhoneModelDownloader(file, PhoneModelSource(source.url, 3_000_000, "0"), FillsThePhone(ByteArray(3_000_000), 1_000_000)), freeBytes = { 0 }) { path, _ ->
            opened.add(path)
            null
        }
        val failure = assertFailsWith<EngineUnavailability> { loader.load("en", cellularDownloadAllowed = true) {} }
        assertEquals(EngineUnavailability.Kind.NotEnoughStorage, failure.kind, failure.detail)
        assertEquals(2, failure.downloadMegabytes)
        assertEquals(StorageSpaceGate.requiredMegabytes(2), failure.missingMegabytes)
        assertEquals(1_000_000, File(file.path + ".part").length())
        assertTrue(opened.isEmpty())
    }

    @Test
    fun `room is asked for once, for the whole download with its margin, before the first byte is written`() = runBlocking {
        val asked = mutableListOf<Pair<Long, Long>>()
        val loader = ModelFileLoader(
            file, "/lib", download = PhoneModelDownloader(file, source, ChunkedModel(data)),
            makeRoom = { bytes -> asked += bytes to File(file.path + ".part").length() },
        ) { _, _ -> null }
        assertFailsWith<EngineUnavailability> { loader.load("en", cellularDownloadAllowed = true) {} }
        assertEquals(listOf((StorageSpaceGate.requiredMegabytes(1) * StorageSpaceGate.BYTES_PER_MEGABYTE) to 0L), asked)
    }

    @Test
    fun `no room is asked for when the model is already on the phone`() = runBlocking {
        file.writeBytes(data)
        var asked = 0
        val loader = ModelFileLoader(file, "/lib", download = PhoneModelDownloader(file, source, ChunkedModel(data)), makeRoom = { asked += 1 }) { _, _ -> null }
        assertFailsWith<EngineUnavailability> { loader.load("en", cellularDownloadAllowed = true) {} }
        assertEquals(0, asked)
    }

    @Test
    fun `no room is asked for while the phone is offline or waits for Wi-Fi, so no cache is cleared for a download that cannot start`() = runBlocking {
        for ((network, cellular) in listOf(NetworkConditions.offline to true, NetworkConditions.cellular to false)) {
            var asked = 0
            val loader = ModelFileLoader(file, "/lib", download = PhoneModelDownloader(file, source, ChunkedModel(data)), network = { network }, makeRoom = { asked += 1 }) { _, _ -> null }
            assertFailsWith<EngineUnavailability> { loader.load("en", cellularDownloadAllowed = cellular) {} }
            assertEquals(0, asked, "asked for room on $network")
        }
    }

    @Test
    fun `room is asked for off the caller's thread`() = runBlocking {
        val callers = mutableListOf<String>()
        val loader = ModelFileLoader(file, "/lib", download = PhoneModelDownloader(file, source, ChunkedModel(data)), makeRoom = { callers += Thread.currentThread().name }) { _, _ -> null }
        assertFailsWith<EngineUnavailability> { loader.load("en", cellularDownloadAllowed = true) {} }
        assertEquals(1, callers.size)
        assertTrue(callers.single().contains("DefaultDispatcher"), callers.single())
    }

    @Test
    fun `a download whose Wi-Fi drops stops rather than going on over the phone plan, and goes on from there on Wi-Fi`() = runBlocking {
        var network = NetworkConditions.wifi
        val served = ChunkedModel(data)
        val loader = ModelFileLoader(file, "/lib", download = PhoneModelDownloader(file, source, served), network = { network }) { path, _ ->
            opened.add(path)
            null
        }
        val failure = assertFailsWith<EngineUnavailability> {
            loader.load("en", cellularDownloadAllowed = false) { if ((it.fraction ?: 0.0) > 0.3) network = NetworkConditions.cellular }
        }
        assertEquals(EngineUnavailability.Kind.ModelDownloadFailed, failure.kind)
        val kept = File(file.path + ".part").length()
        assertTrue(kept in 1 until data.size, "went on over the phone plan: $kept of ${data.size}")
        assertFalse(file.exists())

        network = NetworkConditions.wifi
        assertEquals(EngineUnavailability.Kind.ModelLoadFailed, assertFailsWith<EngineUnavailability> { loader.load("en", cellularDownloadAllowed = false) {} }.kind)
        assertContentEquals(data, file.readBytes())
    }

    @Test
    fun `with downloads on cellular data allowed, losing Wi-Fi does not stop the download`() = runBlocking {
        var network = NetworkConditions.wifi
        val loader = ModelFileLoader(file, "/lib", download = PhoneModelDownloader(file, source, ChunkedModel(data)), network = { network }) { path, _ ->
            opened.add(path)
            null
        }
        val failure = assertFailsWith<EngineUnavailability> {
            loader.load("en", cellularDownloadAllowed = true) { if ((it.fraction ?: 0.0) > 0.3) network = NetworkConditions.cellular }
        }
        assertEquals(EngineUnavailability.Kind.ModelLoadFailed, failure.kind)
        assertContentEquals(data, file.readBytes())
    }

    @Test
    fun `turning cellular downloads off during a download on the phone plan stops it, and keeps what came`() = runBlocking {
        val loader = ModelFileLoader(file, "/lib", download = PhoneModelDownloader(file, source, ChunkedModel(data)), network = { NetworkConditions.cellular }) { path, _ ->
            opened.add(path)
            null
        }
        val failure = assertFailsWith<EngineUnavailability> {
            loader.load("en", cellularDownloadAllowed = true) { if ((it.fraction ?: 0.0) > 0.3) loader.setCellularDownloadAllowed(false) }
        }
        assertEquals(EngineUnavailability.Kind.ModelDownloadFailed, failure.kind)
        val kept = File(file.path + ".part").length()
        assertTrue(kept in 1 until data.size, "went on over the phone plan: $kept of ${data.size}")
        assertFalse(file.exists())
    }

    @Test
    fun `turning cellular downloads off during a download on Wi-Fi does not stop it`() = runBlocking {
        val loader = ModelFileLoader(file, "/lib", download = PhoneModelDownloader(file, source, ChunkedModel(data)), network = { NetworkConditions.wifi }) { path, _ ->
            opened.add(path)
            null
        }
        val failure = assertFailsWith<EngineUnavailability> {
            loader.load("en", cellularDownloadAllowed = true) { if ((it.fraction ?: 0.0) > 0.3) loader.setCellularDownloadAllowed(false) }
        }
        assertEquals(EngineUnavailability.Kind.ModelLoadFailed, failure.kind)
        assertContentEquals(data, file.readBytes())
    }

    @Test
    fun `turning cellular downloads on during a download that began without them lets it go on over the phone plan`() = runBlocking {
        var network = NetworkConditions.wifi
        val loader = ModelFileLoader(file, "/lib", download = PhoneModelDownloader(file, source, ChunkedModel(data)), network = { network }) { path, _ ->
            opened.add(path)
            null
        }
        val failure = assertFailsWith<EngineUnavailability> {
            loader.load("en", cellularDownloadAllowed = false) {
                if ((it.fraction ?: 0.0) > 0.3) {
                    loader.setCellularDownloadAllowed(true)
                    network = NetworkConditions.cellular
                }
            }
        }
        assertEquals(EngineUnavailability.Kind.ModelLoadFailed, failure.kind)
        assertContentEquals(data, file.readBytes())
    }

    @Test
    fun `a download of a model no longer chosen is stopped when asked, ends as a download that did not finish, and keeps what came`() = runBlocking {
        val served = ChunkedModel(data, pause = 20)
        val loader = loader(served)
        val started = CompletableDeferred<Unit>()
        val loading = async(Dispatchers.Default) {
            runCatching { loader.load("en", cellularDownloadAllowed = true) { if ((it.fraction ?: 0.0) > 0.0) started.complete(Unit) } }.exceptionOrNull()
        }
        withTimeout(10_000) { started.await() }
        loader.cancelDownload()
        val failure = withTimeout(10_000) { loading.await() }
        assertEquals(EngineUnavailability.Kind.ModelDownloadFailed, (failure as? EngineUnavailability)?.kind, "ended with $failure")
        val kept = File(file.path + ".part").length()
        assertTrue(kept in 1 until data.size, "kept $kept of ${data.size}")
        assertFalse(file.exists())
    }

    @Test
    fun `stopping the captions mid-download stops the download and keeps what came for next time`() = runBlocking {
        val served = ChunkedModel(data, pause = 20)
        val loader = loader(served)
        val started = CompletableDeferred<Unit>()
        val loading = launch(Dispatchers.Default) {
            loader.load("en", cellularDownloadAllowed = true) { if ((it.fraction ?: 0.0) > 0.0) started.complete(Unit) }
        }
        withTimeout(10_000) { started.await() }
        loading.cancel()
        withTimeout(10_000) { loading.join() }
        val kept = File(file.path + ".part").length()
        assertEquals(served.served.toLong(), kept)
        assertTrue(kept in 1 until data.size)
        assertFalse(file.exists())
        assertTrue(opened.isEmpty())
    }
}
