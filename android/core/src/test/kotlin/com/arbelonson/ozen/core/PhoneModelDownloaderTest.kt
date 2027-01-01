package com.arbelonson.ozen.core

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.URI
import java.nio.file.Files
import java.security.MessageDigest
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import kotlin.concurrent.thread
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

private class ServedModel(private val data: ByteArray) : ReleaseFileFetching {
    var hashes = 0
    val fetchedFrom = mutableListOf<Long>()
    var cutOffAfter: Int? = null

    override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
        fetchedFrom.add(from)
        val start = from.toInt()
        val end = cutOffAfter?.let { minOf(start + it, data.size) } ?: data.size
        FileOutputStream(appendingTo, true).use { it.write(data, start, end - start) }
        received((end - start).toLong())
        if (end < data.size) throw IOException("connection lost")
    }

    override fun sha256(file: File): String = HTTPFileFetcher().sha256(file).also { hashes++ }
}

private fun sha256(data: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(data).joinToString("") { "%02x".format(it) }

class PhoneModelDownloaderTest {
    @Test
    fun bundleResumesInsideOneFileAndPublishesOnlyAfterEveryHashMatches() {
        val second = source.copy(url = URI("https://example.invalid/tokens.txt"))
        val served = ServedModel(data)
        val bundle = PhoneModelDownloader(file, source.copy(companions = listOf(second)), served)
        served.cutOffAfter = 2000
        assertFailsWith<IOException> { bundle.download {} }
        assertFalse(file.exists())
        served.cutOffAfter = null
        bundle.download {}
        assertEquals(listOf(0L, 2000L, 0L), served.fetchedFrom)
        assertContentEquals(data, file.resolve("tokens.txt").readBytes())
        assertContentEquals(data, file.resolve("ggml-model.bin").readBytes())
        assertNull(bundle.pendingMegabytes())
        assertFalse(bundle.removeIfDamaged())
        assertFalse(bundle.removeIfDamaged())
        assertEquals(2, served.hashes)
        val tokens = file.resolve("tokens.txt")
        val modified = tokens.lastModified()
        tokens.writeBytes(ByteArray(data.size))
        assertTrue(tokens.setLastModified(modified + 2000))
        assertTrue(bundle.removeIfDamaged())
        assertFalse(file.exists())
        val wrong = second.copy(sha256 = "0".repeat(64))
        assertFailsWith<PhoneModelDownloader.ChecksumMismatch> {
            PhoneModelDownloader(file, source.copy(companions = listOf(wrong)), served).download {}
        }
        assertFalse(file.exists())
    }

    @Test
    fun `a download waits while another part of the app removes its unfinished file`() {
        val inside = CountDownLatch(1)
        val release = CountDownLatch(1)
        val remover = thread { PhoneModelDownloader.ifNotDownloading(file) { inside.countDown(); release.await(10, TimeUnit.SECONDS) } }
        assertTrue(inside.await(10, TimeUnit.SECONDS))
        val served = ServedModel(data)
        val downloading = thread { PhoneModelDownloader(file, source, served).download {} }
        Thread.sleep(300)
        val fetchedWhileRemoving = served.fetchedFrom.toList()
        release.countDown()
        remover.join(10_000)
        downloading.join(10_000)
        assertEquals(emptyList(), fetchedWhileRemoving)
        assertEquals(listOf(0L), served.fetchedFrom)
    }

    @Test
    fun `after the last byte the download says it is checking the file, before the file takes its name`() {
        val events = mutableListOf<String>()
        var atHash: List<String> = emptyList()
        var namedAtHash = true
        val fetcher = object : ReleaseFileFetching by ServedModel(data) {
            override fun sha256(file: File): String {
                atHash = events.toList()
                namedAtHash = this@PhoneModelDownloaderTest.file.exists()
                return HTTPFileFetcher().sha256(file)
            }
        }
        PhoneModelDownloader(file, source, fetcher).download(checking = { events.add("checking") }) { events.add("progress ${it}") }
        assertEquals("progress 1.0", atHash[atHash.size - 2])
        assertEquals("checking", atHash.last())
        assertEquals(1, events.count { it == "checking" })
        assertFalse(namedAtHash)
        assertTrue(file.isFile)
    }

    private val folder = Files.createTempDirectory("ozen-phone-model").toFile()
    private val file = File(folder, "ggml-model.bin")
    private val data = ByteArray(10_000) { (it * 13 % 251).toByte() }
    private val source = PhoneModelSource(URI("https://example.invalid/ggml-model.bin"), data.size.toLong(), sha256(data))

    @AfterTest
    fun clean() {
        folder.deleteRecursively()
    }

    @Test
    fun `the model takes its own name only once it is whole and as published, and nothing is left beside it`() {
        val fractions = mutableListOf<Double>()
        PhoneModelDownloader(file, source, ServedModel(data)).download { fractions.add(it) }
        assertContentEquals(data, file.readBytes())
        assertEquals(listOf("ggml-model.bin"), folder.list()!!.toList())
        assertEquals(1.0, fractions.last())
        assertEquals(fractions.sorted(), fractions)
    }

    @Test
    fun `a download cut off part way carries on from the part already on the phone`() {
        val served = ServedModel(data).apply { cutOffAfter = 4_000 }
        val downloader = PhoneModelDownloader(file, source, served)
        assertFailsWith<IOException> { downloader.download {} }
        assertFalse(file.exists())
        assertEquals(4_000L, downloader.part.length())
        served.cutOffAfter = null
        val fractions = mutableListOf<Double>()
        downloader.download { fractions.add(it) }
        assertEquals(listOf(0L, 4_000L), served.fetchedFrom)
        assertContentEquals(data, file.readBytes())
        assertEquals(0.4, fractions.first())
    }

    @Test
    fun `a model that arrives unlike the published one is thrown away, part and all, so the next try starts clean`() {
        val wrong = source.copy(sha256 = sha256(byteArrayOf(1, 2, 3)))
        assertFailsWith<PhoneModelDownloader.ChecksumMismatch> { PhoneModelDownloader(file, wrong, ServedModel(data)).download {} }
        assertTrue(folder.list()!!.isEmpty())
    }

    @Test
    fun `a file on the phone that is not the published one is removed, one that is, or none at all, is left alone`() {
        val downloader = PhoneModelDownloader(file, source, ServedModel(data))
        assertFalse(downloader.removeIfDamaged())
        file.writeBytes(data)
        assertFalse(downloader.removeIfDamaged())
        assertTrue(file.isFile)
        file.writeBytes(data.copyOf(data.size - 1))
        assertTrue(downloader.removeIfDamaged())
        assertFalse(file.exists())
        file.writeBytes(data.copyOf().also { it[7] = (it[7] + 1).toByte() })
        assertTrue(downloader.removeIfDamaged())
        assertFalse(file.exists())
    }

    @Test
    fun `a wrong size is found without reading the file`() {
        var hashed = false
        val fetcher = object : ReleaseFileFetching by ServedModel(data) {
            override fun sha256(file: File): String {
                hashed = true
                return ""
            }
        }
        file.writeBytes(data.copyOf(5))
        assertTrue(PhoneModelDownloader(file, source, fetcher).removeIfDamaged())
        assertFalse(hashed)
    }

    @Test
    fun `a file that cannot be read is damaged`() {
        val fetcher = object : ReleaseFileFetching by ServedModel(data) {
            override fun sha256(file: File): String = throw IOException("input/output error")
        }
        file.writeBytes(data)
        assertTrue(PhoneModelDownloader(file, source, fetcher).removeIfDamaged())
        assertFalse(file.exists())
    }

    @Test
    fun `a part longer than the model is started over`() {
        val served = ServedModel(data)
        val downloader = PhoneModelDownloader(file, source, served)
        downloader.part.writeBytes(data + data)
        downloader.download {}
        assertEquals(listOf(0L), served.fetchedFrom)
        assertContentEquals(data, file.readBytes())
    }

    @Test
    fun `what is left to fetch is in megabytes rounded up, and nothing once the model is on the phone`() {
        val big = source.copy(bytes = 2_500_001)
        val downloader = PhoneModelDownloader(file, big, ServedModel(data))
        assertEquals(3, downloader.pendingMegabytes())
        downloader.part.writeBytes(ByteArray(1_500_001))
        assertEquals(1, downloader.pendingMegabytes())
        file.writeBytes(byteArrayOf(0))
        assertNull(downloader.pendingMegabytes())
    }

    @Test
    fun `the room a model lacks counts what an unfinished download already holds, and is none once the model is there or the phone has room`() {
        val big = source.copy(bytes = 2_500_001)
        val downloader = PhoneModelDownloader(file, big, ServedModel(data))
        assertEquals(153, downloader.shortfallMegabytes(100_000_000))
        downloader.part.writeBytes(ByteArray(1_500_001))
        assertEquals(151, downloader.shortfallMegabytes(100_000_000))
        assertNull(downloader.shortfallMegabytes(1_000_000_000))
        assertNull(downloader.shortfallMegabytes(null))
        file.writeBytes(byteArrayOf(0))
        assertNull(downloader.shortfallMegabytes(0))
    }

    @Test
    fun `two downloads of one model at once share it rather than writing into each other, and the one waiting hears how far it has got`() {
        val served = SlowModel(data)
        val failures = CopyOnWriteArrayList<Throwable>()
        val heard = CopyOnWriteArrayList<Double>()
        val underway = CountDownLatch(1)
        val first = thread {
            runCatching { PhoneModelDownloader(file, source, served).download { if (it > 0.1) underway.countDown() } }.onFailure { failures += it }
        }
        assertTrue(underway.await(10, TimeUnit.SECONDS))
        val second = thread {
            runCatching { PhoneModelDownloader(file, source, served).download { heard += it } }.onFailure { failures += it }
        }
        first.join(10_000)
        second.join(10_000)
        assertEquals(emptyList(), failures.toList())
        assertContentEquals(data, file.readBytes())
        assertEquals(data.size.toLong(), served.served.get(), "fetched more than once")
        assertTrue(heard.any { it > 0.1 && it < 1.0 }, "the waiting download heard $heard")
        assertEquals(1.0, heard.last())
    }
}

private class SlowModel(private val data: ByteArray) : ReleaseFileFetching {
    val served = AtomicLong()

    override fun fetch(url: URI, from: Long, appendingTo: File, received: (Long) -> Unit) {
        FileOutputStream(appendingTo, true).use { out ->
            var index = from.toInt()
            while (index < data.size) {
                val end = minOf(index + 100, data.size)
                out.write(data, index, end - index)
                out.flush()
                served.addAndGet((end - index).toLong())
                received((end - index).toLong())
                index = end
                Thread.sleep(5)
            }
        }
    }

    override fun sha256(file: File): String = HTTPFileFetcher().sha256(file)
}
