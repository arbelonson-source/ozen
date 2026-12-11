package com.arbelonson.ozen

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.AlertSuggestions
import com.arbelonson.ozen.core.HebrewText
import com.arbelonson.ozen.core.KeywordAlert
import com.arbelonson.ozen.core.KeywordHit
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.DialogText
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.SettingRow
import com.arbelonson.ozen.ui.SettingSwitchRow
import com.arbelonson.ozen.ui.SettingsGroup
import java.util.UUID

/**
 * The words that make the phone buzz and mark their line when said, as on
 * the iPhone: added at the end, switched off without being lost, and
 * deleted only after asking, since losing the one that buzzes for her name
 * should take a second tap. The ten heard last follow, newest first, as on
 * the iPhone, each with who said it when their voice is known.
 */
@Composable
internal fun ImportantWordsScreen(
    alerts: List<KeywordAlert>,
    vocabulary: List<String>,
    captionLanguage: String,
    spoken: UILanguage,
    heard: List<KeywordHit>,
    onChange: ((List<KeywordAlert>) -> List<KeywordAlert>) -> Unit,
    onClose: () -> Unit,
    heardBy: (KeywordHit) -> String? = { null },
) {
    BackHandler(onBack = onClose)
    var draft by rememberSaveable { mutableStateOf("") }
    var pendingDeleteId by rememberSaveable { mutableStateOf<UUID?>(null) }
    val pendingDelete = pendingDeleteId?.let { id -> alerts.firstOrNull { it.id == id } }
    val listed = ImportantWords.listed(draft, alerts)
    val typedWordIsOn = listed?.isEnabled == true
    val context = LocalContext.current
    val noLetters = AlertSuggestions.noLettersNote(draft, Localization.language)
    val add = {
        if (!typedWordIsOn && AlertSuggestions.canBeFound(draft)) {
            val phrase = draft.trim()
            val typed = draft
            val id = UUID.randomUUID()
            onChange { ImportantWords.adding(typed, it, id) }
            draft = ""
            if (phrase.isNotEmpty()) ScreenReader.saidAdded(context, shown(phrase))
        }
    }
    val otherLetters = tr("הכתוביות נכתבות באותיות של שפת הדיבור, ולכן ייתכן שמילה שנכתבה באותיות אחרות לא תימצא אף פעם.", "Captions are written in the letters of the spoken language, so a word written in other letters may never be found.")
    SettingsPageFrame(tr("מילים חשובות", "Important words"), onClose = onClose, closeLabel = tr("חזרה", "Back")) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
            OutlinedTextField(
                value = draft,
                onValueChange = { draft = it },
                label = { Text(tr("מילה או שם, למשל: סבתא", "A word or name, e.g., grandma")) },
                singleLine = true,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { add() }),
                modifier = Modifier.weight(1f),
            )
            val plus = if (listed == null) tr("הוספה", "Add") else tr("הפעלה", "Turn on")
            FilledIconButton(onClick = add, enabled = AlertSuggestions.canBeFound(draft) && !typedWordIsOn, modifier = Modifier.semantics { contentDescription = plus }) {
                Icon(Icons.Rounded.Add, contentDescription = null)
            }
        }
        listed?.let {
            val shown = shown(it.phrase)
            Text(
                if (it.isEnabled) {
                    tr("״%1״ כבר ברשימה.", "“%1” is already in the list.", listOf(shown))
                } else {
                    tr("״%1״ כבר ברשימה, במצב כבוי. הקישו על הפלוס כדי להפעיל אותה שוב.", "“%1” is already in the list, turned off. Tap the plus to turn it back on.", listOf(shown))
                },
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 16.dp).semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
        if (HebrewText.isInOtherLetters(draft, captionLanguage)) Text(otherLetters, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(horizontal = 16.dp))
        noLetters?.let {
            Text(
                it,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = 16.dp).semantics { liveRegion = LiveRegionMode.Polite },
            )
        }
        Footnote(
            tr(
                "כשמילה מהרשימה נאמרת, הטלפון ירטוט והשורה תודגש בצהוב עם פעמון. גם צורות כמו ״לסבתא״ או ״וסבתא״ נחשבות. כדאי לכתוב מילים בלי ה׳ הידיעה: ״רופא״ ולא ״הרופא״, כדי שגם ״לרופא״ ייחשב.",
                "When a word from the list is said, the phone will vibrate and the line will be highlighted in yellow with a bell. Forms like “to grandma” or “and grandma” count too. It’s best to write words without a leading “the”: “doctor” instead of “the doctor”, so “to the doctor” counts too.",
            ),
        )
        SectionHeader(tr("הרשימה", "List"))
        SettingsGroup {
            if (alerts.isEmpty()) {
                item {
                    Text(
                        tr("עדיין אין מילים. הוסיפו את השם שלכם, שמות של הנכדים או מילים כמו ״תרופה״.", "No words yet. Add your name, grandchildren’s names, or words like “medicine”."),
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(16.dp),
                    )
                }
            }
            for (alert in alerts) {
                item {
                    ImportantWordRow(
                        alert = alert,
                        shown = shown(alert.phrase),
                        note = otherLetters.takeIf { HebrewText.isInOtherLetters(alert.phrase, captionLanguage) },
                        onSwitch = { on -> onChange { ImportantWords.switched(alert.id, on, it) } },
                        onDelete = { pendingDeleteId = alert.id },
                    )
                }
            }
        }
        if (alerts.isNotEmpty()) Footnote(tr("לחיצה ארוכה על מילה מאפשרת למחוק אותה.", "Press and hold a word to delete it."))
        val suggestions = ImportantWords.suggestions(vocabulary, alerts, spoken)
        if (suggestions.isNotEmpty()) {
            SettingsGroup(dividerInset = 56.dp) {
                for (word in suggestions) {
                    item {
                        SettingRow(
                            tr("הוספה: %1", "Add: %1", listOf(AlertSuggestions.label(word, Localization.language))),
                            icon = Icons.Rounded.Add,
                            onClick = {
                                val id = UUID.randomUUID()
                                onChange { ImportantWords.adding(word, it, id) }
                            },
                        )
                    }
                }
            }
        }
        if (heard.isNotEmpty()) {
            SectionHeader(tr("נשמעו לאחרונה", "Recently heard"))
            SettingsGroup {
                for (hit in heard) {
                    item {
                        Row(
                            modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) { }.padding(horizontal = 16.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(16.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(AlertSuggestions.said(hit.match, Localization.language), style = MaterialTheme.typography.bodyLarge)
                                heardBy(hit)?.let { Text(it, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                            }
                            Text(clockTime(hit.timestamp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
        }
    }
    pendingDelete?.let { alert ->
        AlertDialog(
            onDismissRequest = { pendingDeleteId = null },
            title = { Text(tr("למחוק את ״%1״?", "Delete “%1”?", listOf(shown(alert.phrase)))) },
            text = { DialogText(tr("הטלפון יפסיק להתריע כשהמילה הזו תיאמר.", "The phone will stop alerting when this word is said.")) },
            confirmButton = {
                TextButton(
                    onClick = {
                        pendingDeleteId = null
                        onChange { ImportantWords.removing(alert.id, it) }
                    },
                ) { Text(tr("למחוק", "Delete"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { pendingDeleteId = null }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
}

private fun shown(phrase: String) = AlertSuggestions.shown(phrase, Localization.language)

@Composable
private fun ImportantWordRow(alert: KeywordAlert, shown: String, note: String?, onSwitch: (Boolean) -> Unit, onDelete: () -> Unit) {
    val delete = tr("מחיקה", "Delete")
    var menu by remember { mutableStateOf(false) }
    Box {
        SettingSwitchRow(
            shown,
            alert.isEnabled,
            onSwitch,
            modifier = Modifier
                .onHold { menu = true }
                .semantics { customActions = listOf(CustomAccessibilityAction(delete) { onDelete(); true }) },
            subtitle = note,
        )
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            DropdownMenuItem(text = { Text(delete) }, onClick = { menu = false; onDelete() })
        }
    }
}
