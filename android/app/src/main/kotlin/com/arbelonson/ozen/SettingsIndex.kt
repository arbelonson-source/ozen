package com.arbelonson.ozen

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Contrast
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.Groups
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Language
import androidx.compose.material.icons.rounded.Notifications
import androidx.compose.material.icons.rounded.RecordVoiceOver
import androidx.compose.material.icons.rounded.Spellcheck
import androidx.compose.material.icons.rounded.Tune
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.Chevron
import com.arbelonson.ozen.ui.SettingRow
import com.arbelonson.ozen.ui.SettingsGroup
import com.arbelonson.ozen.ui.SettingsGroupScope
import com.arbelonson.ozen.ui.TrailingValue

internal enum class SettingsTopic { Display, Spoken, Engine, Speakers, Alerts, Speech, Maintenance, About, All }

@Composable
internal fun SettingsIndex(
    current: AppSettings,
    scroll: ScrollState,
    close: () -> Unit,
    open: (SettingsTopic) -> Unit,
    words: () -> Unit,
    history: (() -> Unit)?,
    resize: (Double) -> Unit,
) {
    fun SettingsGroupScope.link(icon: ImageVector, label: String, value: String = "", action: () -> Unit) {
        item {
            SettingRow(label, icon = icon, onClick = action, trailing = {
                if (value.isEmpty()) Chevron() else TrailingValue(value)
            })
        }
    }
    SettingsPageFrame(tr("הגדרות", "Settings"), scroll, close, tr("סגירה", "Close"), actions = {
        IconButton(onClick = { open(SettingsTopic.All) }) {
            Icon(Icons.Rounded.Tune, tr("חלקי ההגדרות", "Settings sections"), tint = MaterialTheme.colorScheme.primary)
        }
    }) {
        CaptionSizeControl(current.display, onSize = resize)
        Spacer(Modifier.height(2.dp))
        SettingsGroup(dividerInset = 56.dp) {
            link(Icons.Rounded.Contrast, tr("תצוגה", "Display"), CaptionTheme.name(current.display.theme)) { open(SettingsTopic.Display) }
            link(Icons.Rounded.Language, tr("שפת הדיבור", "Spoken language"), current.spokenLanguage.spokenName) { open(SettingsTopic.Spoken) }
            link(Icons.Rounded.GraphicEq, tr("מנוע תמלול", "Transcription engine"), current.engine.displayName) { open(SettingsTopic.Engine) }
        }
        Spacer(Modifier.height(2.dp))
        SettingsGroup(dividerInset = 56.dp) {
            val names = com.arbelonson.ozen.core.SavedSpeaker.grouping(current.speakerProfiles).size
            link(Icons.Rounded.Groups, tr("דוברים שמורים", "Saved speakers"), names.toString()) { open(SettingsTopic.Speakers) }
            val active = current.soundAlerts.isEnabled || current.keywordAlerts.any { it.isEnabled }
            link(Icons.Rounded.Notifications, tr("התראות", "Alerts"), if (active) tr("פעיל", "On") else tr("כבוי", "Off")) { open(SettingsTopic.Alerts) }
            link(Icons.Rounded.Spellcheck, tr("שמות ומילים מיוחדות", "Names and special words"), if (current.vocabulary.isEmpty()) tr("הרשימה ריקה", "Empty") else current.vocabulary.size.toString(), words)
        }
        Spacer(Modifier.height(2.dp))
        SettingsGroup(dividerInset = 56.dp) {
            link(Icons.Rounded.RecordVoiceOver, tr("להגיד", "Say")) { open(SettingsTopic.Speech) }
            if (history != null) link(Icons.Rounded.History, tr("היסטוריה", "History"), action = history)
        }
        Spacer(Modifier.height(2.dp))
        SettingsGroup(dividerInset = 56.dp) {
            link(Icons.Rounded.Tune, tr("תחזוקה", "Maintenance")) { open(SettingsTopic.Maintenance) }
            link(Icons.Rounded.Info, tr("אודות", "About")) { open(SettingsTopic.About) }
        }
    }
}
