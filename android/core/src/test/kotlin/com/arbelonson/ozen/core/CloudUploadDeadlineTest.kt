package com.arbelonson.ozen.core

import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URI
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertTrue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout

class CloudUploadDeadlineTest {
    private val endpoint = URI("https://offline.invalid/listen")
    private val body = ByteArray(512 * 1024) { it.toByte() }
    private enum class Mode { BLOCK, TRICKLE, RESPONSE, SUCCESS }

    private inner class Offline(private val mode: Mode) : HttpURLConnection(endpoint.toURL()) {
        val entered = CountDownLatch(1)
        val released = CountDownLatch(1)
        val closed = CountDownLatch(1)
        val sent = ByteArrayOutputStream()
        val streamClosed = CountDownLatch(1)
        @Volatile var askedForResponse = false

        override fun connect() = Unit
        override fun usingProxy() = false
        override fun disconnect() {
            closed.countDown()
            released.countDown()
        }

        override fun getOutputStream() = object : OutputStream() {
            override fun close() {
                if (mode != Mode.RESPONSE) streamClosed.countDown()
            }
            override fun write(b: Int) = write(byteArrayOf(b.toByte()), 0, 1)
            override fun write(bytes: ByteArray, offset: Int, length: Int) {
                if (mode == Mode.BLOCK) {
                    sent.write(bytes, offset, minOf(64, length))
                    entered.countDown()
                    check(released.await(5, TimeUnit.SECONDS))
                } else if (mode == Mode.TRICKLE) {
                    for (at in offset until offset + length step 4096) {
                        sent.write(bytes, at, minOf(4096, offset + length - at))
                        entered.countDown()
                        if (released.await(25, TimeUnit.MILLISECONDS)) return
                    }
                } else {
                    sent.write(bytes, offset, length)
                }
            }
        }

        override fun getResponseCode(): Int {
            askedForResponse = true
            return 201
        }

        override fun getInputStream(): InputStream {
            if (mode != Mode.RESPONSE) return byteArrayOf(4, 2).inputStream()
            return object : InputStream() {
                private var remaining = 128
                override fun close() = streamClosed.countDown()
                override fun read(): Int =
                    if (remaining-- == 0 || released.await(25, TimeUnit.MILLISECONDS)) -1 else 4

                override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
                    if (length == 0) return 0
                    val value = read()
                    if (value < 0) return -1
                    bytes[offset] = value.toByte()
                    entered.countDown()
                    return 1
                }
            }
        }
    }

    private fun deadline(mode: Mode, cancel: Boolean = false): Unit = runBlocking {
        val connection = Offline(mode)
        val request = CloudHTTPRequest(endpoint, "POST", body = body, timeoutSeconds = if (cancel) 20.0 else 0.5)
        val result = CompletableDeferred<Throwable?>()
        val call = launch(Dispatchers.Default) {
            result.complete(runCatching { UrlConnectionCloudHTTP { connection }.send(request) }.exceptionOrNull())
        }
        try {
            assertTrue(connection.entered.await(2, TimeUnit.SECONDS), "request never reached $mode")
            if (cancel) call.cancel()
            assertTrue(connection.closed.await(2, TimeUnit.SECONDS), "disconnect did not interrupt $mode")
            assertTrue(connection.streamClosed.await(2, TimeUnit.SECONDS), "worker did not close the stream")
            val error = withTimeout(2_000) { result.await() }
            if (cancel) assertIs<CancellationException>(error) else assertIs<SocketTimeoutException>(error)
            if (mode == Mode.RESPONSE) {
                assertContentEquals(body, connection.sent.toByteArray())
            } else {
                assertFalse(connection.askedForResponse)
                assertTrue(connection.sent.size() in 1 until body.size)
                if (mode == Mode.BLOCK) assertEquals(64, connection.sent.size())
            }
        } finally {
            connection.released.countDown()
            call.cancel()
        }
    }

    @Test fun stalledUploadIsDisconnectedAndReportedAsATimeout() = deadline(Mode.BLOCK)
    @Test fun cancellationInterruptsTheWriteWithoutReportingATimeout() = deadline(Mode.BLOCK, cancel = true)
    @Test fun uploadProgressDoesNotResetTheDeadline() = deadline(Mode.TRICKLE)
    @Test fun responseProgressDoesNotResetTheDeadline() = deadline(Mode.RESPONSE)

    @Test
    fun completedUploadReturnsTheResponseAndDisconnects() = runBlocking {
        val connection = Offline(Mode.SUCCESS)
        val response = UrlConnectionCloudHTTP { connection }.send(CloudHTTPRequest(endpoint, "POST", body = body))
        assertContentEquals(body, connection.sent.toByteArray())
        assertEquals(CloudHTTPResponse(201, byteArrayOf(4, 2)), response)
        assertTrue(connection.closed.await(2, TimeUnit.SECONDS))
    }
}
