package com.arbelonson.ozen

import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.mutableStateOf
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.DialogText

@Composable
internal fun HomeConnectionDialog(session: CaptionSession, current: AppSettings, settingsOpen: Boolean) {
    val pending by session.homeAccess.question.collectAsStateWithLifecycle()
    val last = remember { mutableStateOf(current.homeServerAddress to current.homeServerCodeId) }
    LaunchedEffect(settingsOpen, current.homeServerAddress, current.homeServerCodeId) {
        val target = current.homeServerAddress to current.homeServerCodeId
        val changed = target != last.value
        last.value = target
        if (settingsOpen || changed) {
            session.homeAccess.opened()
            session.reviewHomeComputer()
        }
    }
    pending?.let { shown ->
        AlertDialog(
            onDismissRequest = { shown.answer.complete(false) },
            title = { Text(tr("להתחבר למחשב בבית?", "Connect to the home computer?")) },
            text = {
                DialogText(
                    tr(
                        "להתחבר בלי הצפנה? כל מחשב בכתובת %1 עלול לקבל את השמע של השיחות שלכם, גם ברשתות אחרות. הדרך הבטוחה להתחבר היא לסרוק את קוד ה־QR שעל מסך המחשב שלכם.",
                        "Connect without encryption? Any computer at %1 could receive the sound of your conversations, even on other networks. The safe way to connect is to scan the QR code on your computer.",
                        listOf("\u2066${shown.target.homeServerAddress}\u2069"),
                    ),
                )
            },
            confirmButton = { TextButton(onClick = { shown.answer.complete(true) }) { Text(tr("להתחבר", "Connect")) } },
            dismissButton = { TextButton(onClick = { shown.answer.complete(false) }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
}
