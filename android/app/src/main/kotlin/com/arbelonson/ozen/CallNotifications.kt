package com.arbelonson.ozen

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.graphics.drawable.Icon
import android.media.AudioAttributes
import android.media.RingtoneManager
import com.arbelonson.ozen.core.AlertVibration
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.IncomingCall
import com.arbelonson.ozen.core.SoundEvent

/**
 * A call while Ozen isn't in front. Android 14 keeps notifications that
 * open over the whole screen for apps the phone treats as its dialer or
 * alarm clock, behind a permission of its own, so this one doesn't try: a
 * locked phone buzzes and shows a notification, and Answer in it opens the
 * call alone over the lock screen (see [CallActivity]). It buzzes again and
 * again until the call is over: one buzz in a bag is easily missed.
 */
internal class CallNotifications(private val context: Context) {
    private val manager = context.getSystemService(NotificationManager::class.java)

    /** False when the phone won't show it: notifications for Ozen, or for its calls, are off. */
    fun ring(call: IncomingCall): Boolean {
        manager.createNotificationChannel(channel())
        if (!shown(context)) return false
        manager.notify(TAG, NOTIFICATION_ID, ringing(context, call))
        return true
    }

    fun missed(call: IncomingCall, at: Double) {
        manager.createNotificationChannel(channel())
        manager.notify(TAG, NOTIFICATION_ID, missed(context, call, at))
    }

    fun withdraw() = manager.cancel(TAG, NOTIFICATION_ID)

    companion object {
        const val CHANNEL_ID = "calls"
        const val TAG = "call"
        const val NOTIFICATION_ID = 5
        private const val OPEN = 21
        private const val ANSWER = 22
        private const val DECLINE = 23
        private const val HANG_UP = 24
        private const val SHOW = 25

        /** The computer rings for 45 seconds; this only clears a ring left behind by an app that was ended. */
        private const val RING_TIMEOUT_MILLIS = 60_000L
        private const val REST_MILLIS = 2_400L

        /** The urgent alerts' buzz with a rest after it, because the phone plays it over and over while it rings. */
        internal fun ringPattern(): LongArray = AlertVibration.pattern(SoundEvent.Importance.Critical).waveform().first + REST_MILLIS

        internal fun channel() = NotificationChannel(CHANNEL_ID, CallText.section, NotificationManager.IMPORTANCE_HIGH).apply {
            enableVibration(true)
            vibrationPattern = ringPattern()
            setSound(
                RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE),
                AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build(),
            )
        }

        /** Whether a call can be shown while Ozen is away; a seam for tests. */
        var shown: (Context) -> Boolean = { context ->
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.areNotificationsEnabled() && manager.getNotificationChannel(CHANNEL_ID)?.importance != NotificationManager.IMPORTANCE_NONE
        }

        internal fun ringing(context: Context, call: IncomingCall): Notification {
            fun base() = Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_listening)
                .setContentTitle(CallText.ringing)
                .setCategory(Notification.CATEGORY_CALL)
                .setContentIntent(show(context, call.id))
                .setOngoing(true)
                .setTimeoutAfter(RING_TIMEOUT_MILLIS)
                .addAction(action(CallText.decline, decline(context, call)).build())
                .addAction(action(CallText.answer, answer(context, call)).build())
            val note = CallTexts.who(call)
            return base()
                .setContentText(note)
                .setStyle(Notification.BigTextStyle().bigText(note))
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setPublicVersion(base().build())
                .build()
                .apply { flags = flags or Notification.FLAG_INSISTENT }
        }

        /** Takes the ring's place without a sound of its own: the ring has just had its say. */
        internal fun missed(context: Context, call: IncomingCall, at: Double): Notification {
            fun base() = Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_listening)
                .setContentTitle(CallText.missed)
                .setCategory(MISSED_CATEGORY)
                .setContentIntent(open(context))
                .setWhen((at * 1_000).toLong())
                .setShowWhen(true)
                .setAutoCancel(true)
                .setGroup(QUIET_GROUP)
                .setGroupAlertBehavior(Notification.GROUP_ALERT_SUMMARY)
            return base()
                .setContentText(CallTexts.who(call))
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setPublicVersion(base().build())
                .build()
        }

        private const val QUIET_GROUP = "calls-quiet"

        /** `Notification.CATEGORY_MISSED_CALL`, named only from Android 12. */
        private const val MISSED_CATEGORY = "missed_call"

        private fun action(title: String, intent: PendingIntent) = Notification.Action.Builder(null as Icon?, title, intent)

        private fun open(context: Context) =
            PendingIntent.getActivity(context, OPEN, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)

        internal fun show(context: Context, callId: String): PendingIntent =
            PendingIntent.getActivity(context, SHOW, CallActivity.show(context, callId), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

        private fun answer(context: Context, call: IncomingCall) =
            PendingIntent.getActivity(context, ANSWER, CallActivity.answer(context, call.id), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

        private fun decline(context: Context, call: IncomingCall) =
            PendingIntent.getBroadcast(context, DECLINE, CallActionReceiver.intent(context, CallActionReceiver.DECLINE, call.id), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

        internal fun hangUp(context: Context, callId: String): PendingIntent =
            PendingIntent.getBroadcast(context, HANG_UP, CallActionReceiver.intent(context, CallActionReceiver.HANG_UP, callId), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }
}

/** Decline and Hang up from the notification. Both only close something, so a locked phone may do them. */
class CallActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.getStringExtra(CALL_ID) ?: return
        val calls = (context.applicationContext as OzenApplication).captions.calls
        when (intent.action) {
            DECLINE -> calls.decline(id)
            HANG_UP -> calls.hangUp(id)
        }
    }

    companion object {
        const val DECLINE = "com.arbelonson.ozen.DECLINE_CALL"
        const val HANG_UP = "com.arbelonson.ozen.HANG_UP_CALL"
        private const val CALL_ID = "callId"

        fun intent(context: Context, action: String, callId: String): Intent =
            Intent(context, CallActionReceiver::class.java).setAction(action).putExtra(CALL_ID, callId)
    }
}
