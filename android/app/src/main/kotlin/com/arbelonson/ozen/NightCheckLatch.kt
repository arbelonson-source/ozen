package com.arbelonson.ozen

class NightCheckLatch {
    private var lastOzenAlerts: Boolean? = null
    private var lastRinger: NightStartCheck.Problem? = null

    fun nightStart(on: Boolean) {
        if (!on) {
            lastOzenAlerts = null
            lastRinger = null
        }
    }

    fun claim(ozenAlerts: Boolean = true, ringer: NightStartCheck.Problem? = null): Boolean {
        val previous = lastOzenAlerts
        lastOzenAlerts = ozenAlerts
        val changed = ringer != null && ringer != lastRinger
        lastRinger = ringer
        return previous == null || (previous && !ozenAlerts) || changed
    }
}
