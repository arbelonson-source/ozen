package com.arbelonson.ozen

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import com.arbelonson.ozen.core.tr

/**
 * Keeps the app going while a recording is turned into text. A long
 * recording takes many minutes, and without a foreground service Android
 * freezes or ends the app soon after the screen locks or the person leaves.
 * It does no work itself: the notification is what asks Android to leave the
 * app alone, and it goes when the run ends. A partial wake lock, limited to
 * four hours and let go on every way out, keeps the processor going with the
 * screen off (WAKE_LOCK is a normal permission, already declared). It uses the data sync type the
 * model download already declares, so no new permission is needed.
 */
class TranscribeKeepAliveService : Service() {
    private var wake: RunWakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (wake == null) wake = RunWakeLock(partialWakeLock(this, "ozen:recording-transcription"))
        wake?.hold()
        val shown = notification(this)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, shown, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            } else {
                startForeground(NOTIFICATION_ID, shown)
            }
        } catch (_: SecurityException) {
            finish()
        } catch (_: IllegalStateException) {
            finish()
        }
        if (gate.reachedForeground()) finish()
        return START_NOT_STICKY
    }

    private fun finish() {
        wake?.release()
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        wake?.release()
        super.onDestroy()
    }

    /** Android 15 caps how long a data sync service may run in a day; the run goes on as it would without one. */
    override fun onTimeout(startId: Int, fgsType: Int) = finish()

    companion object {
        const val CHANNEL_ID = "recording-transcription"
        const val NOTIFICATION_ID = 4
        private val gate = ForegroundStopGate()

        /** False when Android refuses to start it from here (it throws, or answers with no service); the run then goes on without. */
        fun start(context: Context): Boolean =
            begin(gate) { context.startForegroundService(Intent(context, TranscribeKeepAliveService::class.java)) }

        internal fun begin(stops: ForegroundStopGate, launch: () -> Any?): Boolean {
            val held = stops.started()
            return try {
                if (launch() == null) {
                    stops.rejected(held)
                    false
                } else {
                    true
                }
            } catch (_: IllegalStateException) {
                stops.rejected(held)
                false
            } catch (_: SecurityException) {
                stops.rejected(held)
                false
            }
        }

        fun stop(context: Context) {
            if (gate.stopNow()) context.stopService(Intent(context, TranscribeKeepAliveService::class.java))
        }

        internal fun channel() = NotificationChannel(CHANNEL_ID, tr("המרת הקלטה לטקסט", "Transcribe a recording"), NotificationManager.IMPORTANCE_LOW)

        internal fun notification(context: Context): Notification {
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(channel())
            return Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle("Ozen")
                .setContentText(tr("ממירים את ההקלטה לטקסט", "Turning the recording into text"))
                .setContentIntent(PendingIntent.getActivity(context, 4, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE))
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .build()
        }
    }
}
