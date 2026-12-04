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

    fun waitLeft(now: Double): Double {
        val last = lastResetAt ?: return 0.0
        if (progressed) return 0.0
        return (minimumGapSeconds - (now - last)).coerceAtLeast(0.0)
    }

    fun allows(now: Double): Boolean {
        if (waitLeft(now) > 0.0) return false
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
