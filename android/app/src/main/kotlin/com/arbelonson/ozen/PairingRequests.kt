package com.arbelonson.ozen

import com.arbelonson.ozen.core.HomeServerPairing
import com.arbelonson.ozen.core.TranscriptionEngineKind
import java.net.URI
import java.net.URISyntaxException
import java.util.Locale
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

class PairingRequests(
    private val settings: SettingsHolder,
    private val saveCode: (String) -> Boolean,
    private val io: CoroutineDispatcher = Dispatchers.IO,
) {
    val pending = MutableStateFlow<HomeServerPairing?>(null)
    val linkBroken = MutableStateFlow(false)
    val saveFailed = MutableStateFlow(false)
    val paired = MutableStateFlow(false)
    val linkRefused = MutableStateFlow(false)
    var onPaired: (() -> Unit)? = null

    fun open(link: String) {
        if (pending.value != null) return
        val url = try {
            URI(link)
        } catch (_: URISyntaxException) {
            null
        }
        val pairing = url?.let { HomeServerPairing.from(it) }
        pending.value = pairing
        linkRefused.value = url != null && HomeServerPairing.isRefusedLink(url)
        linkBroken.value = pairing == null && !linkRefused.value && if (url != null) HomeServerPairing.isPairingLink(url) else looksLikePairing(link)
    }

    suspend fun acceptPending(): Boolean = pending.value?.let { accept(it) } ?: false

    private val oneAtATime = Mutex()

    suspend fun accept(pairing: HomeServerPairing): Boolean {
        pending.value = null
        return withContext(NonCancellable) { oneAtATime.withLock { save(pairing) } }
    }

    private suspend fun save(pairing: HomeServerPairing): Boolean {
        if (!withContext(io) { saveCode(pairing.code) }) {
            saveFailed.value = true
            return false
        }
        val saved = withContext(io) {
            settings.changeAndSave {
                it.homeServerAddress = pairing.address
                it.homeServerCertificatePin = pairing.pin
                it.engine = TranscriptionEngineKind.HomeServer
            }
        }
        if (!saved) {
            saveFailed.value = true
            return false
        }
        paired.value = true
        onPaired?.invoke()
        return true
    }

    private fun looksLikePairing(link: String): Boolean {
        val lowered = link.trim().lowercase(Locale.ROOT)
        return lowered.startsWith("${HomeServerPairing.SCHEME}://pair") || lowered.startsWith("${HomeServerPairing.SCHEME}:pair")
    }
}
