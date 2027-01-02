package com.arbelonson.ozen

import android.media.AudioManager
import com.arbelonson.ozen.NightStartCheck.Problem
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class NightRingerTest {
    private fun summary(mode: Int?) = Localization.withLanguage(UILanguage.English) {
        NightAlerts.summary(NightAlerts.openItems(true, true, true, ringerMode = mode))
    }

    private fun start(mode: Int?, ozen: Boolean = true, allowed: Boolean = true, emergency: Boolean = true) =
        NightStartCheck.reading(true, true, emergency, true, notificationsAllowed = allowed, ozenAlerts = ozen, ringerMode = mode).problems

    @Test
    fun silentIsASeparateCheckEvenWhenEmergencyAlertsBypassDoNotDisturb() {
        assertEquals("1 to check", summary(AudioManager.RINGER_MODE_SILENT))
        assertEquals(listOf(Problem.PhoneSilent), start(AudioManager.RINGER_MODE_SILENT))
        Localization.withLanguage(UILanguage.English) {
            assertTrue("phone is on silent" in NightStartCheck.text(Problem.PhoneSilent))
        }
        for (mode in listOf(AudioManager.RINGER_MODE_VIBRATE, AudioManager.RINGER_MODE_NORMAL)) {
            assertEquals("All set", summary(mode))
            assertEquals(emptyList(), start(mode))
        }
    }

    @Test
    fun anUnreadableRingerDoesNotClaimReadinessOrAssumeThePhoneIsSilent() {
        assertEquals("1 to check", summary(null))
        assertEquals(listOf(Problem.CheckRinger), start(null))
    }

    @Test
    fun aDisabledAlertTakesPriorityOverThePhoneRinger() {
        val silent = AudioManager.RINGER_MODE_SILENT
        assertEquals(listOf(Problem.OffInOzen), start(silent, ozen = false))
        assertEquals(listOf(Problem.RegularNotificationsOff, Problem.PhoneSilent), start(silent, allowed = false))
        assertEquals(listOf(Problem.EmergencySilent), start(silent, emergency = false))
    }

    @Test
    fun aDismissedSilentWarningReturnsOnlyAfterLeavingSilentMode() {
        val silent = start(AudioManager.RINGER_MODE_SILENT)
        val history = NightHistory()
        fun refresh(mode: Int) = history.refresh(NightStartCheck.reading(true, true, true, true, ringerMode = mode))
        assertEquals(silent, refresh(AudioManager.RINGER_MODE_SILENT))
        history.dismiss()
        assertEquals(emptyList(), refresh(AudioManager.RINGER_MODE_SILENT))
        assertEquals(emptyList(), refresh(AudioManager.RINGER_MODE_VIBRATE))
        assertEquals(silent, refresh(AudioManager.RINGER_MODE_SILENT))
    }
}
