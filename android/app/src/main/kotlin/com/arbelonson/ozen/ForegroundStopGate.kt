package com.arbelonson.ozen

internal class ForegroundStopGate {
    private var pending = 0
    private var stopAsked = false

    @Synchronized
    fun started(): Boolean {
        val held = stopAsked
        pending++
        stopAsked = false
        return held
    }

    @Synchronized
    fun rejected(heldBefore: Boolean) {
        if (pending > 0) pending--
        stopAsked = pending > 0 && (heldBefore || stopAsked)
    }

    @Synchronized
    fun stopNow(): Boolean {
        if (pending == 0) return true
        stopAsked = true
        return false
    }

    @Synchronized
    fun reachedForeground(): Boolean {
        if (pending > 0) pending--
        val stop = stopAsked
        if (pending == 0) stopAsked = false
        return stop
    }
}
