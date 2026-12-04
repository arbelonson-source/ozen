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

    internal var shortcutWork: Executor = Executors.newSingleThreadExecutor { Thread(it, "ozen-shortcut").apply { isDaemon = true } }

    private val shortcutChange = ShortcutChange()

    fun launchIntent(context: Context): Intent =
        Intent(context, MainActivity::class.java).setAction(ACTION).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)

    fun launchPendingIntent(context: Context): PendingIntent =
        PendingIntent.getActivity(context, 0, launchIntent(context), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    fun appLanguage(settings: SettingsHolder): UILanguage {
        val phoneLanguages = LocaleList.getDefault().let { list -> (0 until list.size()).map { list[it].toLanguageTag() } }
        return settings.current.value.appLanguage.resolved(phoneLanguages)
    }

    fun applyAppLanguage(settings: SettingsHolder) {
        Localization.language = appLanguage(settings)
    }

    fun publishShortcut(context: Context) {
        val label = tr("התחלת כתוביות", "Start captions")
        val shortcut = ShortcutInfoCompat.Builder(context, SHORTCUT_ID)
            .setShortLabel(label)
            .setLongLabel(label)
            .setIcon(IconCompat.createWithResource(context, R.mipmap.ic_launcher))
            .setIntent(Intent(context, MainActivity::class.java).setAction(ACTION))
            .build()
        val app = context.applicationContext
        shortcutWork.execute {
            val changed = shortcutChange.needsPublishing(label)
            val present = runCatching { ShortcutManagerCompat.getDynamicShortcuts(app).any { it.id == SHORTCUT_ID } }.getOrDefault(false)
            if (changed || !present) {
                val accepted = runCatching { ShortcutManagerCompat.setDynamicShortcuts(app, listOf(shortcut)) }.getOrDefault(false)
                shortcutChange.publishResult(accepted)
            }
        }
    }

    fun shouldStart(
        action: String?,
        newIntent: Boolean,
        recreated: Boolean,
        fromHistory: Boolean,
        walkthroughShowing: Boolean,
        crashGuardAllows: Boolean,
        firstAppearancePending: Boolean,
    ): Boolean {
        if (action != ACTION) return false
        if (walkthroughShowing) return false
        if (!crashGuardAllows) return false
        if (newIntent) return true
        if (recreated || fromHistory) return false
        return !firstAppearancePending
    }
}
