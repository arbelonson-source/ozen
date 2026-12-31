package com.arbelonson.ozen

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.LocaleList
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import java.util.concurrent.Executor
import java.util.concurrent.Executors

object StartCaptionsRequest {
    const val ACTION = "com.arbelonson.ozen.action.START_CAPTIONS"
    const val SHORTCUT_ID = "start-captions"
    const val ENTRY = "com.arbelonson.ozen.StartCaptions"

    internal var shortcutWork: Executor = Executors.newSingleThreadExecutor { Thread(it, "ozen-shortcut").apply { isDaemon = true } }

    private val shortcutChange = ShortcutChange()

    fun entryIntent(context: Context): Intent = Intent().setClassName(context, ENTRY).setAction(ACTION)

    fun launchIntent(context: Context): Intent = entryIntent(context).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    fun launchPendingIntent(context: Context): PendingIntent =
        PendingIntent.getActivity(context, 0, launchIntent(context), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    fun phoneLanguages(): List<String> =
        LocaleList.getDefault().let { list -> (0 until list.size()).map { list[it].toLanguageTag() } }

    fun appLanguage(settings: SettingsHolder): UILanguage = settings.current.value.appLanguage.resolved(phoneLanguages())

    fun applyAppLanguage(settings: SettingsHolder) {
        Localization.language = appLanguage(settings)
    }

    fun publishShortcut(context: Context) {
        val app = context.applicationContext
        val language = Localization.language
        shortcutWork.execute {
            // The first translated label can still be loading when the activity opens.
            val label = tr("התחלת כתוביות", "Start captions", language)
            shortcutChange.publishIfNeeded(
                label,
                present = { runCatching { ShortcutManagerCompat.getDynamicShortcuts(app).any { it.id == SHORTCUT_ID } }.getOrDefault(false) },
                publish = { runCatching { ShortcutManagerCompat.setDynamicShortcuts(app, listOf(shortcut(app, label))) }.getOrDefault(false) },
            )
        }
    }

    private fun shortcut(app: Context, label: String) =
        ShortcutInfoCompat.Builder(app, SHORTCUT_ID)
            .setShortLabel(label)
            .setLongLabel(label)
            .setIcon(IconCompat.createWithResource(app, R.mipmap.ic_launcher))
            .setIntent(entryIntent(app))
            .build()

    fun refusedFreshRequest(action: String?, target: String?, newIntent: Boolean, recreated: Boolean, fromHistory: Boolean): Boolean =
        action == ACTION && target != ENTRY && !newIntent && !recreated && !fromHistory

    fun deferredFreshRequest(action: String?, target: String?, newIntent: Boolean, recreated: Boolean, fromHistory: Boolean): Boolean =
        action == ACTION && target == ENTRY && !newIntent && !recreated && !fromHistory

    fun shouldStart(
        action: String?,
        target: String?,
        newIntent: Boolean,
        recreated: Boolean,
        fromHistory: Boolean,
        walkthroughShowing: Boolean,
        crashGuardAllows: Boolean,
        firstAppearancePending: Boolean,
    ): Boolean {
        if (action != ACTION || target != ENTRY) return false
        if (walkthroughShowing) return false
        if (!crashGuardAllows) return false
        if (newIntent) return true
        if (recreated || fromHistory) return false
        return !firstAppearancePending
    }
}
