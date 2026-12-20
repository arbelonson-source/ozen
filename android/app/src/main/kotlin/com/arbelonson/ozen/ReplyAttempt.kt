package com.arbelonson.ozen

internal class ReplyAttempt {
    enum class Failure { Ignore, Retry, GiveUp }

    var ids: Set<String> = emptySet()
        private set
    var generation = 0
        private set
    private var retried = false

    fun handedOver(ids: List<String>) {
        this.ids = ids.toSet()
        generation++
    }

    fun failed(utteranceId: String): Failure {
        if (utteranceId !in ids) return Failure.Ignore
        ids = emptySet()
        generation++
        if (retried) return Failure.GiveUp
        retried = true
        return Failure.Retry
    }
}
