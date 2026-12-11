package com.arbelonson.ozen.core

import java.net.URI
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.minutes
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest

private const val STARTED = """{"message":"RecognitionStarted","id":"x"}"""

private class SlowSendSocket(private val sendDelay: kotlin.time.Duration) : HomeServerSocket {
    private val lock = Any()
    private val waiters = ArrayList<CompletableDeferred<String>>()
    private var chunks = 0

    @Volatile
    var isClosed = false
        private set

    val sentChunks: Int get() = synchronized(lock) { chunks }

    fun deliver(frame: String) {
        val waiter = synchronized(lock) { if (waiters.isEmpty()) null else waiters.removeAt(0) }
        waiter?.complete(frame)
    }

    override suspend fun send(text: String) {
        delay(sendDelay)
        if (isClosed) throw StreamGone()
    }

    override suspend fun send(data: ByteArray) {
        if (isClosed) throw StreamGone()
        synchronized(lock) { chunks += 1 }
    }

    override suspend fun receive(): String {
        val waiter = CompletableDeferred<String>()
        synchronized(lock) {
            if (isClosed) throw StreamGone()
            waiters.add(waiter)
        }
        return waiter.await()
    }

    override suspend fun ping() {
        if (isClosed) throw StreamGone()
    }

    override suspend fun close() {
        val pending = synchronized(lock) {
            isClosed = true
            val copy = waiters.toList()
            waiters.clear()
            copy
        }
        pending.forEach { it.completeExceptionally(StreamGone()) }
    }
}

class CloudStreamOpeningTest {
    private fun dialer(socket: HomeServerSocket) = object : CloudSocketConnecting {
        override suspend fun open(url: URI, headers: Map<String, String>): HomeServerSocket = socket
    }

    @Test
    fun `a slow send of the settings followed by silence is no internet after one handshake time, not one for the send and another for the wait`() = runTest(timeout = 1.minutes) {
        val socket = SlowSendSocket(7.seconds)
        val engine = SpeechmaticsEngine(connector = dialer(socket), timeSource = testScheduler.timeSource, apiKey = { "sm-test" })
        val heard = StreamHeard()
        val job = launch { listen(engine, streamAudio(1, ends = false), heard = heard) }
        advanceTimeBy(10.seconds + 500.milliseconds)
        runCurrent()
        assertEquals(CloudSpeechError.Offline, heard.error)
        assertTrue(socket.isClosed)
        assertEquals(0, socket.sentChunks)
        job.cancel()
    }

    @Test
    fun `a start heard before the handshake time ends still releases the audio, and the connection stays open past that time`() = runTest(timeout = 1.minutes) {
        val socket = SlowSendSocket(3.seconds)
        val engine = SpeechmaticsEngine(connector = dialer(socket), pingSeconds = 100.0, pongSeconds = 100.0, timeSource = testScheduler.timeSource, apiKey = { "sm-test" })
        val heard = StreamHeard()
        val job = launch { listen(engine, streamAudio(1, ends = false), heard = heard) }
        advanceTimeBy(5.seconds)
        runCurrent()
        socket.deliver(STARTED)
        advanceTimeBy(10.seconds)
        runCurrent()
        assertNull(heard.error)
        assertTrue(!socket.isClosed)
        assertTrue(socket.sentChunks > 0)
        job.cancel()
    }
}
