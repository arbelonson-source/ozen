package com.arbelonson.ozen.core

import java.io.IOException
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URI
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class CloudHTTPRequest(
    val url: URI,
    val method: String = "GET",
    val headers: Map<String, String> = emptyMap(),
    val body: ByteArray? = null,
    val timeoutSeconds: Double = 20.0,
) {
    override fun equals(other: Any?): Boolean =
        other is CloudHTTPRequest && other.url == url && other.method == method && other.headers == headers &&
            other.body.contentEquals(body) && other.timeoutSeconds == timeoutSeconds

    override fun hashCode(): Int =
        listOf(url, method, headers, body?.contentHashCode(), timeoutSeconds).hashCode()

    override fun toString(): String = "CloudHTTPRequest($method $url)"
}

class CloudHTTPResponse(val status: Int, val body: ByteArray) {
    override fun equals(other: Any?): Boolean =
        other is CloudHTTPResponse && other.status == status && other.body.contentEquals(body)

    override fun hashCode(): Int = 31 * status + body.contentHashCode()

    override fun toString(): String = "CloudHTTPResponse($status, ${body.size} bytes)"
}

fun interface CloudHTTP {
    suspend fun send(request: CloudHTTPRequest): CloudHTTPResponse
}

class UrlConnectionCloudHTTP : CloudHTTP {
    override suspend fun send(request: CloudHTTPRequest): CloudHTTPResponse = withContext(Dispatchers.IO) {
        val connection = request.url.toURL().openConnection() as HttpURLConnection
        try {
            configure(connection, request)
            request.body?.let { upload(it, connection, request.timeoutSeconds) }
            val status = connection.responseCode
            val stream = if (status >= 400) connection.errorStream else connection.inputStream
            CloudHTTPResponse(status, stream?.use { it.readBytes() } ?: ByteArray(0))
        } finally {
            connection.disconnect()
        }
    }

    private suspend fun upload(body: ByteArray, connection: HttpURLConnection, timeoutSeconds: Double) = coroutineScope {
        val lastMoved = AtomicLong(System.nanoTime())
        val stalled = AtomicBoolean(false)
        val watch = launch {
            while (!stalled.get()) {
                delay((timeoutSeconds / 4).seconds)
                if ((System.nanoTime() - lastMoved.get()) / 1e9 < timeoutSeconds) continue
                stalled.set(true)
                connection.disconnect()
            }
        }
        try {
            connection.outputStream.use { stream ->
                for (start in body.indices step UPLOAD_PIECE_BYTES) {
                    stream.write(body, start, minOf(UPLOAD_PIECE_BYTES, body.size - start))
                    lastMoved.set(System.nanoTime())
                }
            }
        } catch (error: IOException) {
            throw if (stalled.get()) SocketTimeoutException("the upload stopped moving") else error
        } finally {
            watch.cancel()
        }
    }

    internal fun configure(connection: HttpURLConnection, request: CloudHTTPRequest) {
        val millis = (request.timeoutSeconds * 1_000).toInt()
        connection.connectTimeout = millis
        connection.readTimeout = millis
        connection.requestMethod = request.method
        for ((name, value) in request.headers) {
            connection.setRequestProperty(name, value)
        }
        val body = request.body ?: return
        connection.doOutput = true
        connection.setFixedLengthStreamingMode(body.size)
    }

    private companion object {
        const val UPLOAD_PIECE_BYTES = 16 * 1024
    }
}
