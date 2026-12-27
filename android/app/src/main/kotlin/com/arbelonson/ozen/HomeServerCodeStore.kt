package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.HomeServerPairing
import com.arbelonson.ozen.core.StartupResources
import com.arbelonson.ozen.core.TranscriptionEngineKind
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import com.arbelonson.ozen.core.PrivateFileWrites
import java.io.File
import java.security.KeyStore
import java.util.UUID
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

interface CodeCipher {
    fun seal(plain: ByteArray): ByteArray

    fun open(sealed: ByteArray): ByteArray
}

class HomeServerCodeStore(
    private val file: File,
    private val cipher: CodeCipher,
    private val settings: SettingsHolder? = null,
    private val delete: (File) -> Boolean = { it.delete() },
) {
    private class Saved(val id: UUID?, val code: String?)

    @Volatile
    private var held: Saved? = null

    private val oneAtATime = Any()
    private val currentId get() = settings?.current?.value?.homeServerCodeId
    private fun path(id: UUID?) = if (id == null) file else File(file.parentFile, "${file.name}.$id")

    fun read(): String? {
        held?.takeIf { it.id == currentId }?.let { return it.code }
        return StartupResources.awayFromMain {
            synchronized(oneAtATime) {
                val id = currentId
                (held?.takeIf { it.id == id } ?: look(id)?.also { held = it })?.code
            }
        }
    }

    private fun matches(target: AppSettings): Boolean {
        val current = settings?.current?.value ?: return true
        return current.homeServerCodeId == target.homeServerCodeId &&
            current.homeServerAddress == target.homeServerAddress &&
            current.homeServerCertificatePin == target.homeServerCertificatePin
    }

    fun readFor(target: AppSettings): String? {
        if (!matches(target)) return null
        return read().takeIf { matches(target) }
    }

    /**
     * A code is saved for [target] and may open the next time, even when [readFor] gave none
     * because the key store did not answer just now. Not a file a failed removal emptied, and
     * not one sealed with a key the phone no longer has: only pairing again replaces that.
     * Nothing here deletes the file.
     */
    fun keptFor(target: AppSettings): Boolean {
        if (!matches(target)) return false
        return StartupResources.awayFromMain { synchronized(oneAtATime) { kept(path(currentId)) } } && matches(target)
    }

    private fun kept(source: File): Boolean = source.length() > 0L && try {
        cipher.open(source.readBytes()).isNotEmpty()
    } catch (_: AEADBadTagException) {
        false
    } catch (_: Exception) {
        true
    }

    private fun look(id: UUID?): Saved? {
        val source = path(id)
        return try {
            Saved(id, cipher.open(source.readBytes()).decodeToString().ifEmpty { null })
        } catch (_: Exception) {
            Saved(id, null).takeIf { !source.exists() }
        }
    }

    fun save(code: String): Boolean {
        if (code.isBlank()) return remove()
        val target = settings?.current?.value
        if (target != null) return saveManual(target, null, code.trim())
        return synchronized(oneAtATime) {
            held = null
            write(file, code.trim())
        }
    }

    /** Publish the result before a pairing can replace the code. */
    fun remove(expectedId: UUID? = currentId, onResult: (Boolean) -> Unit = {}): Boolean = synchronized(oneAtATime) {
        if (expectedId != currentId) return false
        if (!recoverSettings()) return false.also(onResult)
        if (expectedId != currentId) return false
        removeLocked().also(onResult)
    }

    private fun removeLocked(): Boolean {
        held = null
        val target = path(currentId)
        if (!target.exists() || delete(target)) return true
        scrub(target)
        return !target.exists()
    }

    private fun scrub(target: File) {
        try {
            PrivateFileWrites.write(target, ByteArray(0))
        } catch (_: Exception) {
        }
    }

    private fun recoverSettings(): Boolean {
        val holder = settings ?: return true
        return !holder.settingsUnreadable.value || holder.saveBeforePublishing {}
    }

    fun pair(pairing: HomeServerPairing): Boolean = synchronized(oneAtATime) {
        if (!recoverSettings()) return false
        commit(pairing.code) {
            it.homeServerAddress = pairing.address
            it.homeServerCertificatePin = pairing.pin
            it.engine = TranscriptionEngineKind.HomeServer
        }
    }

    internal fun saveManual(target: AppSettings, address: String?, code: String): Boolean = synchronized(oneAtATime) {
        if (settings == null) return address == null && save(code)
        if (!recoverSettings() || !matches(target)) return false
        commit(code) {
            if (address != null) {
                it.homeServerAddress = address
                it.homeServerCertificatePin = null
            }
        }
    }

    internal fun <T> editAddress(edit: () -> T): T = synchronized(oneAtATime, edit)

    // The settings file is the commit point. Until its atomic replacement the
    // new file is unreachable, even if the app dies or cannot reopen the old code.
    private fun commit(code: String, edit: (AppSettings) -> Unit): Boolean {
        val holder = checkNotNull(settings)
        val id = UUID.randomUUID()
        if (!write(path(id), code)) return false
        val saved = holder.saveBeforePublishing {
            edit(it)
            it.homeServerCodeId = id
        }
        if (saved) held = Saved(id, code)
        discardUnused()
        return saved
    }

    // Interrupted before commit leaves a staged file, after commit an old one.
    // A failed cleanup is harmless and the next launch retries it.
    fun discardUnused(): Unit = synchronized(oneAtATime) {
        if (settings == null || settings.settingsUnreadable.value) return@synchronized
        val id = currentId
        if (!settings.confirmsHomeServerCode(id)) return@synchronized
        val active = path(id)
        val prefix = "${file.name}."
        file.parentFile?.listFiles()?.forEach { candidate ->
            if (candidate != active && (candidate == file ||
                    (candidate.name.startsWith(prefix) && candidate.name.removePrefix(prefix).matches(uuidName)))) {
                candidate.delete()
            }
        }
    }

    private fun write(target: File, code: String): Boolean = try {
        PrivateFileWrites.write(target, cipher.seal(code.toByteArray(Charsets.UTF_8)))
        true
    } catch (_: Exception) {
        false
    }

    private val uuidName = Regex("[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}")
}

class KeystoreCodeCipher(private val alias: String = "ozen-home-server-code") : CodeCipher {
    override fun seal(plain: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        return cipher.iv + cipher.doFinal(plain)
    }

    override fun open(sealed: ByteArray): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, sealed, 0, NONCE_BYTES))
        return cipher.doFinal(sealed, NONCE_BYTES, sealed.size - NONCE_BYTES)
    }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance(KEYSTORE).apply { load(null) }
        (store.getKey(alias, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE)
        generator.init(
            KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    private companion object {
        const val KEYSTORE = "AndroidKeyStore"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val NONCE_BYTES = 12
    }
}
