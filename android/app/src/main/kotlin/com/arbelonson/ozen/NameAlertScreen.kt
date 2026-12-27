package com.arbelonson.ozen

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.text.style.LineBreak
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenSpacing

@Composable
internal fun NameAlertScreen(settings: AppSettings, onAddName: (String) -> Unit, onAddAlert: (String) -> Unit, onClose: () -> Unit) {
    val draft = rememberSaveable { mutableStateOf("") }
    val addDraft = {
        if (draft.value.isNotBlank()) onAddName(draft.value.trim())
        draft.value = ""
    }
    val close = {
        addDraft()
        onClose()
    }
    BackHandler(onBack = close)
    SettingsPageFrame(tr("כשקוראים לכם", "When your name is called"), onClose = close) {
        Column(verticalArrangement = Arrangement.spacedBy(OzenSpacing.Page)) {
            Text(
                tr("כשמישהו אומר את השם שלכם, הטלפון רוטט והשורה מסומנת, גם כשלא מסתכלים על המסך.", "When someone says your name, the phone vibrates and the line is marked, even when you’re not looking at the screen."),
                style = MaterialTheme.typography.bodyLarge.copy(lineBreak = LineBreak.Paragraph),
            )
            NameAlertForm(settings, draft, addDraft, onAddAlert)
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
            Text(
                tr("אפשר להוסיף עוד מילים או למחוק מילים בהגדרות ← התראות ← מילים חשובות.", "You can add more words, or delete them, in Settings → Alerts → Important words."),
                style = MaterialTheme.typography.bodyMedium.copy(lineBreak = LineBreak.Paragraph),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}
