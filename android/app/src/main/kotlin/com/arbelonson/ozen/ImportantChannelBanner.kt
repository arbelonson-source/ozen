package com.arbelonson.ozen

import android.app.NotificationManager
import android.content.Intent
import android.provider.Settings
import androidx.compose.foundation.clickable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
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
        onPauseOrDispose { }
    }
    if (!blocked) return
    val settings by (context.applicationContext as OzenApplication).settings.current.collectAsStateWithLifecycle()
    val sounds = settings.soundAlerts
    if (sounds.minimumImportance > SoundEvent.Importance.High) return
    val examples = SoundEventCatalog.listed.filter {
        it.importance == SoundEvent.Importance.High && !sounds.isMuted(it.identifier)
    }.sortedByDescending { it.identifier in setOf("baby_crying", "door_bell", "knock") }.take(3)
    val detail = examples.joinToString(", ") { it.name }
    ArrivingBanner(detail.takeIf { it.isNotEmpty() }) { names ->
        val title = tr("התראות חשובות כבויות", "Important alerts are off")
        NoticeBanner(
            Icons.Rounded.Warning,
            NoticeTone.Warning,
            title,
            names,
            Modifier.clickable(onClickLabel = tr("פתיחת הגדרות הטלפון", "Open the phone’s settings"), role = Role.Button) {
                context.startActivity(Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    .putExtra(Settings.EXTRA_CHANNEL_ID, AlertNotifier.IMPORTANT_SOUNDS_CHANNEL_ID))
            }.politeAfterAlerts(noticeSpeech(title, names), mergeDescendants = true),
        )
    }
}
