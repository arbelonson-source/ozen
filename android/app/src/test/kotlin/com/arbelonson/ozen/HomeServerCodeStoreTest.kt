package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.HomeServerPairing
import com.arbelonson.ozen.core.SettingsStore
import com.arbelonson.ozen.core.StartupResources
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import javax.crypto.AEADBadTagException
import kotlin.concurrent.thread
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class ReversingCipher(private val failsToSeal: Boolean = false) : CodeCipher {
    override fun seal(plain: ByteArray): ByteArray {
        if (failsToSeal) throw IOException("no key")
        return MARK + plain.reversedArray()
    }

    override fun open(sealed: ByteArray): ByteArray {
        if (!sealed.copyOfRange(0, minOf(sealed.size, MARK.size)).contentEquals(MARK)) throw IOException("not sealed here")
        return sealed.copyOfRange(MARK.size, sealed.size).reversedArray()
    }

    private companion object {
        val MARK = byteArrayOf(0x4F, 0x5A)
    }
}

class HomeServerCodeStoreTest {
    private val folder = Files.createTempDirectory("ozen-code").toFile()
    private val file = File(folder, "home-server-code")

    @AfterTest
    fun removeFolder() {
        folder.deleteRecursively()
    }

    @Test
    fun `a saved code reads back trimmed, and the file holds only what the cipher made of it`() {
        val store = HomeServerCodeStore(file, ReversingCipher())
        assertNull(store.read())
        assertTrue(store.save("  testcode123\n"))
        assertEquals("testcode123", store.read())
        assertFalse(String(file.readBytes(), Charsets.ISO_8859_1).contains("testcode123"))
        assertEquals("testcode123", HomeServerCodeStore(file, ReversingCipher()).read())
    }

    @Test
    fun `saving an empty code removes the saved one`() {
        val store = HomeServerCodeStore(file, ReversingCipher())
        store.save("testcode123")
        assertTrue(store.save(" \n"))
        assertNull(store.read())
        assertFalse(file.exists())
    }

    @Test
    fun `a removal that cannot delete the file says so, and the old code can no longer be read from it`() {
        val store = HomeServerCodeStore(file, ReversingCipher(), delete = { false })
        store.save("testcode123")
        assertFalse(store.remove())
        assertNull(store.read())
        assertNull(HomeServerCodeStore(file, ReversingCipher()).read())
        assertFalse(String(file.readBytes(), Charsets.ISO_8859_1).contains("testcode123".reversed()))
    }

    @Test
    fun `a removal that deletes the file, or finds none, says it is done`() {
        val store = HomeServerCodeStore(file, ReversingCipher())
        assertTrue(store.remove())
        store.save("testcode123")
        assertTrue(store.remove())
        assertFalse(file.exists())
        assertNull(store.read())
    }

    @Test
    fun `saving an empty code over a file that cannot be deleted says the old code was not removed`() {
        val store = HomeServerCodeStore(file, ReversingCipher(), delete = { false })
        store.save("testcode123")
        assertFalse(store.save(" "))
        assertNull(store.read())
    }

    @Test
    fun `a code the phone's key can't open reads as no code`() {
        file.writeBytes("testcode123".toByteArray())
        assertNull(HomeServerCodeStore(file, ReversingCipher()).read())
    }

    @Test
    fun `a code the phone can't seal isn't saved, and the one before stays`() {
        HomeServerCodeStore(file, ReversingCipher()).save("firstcode")
        assertFalse(HomeServerCodeStore(file, ReversingCipher(failsToSeal = true)).save("secondcode"))
        assertEquals("firstcode", HomeServerCodeStore(file, ReversingCipher()).read())
    }

    private fun readOverlapping(change: (HomeServerCodeStore) -> Unit): HomeServerCodeStore {
        HomeServerCodeStore(file, ReversingCipher()).save("oldcode")
        val opening = CountDownLatch(1)
        val release = CountDownLatch(1)
        val slow = object : CodeCipher by ReversingCipher() {
            override fun open(sealed: ByteArray): ByteArray = ReversingCipher().open(sealed).also {
                opening.countDown()
                release.await(10, TimeUnit.SECONDS)
            }
        }
        val store = HomeServerCodeStore(file, slow)
        val reading = thread { store.read() }
        assertTrue(opening.await(10, TimeUnit.SECONDS))
        val changing = thread { change(store) }
        changing.join(500)
        release.countDown()
        reading.join(10_000)
        changing.join(10_000)
        return store
    }

    @Test
    fun `a read still under way when the code is replaced does not bring the old one back`() {
        assertEquals("newcode", readOverlapping { it.save("newcode") }.read())
    }

    @Test
    fun `a read still under way when the code is removed does not bring it back`() {
        assertNull(readOverlapping { it.remove() }.read())
    }

    @Test
    fun `that nothing is saved is looked up once, and a save or removal is still seen`() {
        var lookups = 0
        StartupResources.onMainThread = {
            lookups++
            false
        }
        try {
            val store = HomeServerCodeStore(file, ReversingCipher())
            assertNull(store.read())
            assertNull(store.read())
            assertEquals(1, lookups)
            store.save("testcode123")
            assertEquals("testcode123", store.read())
            store.remove()
            assertNull(store.read())
            assertNull(store.read())
            assertEquals(3, lookups)
        } finally {
            StartupResources.onMainThread = { false }
        }
    }

    @Test
    fun `a saved code that would not open is asked for again`() {
        var refuses = true
        val cipher = object : CodeCipher by ReversingCipher() {
            override fun open(sealed: ByteArray): ByteArray = if (refuses) throw IOException("not yet") else ReversingCipher().open(sealed)
        }
        HomeServerCodeStore(file, ReversingCipher()).save("testcode123")
        val store = HomeServerCodeStore(file, cipher)
        assertNull(store.read())
        refuses = false
        assertEquals("testcode123", store.read())
    }

    private val refusing = object : CodeCipher by ReversingCipher() {
        override fun open(sealed: ByteArray): ByteArray = throw IOException("the key store did not answer")
    }

    @Test
    fun `a saved code that would not open is still known to be kept, and it stays saved`() {
        val target = AppSettings.default
        assertFalse(HomeServerCodeStore(file, refusing).keptFor(target))
        HomeServerCodeStore(file, ReversingCipher()).save("testcode123")
        val store = HomeServerCodeStore(file, refusing)
        assertNull(store.readFor(target))
        assertTrue(store.keptFor(target))
        assertTrue(store.keptFor(target))
        assertEquals("testcode123", HomeServerCodeStore(file, ReversingCipher()).readFor(target))
        assertTrue(HomeServerCodeStore(file, ReversingCipher()).keptFor(target))
    }

    @Test
    fun `a code sealed with a key the phone no longer has, or one a failed removal emptied, is not kept`() {
        val target = AppSettings.default
        HomeServerCodeStore(file, ReversingCipher()).save("testcode123")
        val keyLost = object : CodeCipher by ReversingCipher() {
            override fun open(sealed: ByteArray): ByteArray = throw AEADBadTagException("sealed with a key that is gone")
        }
        assertFalse(HomeServerCodeStore(file, keyLost).keptFor(target))
        val stuck = HomeServerCodeStore(file, ReversingCipher(), delete = { false })
        assertFalse(stuck.remove())
        assertTrue(file.exists())
        assertFalse(stuck.keptFor(target))
        assertFalse(HomeServerCodeStore(file, refusing).keptFor(target))
    }

    @Test
    fun `only the pairing in use counts as kept`() {
        val settings = SettingsHolder(SettingsStore(File(folder, "ozen-settings.json")))
        val pairing = checkNotNull(HomeServerPairing("wss://home.example.net", "testcode123"))
        assertTrue(HomeServerCodeStore(file, ReversingCipher(), settings).pair(pairing))
        val paired = settings.current.value
        val store = HomeServerCodeStore(file, refusing, settings)
        assertNull(store.readFor(paired))
        assertTrue(store.keptFor(paired))
        assertFalse(store.keptFor(paired.copy().apply { homeServerAddress = "wss://other.example.net" }))
        assertFalse(store.keptFor(paired.copy().apply { homeServerCodeId = UUID.randomUUID() }))
        assertEquals("testcode123", HomeServerCodeStore(file, ReversingCipher(), settings).readFor(paired))
    }

    @Test
    fun `removing forgets the code`() {
        val store = HomeServerCodeStore(file, ReversingCipher())
        store.save("testcode123")
        store.remove()
        assertNull(store.read())
    }
}
