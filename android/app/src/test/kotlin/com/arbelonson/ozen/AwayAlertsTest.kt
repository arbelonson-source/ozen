package com.arbelonson.ozen

import android.app.Notification
import com.arbelonson.ozen.core.AlertNotificationContent
import com.arbelonson.ozen.core.AlertVibration
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.BackgroundAlertPolicy
import com.arbelonson.ozen.core.BatteryWarning
import com.arbelonson.ozen.core.KeywordHit
import com.arbelonson.ozen.core.KeywordMatch
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.QuietHours
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.core.StoppedCaptionsNotice
import com.arbelonson.ozen.core.UILanguage
import java.io.File
import java.util.UUID
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class AwayAlertsTest {
    private val now = 1_800_000_000.0

    private fun hit(alert: UUID) = KeywordHit(segmentID = UUID.randomUUID(), match = KeywordMatch(alert, "סבתא", "סבתא", 0), timestamp = now)

    @Test
    fun `a word heard while the app is away notifies once in thirty seconds, never while it is in front`() {
        val grandma = UUID.randomUUID()
        val away = AwayAlerts()
        val settings = AppSettings.default
        Localization.withLanguage(UILanguage.English) {
            assertEquals(emptyList(), away.forWords(listOf(hit(grandma)), "Grandma, dinner is ready", appIsActive = true, settings, now, 0))
            val posted = away.forWords(listOf(hit(grandma)), "Grandma, dinner is ready", appIsActive = false, settings, now, 0)
            assertEquals(listOf("Said: Grandma"), posted.map { it.title })
            assertTrue(posted.single().body.contains("Grandma, dinner is ready"))
            assertEquals(emptyList(), away.forWords(listOf(hit(grandma)), "Grandma?", appIsActive = false, settings, now + 10, 0))
            assertEquals(1, away.forWords(listOf(hit(grandma)), "Grandma?", appIsActive = false, settings, now + 31, 0).size)
        }
    }

    @Test
    fun `nothing is posted with alerts off while the screen is off, or in quiet hours`() {
        val away = AwayAlerts()
        val off = AppSettings.default.also { it.notifyWhenInBackground = false }
        assertEquals(emptyList(), away.forWords(listOf(hit(UUID.randomUUID())), "Grandma", appIsActive = false, off, now, 0))
        val quiet = AppSettings.default.also { it.quietHours = QuietHours(isEnabled = true, startHour = 0, endHour = 0) }
        assertEquals(emptyList(), away.forWords(listOf(hit(UUID.randomUUID())), "Grandma", appIsActive = false, quiet, now, 0))
        assertEquals(1, away.forWords(listOf(hit(UUID.randomUUID())), "Grandma", appIsActive = false, AppSettings.default, now, 0).size)
    }

    @Test
    fun `sounds stay on Alerts when it passes Do Not Disturb or is hidden on a locked phone`() {
        assertTrue(AlertNotifier.staysOnAlerts(alertsPassDoNotDisturb = true, alertsOnLockScreen = null))
        assertTrue(AlertNotifier.staysOnAlerts(alertsPassDoNotDisturb = false, alertsOnLockScreen = Notification.VISIBILITY_SECRET))
        assertTrue(AlertNotifier.staysOnAlerts(alertsPassDoNotDisturb = false, alertsOnLockScreen = Notification.VISIBILITY_PRIVATE))
        assertFalse(AlertNotifier.staysOnAlerts(alertsPassDoNotDisturb = false, alertsOnLockScreen = -1_000))
        assertFalse(AlertNotifier.staysOnAlerts(alertsPassDoNotDisturb = false, alertsOnLockScreen = null))
    }

    private fun sound(identifier: String) = SoundAlert(event = SoundEventCatalog.event(identifier)!!, confidence = 0.9, timestamp = now)

    @Test
    fun `a sound heard while the app is away notifies, a smoke alarm even in quiet hours, nothing while it is in front`() {
        val quiet = AppSettings.default.also { it.quietHours = QuietHours(isEnabled = true, startHour = 0, endHour = 0) }
        Localization.withLanguage(UILanguage.English) {
            assertNull(AwayAlerts().forSound(sound("door_bell"), appIsActive = true, AppSettings.default, now, 0))
            val door = AwayAlerts().forSound(sound("door_bell"), appIsActive = false, AppSettings.default, now, 0)
            assertEquals("Doorbell", door?.title)
            assertEquals("Heard just now near the phone.", door?.body)
            assertNull(AwayAlerts().forSound(sound("door_bell"), appIsActive = false, quiet, now, 0))
            val smoke = AwayAlerts().forSound(sound("smoke_detector"), appIsActive = false, quiet, now, 0)
            assertEquals("Attention! Heard just now near the phone.", smoke?.body)
            val off = AppSettings.default.also { it.notifyWhenInBackground = false }
            assertNull(AwayAlerts().forSound(sound("smoke_detector"), appIsActive = false, off, now, 0))
        }
    }

    @Test
    fun `the phone's own buzz for an away alert matches what the channel plays`() {
        val smoke = AwayAlerts().forSound(sound("smoke_detector"), appIsActive = false, AppSettings.default, now, 0)!!
        val door = AwayAlerts().forSound(sound("door_bell"), appIsActive = false, AppSettings.default, now, 0)!!
        val word = AwayAlerts().forWords(listOf(hit(UUID.randomUUID())), "סבתא", appIsActive = false, AppSettings.default, now, 0).first()
        assertEquals(AlertVibration.pattern(SoundEvent.Importance.Critical), AwayAlerts.vibrationFor(smoke))
        assertEquals(AlertVibration.pattern(SoundEvent.Importance.High), AwayAlerts.vibrationFor(door))
        assertEquals(AlertVibration.keyword, AwayAlerts.vibrationFor(word))
    }

    @Test
    fun `the buzz to ignore is what the channel really plays, none when the user turned vibration off`() {
        val asked = AlertVibration.keyword
        assertNull(AlertNotifier.channelBuzz(shouldVibrate = false, pattern = asked.waveform().first, asked))
        assertEquals(asked.waveform().first.toList(), AlertNotifier.channelBuzz(true, asked.waveform().first, asked)?.waveform()?.first?.toList())
        val older = longArrayOf(0, 500, 200, 500)
        val played = AlertNotifier.channelBuzz(true, older, asked)
        assertEquals(older.toList(), played?.waveform()?.first?.toList())
        assertEquals(1.2, played?.totalSeconds ?: 0.0, 0.001)
        assertEquals(asked, AlertNotifier.channelBuzz(true, null, asked))
    }

    private fun statusNotices(): List<AlertNotificationContent> {
        val stopped = StoppedCaptionsNotice().update(StoppedCaptionsNotice.Cause.EndedByPhone, appIsActive = false, isEnabled = true)
        return listOf(
            BatteryWarning.Low(20).notificationContent,
            BatteryWarning.Critical(10).notificationContent,
            (stopped as StoppedCaptionsNotice.Update.Post).content,
        )
    }

    @Test
    fun `battery and captions stopped notices that buzz have that buzz ignored by sound recognition`() {
        for (content in statusNotices()) {
            assertEquals(AlertNotifier.CHANNEL_ID, AwayAlerts.channelFor(content))
            val buzz = AlertNotifier.channelBuzz(shouldVibrate = true, pattern = null, AwayAlerts.vibrationFor(content))
            val ignored = mutableListOf<AlertVibration>()
            assertTrue(AlertNotifier.Delivery(true, buzz).ignoringBuzz { ignored += it })
            assertEquals(listOf(AlertVibration.keyword), ignored)
        }
    }

    @Test
    fun `a notice that is not shown, or arrives without a buzz, leaves sound recognition alone`() {
        val ignored = mutableListOf<AlertVibration>()
        assertFalse(AlertNotifier.Delivery(false).ignoringBuzz { ignored += it })
        val silenced = AlertNotifier.buzzMuted(false, android.app.NotificationManager.INTERRUPTION_FILTER_ALL, ringerSilent = true)
        val buzz = AlertNotifier.channelBuzz(shouldVibrate = !silenced, pattern = null, AlertVibration.keyword)
        assertTrue(AlertNotifier.Delivery(true, buzz).ignoringBuzz { ignored += it })
        assertEquals(emptyList(), ignored)
    }

    @Test
    fun `no buzz is expected in do not disturb or with the ringer silent, unless the channel bypasses it`() {
        val all = android.app.NotificationManager.INTERRUPTION_FILTER_ALL
        val none = android.app.NotificationManager.INTERRUPTION_FILTER_NONE
        val unknown = android.app.NotificationManager.INTERRUPTION_FILTER_UNKNOWN
        assertEquals(false, AlertNotifier.buzzMuted(false, all, false))
        assertEquals(false, AlertNotifier.buzzMuted(false, unknown, false))
        assertEquals(true, AlertNotifier.buzzMuted(false, none, false))
        assertEquals(true, AlertNotifier.buzzMuted(false, all, true))
        assertEquals(false, AlertNotifier.buzzMuted(true, none, true))
    }

    @Test
    fun `urgent sounds count as coming through Do Not Disturb only while their channel can show them at all`() {
        val high = android.app.NotificationManager.IMPORTANCE_HIGH
        val off = android.app.NotificationManager.IMPORTANCE_NONE
        assertEquals(true, AlertNotifier.alarmsGetThrough(notificationsOn = true, importance = high, bypassesDnd = true))
        assertEquals(false, AlertNotifier.alarmsGetThrough(notificationsOn = true, importance = off, bypassesDnd = true))
        assertEquals(false, AlertNotifier.alarmsGetThrough(notificationsOn = false, importance = high, bypassesDnd = true))
        assertEquals(false, AlertNotifier.alarmsGetThrough(notificationsOn = true, importance = null, bypassesDnd = true))
        assertEquals(false, AlertNotifier.alarmsGetThrough(notificationsOn = true, importance = high, bypassesDnd = false))
    }

    @Test
    fun `a silenced Emergency channel does not count as coming through, or as on`() {
        val low = android.app.NotificationManager.IMPORTANCE_LOW
        val min = android.app.NotificationManager.IMPORTANCE_MIN
        val default = android.app.NotificationManager.IMPORTANCE_DEFAULT
        assertEquals(false, AlertNotifier.alarmsGetThrough(notificationsOn = true, importance = low, bypassesDnd = true))
        assertEquals(false, AlertNotifier.alarmsGetThrough(notificationsOn = true, importance = min, bypassesDnd = true))
        assertEquals(true, AlertNotifier.alarmsGetThrough(notificationsOn = true, importance = default, bypassesDnd = true))
        assertEquals(false, AlertNotifier.alarmsOn(notificationsOn = true, importance = low))
        assertEquals(false, AlertNotifier.alarmsOn(notificationsOn = true, importance = min))
        assertEquals(true, AlertNotifier.alarmsOn(notificationsOn = true, importance = default))
    }

    @Test
    fun `a quiet update only touches a notice that is still showing`() {
        assertTrue(AwayAlerts.isShowing(listOf(null, "captions-stopped"), "captions-stopped"))
        assertEquals(false, AwayAlerts.isShowing(listOf(null, "sound-1"), "captions-stopped"))
        assertEquals(false, AwayAlerts.isShowing(emptyList(), "captions-stopped"))
    }

    @Test
    fun `a revised notice keeps the time it first showed`() {
        val showing = listOf<Pair<String?, Long>>(null to 5L, "sound-1" to 7L, "captions-stopped" to 1_000L)
        assertEquals(1_000L, AwayAlerts.timeToShow(showing, "captions-stopped", now = 9_000L, revising = true))
    }

    @Test
    fun `a new notice gets the time of now`() {
        val showing = listOf<Pair<String?, Long>>("captions-stopped" to 1_000L)
        assertEquals(9_000L, AwayAlerts.timeToShow(showing, "captions-stopped", now = 9_000L, revising = false))
        assertEquals(9_000L, AwayAlerts.timeToShow(emptyList(), "captions-stopped", now = 9_000L, revising = true))
        assertEquals(9_000L, AwayAlerts.timeToShow(listOf<Pair<String?, Long>>("sound-1" to 7L), "captions-stopped", now = 9_000L, revising = true))
    }

    @Test
    fun `away, every sound buzzes as the shared table says it does on screen`() {
        val table = Json.parseToJsonElement(File(System.getProperty("ozen.fixtures"), "logic/alert-channels.json").readText(Charsets.UTF_8)).jsonObject
        val rows = table.getValue("rows").jsonArray.map { it.jsonObject }.filter { it.getValue("channel").jsonPrimitive.content == "vibration" }
        assertTrue(rows.size >= 4)
        val wrong = rows.mapNotNull { row ->
            val name = row.getValue("alert").jsonPrimitive.content
            val expected = row.getValue("expected").jsonObject.getValue("pulses").jsonPrimitive.int
            val away = AwayAlerts().forSound(sound(name), appIsActive = false, AppSettings.default, now, 0)!!
            val pulses = AwayAlerts.vibrationFor(away).pulses.size
            if (pulses == expected) null else "$name: table $expected pulses, away $pulses"
        }
        assertEquals(emptyList(), wrong)
    }

    @Test
    fun `the test alert, a doorbell, buzzes as a doorbell does`() {
        assertEquals(AlertVibration.pattern(SoundEvent.Importance.High), AwayAlerts.vibrationFor(BackgroundAlertPolicy.testNotification))
        assertEquals(AlertVibration.pattern(SoundEvent.Importance.Critical), AwayAlerts.vibrationFor(BackgroundAlertPolicy.nightTestNotification))
        assertEquals(AlertNotifier.ALARM_CHANNEL_ID, AwayAlerts.channelFor(BackgroundAlertPolicy.nightTestNotification))
    }

    @Test
    fun `sounds that buzz differently never share a channel, whose buzz the phone fixes once, nor do sounds and words`() {
        val away = SoundEventCatalog.events.map { AwayAlerts().forSound(SoundAlert(event = it, confidence = 0.9, timestamp = now), appIsActive = false, AppSettings.default, now, 0)!! } +
            AwayAlerts().forWords(listOf(hit(UUID.randomUUID())), "סבתא", appIsActive = false, AppSettings.default, now, 0)
        val buzzes = away.groupBy(AwayAlerts::channelFor).mapValues { (_, contents) -> contents.map(AwayAlerts::vibrationFor).distinct() }
        assertEquals(setOf("alarms", "sounds-important", "sounds-other", "alerts"), buzzes.keys)
        for ((channel, played) in buzzes) assertEquals(1, played.size, channel)
        assertEquals(4, buzzes.values.flatten().distinct().size)
    }
}
