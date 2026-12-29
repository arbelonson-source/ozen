package com.arbelonson.ozen

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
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
import com.arbelonson.ozen.ui.SettingSwitchRow
import com.arbelonson.ozen.ui.SettingsGroup
import java.util.UUID

/**
 * The words that make the phone buzz and mark their line when said, as on
 * the iPhone: added at the end, switched off without being lost, and
 * deleted only after asking, since losing the one that buzzes for a name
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
        WordEntry(
            label = tr("מילה או שם, למשל: סבתא", "A word or name, e.g., grandma"),
            draft = draft,
            onDraft = { draft = it },
            action = if (listed != null && !typedWordIsOn) tr("הפעלה", "Turn on") else tr("הוספה", "Add"),
            enabled = AlertSuggestions.canBeFound(draft) && !typedWordIsOn,
            onAdd = add,
            invalid = noLetters != null,
        )
        listed?.let {
            val shown = shown(it.phrase)
            WordEntryNote(
                if (it.isEnabled) {
                    tr("״%1״ כבר ברשימה.", "“%1” is already in the list.", listOf(shown))
                } else {
                    tr("״%1״ כבר ברשימה, במצב כבוי. הקישו על הפלוס כדי להפעיל אותה שוב.", "“%1” is already in the list, turned off. Tap the plus to turn it back on.", listOf(shown))
                },
            )
        }
        if (HebrewText.isInOtherLetters(draft, captionLanguage)) WordEntryNote(otherLetters)
        noLetters?.let { WordEntryNote(it, error = true) }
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
            FlowRow(
                modifier = Modifier.fillMaxWidth().padding(top = OzenSpacing.Unit),
                horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
                verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
            ) {
                for (word in suggestions) {
                    val label = AlertSuggestions.label(word, Localization.language)
                    OutlinedButton(
                        onClick = {
                            val id = UUID.randomUUID()
                            val watched = WatchedEdit<KeywordAlert> { ImportantWords.adding(word, it, id) }
                            onChange(watched::apply)
                            if (watched.accepted == true) ScreenReader.saidAdded(context, label)
                        },
                        modifier = Modifier.heightIn(min = OzenSpacing.MinTouch),
                        shape = MaterialTheme.shapes.medium,
                        contentPadding = PaddingValues(horizontal = 16.dp, vertical = OzenSpacing.Unit),
                    ) {
                        Text(tr("הוספה: %1", "Add: %1", listOf(label)))
                    }
                }
            }
        }
        Footnote(
            tr(
                "כשמילה מהרשימה נאמרת, הטלפון ירטוט והשורה תודגש בצהוב עם פעמון. גם צורות כמו ״לסבתא״ או ״וסבתא״ נחשבות. כדאי לכתוב מילים בלי ה׳ הידיעה: ״רופא״ ולא ״הרופא״, כדי שגם ״לרופא״ ייחשב.",
                "When a word from the list is said, the phone will vibrate and the line will be highlighted in yellow with a bell. Forms like “to grandma” or “and grandma” count too. It’s best to write words without a leading “the”: “doctor” instead of “the doctor”, so “to the doctor” counts too.",
            ),
        )
        if (heard.isNotEmpty()) {
            SectionHeader(tr("נשמעו לאחרונה", "Recently heard"))
            SettingsGroup {
                for (hit in heard) {
                    item {
                        LabelAndValue(
                            modifier = Modifier.fillMaxWidth().semantics(mergeDescendants = true) { }.padding(horizontal = 16.dp, vertical = 12.dp),
                            label = {
                                Column {
                                    Text(AlertSuggestions.said(hit.match, Localization.language), style = MaterialTheme.typography.titleMedium)
                                    heardBy(hit)?.let { Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                                }
                            },
                            value = {
                                Text(clockTime(hit.timestamp), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                            },
                        )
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
