package com.arbelonson.ozen

import com.arbelonson.ozen.ui.SettingRow
import android.app.NotificationManager
import android.content.Intent
import android.provider.Settings
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.core.tr

@Composable
internal fun ImportantChannelBanner(enabled: Boolean) {
    if (!enabled) return
    val context = LocalContext.current
    var blocked by remember { mutableStateOf(false) }
    LifecycleResumeEffect(Unit) {
        blocked = AlertNotifier.importantChannelImportance(context) == NotificationManager.IMPORTANCE_NONE
        if (!blocked) clearChannelNote(context, "important")
        onPauseOrDispose { }
    }
    if (!blocked) return
    val settings by (context.applicationContext as OzenApplication).settings.current.collectAsStateWithLifecycle()
    val sounds = settings.soundAlerts
    if (sounds.minimumImportance > SoundEvent.Importance.High) return
    val examples = SoundEventCatalog.listed.filter {
        it.importance == SoundEvent.Importance.High && !sounds.isMuted(it.identifier)
    }.sortedByDescending { it.identifier in setOf("baby_crying", "door_bell") }.take(2)
    if (examples.isNotEmpty()) {
        ChannelNote("important", importantOffTitle(), { openImportantSettings(context) },
            examples = examples.joinToString(", ") { it.name })
    }
}

private fun importantOffTitle() = tr("התראות חשובות כבויות", "Important alerts are off")

private fun openImportantSettings(context: android.content.Context) {
    context.startActivity(Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
        .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
        .putExtra(Settings.EXTRA_CHANNEL_ID, AlertNotifier.IMPORTANT_SOUNDS_CHANNEL_ID))
}

@Composable
internal fun ChannelSettings(soundsOn: Boolean, includeAway: Boolean) {
    val context = LocalContext.current
    var allowed by remember { mutableStateOf(true) }
    var important by remember { mutableStateOf(false) }
    var emergency by remember { mutableStateOf(EmergencyChannelNotice.Warning.None) }
    LifecycleResumeEffect(soundsOn) {
        allowed = AlertNotifier.allowed(context)
        important = AlertNotifier.importantChannelImportance(context) == NotificationManager.IMPORTANCE_NONE
        emergency = AlertNotifier.emergencyWarning(context, soundsOn, !allowed)
        onPauseOrDispose { }
    }
    if (!allowed && includeAway) {
        SettingRow(com.arbelonson.ozen.core.AwayAlertsNotice.title(), onClick = { openNotificationSettings(context) })
    }
    if (soundsOn && important) {
        SettingRow(importantOffTitle(), onClick = { openImportantSettings(context) })
    }
    if (emergency != EmergencyChannelNotice.Warning.None) {
        SettingRow(EmergencyChannelNotice.title(emergency), onClick = { AlertNotifier.openAlarmSettings(context) })
    }
}
