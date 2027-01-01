package com.arbelonson.ozen

import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import com.arbelonson.ozen.core.PhoneSound
import com.arbelonson.ozen.core.tr

@Composable
internal fun phoneSoundChoice(alertsOn: Boolean, share: () -> Unit): () -> Unit {
    var asking by rememberSaveable { mutableStateOf(false) }
    if (asking) {
        AlertDialog(
            onDismissRequest = { asking = false },
            title = { Text(PhoneSound.entry.portName) },
            text = { Text(PhoneSound.roomWarning) },
            confirmButton = {
                TextButton(onClick = { asking = false; share() }) { Text(tr("שיתוף", "Share")) }
            },
            dismissButton = {
                TextButton(onClick = { asking = false }) { Text(tr("ביטול", "Cancel")) }
            },
        )
    }
    return { if (alertsOn) asking = true else share() }
}
