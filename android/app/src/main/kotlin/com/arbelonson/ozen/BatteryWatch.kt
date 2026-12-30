package com.arbelonson.ozen

import com.arbelonson.ozen.core.BatteryAdvisor
import com.arbelonson.ozen.core.BatteryWarning

class BatteryWatch(
    private val show: (BatteryWarning?, Boolean) -> Unit,
    private val warned: (BatteryWarning) -> Unit,
    private val withdraw: () -> Unit = {},
) {
    private val advisor = BatteryAdvisor()
    private var listening = false
    private var pluggedIn = false
    private var dismissed = false

    fun dismiss() {
        dismissed = true
        show(null, false)
    }

    fun listeningChanged(now: Boolean): Boolean {
        if (now == listening) return false
        listening = now
        if (!now) {
            show(null, false)
            withdraw()
        }
        return now
    }

    fun reading(level: Float?, pluggedIn: Boolean, listening: Boolean) {
        if (pluggedIn && !this.pluggedIn) withdraw()
        this.pluggedIn = pluggedIn
        listeningChanged(listening)
        if (!listening) return
        val warning = advisor.update(level, pluggedIn)
        if (warning != null) dismissed = false
        show(if (dismissed) null else advisor.current, warning != null)
        warning?.let(warned)
    }
}
