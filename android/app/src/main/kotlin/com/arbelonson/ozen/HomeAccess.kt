package com.arbelonson.ozen

import android.content.SharedPreferences
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.HomeConnection
import com.arbelonson.ozen.core.HomeServer
import com.arbelonson.ozen.core.HomeServerConnecting
import java.io.IOException
import java.net.URI
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

internal class HomeAccess(
    preferences: () -> SharedPreferences,
    private val settings: SettingsHolder,
    private val codes: HomeServerCodeStore,
    private val base: HomeServerConnecting,
    private val discover: suspend (URI) -> String?,
    private val main: kotlinx.coroutines.CoroutineDispatcher = Dispatchers.Main.immediate,
    private val checkPlain: suspend (URI) -> Unit = {},
) {
    class Question(val target: AppSettings) {
        val answer = CompletableDeferred<Boolean>()
        var waiting = 0
    }

    private val choices by lazy(preferences)
    val question = MutableStateFlow<Question?>(null)

    private var declined: AppSettings? = null

    fun opened() {
        declined = null
    }

    private fun same(a: AppSettings, b: AppSettings) = a.homeServerAddress == b.homeServerAddress &&
        a.homeServerCodeId == b.homeServerCodeId && a.homeServerCertificatePin == b.homeServerCertificatePin

    fun current(target: AppSettings): AppSettings {
        val now = settings.current.value
        if (now.homeServerCodeId != target.homeServerCodeId || now.homeServerCertificatePin == null ||
            !HomeServer.homeLinkIsPlain(target.homeServerAddress, target.homeServerCertificatePin)
        ) return target
        val secure = HomeServer.url(target.homeServerAddress)?.let { HomeConnection.encrypted(it) }
        return if (secure?.toString() == now.homeServerAddress) now else target
    }

    fun connector(target: AppSettings, reviewing: Boolean, canAsk: () -> Boolean): HomeServerConnecting {
        if (!HomeServer.homeLinkIsPlain(target.homeServerAddress, target.homeServerCertificatePin)) return base
        return HomeConnection(
            base,
            discover = discover,
            checkPlain = checkPlain,
            approved = { choices.getString("allowed", null) == approvalKey(target) },
            savedPin = {
                val active = current(target)
                if (!same(active, settings.current.value)) throw IOException()
                active.homeServerCertificatePin
            },
            allowPlain = { (!reviewing || canAsk()) && allowed(target, canAsk) && !reviewing },
            remember = { secure, pin -> remember(target, secure, pin) },
        )
    }

    private suspend fun remember(target: AppSettings, secure: URI, pin: String) = withContext(Dispatchers.IO) {
        codes.editAddress {
            if (same(target, settings.current.value)) {
                choices.edit().clear().commit()
                settings.changeAndSave {
                    it.homeServerAddress = secure.toString()
                    it.homeServerCertificatePin = pin
                }
            }
            val now = current(target)
            same(now, settings.current.value) && now.homeServerCertificatePin == pin
        }
    }

    private fun approvalKey(target: AppSettings) = "${target.homeServerCodeId}|${target.homeServerAddress}"

    private suspend fun allowed(target: AppSettings, canAsk: () -> Boolean) = withContext(main) {
        if (!same(target, settings.current.value)) return@withContext false
        val key = approvalKey(target)
        if (choices.getString("allowed", null) == key) return@withContext true
        val shown = question.value
        val request = if (shown != null && same(target, shown.target)) shown else {
            if (!canAsk() || declined?.let { same(it, target) } == true) return@withContext false
            shown?.answer?.complete(false)
            Question(target).also { question.value = it }
        }
        request.waiting++
        val yes = try {
            withTimeoutOrNull(120_000) { request.answer.await() } == true
        } finally {
            if (--request.waiting == 0) question.compareAndSet(request, null)
        }
        if (!same(target, settings.current.value)) return@withContext false
        if (!yes) {
            declined = target
            return@withContext false
        }
        withContext(Dispatchers.IO) {
            codes.editAddress {
                if (same(target, settings.current.value)) choices.edit().putString("allowed", key).commit()
            }
        }
        same(target, settings.current.value)
    }
}
