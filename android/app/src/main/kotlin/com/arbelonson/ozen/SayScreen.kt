package com.arbelonson.ozen

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.Send
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Fullscreen
import androidx.compose.material.icons.rounded.MoreVert
import androidx.compose.material.icons.rounded.Replay
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.VolumeOff
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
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
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.traversalIndex
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.CallSource
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.IncomingCall
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.QuickPhraseUndo
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.DialogText
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.OzenTopBar
import com.arbelonson.ozen.ui.PrimaryButton
import com.arbelonson.ozen.ui.SettingsGroup
import kotlinx.coroutines.delay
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
    call: IncomingCall? = null,
    /** This phone's microphone reaches the caller right now. */
    callerHears: Boolean = true,
    /** The call that [draft] was typed in. */
    typedIn: String? = null,
) {
    // By link, what is typed goes to the caller's page and this phone stays quiet.
    val toCaller = call?.takeIf { it.source == CallSource.Link }
    BackHandler(onBack = onClose)
    // Forgotten as a call begins and ends: what was meant for the caller is
    // not to be said in the room afterwards, nor to the next. In an ordinary
    // call the microphone carries to the caller what the phone says.
    var lastTyped by rememberSaveable(call?.id) { mutableStateOf<String?>(null) }
    // A finger already on its way to Send must not land on Play, nor the
    // other way round: for a moment after the change neither does anything.
    var goesTo by remember { mutableStateOf(toCaller?.id) }
    LaunchedEffect(toCaller?.id) {
        if (goesTo != toCaller?.id) delay(CHANGED_MILLIS)
        goesTo = toCaller?.id
    }
    val typedBefore = call != null && typedIn != null && typedIn != call.id && draft.isNotBlank()
    val settled = goesTo == toCaller?.id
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
        undo.currentSnackbarData?.dismiss()
        onAddPhrase(text)
        ScreenReader.saidAdded(context, text)
    }
    val addPhrase: () -> Unit = {
        QuickPhrases.newEntry(newPhrase, phrases)?.let {
            addNew(it)
            newPhrase = ""
        }
    }
    // For the button and the keyboard's key alike.
    val canSpeakTyped = settled && !typedBefore && draft.isNotBlank() && canSay(draft)
    // What the pad says becomes "Play again" here, as on the iPhone.
    val speakTyped = {
        val phrase = draft.trim()
        if (canSpeakTyped && onSpeak(phrase)) {
            lastTyped = phrase
            // A message sent is shown as sent, and the field waits for the next one.
            if (toCaller != null) {
                onDraft("")
                ScreenReader.said(context, CallText.sent(phrase))
            }
        }
    }
    // Only as the screen opens: back from the pad, as on the iPhone, the
    // keyboard would otherwise cover what she came back to tap. Nor over
    // the phrase editor when a turn of the phone rebuilds the screen.
    var focusOnOpen by remember { mutableStateOf(!bigLetters && !editing) }
    // Opened again on an earlier draft: typing goes on after it. Text set
    // from outside becomes the field's own, as on the big letters.
    var typing by rememberSaveable(stateSaver = TextFieldValue.Saver) { mutableStateOf(TextFieldValue()) }
    val typed = typingValue(draft, typing)
    SideEffect { typing = typed }
    if (bigLetters) {
        BigTextScreen(
            draft, onDraft, look, captionSize, canSpeak = canSay(draft), onSpeak = speakTyped, onClose = { bigLetters = false }, settled = settled && !typedBefore, note = CallText.writtenInEndedCall.takeIf { typedBefore },
            notSpoken = notSpoken && toCaller == null, onTryAgain = onTryAgain, toCaller = toCaller != null,
        )
        return
    }
    val play = if (toCaller == null) tr("השמעה", "Play") else CallText.send
    val sayIcon = if (toCaller == null) Icons.AutoMirrored.Rounded.VolumeUp else Icons.AutoMirrored.Rounded.Send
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
        Column(modifier = Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
            ReplyPage(Modifier.weight(1f)) { draftLines, height ->
                // The phone on its side, with the keyboard up and the call's bar over it.
                val low = call != null && height < LOW
                OzenTopBar(if (call == null) tr("להגיד משהו", "Say something") else CallText.sayTitle, onClose = onClose, closeLabel = tr("סגירה", "Close"), insets = false)
                Column(
                    modifier = Modifier.padding(horizontal = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (call != null) Text(
                        when {
                            toCaller != null -> CallText.sayNote
                            callerHears -> CallText.sayNoteLine
                            else -> CallText.sayNoteLineMuted
                        },
                        style = MaterialTheme.typography.bodyLarge,
                    )
                    val focus = remember { FocusRequester() }
                    LaunchedEffect(Unit) {
                        if (focusOnOpen) {
                            focusOnOpen = false
                            focus.requestFocus()
                        }
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        OutlinedTextField(
                            value = typed,
                            onValueChange = {
                                // Some keyboards give their Send key as a new line. It is no part of the text.
                                if (TypedDraft.isReturn(draft, it.text)) {
                                    speakTyped()
                                } else {
                                    typing = it
                                    if (it.text != draft) onDraft(it.text)
                                }
                            },
                            placeholder = { Text(if (toCaller == null) tr("הקלידו מה להגיד…", "Type what to say…") else CallText.sayPrompt) },
                            textStyle = MaterialTheme.typography.titleLarge.copy(textDirection = TextDirection.Content),
                            maxLines = draftLines,
                            shape = MaterialTheme.shapes.large,
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                            keyboardActions = KeyboardActions(onSend = { speakTyped() }),
                            modifier = Modifier.weight(1f).focusRequester(focus).onPreviewKeyEvent { key ->
                                val enter = (key.key == Key.Enter || key.key == Key.NumPadEnter) && !key.isShiftPressed
                                if (enter && key.type == KeyEventType.KeyDown && key.nativeKeyEvent.repeatCount == 0) speakTyped()
                                enter
                            },
                        )
                        if (low) FilledIconButton(speakTyped, Modifier.size(OzenSpacing.MinTouch), enabled = canSpeakTyped) { Icon(sayIcon, contentDescription = play) }
                    }
                    if (toCaller != null) {
                        if (!low) PrimaryButton(play, onClick = speakTyped, Modifier.fillMaxWidth(), sayIcon, enabled = canSpeakTyped)
                        if (draft.trim().length > CallTexts.LONGEST_MESSAGE) Text(CallText.tooLong("${CallTexts.LONGEST_MESSAGE}"), color = cautionOrange(), modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
                    } else ReplyButtons {
                        // Stop is always there, dimmed until the phone talks: it used to appear
                        // where Play had been, so a second tap on Play, by someone who can't hear
                        // that the sentence had started, cut it off.
                        PrimaryButton(
                            play,
                            onClick = speakTyped,
                            icon = Icons.AutoMirrored.Rounded.VolumeUp,
                            enabled = canSpeakTyped,
                        )
                        StopReplyButton(speaking, onStop)
                    }
                    if (typedBefore) Text(CallText.writtenInEndedCall, color = cautionOrange(), modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
                    // Keep this target in place when the last reply appears. A second tap
                    // in the same spot should never unexpectedly play the reply again.
                    val bigLettersFor = tr("כדי שמישהו יוכל לכתוב לכם, או כדי להראות למי שמולכם מה כתבתם", "Let someone write to you, or show the person you’re talking with what you wrote")
                    if (toCaller == null) TextButton(
                        onClick = { bigLetters = true },
                        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).semantics { onClick(label = bigLettersFor) { bigLetters = true; true } },
                    ) {
                        Icon(Icons.Rounded.Fullscreen, contentDescription = null)
                        Spacer(Modifier.width(8.dp))
                        Text(tr("מסך מלא באותיות גדולות", "Full screen, big letters"), textAlign = TextAlign.Center)
                    }
                    if (toCaller == null && UILanguage.isUnreadable(draft, Localization.language)) Text(VoiceNotice.unreadableText(), color = cautionOrange())
                    if (notSpoken && toCaller == null) NotSpokenNotice(cautionOrange(), onTryAgain)
                    lastTyped?.let { phrase ->
                        // At large text the whole reply can span several screens.
                        // Keep the replay and save icons beside the first line.
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedButton(
                                onClick = { onSpeak(phrase) },
                                enabled = settled && canSay(phrase),
                                shape = MaterialTheme.shapes.large,
                                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
                                modifier = Modifier.weight(1f).heightIn(min = 48.dp).semantics { contentDescription = if (toCaller == null) tr("השמעה חוזרת: %1", "Play again: %1", listOf(phrase)) else CallText.sendAgain(phrase) },
                            ) {
                                ReplayIcon(phrase, Modifier.align(Alignment.Top))
                                Spacer(Modifier.width(8.dp))
                                Text(
                                    phrase,
                                    style = MaterialTheme.typography.labelLarge.copy(textDirection = TextDirection.Content),
                                    maxLines = PhraseLines.limit(LocalDensity.current.fontScale),
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                            if (phrase !in phrases) {
                                FilledTonalIconButton(
                                    onClick = { addNew(phrase) },
                                    modifier = Modifier.size(48.dp).semantics { contentDescription = tr("הוספה למשפטים המוכנים", "Add to quick phrases") },
                                ) {
                                    Icon(Icons.Rounded.Add, contentDescription = null)
                                }
                            }
                        }
                    }
                    if (toCaller == null) {
                        VoiceNotices(voiceNotices)
                        MediaVolumeNotice()
                        SpeakingRouteNotice()
                    }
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
                        val canAdd = QuickPhrases.newEntry(newPhrase, phrases) != null
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            OutlinedTextField(
                                value = newPhrase,
                                onValueChange = { newPhrase = it },
                                placeholder = { Text(tr("משפט חדש", "New phrase")) },
                                textStyle = MaterialTheme.typography.bodyLarge.copy(textDirection = TextDirection.Content),
                                maxLines = 3,
                                shape = MaterialTheme.shapes.large,
                                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done),
                                keyboardActions = KeyboardActions(onDone = { addPhrase() }),
                                modifier = Modifier.weight(1f),
                            )
                            FilledIconButton(
                                onClick = addPhrase,
                                enabled = canAdd,
                                modifier = Modifier.size(48.dp).semantics { contentDescription = tr("הוספה", "Add") },
                            ) {
                                Icon(Icons.Rounded.Add, contentDescription = null)
                            }
                        }
                        if (!canAdd && newPhrase.isNotBlank()) {
                            Text(
                                tr("״%1״ כבר ברשימה.", "“%1” is already in the list.", listOf(newPhrase.trim())),
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(horizontal = 16.dp).semantics { liveRegion = LiveRegionMode.Polite },
                            )
                        }
                        if (phrases.isNotEmpty()) {
                            Text(
                                tr("לחיצה על משפט מאפשרת להזיז אותו או למחוק אותו.", "Tap a phrase to move it or delete it."),
                                style = MaterialTheme.typography.bodyMedium,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(horizontal = 16.dp),
                            )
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
                        val sayableNow = phrases.map { it to (settled && canSay(it)) }
                        SettingsGroup {
                            for ((phrase, sayable) in sayableNow) {
                                item {
                                    PhraseRow(
                                        phrase = phrase,
                                        icon = if (sayable) sayIcon else Icons.Rounded.VolumeOff,
                                        enabled = sayable,
                                        modifier = Modifier.clickable(enabled = sayable, onClickLabel = play, role = Role.Button) {
                                            if (onSpeak(phrase) && toCaller != null) {
                                                lastTyped = phrase
                                                ScreenReader.said(context, CallText.sent(phrase))
                                            }
                                        },
                                    )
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
                Snackbar(it, modifier = Modifier.padding(16.dp))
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
private fun ReplyPage(modifier: Modifier, content: @Composable (Int, Dp) -> Unit) {
    BoxWithConstraints(modifier.fillMaxWidth()) {
        val style = MaterialTheme.typography.titleLarge
        val line = with(LocalDensity.current) { style.lineHeight.toDp() }
        // Above a keyboard keep the editor to whole lines in roughly two fifths of
        // the viewport, including the field's vertical padding. Longer replies scroll.
        val lines = ((maxHeight * 0.4f - 32.dp) / line).toInt().coerceIn(1, 4)
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
            content(lines, this@BoxWithConstraints.maxHeight)
        }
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

@Composable
private fun StopReplyButton(speaking: Boolean, onStop: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val target = if (speaking) 1f else 0f
    val emphasis = if (ReducedMotion.isOn()) target else animateFloatAsState(
        target, tween(if (speaking) 300 else 160), label = "Speech playback",
    ).value
    val fill = lerp(colors.surfaceContainerHighest, colors.primaryContainer, emphasis)
    FilledTonalButton(
        onClick = onStop,
        enabled = speaking,
        modifier = Modifier.heightIn(min = 56.dp).semantics { contentDescription = tr("עצירת הדיבור", "Stop speaking") },
        shape = RoundedCornerShape(28.dp - 12.dp * emphasis),
        border = BorderStroke(2.dp, colors.primary.copy(alpha = emphasis)),
        colors = ButtonDefaults.filledTonalButtonColors(
            containerColor = fill,
            contentColor = colors.onPrimaryContainer,
            disabledContainerColor = fill,
        ),
        contentPadding = PaddingValues(horizontal = 24.dp, vertical = 12.dp),
    ) {
        // One outward pulse on speech start. Only the artwork moves, so Stop
        // works immediately even if playback ends before the pulse finishes.
        Icon(
            Icons.Rounded.Stop,
            contentDescription = null,
            modifier = Modifier.size(20.dp).drawBehind {
                if (speaking && emphasis < 1f) {
                    drawCircle(
                        color = colors.primary,
                        radius = (7.dp + 8.dp * emphasis).toPx(),
                        alpha = 0.8f * (1f - emphasis),
                        style = Stroke(1.5.dp.toPx()),
                    )
                }
            },
        )
        Spacer(Modifier.width(8.dp))
        Text(tr("עצירה", "Stop"), style = MaterialTheme.typography.labelLarge)
    }
}

@Composable
private fun ReplayIcon(phrase: String, modifier: Modifier) {
    val turn = if (ReducedMotion.isOn()) null else remember(phrase) { Animatable(0f) }
    if (turn != null) LaunchedEffect(turn) { turn.animateTo(1f, tween(320)) }
    Icon(
        Icons.Rounded.Replay,
        contentDescription = null,
        modifier = modifier.size(18.dp).graphicsLayer {
            val remaining = 1f - (turn?.value ?: 1f)
            rotationZ = 85f * remaining
            scaleX = 1f - 0.2f * remaining
            scaleY = scaleX
        },
    )
}

@Composable
private fun PhraseRow(phrase: String, icon: ImageVector, enabled: Boolean, modifier: Modifier) {
    val colors = MaterialTheme.colorScheme
    Row(
        modifier = modifier.fillMaxWidth().heightIn(min = 56.dp).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(
            phrase,
            style = MaterialTheme.typography.bodyLarge.copy(textDirection = TextDirection.Content),
            color = if (enabled) colors.onSurface else colors.onSurfaceVariant,
            modifier = Modifier.weight(1f),
        )
        Icon(icon, contentDescription = null, tint = if (enabled) colors.primary else colors.onSurfaceVariant)
    }
}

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
        PhraseRow(
            phrase = phrase,
            icon = Icons.Rounded.MoreVert,
            enabled = true,
            modifier = Modifier
                .onHold { menu = true }
                .clickable(onClickLabel = tr("הזזה או מחיקה", "Move or delete"), role = Role.Button) { menu = true }
                .semantics { customActions = choices.map { (label, act) -> CustomAccessibilityAction(label) { act(); true } } },
        )
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            for ((label, act) in choices) {
                DropdownMenuItem(text = { Text(label) }, onClick = { menu = false; act() })
            }
        }
    }
}

private const val CHANGED_MILLIS = 2_000L

/** Less than this under the call's bar and over the keyboard holds the field and hardly more. */
private val LOW = 180.dp
