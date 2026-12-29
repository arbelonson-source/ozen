package com.arbelonson.ozen.core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class SavingTroubleNoticeTest {
    @Test
    fun `English title and detail`() {
        Localization.withLanguage(UILanguage.English) {
            assertEquals("Saving on the phone failed", SavingTroubleNotice.title)
            assertTrue(SavingTroubleNotice.detail.contains("Settings → Storage"))
        }
    }

    @Test
    fun `the storage menu is the one this phone really has`() {
        Localization.withLanguage(UILanguage.English) {
            assertTrue(SavingTroubleNotice.detail.contains("Settings → Storage"))
            assertFalse(SavingTroubleNotice.detail.contains("iPhone"))
        }
    }

    @Test
    fun `nothing to say while every save works`() {
        val notice = SavingTroubleNotice()
        assertFalse(notice.shouldShow)
        notice.update(settingsFailed = false, historyFailed = false)
        assertFalse(notice.shouldShow)
        assertFalse(notice.isFailing)
    }

    @Test
    fun `either kind of failed save shows it`() {
        val settings = SavingTroubleNotice()
        settings.update(settingsFailed = true, historyFailed = false)
        assertTrue(settings.shouldShow)

        val history = SavingTroubleNotice()
        history.update(settingsFailed = false, historyFailed = true)
        assertTrue(history.shouldShow)
    }

    @Test
    fun `dismissed, it stays away while saving keeps failing`() {
        val notice = SavingTroubleNotice()
        notice.update(settingsFailed = false, historyFailed = true)
        notice.dismiss()
        assertFalse(notice.shouldShow)
        notice.update(settingsFailed = true, historyFailed = true)
        assertFalse(notice.shouldShow)
        assertTrue(notice.isFailing)
    }

    @Test
    fun `once saving works again, a new failure shows it again`() {
        val notice = SavingTroubleNotice()
        notice.update(settingsFailed = true, historyFailed = false)
        notice.dismiss()
        notice.update(settingsFailed = false, historyFailed = false)
        assertFalse(notice.shouldShow)
        notice.update(settingsFailed = false, historyFailed = true)
        assertTrue(notice.shouldShow)
    }

    @Test
    fun `put away, it comes back when a settings save worked and the next one failed before it looked`() {
        val notice = SavingTroubleNotice()
        notice.update(settingsFailed = true, historyFailed = false, settingsSavesThatWorked = 3)
        notice.dismiss()
        notice.update(settingsFailed = true, historyFailed = false, settingsSavesThatWorked = 3)
        assertFalse(notice.shouldShow)
        notice.update(settingsFailed = true, historyFailed = false, settingsSavesThatWorked = 4)
        assertTrue(notice.shouldShow)
        notice.dismiss()
        notice.update(settingsFailed = true, historyFailed = false)
        assertFalse(notice.shouldShow, "an update that says nothing about the saves counted as one that worked")
    }

    @Test
    fun `put away, a settings save that worked doesn't bring it back while conversations still can't be saved`() {
        val notice = SavingTroubleNotice()
        notice.update(settingsFailed = true, historyFailed = true, settingsSavesThatWorked = 0)
        notice.dismiss()
        notice.update(settingsFailed = true, historyFailed = true, settingsSavesThatWorked = 1)
        assertFalse(notice.shouldShow)
        assertTrue(notice.isFailing)
    }

    @Test
    fun `settings that can't be saved because their file can't be read right now are not blamed on a full phone`() {
        Localization.withLanguage(UILanguage.English) {
            val notice = SavingTroubleNotice()
            notice.update(settingsFailed = true, historyFailed = false, settingsUnreadable = true)
            assertTrue(notice.shouldShow)
            assertEquals(SavingTroubleNotice.unreadableSettingsDetail, notice.shownDetail)
            assertFalse(notice.shownDetail.contains("full"))
            assertTrue(notice.shownDetail.contains("can’t read its saved settings"))

            notice.update(settingsFailed = true, historyFailed = false)
            assertEquals(SavingTroubleNotice.detail, notice.shownDetail)

            notice.update(settingsFailed = true, historyFailed = true, settingsUnreadable = true)
            assertEquals(SavingTroubleNotice.detail, notice.shownDetail)

            notice.update(settingsFailed = false, historyFailed = true, settingsUnreadable = true)
            assertEquals(SavingTroubleNotice.detail, notice.shownDetail)
        }
    }

    @Test
    fun `settings that can't be read show it before anything is saved, with that reason, until a save gets through`() {
        Localization.withLanguage(UILanguage.English) {
            val notice = SavingTroubleNotice()
            notice.update(settingsFailed = false, historyFailed = false, settingsUnreadable = true)
            assertTrue(notice.isFailing)
            assertTrue(notice.shouldShow)
            assertEquals(SavingTroubleNotice.unreadableSettingsDetail, notice.shownDetail)

            notice.dismiss()
            notice.update(settingsFailed = true, historyFailed = false, settingsUnreadable = true)
            assertFalse(notice.shouldShow)

            notice.update(settingsFailed = false, historyFailed = false)
            assertFalse(notice.isFailing)
            notice.update(settingsFailed = false, historyFailed = false, settingsUnreadable = true)
            assertTrue(notice.shouldShow)

            notice.update(settingsFailed = false, historyFailed = true, settingsUnreadable = true)
            assertEquals(SavingTroubleNotice.detail, notice.shownDetail)
        }
    }

    @Test
    fun `settings that can't be read, with no save refused yet, are not called a failed save, in English or Hebrew - once a save is refused the old title comes back`() {
        Localization.withLanguage(UILanguage.English) {
            val notice = SavingTroubleNotice()
            notice.update(settingsFailed = false, historyFailed = false, settingsUnreadable = true)
            assertEquals("Saved settings can’t be read right now", notice.shownTitle)
            assertEquals(SavingTroubleNotice.unreadableSettingsDetail, notice.shownDetail)

            notice.update(settingsFailed = true, historyFailed = false, settingsUnreadable = true)
            assertEquals("Saving on the phone failed", notice.shownTitle)
            assertEquals(SavingTroubleNotice.unreadableSettingsDetail, notice.shownDetail)

            notice.update(settingsFailed = false, historyFailed = true, settingsUnreadable = true)
            assertEquals("Saving on the phone failed", notice.shownTitle)
            assertEquals(SavingTroubleNotice.detail, notice.shownDetail)

            notice.update(settingsFailed = true, historyFailed = false)
            assertEquals(SavingTroubleNotice.title, SavingTroubleNotice.titleFor(notice.onlyUnreadable))
        }
        Localization.withLanguage(UILanguage.Hebrew) {
            val notice = SavingTroubleNotice()
            notice.update(settingsFailed = false, historyFailed = false, settingsUnreadable = true)
            assertEquals("כרגע אי אפשר לקרוא את ההגדרות השמורות", notice.shownTitle)
        }
    }

    @Test
    fun `Dismissing a settings reset keeps later saving alerts visible`() {
        Localization.withLanguage(UILanguage.English) {
            val notice = SavingTroubleNotice()
            notice.update(settingsFailed = false, historyFailed = false, settingsWereReset = true)
            assertTrue(notice.shouldShow)
            assertFalse(notice.isFailing)
            assertEquals("Settings were reset", notice.shownTitle)
            assertEquals(
                "Ozen couldn’t open your saved settings. Check voices and alerts. Hidden voices may appear in captions again.",
                notice.shownDetail,
            )

            notice.update(settingsFailed = true, historyFailed = false, settingsWereReset = true)
            assertEquals(SavingTroubleNotice.title, notice.shownTitle)
            assertEquals(SavingTroubleNotice.detail, notice.shownDetail)
            notice.update(settingsFailed = false, historyFailed = false, settingsUnreadable = true, settingsWereReset = true)
            assertEquals(SavingTroubleNotice.unreadableSettingsTitle, notice.shownTitle)
            assertEquals(SavingTroubleNotice.unreadableSettingsDetail, notice.shownDetail)
            notice.dismiss()
            assertFalse(notice.shouldShow)

            notice.update(settingsFailed = false, historyFailed = false, settingsWereReset = true)
            assertTrue(notice.shouldShow)
            assertEquals(SavingTroubleNotice.resetTitle, notice.shownTitle)
            notice.dismiss()
            assertFalse(notice.shouldShow)
            notice.update(settingsFailed = false, historyFailed = false, settingsSavesThatWorked = 1, settingsWereReset = true)
            assertFalse(notice.shouldShow)

            notice.update(settingsFailed = true, historyFailed = false, settingsSavesThatWorked = 1, settingsWereReset = true)
            assertTrue(notice.shouldShow)
            assertEquals(SavingTroubleNotice.title, notice.shownTitle)
            notice.update(settingsFailed = false, historyFailed = false, settingsSavesThatWorked = 2, settingsWereReset = true)
            assertFalse(notice.shouldShow)
        }
        Localization.withLanguage(UILanguage.Hebrew) {
            assertEquals("ההגדרות אופסו", SavingTroubleNotice.resetTitle)
            assertEquals(
                "לא ניתן היה לפתוח את ההגדרות השמורות. כדאי לבדוק את הקולות וההתראות. ייתכן ששוב יופיעו כתוביות של קולות שהוסתרו.",
                SavingTroubleNotice.resetDetail,
            )
        }
    }

    @Test
    fun `the reason for settings that can't be read is said in Hebrew too`() {
        Localization.withLanguage(UILanguage.Hebrew) {
            assertTrue(SavingTroubleNotice.unreadableSettingsDetail.contains("לקרוא"))
            assertTrue(SavingTroubleNotice.unreadableSettingsDetail != SavingTroubleNotice.detail)
        }
    }

    @Test
    fun `settings that failed again while history also failed bring the card back once history saves again`() {
        val notice = SavingTroubleNotice()
        notice.update(settingsFailed = true, historyFailed = true, settingsSavesThatWorked = 0)
        notice.dismiss()
        notice.update(settingsFailed = true, historyFailed = true, settingsSavesThatWorked = 1)
        assertFalse(notice.shouldShow)
        notice.update(settingsFailed = true, historyFailed = false, settingsSavesThatWorked = 1)
        assertTrue(notice.shouldShow)
    }
}
