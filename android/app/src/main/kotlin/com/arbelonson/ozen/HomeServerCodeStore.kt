package com.arbelonson.ozen

import com.arbelonson.ozen.core.StartupResources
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
    private val delete: (File) -> Boolean = { it.delete() },
) {
    private class Saved(val code: String?)

    @Volatile
    private var held: Saved? = null

    private val oneAtATime = Any()

    fun read(): String? = (held ?: StartupResources.awayFromMain { synchronized(oneAtATime) { held ?: look()?.also { held = it } } })?.code

    private fun look(): Saved? = open()?.let(::Saved) ?: Saved(null).takeIf { !file.exists() }

    private fun open(): String? = try {
        String(cipher.open(file.readBytes()), Charsets.UTF_8).ifEmpty { null }
    } catch (_: Exception) {
        null
    }

    fun save(code: String): Boolean = synchronized(oneAtATime) {
        held = null
        write(code)
    }

    /** Publish the result before a pairing can replace the code. */
    fun remove(onResult: (Boolean) -> Unit = {}): Boolean = synchronized(oneAtATime) {
        removeLocked().also(onResult)
    }

    private fun removeLocked(): Boolean {
        held = null
        if (!file.exists() || delete(file)) return true
        scrub()
        return !file.exists()
    }

    private fun scrub() {
        try {
            PrivateFileWrites.write(file, ByteArray(0))
        } catch (_: Exception) {
        }
    }

    private fun write(code: String): Boolean {
        val trimmed = code.trim()
        if (trimmed.isEmpty()) {
            return remove()
        }
        return try {
            PrivateFileWrites.write(file, cipher.seal(trimmed.toByteArray(Charsets.UTF_8)))
            true
        } catch (_: Exception) {
            false
        }
    }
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
