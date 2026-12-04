package com.arbelonson.ozen

class ShortcutChange {
    private var published: String? = null

    @Synchronized
    fun needsPublishing(signature: String): Boolean {
        if (published == signature) return false
        published = signature
        return true
    }

    @Synchronized
    fun failed() {
        published = null
    }

    fun publishResult(accepted: Boolean) {
        if (!accepted) failed()
    }
}
