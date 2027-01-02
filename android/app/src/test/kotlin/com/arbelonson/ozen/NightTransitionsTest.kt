package com.arbelonson.ozen

import android.media.AudioManager
import com.arbelonson.ozen.NightStartCheck.Problem.*
import com.arbelonson.ozen.core.SoundAlertPreferences
import kotlin.test.Test
import kotlin.test.assertTrue
import kotlin.test.assertFalse
import kotlin.test.assertEquals

class NightTransitionsTest {
    private data class Reading(
        val battery: Boolean = true, val bypass: Boolean = true, val emergency: Boolean = true,
        val regular: Boolean = true, val ozen: Boolean = true, val silent: Boolean = false,
        val sounds: SoundAlertPreferences = SoundAlertPreferences(),
    )

    @Test
    fun closedCards() {
        val ok = Reading()
        val dnd = ok.copy(bypass = false)
        val blocked = ok.copy(emergency = false)
        val all = blocked.copy(regular = false)
        val silent = ok.copy(silent = true)
        val battery = ok.copy(battery = false)
        val smoke = ok.copy(sounds = ok.sounds.withMuted("smoke_detector", true))
        val both = smoke.copy(sounds = smoke.sounds.withMuted("fire", true))
        val off = ok.copy(sounds = ok.sounds.copy(isEnabled = false))
        val cases = listOf(
            listOf(dnd to DoNotDisturb, blocked to EmergencyOff),
            listOf(all to NotificationsOff, all.copy(silent = true) to null, silent to PhoneSilent),
            listOf(blocked.copy(silent = true) to EmergencyOff, silent to PhoneSilent, silent to null),
            listOf(battery to Battery, dnd to DoNotDisturb, dnd to null),
            listOf(dnd to DoNotDisturb, battery to Battery, battery to null),
            listOf(dnd to DoNotDisturb, dnd.copy(ozen = false) to OffInOzen, dnd to null),
            listOf(silent to PhoneSilent, all.copy(silent = true) to NotificationsOff, silent to null),
            listOf(silent to PhoneSilent, all.copy(silent = true) to NotificationsOff, all to null, silent to PhoneSilent),
            listOf(smoke to Sounds, both to Sounds, smoke to null, ok to null, smoke to Sounds),
            listOf(off to Sounds, both.copy(sounds = both.sounds.copy(isEnabled = false)) to null, both to Sounds),
        )
        cases.forEachIndexed { index, steps ->
            val history = NightHistory()
            val actual = steps.map { (r, _) ->
                val found = NightStartCheck.reading(r.battery, r.bypass, r.emergency, r.emergency, r.regular,
                    ozenAlerts = r.ozen, ringerMode = if (r.silent) AudioManager.RINGER_MODE_SILENT else AudioManager.RINGER_MODE_NORMAL, sounds = r.sounds)
                history.refresh(found).also { history.dismiss() }
            }
            assertEquals(steps.map { listOfNotNull(it.second) }, actual, "case $index")
        }
    }

    @Test
    fun `sounds only handed over for a recording is not a night start`() {
        assertFalse(NightStartCheck.isNightStart(soundsOnly = true, pausedForRecording = true))
        assertTrue(NightStartCheck.isNightStart(soundsOnly = true, pausedForRecording = false))
        assertFalse(NightStartCheck.isNightStart(soundsOnly = false, pausedForRecording = false))
    }

    @Test
    fun openAndClosedCardsSurviveRecreationUntilTheNightEnds() {
        val history = NightHistory()
        val battery = NightStartCheck.reading(false, true, true, true)
        val both = NightStartCheck.reading(false, false, true, true)
        assertEquals(listOf(Battery), history.refresh(battery))
        history.dismiss()
        val restored = NightHistory().apply { restore(history.save()) }
        assertEquals(emptyList(), restored.refresh(battery))
        assertEquals(listOf(DoNotDisturb), restored.refresh(both))
        val open = NightHistory().apply { restore(restored.save()) }
        assertEquals(listOf(DoNotDisturb), open.refresh(both))
        open.presented()
        assertEquals(emptyList(), open.refresh(battery))
        open.dismiss()
        open.nightStart(false)
        assertEquals(listOf(Battery), open.refresh(battery))
    }

    @Test
    fun aWarningHiddenBeforeAnnouncementOrReadingReturns() {
        val history = NightHistory()
        fun read(enabled: Boolean) =
            history.refresh(NightStartCheck.reading(true, true, true, true, alarmsBuzz = false, ozenAlerts = enabled))
        assertEquals(listOf(EmergencyNoBuzz), read(true))
        assertEquals(listOf(OffInOzen), read(false))
        history.dismiss()
        assertEquals(listOf(EmergencyNoBuzz), read(true))
    }

    @Test
    fun aWarningHiddenAfterPresentationCountsAsSeenUntilItClears() {
        val history = NightHistory()
        fun read(enabled: Boolean, buzz: Boolean) =
            history.refresh(NightStartCheck.reading(true, true, true, true, alarmsBuzz = buzz, ozenAlerts = enabled))
        assertEquals(listOf(EmergencyNoBuzz), read(true, false))
        history.presented()
        assertEquals(listOf(OffInOzen), read(false, false))
        history.dismiss()
        assertEquals(emptyList(), read(true, false))
        assertEquals(listOf(OffInOzen), read(false, true))
        history.dismiss()
        assertEquals(emptyList(), read(false, false))
        assertEquals(listOf(EmergencyNoBuzz), read(true, false))
    }
}
