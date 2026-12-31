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
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.errorGuardedScope
import com.arbelonson.ozen.core.tr
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Keeps the app going while a speech model chosen in Settings downloads. Out
 * of sight, Android freezes the app and cuts its network, so a model of a few
 * hundred megabytes stalled as soon as the person left Settings. A notification
 * is what asks Android not to; it goes when the download is over or given
 * up on, and stays while it waits for its next try, for Wi-Fi, or for a
 * connection.
 */
class ModelDownloadService : Service() {
    private val models get() = (application as OzenApplication).captions.phoneModels
    private val scope = errorGuardedScope { giveUp(it) }
    private var watching: Job? = null
    private var renewing: Job? = null
    private var wake: DownloadWakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_CANCEL) {
            models.cancelDownload()
            scope.launch {
                models.awaitWaitSaved()
                if (!models.switching.value.keepsServiceUp) finish()
            }
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_RETRY) intent.getStringExtra(EXTRA_FILE)?.let { models.retryDownload(it) }
        val shown = try {
            running = true
            getSystemService(NotificationManager::class.java).cancel(ENDED_NOTIFICATION_ID)
            if (wake == null) wake = DownloadWakeLock.of(this)
            progressNotification(this, models.switching.value)
        } catch (error: Exception) {
            try {
                enterForeground(plainNotification(this))
            } catch (fallback: Exception) {
                // Without a valid notification Android can still end the process.
                // Record both failures and stop immediately, without starting any jobs.
                runCatching { reportError(application as OzenApplication, fallback) }
                runCatching { reportError(application as OzenApplication, error) }
                return foregroundRefused()
            }
            runCatching { giveUp(error) }
            return START_NOT_STICKY
        }
        try {
            enterForeground(shown)
        } catch (_: SecurityException) {
            return foregroundRefused()
        } catch (_: IllegalStateException) {
            return foregroundRefused()
        }
        if (watching == null) watching = scope.launch { watch() }
        // The state moves with each whole percent; on a link slow enough to
        // stay on one for longer than the lock's time limit, this renews it.
        if (renewing == null) renewing = scope.launch { wake?.keepUp { models.switching.value } }
        return START_NOT_STICKY
    }

    private fun enterForeground(shown: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, shown, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        } else {
            startForeground(NOTIFICATION_ID, shown)
        }
    }

    private fun giveUp(error: Throwable) {
        try {
            reportError(application as OzenApplication, error)
        } finally {
            finish()
        }
    }

    private fun foregroundRefused(): Int {
        stopSelf()
        return START_NOT_STICKY
    }

    /**
     * The notification follows the download at most once a second: the
     * collector waits after each post and then takes the latest state, so no
     * chunk off the network redraws it and the last change is never dropped.
     * A moment with nothing to show is waited out first, because a try that
     * starts again passes through one.
     */
    private suspend fun watch() {
        var posted: PhoneModelSwitch? = null
        models.switching.collect { state ->
            wake?.follow(state)
            wakeLockHeld = wake?.held == true
            if (state.keepsServiceUp) {
                if (state != posted) {
                    getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, progressNotification(this, state))
                    posted = state
                }
                delay(UPDATE_MILLISECONDS)
            } else {
                delay(QUIET_MILLISECONDS)
                val ended = models.switching.value
                if (!ended.keepsServiceUp) {
                    endedNotice(this, ended)?.let { getSystemService(NotificationManager::class.java).notify(ENDED_NOTIFICATION_ID, it) }
                    finish()
                }
            }
        }
    }

    /** Android 15 caps how long a data sync service may run in a day; the download goes on as it would without one. */
    override fun onTimeout(startId: Int, fgsType: Int) = finish()

    override fun onDestroy() {
        running = false
        scope.cancel()
        wake?.release()
        wakeLockHeld = false
        super.onDestroy()
    }

    private fun finish() {
        wake?.release()
        wakeLockHeld = false
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    companion object {
        const val CHANNEL_ID = "model-download"
        private const val FALLBACK_CHANNEL_ID = "model-download-fallback"
        const val NOTIFICATION_ID = 2
        const val ENDED_NOTIFICATION_ID = 3
        const val ACTION_CANCEL = "com.arbelonson.ozen.action.CANCEL_MODEL_DOWNLOAD"
        const val ACTION_RETRY = "com.arbelonson.ozen.action.RETRY_MODEL_DOWNLOAD"
        const val EXTRA_FILE = "com.arbelonson.ozen.extra.MODEL_FILE"
        private const val CANCEL_REQUEST = 3
        private const val RETRY_REQUEST = 4
        private const val UPDATE_MILLISECONDS = 1_000L
        private const val QUIET_MILLISECONDS = 1_000L

        @Volatile var running = false
            private set

        @Volatile var wakeLockHeld = false
            private set

        /** False when Android refuses to start it from here; the download then goes on without. */
        fun start(context: Context): Boolean = try {
            context.startForegroundService(Intent(context, ModelDownloadService::class.java))
            true
        } catch (error: IllegalStateException) {
            false
        } catch (error: SecurityException) {
            false
        }

        @Volatile internal var reportError: (OzenApplication, Throwable) -> Unit = { app, error ->
            app.captions.noteUnrelatedError(error)
        }

        @Volatile internal var channel: (Context) -> Unit = { context ->
            context.getSystemService(NotificationManager::class.java).createNotificationChannel(downloadChannel())
        }

        internal fun downloadChannel() = NotificationChannel(CHANNEL_ID, tr("הורדת מודל", "Model download"), NotificationManager.IMPORTANCE_LOW)

        private fun open(context: Context): PendingIntent =
            PendingIntent.getActivity(context, 2, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)

        internal fun cancelIntent(context: Context): PendingIntent = PendingIntent.getService(
            context, CANCEL_REQUEST, Intent(context, ModelDownloadService::class.java).setAction(ACTION_CANCEL), PendingIntent.FLAG_IMMUTABLE,
        )

        internal fun retryIntent(context: Context, file: String): PendingIntent = PendingIntent.getForegroundService(
            context, RETRY_REQUEST, Intent(context, ModelDownloadService::class.java).setAction(ACTION_RETRY).putExtra(EXTRA_FILE, file),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

        private fun action(title: String, intent: PendingIntent) = Notification.Action.Builder(null, title, intent).build()

        @Volatile internal var progressNotification: (Context, PhoneModelSwitch) -> Notification = { context, state -> notification(context, state) }

        private fun plainNotification(context: Context): Notification {
            // Channel setup itself may have failed. Keep this independent of
            // the progress channel and its translated name.
            val manager = context.getSystemService(NotificationManager::class.java)
            val id = try {
                manager.createNotificationChannel(NotificationChannel(FALLBACK_CHANNEL_ID, "Ozen", NotificationManager.IMPORTANCE_LOW))
                FALLBACK_CHANNEL_ID
            } catch (error: Exception) {
                // A phone that refuses new channels may still have a usable one.
                manager.getNotificationChannel(CHANNEL_ID)?.id ?: throw error
            }
            return Notification.Builder(context, id)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle("Ozen")
                .build()
        }

        internal fun notification(context: Context, state: PhoneModelSwitch): Notification {
            channel(context)
            val builder = Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentTitle(state.modelName() ?: "Ozen")
                .setContentIntent(open(context))
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setCategory(Notification.CATEGORY_PROGRESS)
                .addAction(action(tr("ביטול", "Cancel"), cancelIntent(context)))
            when (state) {
                is PhoneModelSwitch.Downloading -> {
                    val percent = (state.fraction * 100).toInt()
                    if (state.checking) {
                        builder.setContentText(tr("בודקים את הקובץ…", "Checking the file…")).setProgress(0, 0, true)
                    } else {
                        builder.setContentText(tr("מורידים… %1%", "Downloading… %1%", listOf("$percent"))).setProgress(100, percent, false)
                    }
                }
                is PhoneModelSwitch.Retrying -> builder.setContentText(tr("ההורדה נעצרה. מנסים שוב אוטומטית.", "The download stopped. Trying again on its own."))
                is PhoneModelSwitch.WaitingForWiFi -> builder.setContentText(tr("ממתינים ל־Wi‑Fi כדי להוריד. בהגדרות אפשר לאשר הורדה גם בחבילת הגלישה.", "Waiting for Wi‑Fi to download it. Downloads on mobile data can be allowed in Settings."))
                is PhoneModelSwitch.Offline -> builder.setContentText(tr("אין חיבור לאינטרנט, ולכן אי אפשר להוריד.", "There is no internet connection to download it."))
                else -> Unit
            }
            return builder.build()
        }

        /**
         * Left in the shade when a download is given up on. The progress
         * notification goes either way, so without this a failed download
         * looked exactly like a finished one, and captions quietly kept the
         * old model while the person believed they had switched.
         */
        internal fun endedNotice(context: Context, state: PhoneModelSwitch): Notification? {
            val text = when (state) {
                is PhoneModelSwitch.Failed -> tr("ההורדה נכשלה. כדי לנסות שוב, בחרו את המודל מחדש בהגדרות.", "The download failed. To try again, choose the model again in Settings.")
                is PhoneModelSwitch.NotEnoughRoom -> tr("אין מקום להורדה. צריך לפנות עוד %1 MB.", "There is no room to download it. Free up %1 MB more.", listOf("${state.megabytes}"))
                else -> return null
            }
            channel(context)
            val builder = Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(android.R.drawable.stat_notify_error)
                .setContentTitle(state.modelName() ?: "Ozen")
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setContentIntent(open(context))
                .setAutoCancel(true)
            if (state is PhoneModelSwitch.Failed) builder.addAction(action(tr("נסו שוב", "Try again"), retryIntent(context, state.file)))
            return builder.build()
        }

        private fun PhoneModelSwitch.modelName(): String? = when (this) {
            is PhoneModelSwitch.Downloading -> file
            is PhoneModelSwitch.Retrying -> file
            is PhoneModelSwitch.WaitingForWiFi -> file
            is PhoneModelSwitch.Offline -> file
            is PhoneModelSwitch.Failed -> file
            is PhoneModelSwitch.NotEnoughRoom -> file
            else -> null
        }?.let { file -> PhoneModelCatalog.byFile(file)?.displayName }
    }
}

// A download that lost Wi-Fi or the connection on the way waits with the
// service still up: the network callback that resumes it only reaches a
// process Android hasn't frozen or ended.
private val PhoneModelSwitch.keepsServiceUp: Boolean
    get() = this is PhoneModelSwitch.Downloading || this is PhoneModelSwitch.Retrying ||
        this is PhoneModelSwitch.WaitingForWiFi || this is PhoneModelSwitch.Offline
