package com.arbelonson.ozen

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.os.Build
import android.os.ParcelFileDescriptor
import android.provider.Settings
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AlertNotificationContent
import com.arbelonson.ozen.core.AlertVibration
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.BackgroundAlertPolicy
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import org.json.JSONArray
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

@RunWith(AndroidJUnit4::class)
class AwayAlertsDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val manager = context.getSystemService(NotificationManager::class.java)
    private val posted = mutableListOf<String>()

    @Before
    fun allowNotifications() {
        if (Build.VERSION.SDK_INT >= 33) instrumentation.uiAutomation.grantRuntimePermission(context.packageName, Manifest.permission.POST_NOTIFICATIONS)
    }

    @After
    fun takeThemAway() {
        for (tag in posted) manager.cancel(tag, 0)
    }

    @Test
    fun aDoorbellDuringAnAlarmShowsWithoutRequestingAnotherBuzz() {
        val notifier = AlertNotifier(context)
        val smoke = BackgroundAlertPolicy.nightTestNotification
        val door = BackgroundAlertPolicy.testNotification
        posted.addAll(listOf(smoke.identifier, door.identifier))
        assertNotNull(notifier.deliver(smoke).buzz)
        val delivery = notifier.deliver(door)
        assertTrue(delivery.posted)
        assertNull("doorbell requested a second buzz", delivery.buzz)
        val deadline = System.currentTimeMillis() + 5_000
        while (System.currentTimeMillis() < deadline) {
            val live = manager.activeNotifications.associate { it.tag to it.notification }
            val notice = live[door.identifier]
            if (notice != null && smoke.identifier in live) {
                assertEquals(Notification.GROUP_ALERT_SUMMARY, notice.groupAlertBehavior)
                assertNotNull(notice.group)
                return
            }
            Thread.sleep(50)
        }
        throw AssertionError("both notices should remain visible")
    }

    @Test
    fun anAlarmCanBuzzInPriorityModeWithoutAChannelBypass() {
        val smoke = BackgroundAlertPolicy.nightTestNotification
        posted += smoke.identifier
        shell("cmd notification allow_dnd ${context.packageName}")
        val before = manager.currentInterruptionFilter
        try {
            manager.setInterruptionFilter(NotificationManager.INTERRUPTION_FILTER_PRIORITY)
            val deadline = System.currentTimeMillis() + 5_000
            while (manager.currentInterruptionFilter != NotificationManager.INTERRUPTION_FILTER_PRIORITY && System.currentTimeMillis() < deadline) Thread.sleep(50)
            assertEquals(NotificationManager.INTERRUPTION_FILTER_PRIORITY, manager.currentInterruptionFilter)
            val delivery = AlertNotifier(context).deliver(smoke)
            assertFalse(manager.getNotificationChannel(AlertNotifier.ALARM_CHANNEL_ID).canBypassDnd())
            assertNotNull("missing priority alarm buzz", delivery.buzz)
        } finally {
            manager.setInterruptionFilter(before)
            shell("cmd notification disallow_dnd ${context.packageName}")
        }
    }

    private fun postedWhileAway(identifier: String): Notification {
        val now = System.currentTimeMillis() / 1_000.0
        val alert = SoundAlert(event = SoundEventCatalog.event(identifier)!!, confidence = 0.9, timestamp = now)
        val content = checkNotNull(AwayAlerts().forSound(alert, appIsActive = false, AppSettings.default, now, 0)) { "no notification for $identifier" }
        manager.cancel(content.identifier, 0)
        posted += content.identifier
        assertTrue("$identifier was not posted", AlertNotifier(context).post(content))
        val deadline = System.currentTimeMillis() + 5_000
        while (System.currentTimeMillis() < deadline) {
            manager.activeNotifications.firstOrNull { it.tag == content.identifier }?.let { return it.notification }
            Thread.sleep(100)
        }
        throw AssertionError("$identifier was never posted")
    }

    // The test alert waits 10 seconds for the phone to be locked; that wait
    // stopped while the processor slept, so the test came late or never.
    @Test
    fun theTestAlertKeepsThePhoneAwakeUntilItIsPosted() {
        val before = AlertNotifier.testLock
        val held = AtomicBoolean(false)
        val heldFor = AtomicLong(0)
        AlertNotifier.testLock = {
            object : TimedLock {
                override fun acquire(timeoutMillis: Long) {
                    heldFor.set(timeoutMillis)
                    held.set(true)
                }

                override fun release() = held.set(false)
            }
        }
        val content = BackgroundAlertPolicy.testNotification
        manager.cancel(content.identifier, 0)
        posted += content.identifier
        try {
            AlertNotifier(context).postTest(content)
            assertTrue("the phone was not kept awake for the wait", held.get())
            assertTrue("kept awake for only ${heldFor.get()} ms", heldFor.get() > AlertNotifier.TEST_DELAY_MILLIS)
            val deadline = System.currentTimeMillis() + AlertNotifier.TEST_DELAY_MILLIS + 5_000
            while (held.get() && System.currentTimeMillis() < deadline) Thread.sleep(100)
            assertFalse("the phone was kept awake after the test", held.get())
            assertNotNull("the test alert was never posted", manager.activeNotifications.firstOrNull { it.tag == content.identifier })
        } finally {
            AlertNotifier.testLock = before
        }
    }

    private fun hiddenTitle(title: String): String {
        val rows = JSONArray(instrumentation.context.assets.open("logic/hidden-alerts.json").bufferedReader().use { it.readText() })
        return (0 until rows.length()).map { rows.getJSONObject(it) }.single { it.getString("title") == title }.getString("hidden")
    }

    // On a phone that hides notification contents when locked, a smoke alarm
    // showed only "Ozen", like a doorbell or any other alert.
    @Test
    fun soundAlertsCanBeReadOnALockedPhone() = Localization.withLanguage(UILanguage.English) {
        for (identifier in listOf("door_bell", "smoke_detector")) {
            val notice = postedWhileAway(identifier)
            assertEquals(identifier, Notification.VISIBILITY_PUBLIC, notice.visibility)
            val title = checkNotNull(SoundEventCatalog.event(identifier)).name
            assertEquals(hiddenTitle(title), notice.extras.getCharSequence(Notification.EXTRA_TITLE).toString())
        }
    }

    // A word alert quotes the line, which can be private: a locked phone that
    // hides contents must hide both the word and the line.
    @Test
    fun aWordAlertHidesTheWordAndLineWhenPreviewsAreHidden() = Localization.withLanguage(UILanguage.English) {
        val content = AlertNotificationContent("keyword-DEVICE-TEST", "Said: Dana", "Dana, the test results came back", AlertNotifier.KEYWORDS_THREAD, false)
        manager.cancel(content.identifier, 0)
        posted += content.identifier
        assertTrue(AlertNotifier(context).post(content))
        val deadline = System.currentTimeMillis() + 5_000
        var notification: Notification? = null
        while (notification == null && System.currentTimeMillis() < deadline) {
            notification = manager.activeNotifications.firstOrNull { it.tag == content.identifier }?.notification
            if (notification == null) Thread.sleep(100)
        }
        checkNotNull(notification) { "the word alert was never posted" }
        assertEquals(Notification.VISIBILITY_PRIVATE, notification.visibility)
        val public = checkNotNull(notification.publicVersion) { "no lock-screen version" }
        assertEquals(content.title, notification.extras.getCharSequence(Notification.EXTRA_TITLE).toString())
        assertEquals(content.body, notification.extras.getCharSequence(Notification.EXTRA_TEXT).toString())
        val hidden = public.extras.getCharSequence(Notification.EXTRA_TITLE).toString()
        assertEquals(hiddenTitle(content.title), hidden)
        assertNull(public.extras.getCharSequence(Notification.EXTRA_BIG_TEXT))
        assertNull(public.extras.getCharSequence(Notification.EXTRA_TEXT))
        assertTrue("the lock-screen version hides when it was said", public.extras.getBoolean(Notification.EXTRA_SHOW_WHEN))
        assertEquals(notification.`when`, public.`when`)
    }

    // Android shows no time unless asked: a doorbell found on the lock screen
    // an hour later still read "Heard just now", with nothing saying when.
    @Test
    fun anAlertShowsTheTimeItWasHeard() {
        for (identifier in listOf("door_bell", "smoke_detector")) {
            val before = System.currentTimeMillis()
            val notification = postedWhileAway(identifier)
            assertTrue("$identifier hides its time", notification.extras.getBoolean(Notification.EXTRA_SHOW_WHEN))
            assertTrue("$identifier: ${notification.`when`} is not the moment it was posted", notification.`when` in (before - 1_000)..System.currentTimeMillis())
        }
    }

    @Test
    fun aSmokeAlarmHeardWhileTheAppIsAwayBuzzesAsLongAsInFrontAndComesThroughDoNotDisturbAsAnAlarm() {
        val smoke = postedWhileAway("smoke_detector")
        assertEquals(Notification.CATEGORY_ALARM, smoke.category)
        val channel = manager.getNotificationChannel(smoke.channelId)
        assertEquals(NotificationManager.IMPORTANCE_HIGH, channel.importance)
        assertArrayEquals(AlertVibration.pattern(SoundEvent.Importance.Critical).waveform().first, channel.vibrationPattern)

        val door = postedWhileAway("door_bell")
        assertNotEquals(Notification.CATEGORY_ALARM, door.category)
        assertEquals(AlertNotifier.IMPORTANT_SOUNDS_CHANNEL_ID, door.channelId)
        assertArrayEquals(AlertVibration.pattern(SoundEvent.Importance.High).waveform().first, manager.getNotificationChannel(door.channelId).vibrationPattern)
        val thunder = postedWhileAway("thunder")
        assertEquals(AlertNotifier.OTHER_SOUNDS_CHANNEL_ID, thunder.channelId)
        assertArrayEquals(AlertVibration.pattern(SoundEvent.Importance.Medium).waveform().first, manager.getNotificationChannel(thunder.channelId).vibrationPattern)
    }

    // Only the person can let a channel through Do Not Disturb, so a doorbell
    // moved to a new channel went silent at night after the update.
    @Test
    fun aDoorbellStaysOnTheAlertsThatPassDoNotDisturb() {
        shell("cmd notification allow_dnd ${context.packageName}")
        try {
            manager.deleteNotificationChannel(AlertNotifier.IMPORTANT_SOUNDS_CHANNEL_ID)
            manager.createNotificationChannel(AlertNotifier.alertsChannel().apply { setBypassDnd(true) })
            assertTrue(manager.getNotificationChannel(AlertNotifier.CHANNEL_ID).canBypassDnd())
            assertEquals(AlertNotifier.CHANNEL_ID, postedWhileAway("door_bell").channelId)
            assertNull(manager.getNotificationChannel(AlertNotifier.IMPORTANT_SOUNDS_CHANNEL_ID))
        } finally {
            manager.createNotificationChannel(AlertNotifier.alertsChannel().apply { setBypassDnd(false) })
            shell("cmd notification disallow_dnd ${context.packageName}")
        }
        assertEquals(AlertNotifier.IMPORTANT_SOUNDS_CHANNEL_ID, postedWhileAway("door_bell").channelId)
    }

    private fun shell(command: String) = ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes() }

    // An update must not make a phone ring that the person had made silent.
    @Test
    fun aSoundsChannelMadeByTheUpdateTakesOverHowTheAlertsWereSet() {
        val silenced = NotificationChannel("test-alerts", "Alerts", NotificationManager.IMPORTANCE_LOW).apply {
            setSound(null, null)
            enableVibration(false)
        }
        val quiet = AlertNotifier.soundsChannel(AlertNotifier.IMPORTANT_SOUNDS_CHANNEL_ID, silenced)
        assertEquals(NotificationManager.IMPORTANCE_LOW, quiet.importance)
        assertNull(quiet.sound)
        assertFalse(quiet.shouldVibrate())
        val fresh = AlertNotifier.soundsChannel(AlertNotifier.IMPORTANT_SOUNDS_CHANNEL_ID)
        assertEquals(NotificationManager.IMPORTANCE_HIGH, fresh.importance)
        assertTrue(fresh.shouldVibrate())
    }

    @Test
    fun aSmokeAlarmStillComesWithTheOrdinaryAlertsTurnedOffInThePhonesSettings() {
        val before = AlertNotifier.allowed
        try {
            AlertNotifier.allowed = { false }
            assertEquals(Notification.CATEGORY_ALARM, postedWhileAway("smoke_detector").category)
        } finally {
            AlertNotifier.allowed = before
        }
    }

    @Test
    fun theEmergencySettingsPageIsTheEmergencyChannelsOwnAndTheChannelIsThereBeforeAnyAlarm() {
        manager.deleteNotificationChannel(AlertNotifier.ALARM_CHANNEL_ID)
        val page = AlertNotifier.alarmSettings(context)
        assertEquals(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS, page.action)
        assertEquals(context.packageName, page.getStringExtra(Settings.EXTRA_APP_PACKAGE))
        assertEquals(AlertNotifier.ALARM_CHANNEL_ID, page.getStringExtra(Settings.EXTRA_CHANNEL_ID))
        assertNotNull(page.resolveActivity(context.packageManager))
        val channel = manager.getNotificationChannel(AlertNotifier.ALARM_CHANNEL_ID)
        assertEquals(NotificationManager.IMPORTANCE_HIGH, channel.importance)
        assertArrayEquals(AlertVibration.pattern(SoundEvent.Importance.Critical).waveform().first, channel.vibrationPattern)
        assertEquals(channel.canBypassDnd(), AlertNotifier.alarmsOverrideDoNotDisturb(context))
    }
}
