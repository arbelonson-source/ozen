package com.arbelonson.ozen

import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.HomeServerPairing
import com.arbelonson.ozen.core.StartupResources
import com.arbelonson.ozen.core.TranscriptionEngineKind
import java.util.UUID
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import com.arbelonson.ozen.core.PrivateFileWrites
import java.io.File
import java.security.KeyStore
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

    fun readFor(target: AppSettings): String? {
        val code = read()
        val current = settings?.current?.value ?: return code
        return code.takeIf {
            current.homeServerCodeId == target.homeServerCodeId &&
                current.homeServerAddress == target.homeServerAddress &&
                current.homeServerCertificatePin == target.homeServerCertificatePin
        }
    }

    private fun look(id: UUID?): Saved? {
        val source = path(id)
        return try {
            Saved(id, cipher.open(source.readBytes()).decodeToString().ifEmpty { null })
        } catch (_: Exception) {
            Saved(id, null).takeIf { !source.exists() }
        }
    }

    fun save(code: String): Boolean = synchronized(oneAtATime) {
        held = null
        if (code.isBlank()) remove() else write(path(currentId), code.trim())
    }

    fun remove(): Boolean = synchronized(oneAtATime) {
        held = null
        val target = path(currentId)
        target.delete() || !target.exists()
    }

    // The settings file is the commit point. Until its atomic replacement the
    // new file is unreachable, even if the app dies or cannot reopen the old code.
    fun pair(pairing: HomeServerPairing): Boolean = synchronized(oneAtATime) {
        val holder = checkNotNull(settings)
        if (holder.settingsUnreadable.value) return false
        val id = UUID.randomUUID()
        val staged = path(id)
        if (!write(staged, pairing.code)) return false
        val saved = holder.saveBeforePublishing {
            it.homeServerAddress = pairing.address
            it.homeServerCertificatePin = pairing.pin
            it.homeServerCodeId = id
            it.engine = TranscriptionEngineKind.HomeServer
        }
        if (saved) held = Saved(id, pairing.code)
        discardUnused()
        saved
    }

    // Interrupted before commit leaves a staged file, after commit an old one.
    // A failed cleanup is harmless and the next launch retries it.
    fun discardUnused(): Unit = synchronized(oneAtATime) {
        if (settings == null || settings.settingsUnreadable.value) return@synchronized
        val active = path(currentId)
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
