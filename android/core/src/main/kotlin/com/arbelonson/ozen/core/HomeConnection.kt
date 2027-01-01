package com.arbelonson.ozen.core

import java.io.IOException
import java.net.URI
import kotlinx.coroutines.ensureActive
import kotlin.coroutines.coroutineContext

internal class HomeQuestion(val pending: Boolean) : IOException()

private object StartingHome : kotlin.coroutines.AbstractCoroutineContextElement(Key) {
    object Key : kotlin.coroutines.CoroutineContext.Key<StartingHome>
}

internal suspend fun TranscriptionEngine.prepareForCaptions(
    languageCode: String, progress: (EnginePreparationProgress) -> Unit,
): EngineAvailability = if (this is HomeServerEngine) {
    kotlinx.coroutines.withContext(StartingHome) { prepare(languageCode, progress) }
} else prepare(languageCode, progress)

class HomeConnection(
    private val base: HomeServerConnecting,
    private val discover: suspend (URI) -> String?,
    private val allowPlain: suspend () -> Boolean,
    private val remember: suspend (URI, String) -> Boolean,
    private val checkPlain: suspend (URI) -> Unit = {},
    private val approved: () -> Boolean = { false },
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
            if (!approved()) {
                checkPlain(url)
                coroutineContext.ensureActive()
                if (coroutineContext[StartingHome.Key] != null) throw HomeQuestion(true)
            }
            if (!allowPlain()) throw HomeQuestion(false)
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
