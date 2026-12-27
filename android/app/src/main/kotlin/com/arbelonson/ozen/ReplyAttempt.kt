package com.arbelonson.ozen

internal class ReplyAttempt {
    enum class Failure { Ignore, Retry, GiveUp }

    var ids: Set<String> = emptySet()
        private set
    var generation = 0
        private set
    private var retried = false
    private var played = false
    private var silentLooks = 0

    fun handedOver(ids: List<String>) {
        this.ids = ids.toSet()
        silentLooks = 0
        generation++
    }

    fun started(utteranceId: String) {
        if (utteranceId in ids) played = true
    }

    fun cutOff(engineSpeaks: Boolean): Boolean {
        silentLooks = if (engineSpeaks) 0 else silentLooks + 1
        return silentLooks >= SILENT_LOOKS_TO_END
    }

    fun failed(utteranceId: String): Failure {
        if (utteranceId !in ids) return Failure.Ignore
        ids = emptySet()
        generation++
        if (played || retried) return Failure.GiveUp
        retried = true
        return Failure.Retry
    }

    private companion object {
        const val SILENT_LOOKS_TO_END = 2
    }
}
