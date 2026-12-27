package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.TranscriptionEngineKind
import java.io.File
import java.io.IOException
import java.nio.file.Files
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking

class PairingRecoveryTest {
    private val folder = Files.createTempDirectory("ozen-recovery").toFile()
    private val store = SettingsStore(File(folder, "ozen-settings.json"))
    private val file = File(folder, "home-server-code")
    private val oldAddress = "wss://old.tail.ts.net"
    private val newLink = "ozen://pair?address=wss://new.tail.ts.net&code=newcode"
    private class InterruptedPairing : Error()

    @AfterTest
    fun cleanUp() {
        folder.deleteRecursively()
    }

    private fun workingPair() {
        store.save(AppSettings.default.apply {
            homeServerAddress = oldAddress
            engine = TranscriptionEngineKind.HomeServer
        })
        assertTrue(HomeServerCodeStore(file, ReversingCipher()).save("oldcode"))
    }

    private fun codes(settings: SettingsHolder, cipher: CodeCipher = ReversingCipher()) =
        HomeServerCodeStore(file, cipher, settings)

    private fun request(codes: HomeServerCodeStore) = PairingRequests(codes).apply { open(newLink) }

    private fun checkOldPair() {
        val reopened = SettingsHolder(store)
        val codes = codes(reopened)
        codes.discardUnused()
        assertEquals(oldAddress, reopened.current.value.homeServerAddress)
        assertEquals("oldcode", codes.readFor(reopened.current.value))
        assertEquals(listOf(file), folder.listFiles()!!.filter { it.name.startsWith(file.name) })
    }

    @Test
    fun `cleanup leaves the selected file alone when memory disagrees with disk`() = runBlocking<Unit> {
        workingPair()
        val stale = codes(SettingsHolder(store))
        assertTrue(request(codes(SettingsHolder(store))).acceptPending())
        stale.discardUnused()
        assertTrue(codes(SettingsHolder(store)).read() != null)
    }

    @Test
    fun `a readable file whose write still fails keeps the code named on disk through another failed scan`() = runBlocking<Unit> {
        val directory = File(folder, "settings").apply { mkdir() }
        val path = File(directory, "saved.json")
        val disk = SettingsStore(path)
        assertTrue(request(codes(SettingsHolder(disk))).acceptPending())
        val selected = File(folder, "${file.name}.${disk.load().homeServerCodeId}")
        assertTrue(selected.isFile)
        assertTrue(path.setReadable(false, false))
        val holder = SettingsHolder(disk)
        assertTrue(holder.settingsUnreadable.value)
        assertTrue(path.setReadable(true, true))
        assertTrue(directory.setWritable(false, false))
        try {
            assertFalse(holder.changeAndSave { it.speechRate = 0.5f })
            assertFalse(request(codes(holder)).acceptPending())
            assertTrue(selected.isFile)
            assertTrue(holder.settingsUnreadable.value)
        } finally {
            directory.setWritable(true, true)
        }
    }

    @Test
    fun `scanning again after a startup read failure recovers settings and saves the new pairing`() = runBlocking<Unit> {
        val path = File(folder, "saved.json")
        val disk = SettingsStore(path)
        disk.save(AppSettings.default.apply { speechRate = 0.5f })
        assertTrue(path.setReadable(false, false))
        val holder = SettingsHolder(disk)
        val codes = codes(holder)
        assertFalse(request(codes).acceptPending())
        assertTrue(path.setReadable(true, true))
        assertTrue(request(codes).acceptPending())
        assertFalse(holder.settingsUnreadable.value)
        assertEquals(0.5f, disk.load().speechRate)
        assertTrue(codes.readFor(holder.current.value) != null)
    }

    @Test
    fun `a failed save never needs to decrypt or rewrite the previous code`() = runBlocking<Unit> {
        for (canRead in listOf(true, false)) {
            workingPair()
            val cipher = object : CodeCipher by ReversingCipher() {
                override fun open(sealed: ByteArray): ByteArray {
                    if (!canRead) throw IOException("temporarily unavailable")
                    return ReversingCipher().open(sealed)
                }

                override fun seal(plain: ByteArray): ByteArray {
                    if (plain.decodeToString() == "oldcode") throw IOException("no space to restore")
                    return ReversingCipher().seal(plain)
                }
            }
            val settings = SettingsHolder(store) { throw IOException("full") }
            val pairing = request(codes(settings, cipher))
            assertFalse(pairing.acceptPending())
            assertTrue(pairing.saveFailed.value)
            checkOldPair()
        }
    }

    @Test
    fun `reopening after interruption between code and settings keeps the working pair`() = runBlocking<Unit> {
        workingPair()
        val settings = SettingsHolder(store) { throw InterruptedPairing() }
        val pairing = request(codes(settings))
        assertFailsWith<InterruptedPairing> { pairing.acceptPending() }
        checkOldPair()
    }

    @Test
    fun `failure cannot bring back a deleted code`() = runBlocking<Unit> {
        workingPair()
        lateinit var codes: HomeServerCodeStore
        val settings = SettingsHolder(store) {
            if (it.homeServerAddress != oldAddress) codes.remove()
            throw IOException("full")
        }
        codes = this@PairingRecoveryTest.codes(settings)
        assertFalse(request(codes).acceptPending())
        assertNull(codes.read())
    }

    @Test
    fun `failure cannot undo an engine chosen while saving`() = runBlocking<Unit> {
        workingPair()
        lateinit var settings: SettingsHolder
        var first = true
        settings = SettingsHolder(store) {
            if (first) {
                first = false
                settings.change { it.engine = TranscriptionEngineKind.Cloud }
                throw IOException("full")
            }
            store.saveTakingUp(it)
        }
        assertFalse(request(codes(settings)).acceptPending())
        settings.waitForWrites()
        assertEquals(TranscriptionEngineKind.Cloud, settings.current.value.engine)
        assertEquals(TranscriptionEngineKind.Cloud, store.load().engine)
        checkOldPair()
    }

    @Test
    fun `reopening after settings commit selects the replacement and rejects an older target`() = runBlocking<Unit> {
        workingPair()
        val settings = SettingsHolder(store) {
            store.saveTakingUp(it)
            throw InterruptedPairing()
        }
        val original = settings.current.value
        assertFailsWith<InterruptedPairing> { request(codes(settings)).acceptPending() }
        val reopened = SettingsHolder(store)
        val codes = codes(reopened)
        codes.discardUnused()
        assertNull(codes.readFor(original))
        assertEquals("wss://new.tail.ts.net", reopened.current.value.homeServerAddress)
        assertEquals("newcode", codes.readFor(reopened.current.value))
        assertFalse(file.exists())
    }

    @Test
    fun `a delete for the code read before recovery leaves the recovered replacement alone`() = runBlocking<Unit> {
        val path = File(folder, "saved.json")
        val disk = SettingsStore(path)
        assertTrue(request(codes(SettingsHolder(disk))).acceptPending())
        val replacement = File(folder, "${file.name}.${disk.load().homeServerCodeId}")
        assertTrue(HomeServerCodeStore(file, ReversingCipher()).save("oldcode"))
        assertTrue(path.setReadable(false, false))
        val holder = SettingsHolder(disk)
        assertTrue(holder.settingsUnreadable.value)
        assertTrue(path.setReadable(true, true))
        assertFalse(codes(holder).remove(null))
        assertTrue(replacement.isFile, "The delete removed the recovered replacement code")
    }
}
