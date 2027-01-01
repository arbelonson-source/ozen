package com.arbelonson.ozen

import com.arbelonson.ozen.core.HomeServerConnecting
import com.arbelonson.ozen.core.HomeServerSocket
import com.arbelonson.ozen.core.SettingsStore
import java.io.File
import java.io.IOException
import java.net.URI
import java.nio.file.Files
import kotlin.test.AfterTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.flow.filterNotNull
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout

class HomeAccessTest {
    private val folder = Files.createTempDirectory("ozen-home").toFile()
    private val store = SettingsStore(File(folder, "settings.json"))
    private val settings = SettingsHolder(store)
    private val codes = HomeServerCodeStore(File(folder, "code"), ReversingCipher(), settings)
    private val choices = DiskPreferences()
    private val address = URI("ws://desktop.local:8765")
    private val pin = "A".repeat(43)
    private val opened = mutableListOf<String>()
    private val base = object : HomeServerConnecting, HomeServerSocket {
        override suspend fun open(url: URI): HomeServerSocket = apply { opened += "plain" }
        override suspend fun openPinned(url: URI, certificatePin: String): HomeServerSocket = apply { opened += certificatePin }
        override suspend fun send(text: String) {}
        override suspend fun send(data: ByteArray) {}
        override suspend fun receive() = """{"type":"ready"}"""
        override suspend fun close() {}
        override suspend fun ping() {}
    }

    private fun access(found: String?) = HomeAccess({ choices }, settings, codes, base, { found }, Dispatchers.Unconfined)

    @AfterTest fun cleanUp() {
        folder.deleteRecursively()
    }

    @Test fun keepsTheCodeAcrossUpgrade() = runBlocking {
        assertTrue(codes.saveManual(settings.current.value, "desktop.local", "example"))
        val before = settings.current.value
        val home = access(pin)
        val connection = home.connector(before, false) { false }
        connection.open(address).receive()
        assertEquals(pin, store.load().homeServerCertificatePin)
        assertEquals("wss://desktop.local:8766", store.load().homeServerAddress)
        assertEquals("example", codes.readFor(home.current(before)))
        connection.open(address).close()
        assertEquals(listOf(pin, pin), opened)
        assertTrue(codes.save("replacement"))
        assertNull(codes.readFor(home.current(before)))
    }

    @Test fun consentFollowsOnlyTheConfirmedPairing() = runBlocking {
        withTimeout(5000) {
            assertTrue(codes.saveManual(settings.current.value, "desktop.local", "example"))
            val before = settings.current.value
            val home = access(null)
            val connection = home.connector(before, false) { true }
            val opening = async { connection.open(address) }
            val shown = home.question.filterNotNull().first()
            assertTrue(opened.isEmpty())
            shown.answer.complete(true)
            opening.await().close()
            access(null).connector(before, false) { false }.open(address).close()
            assertTrue(codes.save("replacement"))
            val next = home.connector(settings.current.value, false) { false }
            assertFailsWith<IOException> { next.open(address) }
            assertEquals(listOf("plain", "plain"), opened)
        }
    }
}
