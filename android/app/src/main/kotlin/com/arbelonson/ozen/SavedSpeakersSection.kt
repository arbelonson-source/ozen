package com.arbelonson.ozen

import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PersonAdd
import androidx.compose.material.icons.rounded.UploadFile
import androidx.compose.material.icons.rounded.Vibration
import androidx.compose.material3.Icon
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.NumberText
import com.arbelonson.ozen.core.RecordingImport
import com.arbelonson.ozen.core.SavedSpeaker
import com.arbelonson.ozen.core.SliderSpeech
import com.arbelonson.ozen.core.SpeakerProfile
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.DialogText
import com.arbelonson.ozen.ui.SettingRow
import com.arbelonson.ozen.ui.SettingSwitchRow
import com.arbelonson.ozen.ui.SettingsGroup
import kotlin.math.abs
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch

/** What Settings asks of the captions about the people saved by voice, as the iPhone's view model answers it. */
interface SpeakerBook {
    /** The microphone's level now, 0 to 1, for the meter while a voice is recorded. */
    val inputLevel: Float

    /** Every voice print saved under this name predates the current voice model, so the person is never named until recorded again. */
    fun needsNewRecording(speaker: SavedSpeaker): Boolean

    /** Every voice print of [name] takes the new name, and so do the lines on screen and in saved conversations. */
    fun renameSpeaker(name: String, to: String)

    /** Every voice print of [name] is deleted, and the lines on screen stop showing the name. */
    fun removeSpeaker(name: String)

    /** Applies the caption choice to every recording saved under [name]. */
    fun setSpeakerHidden(name: String, hidden: Boolean) {}

    fun setSpeakerSeparation(threshold: Float)

    /** Whether a copy of damaged settings is still kept on the phone. */
    suspend fun hasDamagedSettingsCopy(): Boolean = false

    /** Deletes that copy. False when it could not be deleted. */
    suspend fun deleteDamagedSettingsCopy(): Boolean = false

    /**
     * Records [seconds] of the person talking, captions paused meanwhile,
     * and saves the voice print under [name]. False when the recording was
     * too short or too quiet for a print, or was stopped.
     */
    suspend fun recordSpeaker(name: String, seconds: Double, onProgress: (Double) -> Unit): Boolean

    /**
     * Saves one voice print per recording, under the name in its file
     * name ("Savta 2.m4a" is Savta), and says who was added and which
     * files were not: no name, or too little speech.
     */
    suspend fun addRecordings(recordings: List<Uri>): RecordingImport.Result
}

/**
 * Recordings being added, held by the app rather than the screen, as on
 * the iPhone: closing Settings or turning the phone partway through used
 * to stop it with only some of them saved and nothing said; now every
 * recording is saved and the result waits for Settings to show it.
 */
internal object RecordingImports {
    private val scope = MainScope()
    val importing = MutableStateFlow(false)
    val imported = MutableStateFlow<RecordingImport.Result?>(null)

    fun start(speakers: SpeakerBook, recordings: List<Uri>) {
        importing.value = true
        scope.launch {
            try {
                imported.value = speakers.addRecordings(recordings)
            } finally {
                importing.value = false
            }
        }
    }
}

/**
 * The saved people, each once however many recordings they have, as on
 * the iPhone: a tap renames the person everywhere, Delete asks first, and
 * a person only an older version recorded says how to fix it.
 */
@Composable
internal fun SavedSpeakersSection(profiles: List<SpeakerProfile>, speakers: SpeakerBook, onAdd: () -> Unit, settingsWereReset: Boolean = false) {
    SectionHeader(tr("דוברים שמורים", "Saved speakers"))
    var renaming by rememberSaveable { mutableStateOf<String?>(null) }
    var removing by rememberSaveable { mutableStateOf<String?>(null) }
    val importing by RecordingImports.importing.collectAsState()
    val imported by RecordingImports.imported.collectAsState()
    val pick = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { picked ->
        if (picked.isNotEmpty()) RecordingImports.start(speakers, picked)
    }
    val savedSpeakers = remember(profiles) { SavedSpeaker.grouping(profiles) }
    if (profiles.isNotEmpty()) {
        val usableIDs = remember(profiles) {
            profiles.filter { profile ->
                // Match HiddenVoiceGate. A zero, non-finite or overflowing print has no usable direction.
                val norm = profile.embedding.fold(0f) { sum, sample -> sum + sample * sample }
                norm > 0f && norm.isFinite()
            }.mapTo(HashSet()) { it.id }
        }
        SettingsGroup {
            for (speaker in savedSpeakers) {
                item {
                    SavedSpeakerControls(
                        speaker, speakers,
                        usablePrints = speaker.copy(profileIDs = speaker.profileIDs.filter { it in usableIDs }),
                        onRename = { renaming = speaker.name },
                        onDelete = { removing = speaker.name },
                    )
                }
            }
        }
        Footnote(
            tr(
                "כשהאפשרות מופעלת, הכתוביות מתעכבות מעט בזמן זיהוי הקול. הזיהוי עלול לטעות.",
                "When this is on, captions wait briefly for a voice match. Ozen can mistake one voice for another.",
            ),
        )
    }
    SettingsGroup(dividerInset = 56.dp) {
        item { SettingRow(tr("הוספת דובר", "Add speaker"), icon = Icons.Rounded.PersonAdd, onClick = onAdd) }
        item {
            SettingRow(
                tr("הוספה מהקלטות קיימות", "Add from existing recordings"),
                icon = Icons.Rounded.UploadFile,
                onClick = { pick.launch(arrayOf("audio/*")) },
                enabled = !importing,
                trailing = if (importing && !ReducedMotion.isOn()) {
                    { CircularProgressIndicator(modifier = Modifier.size(20.dp), strokeWidth = 2.dp) }
                } else {
                    null
                },
            )
        }
    }
    Footnote(
        tr(
            "דובר שמור מזוהה בשמו כבר מהמשפט הראשון. אפשר גם ללחוץ לחיצה ארוכה על שורה בכתוביות, לבחור ״מי מדבר?״ ולתת שם אחרי שהאדם כבר דיבר. בהוספה מהקלטות, כל קובץ נשמר תחת השם שבשם הקובץ: ״סבתא 1״ ו״סבתא 2״ הן שתי הקלטות של סבתא. בכל קובץ צריך לדבר רק אדם אחד.",
            "A saved speaker is recognized by name from the first sentence. You can also press and hold a line in the captions, choose “Who is speaking?”, and give a name after the person has already spoken. When adding from recordings, each file is saved under the name in its file name: “Grandma 1” and “Grandma 2” are two recordings of Grandma. Only one person should speak in each file.",
        ),
    )
    DamagedSettingsCopy(speakers, settingsWereReset)
    imported?.let { result ->
        AlertDialog(
            onDismissRequest = { RecordingImports.imported.value = null },
            title = { Text(tr("הקלטות", "Recordings")) },
            text = { DialogText(result.summary) },
            confirmButton = { TextButton(onClick = { RecordingImports.imported.value = null }) { Text(tr("אישור", "OK")) } },
        )
    }
    renaming?.let { name ->
        RenameSpeakerDialog(
            name,
            savedSpeakers = savedSpeakers,
            onRename = { newName ->
                renaming = null
                speakers.renameSpeaker(name, newName)
            },
            onDismiss = { renaming = null },
        )
    }
    removing?.let { name ->
        val message = if (savedSpeakers.any { it.name == name && it.isHidden }) {
            tr(
                "המילים של האדם הזה עלולות להופיע שוב בכתוביות. כדי להסתיר אותן, צריך להקליט את הקול מחדש ולהפעיל את האפשרות ״%1״.",
                "Ozen may caption this person again. To hide their words, record their voice again and turn on “%1”.",
                listOf(hideSpeakerTitle()),
            )
        } else {
            tr("כדי שיזוהו שוב בשמם, צריך להקליט את הקול שלהם מחדש.", "To be recognized by name again, their voice needs to be recorded again.")
        }
        AlertDialog(
            onDismissRequest = { removing = null },
            title = { Text(tr("למחוק את %1 מהדוברים השמורים?", "Delete %1 from saved speakers?", listOf(name))) },
            text = { DialogText(message) },
            confirmButton = {
                TextButton(
                    onClick = {
                        removing = null
                        speakers.removeSpeaker(name)
                    },
                ) { Text(tr("מחיקה", "Delete"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { removing = null }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
}

@Composable
private fun DamagedSettingsCopy(speakers: SpeakerBook, settingsWereReset: Boolean) {
    var exists by remember { mutableStateOf(false) }
    var confirming by rememberSaveable { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    // Asked again when settings are reset while this screen is open.
    LaunchedEffect(speakers, settingsWereReset) {
        exists = speakers.hasDamagedSettingsCopy()
        failed = false
    }
    if (!exists) return
    val title = tr("מחיקת עותק ההגדרות הפגום", "Delete damaged settings copy")
    TextButton(onClick = { confirming = true }, enabled = !deleting, modifier = Modifier.padding(horizontal = 8.dp)) {
        Text(title, color = MaterialTheme.colorScheme.error)
    }
    if (failed) {
        Text(
            tr("לא ניתן למחוק את העותק. אפשר לנסות שוב.", "Couldn’t delete the copy. Try again."),
            modifier = Modifier.padding(horizontal = 16.dp).semantics { liveRegion = LiveRegionMode.Polite },
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.error,
        )
    }
    if (confirming) {
        AlertDialog(
            onDismissRequest = { confirming = false },
            title = { Text(title) },
            text = { DialogText(tr("העותק עשוי להכיל שמות וטביעות קול. מחיקתו לא תשנה את ההגדרות הנוכחיות. לא ניתן לבטל את המחיקה.", "The copy may contain names and voice prints. Deleting it won’t change your current settings. This can’t be undone.")) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirming = false
                        deleting = true
                        // Cleared first, so that failing again is announced again.
                        failed = false
                        scope.launch {
                            if (speakers.deleteDamagedSettingsCopy()) exists = false else failed = true
                            deleting = false
                        }
                    },
                ) { Text(tr("מחיקה", "Delete"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirming = false }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
}

private fun hideSpeakerTitle() = tr("לא להציג בכתוביות את המילים של האדם הזה", "Don't caption this person")

@Composable
private fun SavedSpeakerControls(
    speaker: SavedSpeaker,
    speakers: SpeakerBook,
    usablePrints: SavedSpeaker,
    onRename: () -> Unit,
    onDelete: () -> Unit,
) {
    val name = speaker.name
    // A valid old print and an empty current print cannot stand in for one usable current print.
    val needsRecording = usablePrints.profileIDs.isEmpty() || speakers.needsNewRecording(usablePrints)
    val hiddenWarning = if (needsRecording && speaker.isHidden) {
        tr("הקול הזה לא מזוהה. המילים עדיין עשויות להופיע בכתוביות. בחרו ״הוספת דובר״ והזינו שוב את אותו השם.", "This voice cannot be recognized. Their words may still appear. Choose “Add speaker” and use the same name.")
    } else null
    val largeText = LocalDensity.current.fontScale > LARGEST_ORDINARY_FONT_SCALE
    val deleteWho = tr("מחיקת %1", "Delete %1", listOf(name))
    val delete: @Composable () -> Unit = {
        TextButton(onClick = onDelete, modifier = Modifier.semantics { contentDescription = deleteWho }) {
            Text(tr("מחיקה", "Delete"), Modifier.clearAndSetSemantics {})
        }
    }
    Column(Modifier.testTag("savedSpeaker:$name")) {
        Row(
            modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = 16.dp, end = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            if (!largeText) Icon(Icons.Rounded.Person, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
            Column(
                modifier = Modifier.weight(1f)
                    .clickable(onClickLabel = tr("שינוי שם", "Rename"), role = Role.Button, onClick = onRename)
                    .heightIn(min = 48.dp)
                    .padding(vertical = 8.dp),
                verticalArrangement = Arrangement.Center,
            ) {
                Text(name, style = MaterialTheme.typography.titleMedium)
                if (needsRecording) {
                    // The switch reads the warning with its state. Leave it out of the Rename label.
                    Box(if (hiddenWarning == null) Modifier else Modifier.clearAndSetSemantics {}) {
                        Text(
                            hiddenWarning ?: if (speakers.needsNewRecording(speaker)) {
                                tr("נשמר בגרסה ישנה ולכן לא מזוהה. כדי לתקן, בחרו ״הוספת דובר״ והזינו שוב את אותו השם.", "Saved by an older version and not recognized. To fix: “Add speaker” with the same name.")
                            } else {
                                tr("כדי שיזוהו שוב בשמם, צריך להקליט את הקול שלהם מחדש.", "To be recognized by name again, their voice needs to be recorded again.")
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = cautionOrange(),
                        )
                    }
                }
            }
            if (!largeText) delete()
        }
        if (largeText) Row(Modifier.align(Alignment.End).padding(end = 8.dp)) { delete() }
        val hide = hideSpeakerTitle()
        SettingSwitchRow(
            title = hide,
            checked = speaker.isHidden,
            onCheckedChange = { hidden ->
                if (!hidden || !needsRecording) speakers.setSpeakerHidden(name, hidden)
            },
            modifier = Modifier.testTag("hideSpeaker:$name").semantics {
                val label = "\u2068$name\u2069 — $hide"
                contentDescription = if (hiddenWarning == null) label else "$label. $hiddenWarning"
            },
            enabled = !needsRecording || speaker.isHidden,
        )
    }
}

@Composable
private fun RenameSpeakerDialog(name: String, savedSpeakers: List<SavedSpeaker>, onRename: (String) -> Unit, onDismiss: () -> Unit) {
    var draft by rememberSaveable(name) { mutableStateOf(name) }
    var merging by rememberSaveable(name) { mutableStateOf<String?>(null) }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("שינוי שם", "Rename")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(tr("השם החדש יופיע גם בשורות שכבר מוצגות.", "The new name will also appear on lines already in the captions."))
                OutlinedTextField(
                    value = draft,
                    onValueChange = { draft = it },
                    label = { Text(tr("שם", "Name")) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(autoCorrectEnabled = false),
                )
            }
        },
        confirmButton = {
            TextButton(
                onClick = {
                    val target = SavedPersonMerge.target(name, draft, savedSpeakers.map { it.name })
                    if (target == null) onRename(draft) else merging = target
                },
            ) { Text(tr("שמירה", "Save")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("ביטול", "Cancel")) } },
    )
    merging?.let { target ->
        val (question, explanation) = SavedPersonMerge.question(target)
        val pair = savedSpeakers.filter { it.name == name || it.name == target }
        val message = if (pair.any { it.isHidden } && pair.any { !it.isHidden }) {
            "$explanation\n\n${hideSpeakerTitle()} — ${tr("כבוי", "Off")}"
        } else explanation
        AlertDialog(
            onDismissRequest = { merging = null },
            title = { Text(question) },
            text = { DialogText(message) },
            confirmButton = { TextButton(onClick = { merging = null; onRename(target) }) { Text(tr("מיזוג", "Merge")) } },
            dismissButton = { TextButton(onClick = { merging = null }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
}

/**
 * As on the iPhone: the buzz when talk resumes, and how readily two
 * voices count as one person. The separation is kept when the slider is
 * let go, on the nearest of its 0.05 stops, as the speech rate slider:
 * a screen reader crosses it in 15 swipes, not 75.
 */
@Composable
internal fun BehaviourSection(buzzWhenTalkResumes: Boolean, onBuzz: (Boolean) -> Unit, separation: Float, onSeparation: (Float) -> Unit) {
    SectionHeader(tr("התנהגות", "Behavior"))
    var shown by remember(separation) { mutableFloatStateOf(separation) }
    val label = tr("רגישות הפרדת דוברים", "Speaker separation sensitivity")
    val value = NumberText.decimal(shown.toDouble(), 2)
    val usual = AppSettings.default.speakerSimilarityThreshold
    SettingsGroup(dividerInset = 56.dp) {
        item {
            SettingSwitchRow(tr("רטט כשמישהו מתחיל לדבר אחרי שקט", "Vibrate when someone starts talking after silence"), buzzWhenTalkResumes, onBuzz, icon = Icons.Rounded.Vibration)
        }
        item {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                Row(modifier = Modifier.clearAndSetSemantics {}, verticalAlignment = Alignment.CenterVertically) {
                    Text(label, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
                    Text(value, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                Slider(
                    value = shown,
                    onValueChange = { shown = it },
                    onValueChangeFinished = { onSeparation(SliderStops.speakerSeparation.kept(shown)) },
                    valueRange = SliderStops.speakerSeparation.range,
                    steps = SliderStops.speakerSeparation.steps,
                    modifier = Modifier.semantics {
                        contentDescription = label
                        stateDescription = SliderSpeech.speakerSeparation(shown.toDouble())
                    },
                )
                Row {
                    Text(tr("מאחד יותר", "More merging"), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.weight(1f))
                    Text(tr("מפריד יותר", "More separating"), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                if (abs(shown - usual) > 0.005f) {
                    TextButton(onClick = { onSeparation(usual) }) { Text(tr("חזרה להגדרה הרגילה", "Back to the usual setting")) }
                }
            }
        }
    }
    Footnote(
        tr(
            "אם האפליקציה ממציאה ״דובר 3״ לאדם שכבר דיבר, הזיזו לכיוון ״מאחד יותר״. אם היא מאחדת שני אנשים, הזיזו לכיוון ״מפריד יותר״.",
            "If the app invents “Speaker 3” for someone who already spoke, move toward “More merging”. If it merges two people, move toward “More separating”.",
        ),
    )
}
