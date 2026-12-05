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

    fun publishIfNeeded(signature: String, present: () -> Boolean, publish: () -> Boolean) {
        val changed = needsPublishing(signature)
        if (changed || !present()) publishResult(publish())
    }
}
