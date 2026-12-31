package com.arbelonson.ozen

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.LocalActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.lifecycle.compose.LifecycleResumeEffect
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.DialogText

@Composable
internal fun microphoneAllowed(granted: () -> Boolean): Boolean {
    var allowed by remember { mutableStateOf(granted()) }
    LifecycleResumeEffect(Unit) {
        allowed = granted()
        onPauseOrDispose {}
    }
    return allowed
}

@Composable
internal fun rememberMicrophoneAsk(onAnswered: () -> Unit = {}): () -> Unit {
    val activity = LocalActivity.current
    var asksAgain by rememberSaveable { mutableStateOf(false) }
    fun wouldAsk() = activity?.shouldShowRequestPermissionRationale(Manifest.permission.RECORD_AUDIO) == true
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (!granted && !asksAgain && !wouldAsk()) {
            activity?.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", activity.packageName, null)))
        }
        onAnswered()
    }
    return {
        asksAgain = wouldAsk()
        ask.launch(Manifest.permission.RECORD_AUDIO)
    }
}

@Composable
internal fun WhyMicrophoneDialog(onAllow: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        text = { DialogText(CallTexts.whyMicrophone) },
        confirmButton = { TextButton(onClick = onAllow) { Text(CallTexts.allowMicrophone) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("לא עכשיו", "Not now")) } },
    )
}
