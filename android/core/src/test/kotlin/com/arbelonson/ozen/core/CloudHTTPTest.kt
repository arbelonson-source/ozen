package com.arbelonson.ozen.core

import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.ServerSocket
import java.net.SocketTimeoutException
import java.net.URI
import java.util.concurrent.CompletableFuture
import java.util.concurrent.TimeUnit
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertIs
import kotlin.test.assertNotEquals
import kotlin.test.assertTrue
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest

class CloudHTTPTest {
    private val url = URI("https://example.com/listen")

    @Test
    fun `a request defaults to a GET with no headers, no body and a twenty second timeout`() {
        val request = CloudHTTPRequest(url)
        assertEquals("GET", request.method)
        assertEquals(emptyMap(), request.headers)
        assertEquals(null, request.body)
        assertEquals(20.0, request.timeoutSeconds)
    }

    @Test
    fun `requests and responses compare by the bytes of their bodies`() {
        assertEquals(CloudHTTPRequest(url, "POST", body = byteArrayOf(1, 2)), CloudHTTPRequest(url, "POST", body = byteArrayOf(1, 2)))
        assertNotEquals(CloudHTTPRequest(url, "POST", body = byteArrayOf(1, 2)), CloudHTTPRequest(url, "POST", body = byteArrayOf(1, 3)))
        assertEquals(CloudHTTPResponse(200, byteArrayOf(5)), CloudHTTPResponse(200, byteArrayOf(5)))
        assertNotEquals(CloudHTTPResponse(200, byteArrayOf(5)), CloudHTTPResponse(500, byteArrayOf(5)))
    }

    @Test
    fun `a fake can stand in for the network`() = runTest {
        val seen = mutableListOf<CloudHTTPRequest>()
        val http = CloudHTTP { request ->
            seen.add(request)
            CloudHTTPResponse(201, "ok".toByteArray())
        }
        val response = http.send(CloudHTTPRequest(url, "POST"))
        assertEquals(201, response.status)
        assertEquals(1, seen.size)
    }

    @Test
    fun `the connection carries the method, headers, body length and timeout, without connecting`() {
        val request = CloudHTTPRequest(url, "POST", mapOf("Authorization" to "Token k", "Content-Type" to "audio/wav"), byteArrayOf(1, 2, 3), 7.5)
        val post = url.toURL().openConnection() as HttpURLConnection
        UrlConnectionCloudHTTP().configure(post, request)
        assertEquals("POST", post.requestMethod)
        assertEquals(url.toURL(), post.url)
        assertEquals("audio/wav", post.getRequestProperty("Content-Type"))
        assertEquals(7_500, post.connectTimeout)
        assertEquals(7_500, post.readTimeout)
        assertTrue(post.doOutput)
        val get = url.toURL().openConnection() as HttpURLConnection
        UrlConnectionCloudHTTP().configure(get, CloudHTTPRequest(url))
        assertEquals("GET", get.requestMethod)
        assertEquals(20_000, get.readTimeout)
        assertFalse(get.doOutput)
    }

    @Test
    fun `an upload that stops moving ends as a time-out instead of holding the sentence`() {
        ServerSocket(0, 1, InetAddress.getLoopbackAddress()).use { server ->
            val request = CloudHTTPRequest(
                URI("http://127.0.0.1:${server.localPort}/listen"), "POST", body = ByteArray(32_000_000), timeoutSeconds = 0.5,
            )
            val outcome = CompletableFuture.supplyAsync { runCatching { runBlocking { UrlConnectionCloudHTTP().send(request) } } }
            server.accept().use {
                assertIs<SocketTimeoutException>(outcome.get(10, TimeUnit.SECONDS).exceptionOrNull())
            }
        }
    }

    @Test
    fun `a slow upload that keeps moving is let through`() {
        val body = ByteArray(12_000_000)
        ServerSocket(0, 1, InetAddress.getLoopbackAddress()).use { server ->
            server.receiveBufferSize = 65_536
            val request = CloudHTTPRequest(
                URI("http://127.0.0.1:${server.localPort}/listen"), "POST", body = body, timeoutSeconds = 2.0,
            )
            val outcome = CompletableFuture.supplyAsync { runCatching { runBlocking { UrlConnectionCloudHTTP().send(request) } } }
            server.accept().use { socket ->
                val input = socket.getInputStream()
                var left = body.size
                val piece = ByteArray(65_536)
                while (left > 0) {
                    val read = input.read(piece)
                    assertTrue(read > 0, "the upload was cut off with $left bytes to go")
                    left -= read
                    Thread.sleep(15)
                }
                socket.getOutputStream().write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok".toByteArray())
                assertEquals(200, outcome.get(10, TimeUnit.SECONDS).getOrThrow().status)
            }
        }
    }
}
