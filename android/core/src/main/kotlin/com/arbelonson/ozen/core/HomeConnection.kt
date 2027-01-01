package com.arbelonson.ozen.core

import java.io.IOException
import java.net.URI
import kotlinx.coroutines.ensureActive
import kotlin.coroutines.coroutineContext

class HomeConnection(
    private val base: HomeServerConnecting,
    private val discover: suspend (URI) -> String?,
    private val allowPlain: suspend () -> Boolean,
    private val remember: suspend (URI, String) -> Boolean,
    private val savedPin: suspend (URI) -> String? = { null },
) : HomeServerConnecting {
    override suspend fun openPinned(url: URI, certificatePin: String) = base.openPinned(url, certificatePin)

    override suspend fun open(url: URI): HomeServerSocket {
        if (!url.scheme.equals("ws", true)) return base.open(url)
        val secure = encrypted(url) ?: throw IOException()
        savedPin(secure)?.let { return base.openPinned(secure, it) }
        val pin = discover(secure)
        coroutineContext.ensureActive()
        savedPin(secure)?.let { return base.openPinned(secure, it) }
        if (pin == null) {
            if (!allowPlain()) throw IOException()
            coroutineContext.ensureActive()
            return base.open(url)
        }
        val socket = base.openPinned(secure, pin)
        return object : HomeServerSocket by socket {
            private var first = true

            override suspend fun receive(): String {
                val reply = socket.receive()
                if (first) {
                    first = false
                    if (HomeServerMessage.parse(reply) is HomeServerMessage.Ready && !remember(secure, pin)) {
                        throw IOException(PinnedTrustManager.MISMATCH)
                    }
                }
                return reply
            }
        }
    }

    companion object {
        fun encrypted(url: URI): URI? = url.host?.let { URI("wss", null, it, 8766, null, null, null) }
    }
}
