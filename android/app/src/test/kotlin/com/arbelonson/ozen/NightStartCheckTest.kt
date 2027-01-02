package com.arbelonson.ozen

import com.arbelonson.ozen.NightStartCheck.Problem
import kotlin.test.Test
import kotlin.test.assertEquals

class NightStartCheckTest {
    private fun found(battery: Boolean = true, dnd: Boolean = true, allowed: Boolean = true, postable: Boolean = true, notifications: Boolean = true, buzz: Boolean = true, ozen: Boolean = true) =
        NightStartCheck.reading(battery, dnd, allowed, postable, notifications, buzz, ozen).problems

    @Test
    fun ordinaryBlockKeepsEmergencyChecks() {
        assertEquals(listOf(Problem.RegularNotificationsOff, Problem.EmergencySilent), found(allowed = false, notifications = false))
        assertEquals(listOf(Problem.RegularNotificationsOff, Problem.EmergencyNoBuzz, Problem.DoNotDisturb), found(dnd = false, notifications = false, buzz = false))
    }

    @Test
    fun `nothing is wrong when all three are right`() {
        assertEquals(emptyList(), found())
    }

    @Test
    fun `each of the three problems is named`() {
        assertEquals(listOf(Problem.Battery), found(battery = false))
        assertEquals(listOf(Problem.DoNotDisturb), found(dnd = false))
        assertEquals(listOf(Problem.EmergencySilent), found(dnd = false, allowed = false, postable = true))
        assertEquals(listOf(Problem.EmergencyOff), found(dnd = false, allowed = false, postable = false))
    }

    @Test
    fun `battery and a muted channel come together, in that order`() {
        assertEquals(listOf(Problem.Battery, Problem.EmergencyOff), found(battery = false, dnd = false, allowed = false, postable = false))
    }

    @Test
    fun `all notifications off is its own problem, not a muted channel`() {
        assertEquals(listOf(Problem.NotificationsOff), found(dnd = false, allowed = false, postable = false, notifications = false))
    }

    @Test
    fun `alerts switched off in Ozen are named before what the phone does with them, and turning them on shows what is left`() {
        assertEquals(listOf(Problem.OffInOzen), found(ozen = false))
        assertEquals(listOf(Problem.Battery, Problem.OffInOzen), found(battery = false, notifications = false, ozen = false))
    }

    @Test
    fun `alerts that will not buzz are a problem, before Do Not Disturb`() {
        assertEquals(listOf(Problem.EmergencyNoBuzz), found(buzz = false))
        assertEquals(listOf(Problem.EmergencyNoBuzz, Problem.DoNotDisturb), found(dnd = false, buzz = false))
        assertEquals(listOf(Problem.EmergencySilent), found(dnd = false, allowed = false, buzz = false))
    }

    @Test
    fun `the no-buzz card uses the caption screen words`() {
        com.arbelonson.ozen.core.Localization.withLanguage(com.arbelonson.ozen.core.UILanguage.English) {
            val text = NightStartCheck.text(Problem.EmergencyNoBuzz)
            assertEquals(EmergencyChannelNotice.detail(EmergencyChannelNotice.Warning.NoBuzz), text)
        }
    }
}
