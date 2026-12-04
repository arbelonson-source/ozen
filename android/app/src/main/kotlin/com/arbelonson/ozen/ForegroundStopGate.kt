package com.arbelonson.ozen

internal class ForegroundStopGate {
    private var starting = false
    private var stopAsked = false

    @Synchronized
    fun started() {
        starting = true
        stopAsked = false
    }

    @Synchronized
    fun stopNow(): Boolean {
        if (!starting) return true
        stopAsked = true
        return false
    }

    @Synchronized
    fun reachedForeground(): Boolean {
        starting = false
        val stop = stopAsked
        stopAsked = false
        return stop
    }
}
