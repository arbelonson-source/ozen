package com.arbelonson.ozen.core

import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.SocketTimeoutException
import java.net.URI
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.asExecutor
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull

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

class UrlConnectionCloudHTTP internal constructor(private val open: (URI) -> HttpURLConnection) : CloudHTTP {
    constructor() : this({ it.toURL().openConnection() as HttpURLConnection })

    override suspend fun send(request: CloudHTTPRequest): CloudHTTPResponse =
        withTimeoutOrNull(request.timeoutSeconds.seconds) {
            // A socket write can block even after cancellation. Keep it outside
            // the timeout's children so the phone can take over while it closes.
            suspendCancellableCoroutine<CloudHTTPResponse> { reply ->
                io.execute { reply.resumeWith(runCatching { exchange(request, reply) }) }
            }
        } ?: throw SocketTimeoutException("the cloud request timed out")

    private fun exchange(request: CloudHTTPRequest, reply: CancellableContinuation<CloudHTTPResponse>): CloudHTTPResponse {
        val context = reply.context
        context.ensureActive()
        val connection = open(request.url)
        val closed = AtomicBoolean()
        fun disconnect() {
            if (closed.compareAndSet(false, true)) connection.disconnect()
        }
        try {
            configure(connection, request)
            reply.invokeOnCancellation { io.execute { runCatching { disconnect() } } }
            context.ensureActive()
            request.body?.let { body ->
                connection.outputStream.use { stream ->
                    for (start in body.indices step UPLOAD_PIECE_BYTES) {
                        context.ensureActive()
                        stream.write(body, start, minOf(UPLOAD_PIECE_BYTES, body.size - start))
                    }
                }
            }
            context.ensureActive()
            val status = connection.responseCode
            context.ensureActive()
            val stream = if (status >= 400) connection.errorStream else connection.inputStream
            val bytes = stream?.use { input ->
                val output = ByteArrayOutputStream()
                val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                while (true) {
                    context.ensureActive()
                    val count = input.read(buffer)
                    if (count < 0) break
                    output.write(buffer, 0, count)
                }
                output.toByteArray()
            } ?: ByteArray(0)
            return CloudHTTPResponse(status, bytes)
        } finally {
            disconnect()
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
        val io = Dispatchers.IO.asExecutor()
        const val UPLOAD_PIECE_BYTES = 16 * 1024
    }
}
