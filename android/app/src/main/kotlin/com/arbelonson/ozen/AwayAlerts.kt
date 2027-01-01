package com.arbelonson.ozen

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import com.arbelonson.ozen.core.AlertBuzzGuard
import com.arbelonson.ozen.core.AlertNotificationContent
import com.arbelonson.ozen.core.AlertVibration
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.BackgroundAlertPolicy
import com.arbelonson.ozen.core.KeywordHit
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.core.tr

class AwayAlerts(private val policy: BackgroundAlertPolicy = BackgroundAlertPolicy()) {
    fun forWords(
        hits: List<KeywordHit>,
        line: String,
        appIsActive: Boolean,
        settings: AppSettings,
        now: Double,
        utcOffsetSeconds: Int,
    ): List<AlertNotificationContent> {
        policy.isEnabled = settings.notifyWhenInBackground
        policy.quietHours = settings.quietHours
        return hits.mapNotNull { policy.notification(it, line, appIsActive, now, utcOffsetSeconds) }
    }

    fun forSound(alert: SoundAlert, appIsActive: Boolean, settings: AppSettings, now: Double, utcOffsetSeconds: Int): AlertNotificationContent? {
        policy.isEnabled = settings.notifyWhenInBackground
        policy.quietHours = settings.quietHours
        return policy.notification(alert, appIsActive, now, utcOffsetSeconds)
    }

    fun takePostedIdentifiers(): List<String> = policy.takePostedIdentifiers()

    companion object {
        /** The notice with this identifier is among the notification tags still in the shade. */
        /**
         * The time a notice carries in its header: a revision of one still
         * showing keeps the time it first had, since the notice only has its
         * words brought up to date; anything else is stamped now.
         */
        fun timeToShow(active: List<Pair<String?, Long>>, identifier: String, now: Long, revising: Boolean): Long =
            if (revising) active.firstOrNull { it.first == identifier }?.second ?: now else now

        fun isShowing(activeTags: List<String?>, identifier: String): Boolean = identifier in activeTags

        /** A sound buzzes away as it does on screen, so the hand tells a doorbell from a name; everything else buzzes as a word does. */
        fun vibrationFor(content: AlertNotificationContent): AlertVibration = content.importance?.let(AlertVibration::pattern) ?: AlertVibration.keyword

        /**
         * The phone fixes a channel's buzz when the channel is made, so every
         * buzz has a channel of its own: urgent sounds, important ones
         * (doorbell, baby), the rest, and words with Ozen's own notices.
         */
        fun channelFor(content: AlertNotificationContent): String = when (content.importance) {
            SoundEvent.Importance.Critical -> AlertNotifier.ALARM_CHANNEL_ID
            SoundEvent.Importance.High -> AlertNotifier.IMPORTANT_SOUNDS_CHANNEL_ID
            SoundEvent.Importance.Medium, SoundEvent.Importance.Low -> AlertNotifier.OTHER_SOUNDS_CHANNEL_ID
            null -> AlertNotifier.CHANNEL_ID
        }
    }
}

class AlertNotifier(private val context: Context) {
    internal val buzzGuard = AlertBuzzGuard { SystemClock.elapsedRealtime() / 1_000.0 }

    fun post(content: AlertNotificationContent): Boolean = deliver(content).posted

    /**
     * Changes the words of a notice that is still showing, with no sound, buzz
     * or heads-up. One she swiped away is not brought back; that counts as done.
     */
    fun revise(content: AlertNotificationContent): Boolean {
        val showing = context.getSystemService(NotificationManager::class.java).activeNotifications
        if (!AwayAlerts.isShowing(showing.map { it.tag }, content.identifier)) return true
        return deliver(content, quiet = true, showing = showing.map { it.tag to it.notification.`when` }).posted
    }

    /**
     * Changes the words of a notice that is still showing and alerts again,
     * keeping the time it first had. One she swiped away is not brought back.
     */
    fun realert(content: AlertNotificationContent): Delivery {
        val showing = context.getSystemService(NotificationManager::class.java).activeNotifications
        if (!AwayAlerts.isShowing(showing.map { it.tag }, content.identifier)) return Delivery(true)
        return deliver(content, showing = showing.map { it.tag to it.notification.`when` }, keepTime = true)
    }

    class Delivery(val posted: Boolean, val buzz: AlertVibration? = null) {
        fun ignoringBuzz(ignoreSounds: (AlertVibration) -> Unit): Boolean {
            buzz?.let(ignoreSounds)
            return posted
        }
    }

    fun deliver(content: AlertNotificationContent, quiet: Boolean = false, showing: List<Pair<String?, Long>> = emptyList(), keepTime: Boolean = quiet): Delivery {
        val manager = context.getSystemService(NotificationManager::class.java)
        val alerts = manager.getNotificationChannel(CHANNEL_ID)
        val own = AwayAlerts.channelFor(content)
        val channelId = if (own != ALARM_CHANNEL_ID && manager.getNotificationChannel(own) == null && staysOnAlerts(alerts?.canBypassDnd() == true, alerts?.lockscreenVisibility)) CHANNEL_ID else own
        val alarm = channelId == ALARM_CHANNEL_ID
        val vibration = AwayAlerts.vibrationFor(content)
        // Alerts turned off in the phone's settings turns the sounds' own
        // channels off with it, as when they all went through that one.
        val shown = if (alarm) alarmsPostable(context) else allowed(context) && manager.getNotificationChannel(channelId)?.importance != NotificationManager.IMPORTANCE_NONE
        if (!shown) return Delivery(false)
        val channel = when (channelId) {
            ALARM_CHANNEL_ID -> alarmChannel()
            CHANNEL_ID -> alertsChannel(vibration)
            else -> manager.getNotificationChannel(channelId) ?: soundsChannel(channelId, alerts)
        }
        manager.createNotificationChannel(channel)
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        // The saved word is in the title and the sentence is in the body.
        val words = content.threadIdentifier == KEYWORDS_THREAD
        // The time it was heard, in the header: Android leaves it out unless
        // asked, so a doorbell found on the lock screen an hour later still
        // read "Heard just now", and an old alarm looked like a new one.
        val heard = AwayAlerts.timeToShow(showing, content.identifier, System.currentTimeMillis(), revising = keepTime)
        // OnlyAlertOnce silences updates, not a new doorbell. These notices
        // are group children, so Android can show one without alerting.
        val protectAlarm = !alarm && !buzzGuard.mayBuzz(SoundEvent.Importance.Critical)
        val notification = Notification.Builder(context, channel.id)
            .setWhen(heard)
            .setShowWhen(true)
            .apply { if (alarm) setCategory(Notification.CATEGORY_ALARM) }
            .setSmallIcon(R.drawable.ic_listening)
            .setContentTitle(content.title)
            .setContentText(content.body)
            .setStyle(Notification.BigTextStyle().bigText(content.body))
            .setGroup(content.threadIdentifier)
            .apply { if (protectAlarm) setGroupAlertBehavior(Notification.GROUP_ALERT_SUMMARY) }
            .setContentIntent(open)
            .setAutoCancel(true)
            .setOnlyAlertOnce(quiet)
            .setVisibility(if (words) Notification.VISIBILITY_PRIVATE else Notification.VISIBILITY_PUBLIC)
            .apply {
                if (words) {
                    setPublicVersion(
                        Notification.Builder(context, channel.id)
                            .setWhen(heard)
                            .setShowWhen(true)
                            .setSmallIcon(R.drawable.ic_listening)
                            .setContentTitle(tr("נאמרה מילה מהרשימה שלך", "A word from your list was spoken"))
                            .build(),
                    )
                }
            }
            .build()
        manager.notify(content.identifier, 0, notification)
        if (quiet || protectAlarm) return Delivery(true)
        val playing = manager.getNotificationChannel(channel.id) ?: channel
        val filter = manager.currentInterruptionFilter
        val silent = context.getSystemService(AudioManager::class.java)?.ringerMode == AudioManager.RINGER_MODE_SILENT
        // Android can allow the alarm category independently of channel
        // bypass. Only the existing vibration lookalikes need filtering.
        val mayPass = alarm && (filter == NotificationManager.INTERRUPTION_FILTER_ALARMS ||
            filter == NotificationManager.INTERRUPTION_FILTER_PRIORITY)
        // Priority mode can itself silence the ringer. With an explicit
        // bypass and a silent ringer, CaptionSession plays its own alarm.
        val bypass = playing.canBypassDnd()
        val vibrating = playing.shouldVibrate() && EmergencyChannelNotice.loud(playing.importance) &&
            ((mayPass && !bypass) || (!silent && !buzzMuted(bypass, filter, silent)))
        val buzz = channelBuzz(vibrating, playing.vibrationPattern, vibration)
        if (alarm && buzz != null) buzzGuard.started(SoundEvent.Importance.Critical, buzz)
        return Delivery(true, buzz)
    }

    fun withdraw(identifier: String) {
        context.getSystemService(NotificationManager::class.java).cancel(identifier, 0)
    }

    fun withdrawAwayAlerts() {
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.activeNotifications
            .filter { BackgroundAlertPolicy.isAwayAlertTag(it.tag) }
            .forEach { manager.cancel(it.tag, it.id) }
    }

    /**
     * Posts the test alert after the 10 seconds she has to lock the phone.
     * That wait counts only while the processor is awake, and a locked phone
     * on battery soon sleeps, so the test came late or not at all and she
     * could decide alerts don't work. A short wake lock keeps it on time.
     */
    fun postTest(content: AlertNotificationContent = BackgroundAlertPolicy.testNotification) {
        val lock = testLock(context)
        lock.acquire(TEST_DELAY_MILLIS + TEST_LOCK_SPARE_MILLIS)
        Handler(Looper.getMainLooper()).postDelayed({
            try {
                post(content)
            } finally {
                lock.release()
            }
        }, TEST_DELAY_MILLIS)
    }

    companion object {
        const val CHANNEL_ID = "alerts"
        const val ALARM_CHANNEL_ID = "alarms"
        const val IMPORTANT_SOUNDS_CHANNEL_ID = "sounds-important"
        const val OTHER_SOUNDS_CHANNEL_ID = "sounds-other"
        const val SOUNDS_THREAD = "sounds"
        const val KEYWORDS_THREAD = "keywords"
        const val TEST_DELAY_MILLIS = 10_000L
        const val TEST_LOCK_SPARE_MILLIS = 5_000L

        var testLock: (Context) -> TimedLock = { partialWakeLock(it, "ozen:test-alert") }

        fun buzzMuted(canBypassDnd: Boolean, interruptionFilter: Int, ringerSilent: Boolean): Boolean {
            if (canBypassDnd) return false
            val quiet = interruptionFilter != NotificationManager.INTERRUPTION_FILTER_ALL &&
                interruptionFilter != NotificationManager.INTERRUPTION_FILTER_UNKNOWN
            return quiet || ringerSilent
        }

        fun channelBuzz(shouldVibrate: Boolean, pattern: LongArray?, requested: AlertVibration): AlertVibration? {
            if (!shouldVibrate) return null
            if (pattern == null || pattern.size < 2) return requested
            val pulses = mutableListOf<AlertVibration.Pulse>()
            var at = 0.0
            for (i in pattern.indices step 2) {
                val start = at + pattern[i] / 1_000.0
                val length = (pattern.getOrNull(i + 1) ?: 0L) / 1_000.0
                if (length > 0) pulses += AlertVibration.Pulse(start, length, 1f, 1f)
                at = start + length
            }
            return AlertVibration(pulses)
        }

        fun alertsChannel(vibration: AlertVibration = AlertVibration.pattern(SoundEvent.Importance.Medium)): NotificationChannel =
            NotificationChannel(CHANNEL_ID, tr("התראות", "Alerts"), NotificationManager.IMPORTANCE_HIGH).apply {
                enableVibration(true)
                vibrationPattern = vibration.waveform().first
            }

        /**
         * A new channel can't take over that the person let Alerts through
         * Do Not Disturb or hid it on a locked phone: Android leaves both to
         * the person alone. A doorbell that used to come at night would go
         * silent, so with either set the sounds stay on Alerts.
         */
        fun staysOnAlerts(alertsPassDoNotDisturb: Boolean, alertsOnLockScreen: Int?): Boolean =
            alertsPassDoNotDisturb || alertsOnLockScreen == Notification.VISIBILITY_SECRET || alertsOnLockScreen == Notification.VISIBILITY_PRIVATE

        /**
         * The channel of the sounds that aren't urgent. These used to go
         * through Alerts: when first made, one takes over how loud the person
         * set [alerts] in the phone's settings, so what they silenced there
         * doesn't start to ring again. On a channel already made, Android
         * keeps the person's own choices and takes only the name.
         */
        fun soundsChannel(id: String, alerts: NotificationChannel? = null): NotificationChannel {
            val important = id == IMPORTANT_SOUNDS_CHANNEL_ID
            val name = if (important) {
                tr("חשוב: צלצול בדלת, דפיקה בדלת, בכי של תינוק", "Important: doorbell, knock at the door, baby crying")
            } else {
                tr("צליל אחר בבית", "Other sound at home")
            }
            return NotificationChannel(id, name, alerts?.importance ?: NotificationManager.IMPORTANCE_HIGH).apply {
                if (alerts != null) setSound(alerts.sound, alerts.audioAttributes)
                vibrationPattern = AlertVibration.pattern(if (important) SoundEvent.Importance.High else SoundEvent.Importance.Medium).waveform().first
                enableVibration(alerts?.shouldVibrate() ?: true)
            }
        }

        fun alarmChannel(): NotificationChannel =
            NotificationChannel(ALARM_CHANNEL_ID, tr("חירום", "Emergency"), NotificationManager.IMPORTANCE_HIGH).apply {
                enableVibration(true)
                vibrationPattern = AlertVibration.pattern(SoundEvent.Importance.Critical).waveform().first
            }

        /**
         * The phone's own page for the Emergency channel, where it can be
         * let through Do Not Disturb (an app can't do that for itself). The
         * channel is made first, so the page is there before any alarm.
         */
        fun alarmSettings(context: Context): Intent {
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(alarmChannel())
            return Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                .putExtra(Settings.EXTRA_CHANNEL_ID, ALARM_CHANNEL_ID)
        }

        var alarmsOverrideDoNotDisturb: (Context) -> Boolean = { context ->
            val manager = context.getSystemService(NotificationManager::class.java)
            val channel = manager.getNotificationChannel(ALARM_CHANNEL_ID)
            alarmsGetThrough(manager.areNotificationsEnabled(), channel?.importance, channel?.canBypassDnd() == true, channel?.sound != null, channel?.shouldVibrate() != false)
        }

        /**
         * The phone keeps a channel's Do Not Disturb setting after the channel
         * itself is turned off, and a silenced channel makes no sound or buzz
         * either: urgent sounds come through only while the channel is loud.
         */
        fun alarmsGetThrough(notificationsOn: Boolean, importance: Int?, bypassesDnd: Boolean, hasSound: Boolean = true, vibrates: Boolean = true): Boolean =
            notificationsOn && importance != null && EmergencyChannelNotice.loud(importance, hasSound, vibrates) && bypassesDnd

        var openAlarmSettings: (Context) -> Unit = { context -> context.startActivity(alarmSettings(context)) }

        /**
         * Whether the phone sounds Ozen's Emergency alerts: shown, and not
         * set to silent. A channel not made yet counts as on:
         * [alarmSettings] makes it on.
         */
        fun alarmsOn(notificationsOn: Boolean, importance: Int?, hasSound: Boolean = true, vibrates: Boolean = true): Boolean =
            notificationsOn && EmergencyChannelNotice.loud(importance, hasSound, vibrates)

        var alarmsAllowed: (Context) -> Boolean = { context ->
            val manager = context.getSystemService(NotificationManager::class.java)
            val channel = manager.getNotificationChannel(ALARM_CHANNEL_ID)
            alarmsOn(manager.areNotificationsEnabled(), channel?.importance, channel?.sound != null, channel?.shouldVibrate() != false)
        }

        /** A silent alarm is still posted, so it can be seen; only a blocked channel drops it. */
        var alarmsPostable: (Context) -> Boolean = { context ->
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.areNotificationsEnabled() && manager.getNotificationChannel(ALARM_CHANNEL_ID)?.importance != NotificationManager.IMPORTANCE_NONE
        }

        var importantChannelImportance: (Context) -> Int? = { context ->
            context.getSystemService(NotificationManager::class.java).getNotificationChannel(IMPORTANT_SOUNDS_CHANNEL_ID)?.importance
        }

        var emergencyWarning: (Context, Boolean, Boolean) -> EmergencyChannelNotice.Warning = { context, soundAlertsOn, awayBannerShowing ->
            val manager = context.getSystemService(NotificationManager::class.java)
            val channel = manager.getNotificationChannel(ALARM_CHANNEL_ID)
            EmergencyChannelNotice.warning(soundAlertsOn, awayBannerShowing, manager.areNotificationsEnabled(), channel?.importance, channel?.sound != null, channel?.shouldVibrate() != false)
        }

        var allowed: (Context) -> Boolean = { context ->
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.areNotificationsEnabled() && manager.getNotificationChannel(CHANNEL_ID)?.importance != NotificationManager.IMPORTANCE_NONE
        }
    }
}
