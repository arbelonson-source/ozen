package com.arbelonson.ozen.core

class NetworkReturnReset(private val minimumGapSeconds: Double = 600.0) {
    private var lastResetAt: Double? = null
    private var progressed = false
    private var baseline = 0.0

    fun noteDownload(fraction: Double) {
        if (fraction > baseline) {
            baseline = fraction
            progressed = true
        } else if (fraction < baseline && !progressed) {
            baseline = fraction
        }
    }

    fun allows(now: Double): Boolean {
        val last = lastResetAt
        if (last != null && !progressed && now - last < minimumGapSeconds) return false
        lastResetAt = now
        progressed = false
        return true
    }

    fun clear() {
        lastResetAt = null
        progressed = false
        baseline = 0.0
    }
}
