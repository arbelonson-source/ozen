package com.arbelonson.ozen

import com.arbelonson.ozen.NightStartCheck.Problem
import com.arbelonson.ozen.core.SoundAlertPreferences

class NightCheckLatch {
    private var muted = emptySet<String>()
    private var soundsOff = false
    private var lastOzenAlerts: Boolean? = null
    private var lastRinger: Problem? = null
    private var lastBlock: Problem? = null

    fun nightStart(on: Boolean) {
        if (!on) {
            muted = emptySet()
            soundsOff = false
            lastOzenAlerts = null
            lastRinger = null
            lastBlock = null
        }
    }

    fun newlyMuted(sounds: SoundAlertPreferences): Boolean {
        val now = NightAlerts.mutedDangers(sounds).map { it.identifier }.toSet()
        val worse = (!sounds.isEnabled && !soundsOff) || now.any { it !in muted }
        muted = now
        soundsOff = !sounds.isEnabled
        return worse
    }

    fun claim(ozenAlerts: Boolean = true, ringer: Problem? = null, found: List<Problem> = emptyList()): Boolean {
        val previous = lastOzenAlerts
        lastOzenAlerts = ozenAlerts
        val block = found.firstOrNull { it == Problem.NotificationsOff || it == Problem.RegularNotificationsOff }
        val worse = block != null && (lastBlock == null || (lastBlock != block && block == Problem.NotificationsOff))
        val changed = ringer != null && ringer != lastRinger && lastBlock != Problem.NotificationsOff
        lastBlock = block
        lastRinger = ringer
        return previous == null || (previous && !ozenAlerts) || worse || changed
    }
}
