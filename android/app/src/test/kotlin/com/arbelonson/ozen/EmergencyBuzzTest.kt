package com.arbelonson.ozen

import android.app.NotificationManager
import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class EmergencyBuzzTest {
    private val all = NotificationManager.INTERRUPTION_FILTER_ALL
    private val priority = NotificationManager.INTERRUPTION_FILTER_PRIORITY

    @Test
    fun `with the ringer silent an emergency buzzes as an alarm, let through Do Not Disturb or not needing to be`() {
        assertTrue(Buzz.emergencyNeedsItsOwn(ringerSilent = true, channelImportance = NotificationManager.IMPORTANCE_DEFAULT, channelVibrates = true, passesDoNotDisturb = false, interruptionFilter = all))
        assertTrue(Buzz.emergencyNeedsItsOwn(ringerSilent = true, channelImportance = NotificationManager.IMPORTANCE_DEFAULT, channelVibrates = true, passesDoNotDisturb = true, interruptionFilter = priority))
    }

    @Test
    fun `with the ringer on the notification buzzes by itself, so there is no second buzz`() {
        assertFalse(Buzz.emergencyNeedsItsOwn(ringerSilent = false, channelImportance = NotificationManager.IMPORTANCE_DEFAULT, channelVibrates = true, passesDoNotDisturb = true, interruptionFilter = all))
    }

    @Test
    fun `buzzing turned off for Emergency alerts, or a Do Not Disturb they don't get through, is left alone`() {
        assertFalse(Buzz.emergencyNeedsItsOwn(ringerSilent = true, channelImportance = NotificationManager.IMPORTANCE_DEFAULT, channelVibrates = false, passesDoNotDisturb = true, interruptionFilter = all))
        assertFalse(Buzz.emergencyNeedsItsOwn(ringerSilent = true, channelImportance = NotificationManager.IMPORTANCE_DEFAULT, channelVibrates = true, passesDoNotDisturb = false, interruptionFilter = priority))
    }

    @Test
    fun `a silent ringer only needs a buzz for an audible importance level even when vibration is enabled`() {
        fun needsBuzz(importance: Int) = Buzz.emergencyNeedsItsOwn(
            ringerSilent = true,
            channelImportance = importance,
            channelVibrates = true,
            passesDoNotDisturb = false,
            interruptionFilter = all,
        )
        assertTrue(needsBuzz(NotificationManager.IMPORTANCE_DEFAULT))
        assertFalse(needsBuzz(NotificationManager.IMPORTANCE_LOW))
    }
}
