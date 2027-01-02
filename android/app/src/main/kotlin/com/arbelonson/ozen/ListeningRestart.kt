package com.arbelonson.ozen

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.SystemClock
import com.arbelonson.ozen.core.AlertNotificationContent
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.TimeArticle
import com.arbelonson.ozen.core.tr
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

object ListeningRestart {
    const val IDENTIFIER = "listening-cut"
    private const val FUTURE_SLACK_SECONDS = 60.0

    data class Notice(val stoppedAt: Double) {
        fun title(): String = tr("ההתראות על צלילים כבויות", "Sound alerts are off")

        fun text(zone: ZoneId = ZoneId.systemDefault()): String {
            val stopped = Instant.ofEpochMilli((stoppedAt * 1_000).toLong()).atZone(zone)
            val day = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(Localization.locale).format(stopped)
            val time = "${clockTime(stoppedAt, zone)} ($day)"
            val text = tr(
                "ההאזנה נעצרה בערך ב־%1 כי הטלפון הופעל מחדש או שאוזן עודכנה. ההתראות על צלילים והכתוביות כבויות. אפשר להקיש כדי להפעיל אותן שוב.",
                "Listening stopped at about %1 because the phone restarted or Ozen was updated. Sound alerts and captions are off. Tap to turn them back on.",
                listOf(time),
            )
            return TimeArticle.agreeing(text, time)
        }
    }

    fun notice(raw: String?, now: Double, bootedAt: Double? = null): Notice? {
        val record = ListeningCut.parse(raw) ?: return null
        if (record.aliveAt > now + FUTURE_SLACK_SECONDS) return null
        if (bootedAt != null && record.aliveAt > bootedAt + FUTURE_SLACK_SECONDS) return null
        return Notice(record.aliveAt)
    }

    fun isRestartAction(action: String?): Boolean =
        action == Intent.ACTION_BOOT_COMPLETED || action == Intent.ACTION_MY_PACKAGE_REPLACED

    fun resumesListening(sdk: Int, pausedByHand: Boolean = false): Boolean = sdk < Build.VERSION_CODES.R && !pausedByHand

    fun asksWhenThePhoneStarted(action: String?, sdk: Int): Boolean =
        action == Intent.ACTION_BOOT_COMPLETED && sdk >= Build.VERSION_CODES.VANILLA_ICE_CREAM

    fun bootedAt(now: Double): Double = now - SystemClock.elapsedRealtime() / 1_000.0

    fun tell(
        context: Context,
        store: ListeningRecordStore = PreferencesListeningStore(context),
        now: Double = System.currentTimeMillis() / 1_000.0,
        sdk: Int = Build.VERSION.SDK_INT,
        action: String? = null,
        pausedByHand: () -> Boolean = { FirstAppearanceStart.pauseHolds(PreferencesHandPauseStore(context).pausedAt, (now * 1_000).toLong()) },
        resume: (Context) -> Unit = ListeningService::resumeAfterRestart,
    ) {
        val booted = if (asksWhenThePhoneStarted(action, sdk)) bootedAt(now) else null
        val notice = notice(runCatching { store.read() }.getOrNull(), now, booted) ?: return
        val paused = runCatching { pausedByHand() }.getOrDefault(false)
        if (resumesListening(sdk, paused) && runCatching { resume(context) }.isSuccess) return
        val app = context.applicationContext as OzenApplication
        if (!app.settings.current.value.notifyWhenInBackground) return
        StartCaptionsRequest.applyAppLanguage(app.settings)
        val content = AlertNotificationContent(IDENTIFIER, notice.title(), notice.text(), "status", isUrgent = false)
        AlertNotifier(context).post(content)
    }
}

class ListeningRestartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (!ListeningRestart.isRestartAction(intent.action)) return
        val pending = goAsync()
        Thread({
            try {
                runCatching { ListeningRestart.tell(context, action = intent.action) }
            } finally {
                pending.finish()
            }
        }, "listening-restart").start()
    }
}
