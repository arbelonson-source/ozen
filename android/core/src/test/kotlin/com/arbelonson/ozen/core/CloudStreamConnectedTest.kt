package com.arbelonson.ozen.core

import java.net.URI
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest

private class HandshakeSocket(private val handshakeWorks: Boolean) : HomeServerSocket {
    private val waiting = CompletableDeferred<String>()

    override suspend fun send(text: String) {}

    override suspend fun send(data: ByteArray) {}

    override suspend fun receive(): String {
        if (!handshakeWorks) throw StreamGone()
        return waiting.await()
    }

    override suspend fun ping() {
        if (!handshakeWorks) throw StreamGone()
    }

    override suspend fun close() {
        waiting.completeExceptionally(StreamGone())
    }
}

class CloudStreamConnectedTest {
    @Test
    fun overlappingHistoryRequestsFinishIndependently() = runTest {
        val final = """{"tokens":[{"text":"Private words","is_final":true}],"finished":true}"""
        val old = StreamSocket(afterEnd = listOf(final))
        val next = StreamSocket()
        val sockets = ArrayDeque(listOf(old, next))
        val connector = object : CloudSocketConnecting {
            override suspend fun open(url: URI, headers: Map<String, String>) = sockets.removeFirst()
        }
        val engine = SonioxEngine(connector = connector, timeSource = testScheduler.timeSource, apiKey = { "test" })
        val first = AudioFeed()
        val second = AudioFeed()
        val privateReply = collecting(engine.stream("en", first.flow))
        first.add(listOf(FloatArray(1_600) { 0.2f }, FloatArray(400) { 0.2f }))
        runCurrent()
        val publicReply = collecting(engine.stream("en", second.flow))
        runCurrent()
        first.finish()
        runCurrent()
        next.drop()
        second.finish()
        runCurrent()
        assertEquals(4_800, old.sentBytes)
        assertEquals(listOf("Private words"), privateReply.tokens.filter { it.isFinal }.map { it.text })
        assertTrue(publicReply.error != null)
    }

    private fun dialer(socket: HomeServerSocket) = object : CloudSocketConnecting {
        override suspend fun open(url: URI, headers: Map<String, String>): HomeServerSocket = socket
    }

    @Test
    fun `a connection that opens and then fails its handshake is never reported connected`() = runTest(timeout = 1.minutes) {
        val engine = AssemblyAIEngine(connector = dialer(HandshakeSocket(false)), timeSource = testScheduler.timeSource, apiKey = { "aai-test" })
        var connected = 0
        engine.setConnectionReport { connected += 1 }
        val heard = listen(engine, streamAudio(1, ends = false))
        testScheduler.advanceUntilIdle()
        assertTrue(heard.error != null)
        assertEquals(0, connected)
    }

    @Test
    fun `a connection whose handshake is done is reported connected once before any caption`() = runTest(timeout = 1.minutes) {
        val engine = AssemblyAIEngine(connector = dialer(HandshakeSocket(true)), timeSource = testScheduler.timeSource, apiKey = { "aai-test" })
        var connected = 0
        engine.setConnectionReport { connected += 1 }
        val job = launch { listen(engine, streamAudio(1, ends = false)) }
        runCurrent()
        assertEquals(1, connected)
        job.cancel()
        runCurrent()
        assertEquals(1, connected)
    }
}
