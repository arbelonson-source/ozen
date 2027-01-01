package com.arbelonson.ozen.core

import java.io.IOException
import java.net.URI
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.ssl.SSLContext
import javax.net.ssl.X509TrustManager
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

private class HomeFingerprint : X509TrustManager {
    var pin: String? = null

    override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
        pin = chain?.firstOrNull()?.let { CertificatePin.of(it) }
        throw CertificateException()
    }

    override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?): Unit = throw CertificateException()

    override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
}

suspend fun discoverHomePin(url: URI, route: (String) -> PrivatePath?): String? = withContext(Dispatchers.IO) {
    require(url.scheme == "wss")
    val reader = HomeFingerprint()
    val tls = SSLContext.getInstance("TLS").apply { init(null, arrayOf(reader), null) }
    val probe = WebSocketConnector(
        tlsSockets = tls.socketFactory,
        connectTimeoutMillis = 2000,
        handshakeTimeoutMillis = 2000,
        privateRoute = route,
    )
    try {
        probe.connect(url).close()
    } catch (_: IOException) {
        return@withContext reader.pin
    }
    null
}

suspend fun checkHomePort(url: URI, route: (String) -> PrivatePath?) = withContext(Dispatchers.IO) {
    require(url.scheme.equals("ws", ignoreCase = true))
    WebSocketConnector(connectTimeoutMillis = 2000, privateRoute = route).connect(url).close()
}
