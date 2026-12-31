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
    private var silenceLimit = STARTUP_LOOKS
    var progress = 0
        private set

    fun handedOver(ids: List<String>) {
        this.ids = ids.toSet()
        silentLooks = 0
        silenceLimit = STARTUP_LOOKS
        progress++
        generation++
    }

    fun started(utteranceId: String) {
        if (utteranceId !in ids) return
        played = true
        progress++
        heardSpeech()
    }

    private fun heardSpeech() {
        silentLooks = 0
        silenceLimit = SILENT_LOOKS_TO_END
    }

    fun cutOff(engineSpeaks: Boolean, since: Int = progress): Boolean {
        if (since != progress || ids.isEmpty()) return false
        if (engineSpeaks) heardSpeech() else silentLooks++
        return silentLooks >= silenceLimit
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
        const val STARTUP_LOOKS = 5
        const val SILENT_LOOKS_TO_END = 2
    }
}
