package com.arbelonson.ozen

import com.arbelonson.ozen.core.SoundAlertPreferences

class NightCheckLatch {
    private var muted = emptySet<String>()
    private var soundsOff = false
    private var lastOzenAlerts: Boolean? = null
    private var lastRinger: NightStartCheck.Problem? = null

    fun nightStart(on: Boolean) {
        if (!on) {
            muted = emptySet()
            soundsOff = false
            lastOzenAlerts = null
            lastRinger = null
        }
    }

    fun newlyMuted(sounds: SoundAlertPreferences): Boolean {
        val now = NightAlerts.mutedDangers(sounds).map { it.identifier }.toSet()
        val worse = (!sounds.isEnabled && !soundsOff) || now.any { it !in muted }
        muted = now
        soundsOff = !sounds.isEnabled
        return worse
    }

    fun claim(ozenAlerts: Boolean = true, ringer: NightStartCheck.Problem? = null): Boolean {
        val previous = lastOzenAlerts
        lastOzenAlerts = ozenAlerts
        val changed = ringer != null && ringer != lastRinger
        lastRinger = ringer
        return previous == null || (previous && !ozenAlerts) || changed
    }
}
