package com.arbelonson.ozen

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.systemBars
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.displayCutout
import androidx.compose.foundation.layout.union
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Fullscreen
import androidx.compose.material.icons.rounded.Replay
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Snackbar
import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.traversalIndex
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.QuickPhraseUndo
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.DialogText
import com.arbelonson.ozen.ui.OzenTopBar
import com.arbelonson.ozen.ui.PrimaryButton
import com.arbelonson.ozen.ui.SettingsGroup
import com.arbelonson.ozen.ui.TonalButton
import kotlinx.coroutines.launch

/**
 * The other direction of the conversation, as on the iPhone: she types a
 * reply, or taps one she uses all the time, and the phone says it. What
 * she typed stays in the field after it is said, so a typo caught right
 * after is fixed without retyping, and the sentence said last can be said
 * again when the other person didn't catch it.
 */
@Composable
internal fun SayScreen(
    draft: String,
    onDraft: (String) -> Unit,
    speaking: Boolean,
    phrases: List<String>,
    canSay: (String) -> Boolean,
    onSpeak: (String) -> Boolean,
    onStop: () -> Unit,
    onAddPhrase: (String) -> Unit,
    onRemovePhrase: (String) -> Unit,
    onRestorePhrase: (String, Int) -> Unit,
    onMovePhrase: (String, Int) -> Unit,
    onRestorePhrases: () -> Unit,
    phrasesAreDefault: Boolean,
    look: CaptionTheme,
    captionSize: Double,
    onClose: () -> Unit,
    voiceNotices: List<String> = emptyList(),
    notSpoken: Boolean = false,
    onTryAgain: () -> Unit = {},
) {
    BackHandler(onBack = onClose)
    var lastTyped by rememberSaveable { mutableStateOf<String?>(null) }
    var editing by rememberSaveable { mutableStateOf(false) }
    var newPhrase by rememberSaveable { mutableStateOf("") }
    var confirmingRestore by rememberSaveable { mutableStateOf(false) }
    var bigLetters by rememberSaveable { mutableStateOf(false) }
    val focusManager = LocalFocusManager.current
    val context = LocalContext.current
    // A deleted phrase is offered back for a while; the snackbar is read out by screen readers.
    val undo = remember { SnackbarHostState() }
    // Both before the big letters return below, so opening them does not cancel a waiting Undo.
    val scope = rememberCoroutineScope()
    val addNew = { text: String ->
        val trimmed = text.trim()
        val isNew = trimmed.isNotEmpty() && trimmed !in phrases
        if (isNew) undo.currentSnackbarData?.dismiss()
        onAddPhrase(text)
        if (isNew) ScreenReader.saidAdded(context, trimmed)
    }
    val addPhrase = {
        addNew(newPhrase)
        newPhrase = ""
    }
    // What the pad says becomes "Play again" here, as on the iPhone.
    val speakTyped = {
        val phrase = draft.trim()
        if (phrase.isNotEmpty() && onSpeak(phrase)) lastTyped = phrase
    }
    // Only as the screen opens: back from the pad, as on the iPhone, the
    // keyboard would otherwise cover what she came back to tap. Nor over
    // the phrase editor when a turn of the phone rebuilds the screen.
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { if (!bigLetters && !editing) focus.requestFocus() }
    // Opened again on an earlier draft: typing goes on after it. Text set
    // from outside becomes the field's own, as on the big letters.
    var typing by rememberSaveable(stateSaver = TextFieldValue.Saver) { mutableStateOf(TextFieldValue()) }
    val typed = typingValue(draft, typing)
    SideEffect { typing = typed }
    if (bigLetters) {
        BigTextScreen(draft, onDraft, look, captionSize, canSpeak = canSay(draft), onSpeak = speakTyped, onClose = { bigLetters = false }, notSpoken = notSpoken, onTryAgain = onTryAgain)
        return
    }
    val play = tr("השמעה", "Play")
    val deletePhrase = { phrase: String ->
        val at = phrases.indexOf(phrase)
        onRemovePhrase(phrase)
        val screenReaderOn = ScreenReader.isOn(context)
        val message = QuickPhraseUndo.deletedMessage(phrase, screenReaderOn)
        val action = tr("החזרה", "Undo")
        // With a screen reader on, Undo stays until the next edit or until the screen closes.
        val duration = if (QuickPhraseUndo.keepMillis(screenReaderOn) == null) SnackbarDuration.Indefinite else SnackbarDuration.Long
        scope.launch {
            undo.currentSnackbarData?.dismiss()
            if (undo.showSnackbar(message, action, duration = duration) == SnackbarResult.ActionPerformed) onRestorePhrase(phrase, at)
        }
        Unit
    }
    Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.surface) {
        Column(modifier = Modifier.fillMaxSize().imePadding()) {
            Column(modifier = Modifier.fillMaxWidth().weight(1f).verticalScroll(rememberScrollState())) {
                OzenTopBar(tr("להגיד משהו", "Say something"), onClose = onClose, closeLabel = tr("סגירה", "Close"))
                Column(
                    modifier = Modifier.windowInsetsPadding(WindowInsets.systemBars.union(WindowInsets.displayCutout).only(WindowInsetsSides.Horizontal)).padding(horizontal = 16.dp).navigationBarsPadding(),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    OutlinedTextField(
                        value = typed,
                        onValueChange = {
                            typing = it
                            if (it.text != draft) onDraft(it.text)
                        },
                        placeholder = { Text(tr("הקלידו מה להגיד…", "Type what to say…")) },
                        textStyle = MaterialTheme.typography.titleLarge,
                        maxLines = 4,
                        shape = MaterialTheme.shapes.large,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                        keyboardActions = KeyboardActions(onSend = { speakTyped() }),
                        modifier = Modifier.fillMaxWidth().focusRequester(focus),
                    )
                    ReplyButtons {
                        // Stop is always there, dimmed until the phone talks: it used to appear
                        // where Play had been, so a second tap on Play, by someone who can't hear
                        // that the sentence had started, cut it off.
                        PrimaryButton(
                            play,
                            onClick = speakTyped,
                            icon = Icons.AutoMirrored.Rounded.VolumeUp,
                            enabled = draft.isNotBlank() && canSay(draft),
                        )
                        TonalButton(tr("עצירה", "Stop"), onClick = onStop, icon = Icons.Rounded.Stop, enabled = speaking)
                    }
                    lastTyped?.let { phrase ->
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedButton(
                                onClick = { onSpeak(phrase) },
                                enabled = canSay(phrase),
                                modifier = Modifier.weight(1f).heightIn(min = 48.dp).semantics { contentDescription = tr("השמעה חוזרת: %1", "Play again: %1", listOf(phrase)) },
                            ) {
                                Icon(Icons.Rounded.Replay, contentDescription = null, modifier = Modifier.size(18.dp))
                                Spacer(Modifier.width(8.dp))
                                Text(phrase, maxLines = PhraseLines.limit(LocalDensity.current.fontScale), overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                            }
                            if (phrase !in phrases) {
                                IconButton(onClick = { addNew(phrase) }, modifier = Modifier.semantics { contentDescription = tr("הוספה למשפטים המוכנים", "Add to quick phrases") }) {
                                    Icon(Icons.Rounded.Add, contentDescription = null)
                                }
                            }
                        }
                    }
                    // As on the iPhone, a screen reader hears what the big letters are for.
                    val bigLettersFor = tr("כדי שמישהו יוכל לכתוב לכם, או כדי להראות למי שמולכם מה כתבתם", "Let someone write to you, or show the person you’re talking with what you wrote")
                    TonalButton(
                        tr("מסך מלא באותיות גדולות", "Full screen, big letters"),
                        onClick = { bigLetters = true },
                        icon = Icons.Rounded.Fullscreen,
                        modifier = Modifier.fillMaxWidth().semantics { onClick(label = bigLettersFor) { bigLetters = true; true } },
                    )
                    if (UILanguage.isUnreadable(draft, Localization.language)) Text(VoiceNotice.unreadableText(), color = cautionOrange())
                    if (notSpoken) NotSpokenNotice(cautionOrange(), onTryAgain)
                    VoiceNotices(voiceNotices)
                    MediaVolumeNotice()
                    SpeakingRouteNotice()
                    LabelAndValue(
                        modifier = Modifier.padding(top = 8.dp, start = 16.dp),
                        label = {
                            Text(tr("משפטים מוכנים", "Quick phrases"), style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurface, modifier = Modifier.semantics { heading() })
                        },
                        value = {
                            TextButton(
                                onClick = {
                                    editing = !editing
                                    if (editing) focusManager.clearFocus()
                                },
                            ) {
                                if (!editing) {
                                    Icon(Icons.Rounded.Edit, contentDescription = null, modifier = Modifier.size(18.dp))
                                    Spacer(Modifier.width(8.dp))
                                }
                                Text(if (editing) tr("סיום", "Done") else tr("עריכה", "Edit"))
                            }
                        },
                    )
                    if (editing) {
                        Text(tr("לחיצה על משפט מאפשרת להזיז אותו או למחוק אותו.", "Tap a phrase to move it or delete it."), color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(horizontal = 16.dp))
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            OutlinedTextField(
                                value = newPhrase,
                                onValueChange = { newPhrase = it },
                                placeholder = { Text(tr("משפט חדש", "New phrase")) },
                                singleLine = true,
                                shape = MaterialTheme.shapes.large,
                                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                                keyboardActions = KeyboardActions(onDone = { if (newPhrase.isNotBlank()) addPhrase() }),
                                modifier = Modifier.weight(1f),
                            )
                            IconButton(onClick = addPhrase, enabled = newPhrase.isNotBlank(), modifier = Modifier.semantics { contentDescription = tr("הוספה", "Add") }) {
                                Icon(Icons.Rounded.Add, contentDescription = null)
                            }
                        }
                        SettingsGroup {
                            phrases.forEachIndexed { at, phrase ->
                                item {
                                    EditablePhraseRow(
                                        phrase,
                                        onMoveUp = { undo.currentSnackbarData?.dismiss(); onMovePhrase(phrase, -1) }.takeIf { at > 0 },
                                        onMoveDown = { undo.currentSnackbarData?.dismiss(); onMovePhrase(phrase, 1) }.takeIf { at < phrases.lastIndex },
                                        onDelete = { deletePhrase(phrase) },
                                    )
                                }
                            }
                        }
                        TextButton(onClick = { confirmingRestore = true }, enabled = !phrasesAreDefault) {
                            Text(tr("שחזור ברירת המחדל", "Restore defaults"), color = if (phrasesAreDefault) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.error)
                        }
                    } else {
                        val sayableNow = phrases.map { it to canSay(it) }
                        SettingsGroup {
                            for ((phrase, sayable) in sayableNow) {
                                item {
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clickable(enabled = sayable, onClickLabel = play, role = Role.Button) { onSpeak(phrase) }
                                            .heightIn(min = 56.dp)
                                            .padding(horizontal = 16.dp, vertical = 8.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(16.dp),
                                    ) {
                                        Text(
                                            phrase,
                                            style = MaterialTheme.typography.bodyLarge,
                                            color = if (sayable) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.onSurfaceVariant,
                                            modifier = Modifier.weight(1f),
                                        )
                                        Icon(Icons.AutoMirrored.Rounded.VolumeUp, contentDescription = null, tint = if (sayable) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                            }
                        }
                    }
                    Spacer(Modifier.height(16.dp))
                }
            }
            // Under the page, not over it: over it, the end of the page, Restore defaults
            // there, sat under the Undo bar and could not be scrolled out from under it.
            // Read before the page, so a screen reader finds Undo at once.
            SnackbarHost(undo, modifier = Modifier.align(Alignment.CenterHorizontally).semantics { isTraversalGroup = true; traversalIndex = -1f }) {
                Snackbar(it, modifier = Modifier.navigationBarsPadding().padding(16.dp))
            }
        }
    }
    if (confirmingRestore) {
        AlertDialog(
            onDismissRequest = { confirmingRestore = false },
            title = { Text(tr("לחזור למשפטים המוכנים המקוריים?", "Restore the default phrases?")) },
            text = { DialogText(tr("המשפטים שנוספו או שונו יימחקו.", "Phrases that were added or changed will be deleted.")) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmingRestore = false
                        undo.currentSnackbarData?.dismiss()
                        onRestorePhrases()
                    },
                ) { Text(tr("שחזור", "Restore"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmingRestore = false }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
}

@Composable
private fun ReplyButtons(content: @Composable () -> Unit) {
    Layout(content = content, modifier = Modifier.fillMaxWidth()) { (play, stop), constraints ->
        val width = constraints.maxWidth
        val gap = 8.dp.roundToPx()
        val available = width - gap
        val playMinimum = play.maxIntrinsicWidth(Constraints.Infinity)
        val stopMinimum = stop.maxIntrinsicWidth(Constraints.Infinity)
        // Keep both controls near the keyboard, giving a longer translation
        // the extra room it needs before moving Stop to a second row.
        if (playMinimum + stopMinimum <= available) {
            val playWidth = (available / 2).coerceIn(playMinimum, available - stopMinimum)
            val first = play.measure(Constraints.fixedWidth(playWidth))
            val second = stop.measure(Constraints.fixedWidth(available - playWidth))
            val height = maxOf(first.height, second.height)
            layout(width, height) {
                first.placeRelative(0, (height - first.height) / 2)
                second.placeRelative(playWidth + gap, (height - second.height) / 2)
            }
        } else {
            val first = play.measure(Constraints.fixedWidth(width))
            val second = stop.measure(Constraints.fixedWidth(width))
            layout(width, first.height + gap + second.height) {
                first.placeRelative(0, 0)
                second.placeRelative(0, first.height + gap)
            }
        }
    }
}

/** Held, or through the screen reader's action, a phrase is deleted at once, as the iPhone's swipe does; the screen offers it back. */
@Composable
private fun EditablePhraseRow(phrase: String, onMoveUp: (() -> Unit)?, onMoveDown: (() -> Unit)?, onDelete: () -> Unit) {
    // The iPhone drags a phrase to its place; here, as with Delete, the
    // hold menu and the screen reader move it a place at a time.
    val choices = listOfNotNull(
        onMoveUp?.let { tr("הזזה למעלה", "Move up") to it },
        onMoveDown?.let { tr("הזזה למטה", "Move down") to it },
        tr("מחיקה", "Delete") to onDelete,
    )
    var menu by remember { mutableStateOf(false) }
    Box {
        Text(
            phrase,
            style = MaterialTheme.typography.bodyLarge,
            modifier = Modifier
                .fillMaxWidth()
                .onHold { menu = true }
                .clickable(onClickLabel = tr("הזזה או מחיקה", "Move or delete"), role = Role.Button) { menu = true }
                .semantics { customActions = choices.map { (label, act) -> CustomAccessibilityAction(label) { act(); true } } }
                .heightIn(min = 56.dp)
                .padding(horizontal = 16.dp, vertical = 16.dp),
        )
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            for ((label, act) in choices) {
                DropdownMenuItem(text = { Text(label) }, onClick = { menu = false; act() })
            }
        }
    }
}
