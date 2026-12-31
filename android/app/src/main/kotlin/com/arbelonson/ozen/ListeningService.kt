package com.arbelonson.ozen

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.IBinder
import android.os.SystemClock
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.LockScreenCaptionContent
import com.arbelonson.ozen.core.LockScreenCaptionLine
import com.arbelonson.ozen.core.LockScreenCaptions
import com.arbelonson.ozen.core.LockScreenTextSize
import com.arbelonson.ozen.core.LockScreenUpdateThrottle
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.RestartingWatcher
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.errorGuardedScope
import com.arbelonson.ozen.core.tr
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch

class ListeningService : Service() {
    private val captions get() = (application as OzenApplication).captions
    private val settings get() = (application as OzenApplication).settings
    private val scope = errorGuardedScope {
        flush = null
        captions.unexpectedError(it)
    }
    private var finished = false
    private val watcher = RestartingWatcher(
        scope = scope,
        now = { SystemClock.elapsedRealtime() / 1_000.0 },
        shouldRun = { running && !finished },
        onError = { captions.unexpectedError(it) },
        onGaveUp = { captions.noteWatcherGaveUp() },
        body = { watch() },
    )
    private val throttle = LockScreenUpdateThrottle()
    private var flush: Job? = null
    private var drawnPublic: Boolean? = null
    private val manager by lazy { getSystemService(NotificationManager::class.java) }
    private val taps by lazy { Taps(this) }
    private var channelLanguage: UILanguage? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_REPOST) {
            if (!running || finished) {
                stopSelf(startId)
                return START_NOT_STICKY
            }
            putBack()
            return START_STICKY
        }
        running = true
        finished = false
        if (intent?.action == ACTION_PAUSE) {
            captions.pauseByHand()
            finish()
            return START_NOT_STICKY
        }
        val restart = intent == null || intent.action == ACTION_RESUME
        if (restart && !captions.resumeAfterRestart()) {
            if (intent?.action == ACTION_RESUME) foregroundOnlyToLeave()
            finish()
            return START_NOT_STICKY
        }
        val content = content()
        val public = onLockScreen()
        val sharing = intent?.action == ACTION_PHONE_SOUND
        val forCall = intent?.action == ACTION_CALL
        val soundsOnly = intent?.action == ACTION_SOUNDS_ONLY
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                // The sharing type goes up first: Android 14 refuses to hand out
                // the projection to a service that is not yet of that type.
                val types = when {
                    sharing || captions.phoneSoundOn -> MICROPHONE_AND_SHARING
                    // Android refuses a microphone service without the permission, and ends an app
                    // whose service then never comes to the foreground. The caller's words need only the connection.
                    forCall && !captions.microphoneGranted() -> ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                    else -> ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                }
                startForeground(NOTIFICATION_ID, notice(content, public), types)
            } else {
                startForeground(NOTIFICATION_ID, notice(content, public))
            }
        } catch (error: SecurityException) {
            return foregroundRefused(error)
        } catch (error: IllegalStateException) {
            return foregroundRefused(error)
        }
        if (sharing) takePhoneSound(intent)
        drawn(content, public)
        when {
            // For a call the captions start by themselves; see CallCaptions.
            forCall -> Unit
            soundsOnly -> captions.listenForSoundsOnly()
            else -> captions.listen(afterRestart = restart)
        }
        captions.callsMayHaveChanged()
        watcher.start()
        return START_STICKY
    }

    /**
     * The phone's restart started this service as one that must come to the
     * foreground (below Android 11), and Android 8-10 end the whole app when
     * such a service stops before it does. It comes up with its notice and is
     * taken down at once; if the phone refuses even that, it stops as before.
     */
    private fun foregroundOnlyToLeave() {
        runCatching {
            val notice = notice(content(), public = false)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notice, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(NOTIFICATION_ID, notice)
            }
        }
    }

    private fun foregroundRefused(error: Exception): Int {
        captions.foregroundRefused(error)
        stopSelf()
        return START_NOT_STICKY
    }

    private fun takePhoneSound(intent: Intent?) {
        val data = intent?.let { if (Build.VERSION.SDK_INT >= 33) it.getParcelableExtra(EXTRA_CONSENT, Intent::class.java) else @Suppress("DEPRECATION") it.getParcelableExtra(EXTRA_CONSENT) }
        val code = intent?.getIntExtra(EXTRA_RESULT_CODE, 0) ?: 0
        if (data == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        try {
            val projection = getSystemService(MediaProjectionManager::class.java).getMediaProjection(code, data)
            if (projection != null) captions.usePhoneSound(projection) else captions.phoneSoundRefused()
        } catch (error: SecurityException) {
            captions.phoneSoundRefused()
        }
    }

    /** Android lets a service without the microphone run six hours a day, and ends an app that stays longer. */
    override fun onTimeout(startId: Int, fgsType: Int) = stopSelf()

    override fun onDestroy() {
        running = false
        captions.callsMayHaveChanged()
        captions.endPhoneSound()
        captions.stopCameraLight()
        showingOnLockScreen = false
        watcher.stop()
        scope.cancel()
        val phase = captions.pipeline.phase
        if ((phase != PipelinePhase.Idle && phase != PipelinePhase.Paused) || captions.pipeline.soundsOnlyChosen) captions.stopFromNotification()
        super.onDestroy()
    }

    private fun onLockScreen() = settings.current.value.display.lockScreenCaptions

    /**
     * What the lock screen shows, as on the iPhone: the newest two lines
     * while captions run, one under any other status, the newest alone with
     * its age once it is a minute old, and none after a quarter of an hour.
     * The status is always the title here, so a new one goes at once.
     */
    private fun content(): LockScreenCaptionContent {
        val screen = CaptionState.screen.value
        val current = settings.current.value
        val display = current.display
        val textSize = LockScreenTextSize.of(display.fontSize)
        val status = screen.status.title.takeUnless { screen.captionsRunning }
        return LockScreenCaptions.content(status, now = secondsNow(), textSize) { lockScreenLines(it, textSize, display.showSpeakerNames, current.languageCode) }
            .copy(status = screen.status.title)
    }

    /**
     * The channel is made once, and again in a new language for its name;
     * the two taps are looked up once. Made at every word, each was a call
     * into the system.
     */
    private fun notice(content: LockScreenCaptionContent, public: Boolean): Notification {
        if (channelLanguage != content.language) {
            manager.createNotificationChannel(listeningChannel())
            channelLanguage = content.language
        }
        return notification(this, content, public, taps, captions.calls.screen.value as? CallScreen.Talking)
    }

    private fun drawn(content: LockScreenCaptionContent, public: Boolean) {
        throttle.sent(content, secondsNow(), linesShown = public)
        drawnPublic = public
        showingOnLockScreen = public
    }

    /**
     * Every word, status and setting brings the notification up to date, at
     * most once a second with the last change never dropped; a quiet room is
     * looked at again every half minute, so the age moves on and the lines
     * go after a quarter of an hour. Turning the lock screen captions on or
     * off goes at once: a line left on the locked phone she just hid them
     * from is what she switched off. The caption screen in front, or out of
     * it, is looked at again too.
     */
    private suspend fun watch() = coroutineScope {
        launch {
            while (true) {
                delay(REFRESH_MILLISECONDS)
                refresh()
            }
        }
        launch {
            while (true) {
                delay(ListeningRecorder.KEEP_ALIVE_MILLISECONDS)
                captions.keepListeningRecordAlive()
            }
        }
        launch {
            captions.calls.screen.collect { drawCall(it) }
        }
        combine(CaptionState.screen, settings.current, captions.listeningNoticeCovered, captions.calls.keepsService) { _, _, _, _ -> }.collect { refresh() }
    }

    /**
     * Captions stopped or paused by her end the notification. Paused while
     * the phone talks does not, as on the iPhone's lock screen: captions come
     * back by themselves, and Android gives an app out of sight the
     * microphone only while this notification is up.
     */
    private fun refresh() {
        val screen = CaptionState.screen.value
        val startsAgain = screen.startsAgainAfterRecording || captions.pipeline.startsAfterVoiceSample
        if (ServiceKeepAlive.ends(screen.phase, screen.pausedForSpeech, screen.soundsOnly, screen.pausedForRecording, startsAgain, captions.calls.keepsService.value)) {
            finish()
            return
        }
        val public = onLockScreen()
        // With the caption screen in front, or the lines kept off the lock
        // screen, nobody sees them: only a new status is drawn, and the lines
        // aren't worked out at every word to find that out.
        val seen = public && !captions.listeningNoticeCovered.value
        val status = LockScreenCaptionContent(lines = emptyList(), status = screen.status.title)
        // With the phone locked, new lines go at most once a second and only
        // a new status goes at once, which the status alone tells: the post
        // the wait ends with works out the newest lines, not every word.
        if (seen && public == drawnPublic) {
            throttle.linesWait(status, secondsNow())?.let { seconds ->
                refreshAfter(seconds)
                return
            }
        }
        val looked = if (seen) content() else status
        val decision = if (public != drawnPublic) LockScreenUpdateThrottle.Decision.Send else throttle.decide(looked, secondsNow(), linesShown = seen)
        when (decision) {
            LockScreenUpdateThrottle.Decision.NothingNew -> Unit
            LockScreenUpdateThrottle.Decision.Send -> {
                val content = if (public && !seen) content() else looked
                manager.notify(NOTIFICATION_ID, notice(content, public))
                drawn(content, public)
            }
            is LockScreenUpdateThrottle.Decision.Wait -> refreshAfter(decision.seconds)
        }
    }

    private var callDrawn: CallScreen.Talking? = null

    /** With the screen off this notification is where a call can be hung up, so it changes with the call at once. */
    private fun drawCall(screen: CallScreen) {
        val talking = screen as? CallScreen.Talking
        if (talking == callDrawn || finished) return
        callDrawn = talking
        putBack()
    }

    /** Android 14 lets her swipe the notification away; the service is still listening, so it goes back up. */
    private fun putBack() {
        val public = onLockScreen()
        val content = content()
        manager.notify(NOTIFICATION_ID, notice(content, public))
        drawn(content, public)
    }

    private fun refreshAfter(seconds: Double) {
        if (flush != null) return
        flush = scope.launch {
            delay((seconds * 1_000).toLong())
            flush = null
            refresh()
        }
    }

    private fun finish() {
        finished = true
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    companion object {
        const val CHANNEL_ID = "listening"
        private const val NOTIFICATION_ID = 1
        internal const val ACTION_REPOST = "com.arbelonson.ozen.REPOST"
        internal const val ACTION_PAUSE = "com.arbelonson.ozen.PAUSE"
        internal const val ACTION_PHONE_SOUND = "com.arbelonson.ozen.PHONE_SOUND"
        internal const val ACTION_SOUNDS_ONLY = "com.arbelonson.ozen.SOUNDS_ONLY"
        internal const val ACTION_RESUME = "com.arbelonson.ozen.RESUME"
        internal const val ACTION_CALL = "com.arbelonson.ozen.CALL"
        private const val EXTRA_RESULT_CODE = "resultCode"
        private const val EXTRA_CONSENT = "consent"
        private const val MICROPHONE_AND_SHARING = ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
        private const val REFRESH_MILLISECONDS = 30_000L

        fun start(context: Context) = context.startForegroundService(Intent(context, ListeningService::class.java))

        /**
         * Listening left on when the phone restarted or Ozen was updated,
         * taken up again as when Android restarts the service itself. Only
         * before Android 11: from it a service started from the boot gets a
         * silent microphone.
         */
        fun resumeAfterRestart(context: Context) {
            context.startForegroundService(Intent(context, ListeningService::class.java).setAction(ACTION_RESUME))
        }

        /** Captions off for the night: the service stays up for the microphone, listening for sounds alone. */
        fun startSoundsOnly(context: Context) = context.startForegroundService(Intent(context, ListeningService::class.java).setAction(ACTION_SOUNDS_ONLY))

        /**
         * A call connected. The microphone type this service already has
         * covers it: the call's sound comes over the network, and its only
         * use of the phone is the microphone. False when Android refuses it,
         * as it does for an app that is out of sight.
         */
        fun startForCall(context: Context): Boolean = try {
            context.startForegroundService(Intent(context, ListeningService::class.java).setAction(ACTION_CALL)) != null
        } catch (_: IllegalStateException) {
            false
        } catch (_: SecurityException) {
            false
        }

        /** She agreed in the system's sharing dialog: [consent] is its answer, used once to hear the phone's own sound. */
        fun startPhoneSound(context: Context, resultCode: Int, consent: Intent) = context.startForegroundService(
            Intent(context, ListeningService::class.java).setAction(ACTION_PHONE_SOUND).putExtra(EXTRA_RESULT_CODE, resultCode).putExtra(EXTRA_CONSENT, consent),
        )

        /** The service is alive, paused for speech included; the speech model is kept while it is. */
        @Volatile internal var running = false

        /** Its notification is up with the captions on the lock screen, for the diagnostics report. */
        @Volatile var showingOnLockScreen = false
            private set

        /** The newest lines for the lock screen; a seam for tests, to count how often they are worked out. */
        internal var lockScreenLines: (Int, LockScreenTextSize, Boolean, String) -> List<LockScreenCaptionLine> = CaptionState::lockScreenLines

        /** Whether this notification, and with it the lock screen's captions, can be seen; a seam for tests. */
        var shown: (Context) -> Boolean = { context ->
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.areNotificationsEnabled() && manager.getNotificationChannel(CHANNEL_ID)?.importance != NotificationManager.IMPORTANCE_NONE
        }

        internal fun listeningChannel() = NotificationChannel(CHANNEL_ID, tr("מאזינה", "Listening"), NotificationManager.IMPORTANCE_LOW)

        /** The notification's two taps: opening the app, and Stop. */
        internal class Taps(context: Context) {
            private var shown: Pair<String, PendingIntent>? = null

            fun toCall(context: Context, id: String): PendingIntent =
                shown?.takeIf { it.first == id }?.second ?: CallNotifications.show(context, id).also { shown = id to it }

            val open: PendingIntent = PendingIntent.getActivity(
                context, 0, Intent(context, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE,
            )
            val stop: PendingIntent = PendingIntent.getService(
                context, 1, Intent(context, ListeningService::class.java).setAction(ACTION_PAUSE), PendingIntent.FLAG_IMMUTABLE,
            )
            val dismissed: PendingIntent = PendingIntent.getService(
                context, 2, Intent(context, ListeningService::class.java).setAction(ACTION_REPOST), PendingIntent.FLAG_IMMUTABLE,
            )
        }

        /**
         * The listening notification showing [content], its lines only when [public] (captions on the lock screen).
         * In a [call] it says so, counts its time, and Hang up takes the place of Stop.
         */
        internal fun notification(context: Context, content: LockScreenCaptionContent, public: Boolean, taps: Taps = Taps(context), call: CallScreen.Talking? = null): Notification {
            val builder = Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_listening)
                .setContentTitle(if (call == null) content.status else CallTexts.title(call.call))
                .setContentIntent(if (call == null) taps.open else taps.toCall(context, call.call.id))
                .setDeleteIntent(taps.dismissed)
                .addAction(
                    if (call == null) Notification.Action.Builder(null, tr("עצירה", "Stop"), taps.stop).build()
                    else Notification.Action.Builder(null, CallText.hangUp, CallNotifications.hangUp(context, call.call.id)).build(),
                )
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
            if (call != null) builder.setWhen((call.since * 1_000).toLong()).setShowWhen(true).setUsesChronometer(true).setCategory(Notification.CATEGORY_CALL)
            // The lines are in it only while she wants captions on the lock
            // screen, as on the iPhone, where they show nowhere outside the
            // app otherwise; then the locked phone shows what Ozen is doing.
            // Marking them private would not keep them off it: a phone set to
            // show sensitive content when locked, the usual setting, shows a
            // private notification in full.
            if (public) {
                // Closed, the notification is one row and the system cuts the
                // end off a longer line: the newest words, the ones a glance
                // at the locked phone is for. The row is filled from the end
                // instead, as much as fits the phone's narrow side at its text
                // size; opened, the lines show whole.
                val screen = context.resources.configuration
                val row = ListeningNotice.rowCharacters(minOf(screen.screenWidthDp, screen.screenHeightDp), screen.fontScale)
                builder.setContentText(ListeningNotice.glance(content, row)).setSubText(content.ageNote)
                ListeningNotice.opened(content)?.let { builder.setStyle(Notification.BigTextStyle().bigText(it)) }
            }
            return builder.build()
        }

        fun pause(context: Context) {
            context.startService(Intent(context, ListeningService::class.java).setAction(ACTION_PAUSE))
        }
    }
}
