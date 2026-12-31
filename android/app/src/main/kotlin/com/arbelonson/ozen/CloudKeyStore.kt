package com.arbelonson.ozen

import com.arbelonson.ozen.core.CloudKeyCheck
import com.arbelonson.ozen.core.CloudProvider
import java.io.File
import java.util.concurrent.ConcurrentHashMap

class CloudKeyStore(private val folder: File, private val cipher: CodeCipher, private val delete: (File) -> Boolean = { it.delete() }) {
    fun read(provider: CloudProvider): String? = sealedFile(provider).read()?.let { CloudKeyCheck.cleanedKey(it) }

    fun hasKey(provider: CloudProvider): Boolean = read(provider) != null

    fun save(key: String, provider: CloudProvider): Boolean {
        if (key.isBlank()) return remove(provider)
        val cleaned = CloudKeyCheck.cleanedKey(key) ?: return false
        return sealedFile(provider).save(cleaned)
    }

    fun remove(provider: CloudProvider) = sealedFile(provider).remove()

    private val stores = ConcurrentHashMap<CloudProvider, HomeServerCodeStore>()

    private fun sealedFile(provider: CloudProvider) = stores.getOrPut(provider) { HomeServerCodeStore(File(folder, provider.keychainService), cipher, delete = delete) }
}
