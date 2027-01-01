package com.arbelonson.ozen.core

import java.io.File
import java.io.IOException
import java.net.URI
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json

class HomeConnectionTest {
    @Test fun prefersEncryption() = runTest {
        val file = File(System.getProperty("ozen.fixtures"), "logic/home-connection.json")
        for (row in Json.decodeFromString<List<List<String>>>(file.readText())) {
            val attempts = mutableListOf<String>()
            val probe = object : HomeServerConnecting {
                override suspend fun open(url: URI): HomeServerSocket {
                    attempts.add(url.toString())
                    throw IOException()
                }
            }
            val connector = HomeConnection(probe, discover = { attempts.add(it.toString()); null }, allowPlain = { false }, remember = { _, _ -> false })
            val engine = HomeServerEngine(row[0], { "example" }, connector)
            engine.checkAvailability("en")
            assertEquals(listOf(row[1]), attempts)
        }
    }

    @Test fun internetWarning() {
        val address = "wss://desktop.tail1234.ts.net"
        val pairing = requireNotNull(HomeServerPairing(address, "example", "A".repeat(43)))
        val link = requireNotNull(HomeServerPairing.from(pairing.url))
        assertTrue(link.confirmationText(UILanguage.English).contains("over the internet"))
    }

    @Test fun remembersVerifiedComputer() = runTest {
        val file = File(System.getProperty("ozen.fixtures"), "logic/home-decisions.json")
        val pin = "A".repeat(43)
        for (row in Json.decodeFromString<List<List<String>>>(file.readText())) {
            val saved = row[0] == "saved"
            val address = if (saved) "wss://desktop.local:8766" else "desktop.local"
            val attempts = mutableListOf<String>()
            var kept = false
            val socket = object : HomeServerSocket {
                override suspend fun send(text: String) {}
                override suspend fun send(data: ByteArray) {}
                override suspend fun ping() {}
                override suspend fun close() {}
                override suspend fun receive() = when (row[1]) {
                    "ready" -> """{"type":"ready"}"""
                    "changed" -> throw IOException(PinnedTrustManager.MISMATCH)
                    else -> """{"type":"error","code":"unauthorized"}"""
                }
            }
            val base = object : HomeServerConnecting {
                override suspend fun open(url: URI): HomeServerSocket {
                    attempts.add("plain")
                    return socket
                }
                override suspend fun openPinned(url: URI, certificatePin: String): HomeServerSocket {
                    assertEquals(pin, certificatePin)
                    assertEquals("wss://desktop.local:8766", url.toString())
                    attempts.add("pinned")
                    return socket
                }
            }
            val connector = HomeConnection(
                base,
                discover = { if (row[0] == "offline") null else pin },
                allowPlain = { row[2] == "yes" },
                remember = { url, found ->
                    kept = url.toString() == "wss://desktop.local:8766" && found == pin
                    kept
                },
            )
            val engine = HomeServerEngine(address, { "example" }, connector, certificatePin = if (saved) pin else null)
            val result = engine.checkAvailability("en")
            assertEquals(if (row[3] == "stop") emptyList() else listOf(row[3]), attempts)
            assertEquals(row[4] == "save", kept)
            assertEquals(row[1] == "ready", result is EngineAvailability.Available)
        }
    }
}
