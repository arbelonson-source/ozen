package com.arbelonson.ozen

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioManager
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.platform.LocalContext
import androidx.lifecycle.compose.LifecycleResumeEffect

@Composable
internal fun NightAlertChecks(watchRinger: Boolean = true, soundsOn: Boolean = true, refresh: () -> Unit) {
    val context = LocalContext.current
    val refreshNow by rememberUpdatedState(refresh)
    LifecycleResumeEffect(context, watchRinger, soundsOn) {
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action == AudioManager.RINGER_MODE_CHANGED_ACTION) refreshNow()
            }
        }
        if (watchRinger) context.registerReceiver(receiver, IntentFilter(AudioManager.RINGER_MODE_CHANGED_ACTION))
        refreshNow()
        onPauseOrDispose { if (watchRinger) context.unregisterReceiver(receiver) }
    }
}
