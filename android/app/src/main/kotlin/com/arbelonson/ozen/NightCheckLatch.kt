package com.arbelonson.ozen

class NightCheckLatch {
    private var lastOzenAlerts: Boolean? = null

    fun nightStart(on: Boolean) {
        if (!on) lastOzenAlerts = null
    }

    fun claim(ozenAlerts: Boolean = true): Boolean {
        val previous = lastOzenAlerts
        lastOzenAlerts = ozenAlerts
        return previous == null || (previous && !ozenAlerts)
    }
}
