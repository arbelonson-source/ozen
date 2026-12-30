package com.arbelonson.ozen

import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Subtitles
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.AssistChip
import androidx.compose.material3.AssistChipDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.CaptionLayout
import com.arbelonson.ozen.core.ConversationStats
import com.arbelonson.ozen.core.FileTranscription
import com.arbelonson.ozen.core.PhoneModelLanguage
import com.arbelonson.ozen.core.TranscribedLine
import com.arbelonson.ozen.core.TranscriptFormats
import com.arbelonson.ozen.core.TranscriptionProgress
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.announcement
import com.arbelonson.ozen.core.title
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.DialogText
import com.arbelonson.ozen.ui.OzenScreen
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.PrimaryButton
import com.arbelonson.ozen.ui.TonalButton
import kotlinx.coroutines.launch

const val TRANSCRIBE_START = "transcribe-start"
const val TRANSCRIBE_CANCEL = "transcribe-cancel"
const val TRANSCRIBE_RETRY = "transcribe-retry"
const val TRANSCRIBE_LINE = "transcribe-line"
const val TRANSCRIBE_SHARE = "transcribe-share"
const val TRANSCRIBE_SUBTITLES = "transcribe-subtitles"

private val PRIVACY_LINE get() = tr("ההקלטה נשארת בטלפון. שום דבר לא נשלח לשום מקום.", "The recording stays on this phone. Nothing is sent anywhere.")

private val BUSY_LINE get() = tr("הקובץ האחר עדיין בהמרה לטקסט. כשההמרה תסתיים, אפשר לשתף את הקובץ הזה שוב.", "Ozen is still transcribing the other file. Share this one again when it's done.")

@Composable
internal fun TranscribeScreen(transcriber: FileTranscriber, state: FileTranscription, onClose: () -> Unit) {
    val working = state is FileTranscription.Working
    val run = transcriber.runNumber
    var confirmingStop by rememberSaveable(working) { mutableStateOf<Long?>(null) }
    var confirmingLeave by rememberSaveable { mutableStateOf(false) }
    val close = {
        when {
            working -> confirmingStop = run
            state.leavingLosesText -> confirmingLeave = true
            else -> onClose()
        }
    }
    BackHandler(onBack = close)
    val context = LocalContext.current
    val captionSize = transcriber.currentSettings.collectAsStateWithLifecycle().value.display.fontSize
    val last = remember { arrayOf(state) }
    LaunchedEffect(state) {
        state.announcement(last[0])?.let { ScreenReader.said(context, it) }
        last[0] = state
    }
    // A recording shared in meanwhile replaces the finished text only after
    // the person agreed: otherwise the question would be about text no
    // longer on screen, and its Close would close the new recording.
    LaunchedEffect(state.leavingLosesText) { if (!state.leavingLosesText) confirmingLeave = false }
    when (state) {
        FileTranscription.Idle -> Unit
        is FileTranscription.Ready -> ReadyPage(transcriber, state, close)
        is FileTranscription.Working -> WorkingPage(state, transcriber.busyNotice, captionSize, onCancel = { confirmingStop = run })
        is FileTranscription.Done -> {
            val justFinished = remember(state.name) { (last[0] as? FileTranscription.Working)?.name == state.name }
            DonePage(state, captionSize, close, justFinished)
        }
        is FileTranscription.Failed -> OzenScreen(tr("המרת הקלטה לטקסט", "Transcribe a recording"), onClose = close, closeLabel = tr("סגירה", "Close")) {
            Text(state.name, style = MaterialTheme.typography.titleMedium.copy(textDirection = TextDirection.Content), modifier = Modifier.semantics { heading() })
            Text(state.problem.message, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.error, modifier = Modifier.testTag("transcribe-problem"))
            if (state.textKept) Text(tr("הטקסט שנכתב עד כה נשמר בהיסטוריה.", "The text written so far is saved in History."), modifier = Modifier.testTag("transcribe-kept"))
            if (state.problem.canTryAgain) {
                PrimaryButton(tr("נסו שוב", "Try again"), onClick = transcriber::retry, modifier = Modifier.fillMaxWidth().testTag(TRANSCRIBE_RETRY))
            }
            RecordingPrivacy()
        }
    }
    if (working && confirmingStop == run) {
        AlertDialog(
            onDismissRequest = { confirmingStop = null },
            title = { Text(tr("לעצור את ההמרה לטקסט?", "Stop turning the recording into text?")) },
            text = { DialogText(tr("הטקסט שכבר נוצר לא יישמר.", "What was already turned into text won’t be saved.")) },
            confirmButton = {
                TextButton(onClick = {
                    confirmingStop = null
                    if (transcriber.busy && transcriber.runNumber == run) transcriber.cancel()
                }) { Text(tr("עצירה", "Stop")) }
            },
            dismissButton = { TextButton(onClick = { confirmingStop = null }) { Text(tr("להמשיך", "Keep going")) } },
        )
    }
    val shared by transcriber.replacement.waiting.collectAsStateWithLifecycle()
    LaunchedEffect(shared) { if (shared != null) confirmingLeave = false }
    if (shared != null) {
        AlertDialog(
            onDismissRequest = transcriber.replacement::keep,
            title = { Text(tr("לסגור בלי לשתף את הטקסט?", "Close without sharing the text?")) },
            text = {
                DialogText(
                    tr("הטקסט לא נשמר בשום מקום אחר, ולכן הוא יאבד.", "The text isn’t saved anywhere else, so it will be lost.") + "\n\n" +
                        tr("אם תבטלו, הקובץ החדש לא ייפתח. אפשר לשתף אותו שוב אחרי ששומרים או סוגרים את הטקסט הזה.", "If you cancel, the new file is not opened. Share it again after saving or closing this text."),
                )
            },
            confirmButton = { TextButton(onClick = transcriber::replaceWithShared) { Text(tr("סגירה", "Close"), color = MaterialTheme.colorScheme.error) } },
            dismissButton = { TextButton(onClick = transcriber.replacement::keep) { Text(tr("ביטול", "Cancel")) } },
        )
    }
    if (confirmingLeave) {
        AlertDialog(
            onDismissRequest = { confirmingLeave = false },
            title = { Text(tr("לסגור בלי לשתף את הטקסט?", "Close without sharing the text?")) },
            text = { DialogText(tr("הטקסט לא נשמר בשום מקום אחר, ולכן הוא יאבד.", "The text isn’t saved anywhere else, so it will be lost.")) },
            confirmButton = {
                TextButton(onClick = {
                    confirmingLeave = false
                    onClose()
                }) { Text(tr("סגירה", "Close"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmingLeave = false }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
}

@Composable
private fun ReadyPage(transcriber: FileTranscriber, ready: FileTranscription.Ready, close: () -> Unit) {
    var choosingLanguage by rememberSaveable { mutableStateOf(false) }
    var choosingModel by rememberSaveable { mutableStateOf(false) }
    var stoppingCaptions by rememberSaveable { mutableStateOf(false) }
    val model = ready.model
    val interrupted by transcriber.interruptedNote.collectAsStateWithLifecycle()
    var interruptedName by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(interrupted) {
        interrupted?.let {
            interruptedName = it
            transcriber.interruptedNoteShown()
        }
    }
    OzenScreen(tr("המרת הקלטה לטקסט", "Transcribe a recording"), onClose = close, closeLabel = tr("סגירה", "Close")) {
        interruptedName?.let {
            Text(
                tr(
                    "אוזן נסגרה לפני שההקלטה ״%1״ הסתיימה. הטקסט שנכתב עד אז נשמר בהיסטוריה.",
                    "Ozen was closed before “%1” finished. The text written so far is saved in History.",
                    listOf(it),
                ),
                style = MaterialTheme.typography.bodyMedium,
                modifier = Modifier.testTag("transcribe-interrupted"),
            )
        }
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(
                ready.name,
                style = MaterialTheme.typography.titleLarge.copy(textDirection = TextDirection.Content),
                modifier = Modifier.semantics { heading() }.testTag("transcribe-name"),
            )
            ready.durationSeconds?.let {
                val spokenLength = tr("אורך: %1", "Length: %1", listOf(ConversationStats.spokenDuration(it)))
                Text(
                    tr("אורך: %1", "Length: %1", listOf(TranscriptFormats.clock(it))),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.semantics { contentDescription = spokenLength },
                )
            }
        }
        HorizontalDivider()
        ChoiceRow(tr("שפה", "Language"), ready.language.nativeName, "transcribe-language") { choosingLanguage = true }
        if (model != null) {
            ChoiceRow(tr("מודל", "Model"), model.displayName, "transcribe-model", enabled = ready.downloaded.size > 1) { choosingModel = true }
            Text(model.note, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else {
            Text(
                tr(
                    "אין בטלפון מודל לשפה %1. לפני ההמרה לטקסט, אוזן תוריד את ״%2״ (%3 MB).",
                    "There is no model for %1 on this phone. Ozen will download “%2” (%3 MB) before turning the recording into text.",
                    listOf(ready.language.nativeName, ready.toDownload.displayName, "${ready.toDownload.megabytes}"),
                ),
                modifier = Modifier.testTag("transcribe-needs-model"),
            )
        }
        PhoneModelLanguage.note((model ?: ready.toDownload).variant, ready.language)?.let {
            Text(it, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.testTag("transcribe-language-note"))
        }
        HorizontalDivider()
        RecordingPrivacy()
        PrimaryButton(
            if (model != null) tr("המרה לטקסט", "Transcribe") else tr("הורדה והמרה לטקסט", "Download and transcribe"),
            onClick = { if (ready.captionsRunning) stoppingCaptions = true else transcriber.start() },
            modifier = Modifier.fillMaxWidth().testTag(TRANSCRIBE_START),
        )
        Text(
            tr("הקלטה ארוכה לוקחת זמן. כדאי להשאיר את אוזן פתוחה ואת הטלפון בטעינה.", "A long recording takes a while. Keep Ozen open, and the phone charging."),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(bottom = OzenSpacing.Page),
        )
    }
    if (choosingLanguage) {
        PickDialog(
            tr("שפת ההקלטה", "Language of the recording"),
            UILanguage.entries.map { it.nativeName to (it == ready.language) },
            onPick = { choosingLanguage = false; transcriber.chooseLanguage(UILanguage.entries[it]) },
            onDismiss = { choosingLanguage = false },
        )
    }
    if (choosingModel) {
        PickDialog(
            tr("מודל להמרה", "Model to use"),
            ready.downloaded.map { it.displayName to (it.file == model?.file) },
            onPick = { choosingModel = false; transcriber.chooseModel(ready.downloaded[it].file) },
            onDismiss = { choosingModel = false },
        )
    }
    if (stoppingCaptions) {
        AlertDialog(
            onDismissRequest = { stoppingCaptions = false },
            title = { Text(tr("הכתוביות פועלות עכשיו", "Captions are on right now")) },
            text = { DialogText(tr("מודל אחד לא יכול לעבוד במקביל על כתוביות בזמן אמת ועל הקלטה. לעצור את הכתוביות?", "One model can’t run live captions and a recording at the same time. Stop the captions?")) },
            confirmButton = {
                TextButton(onClick = { stoppingCaptions = false; transcriber.stopCaptions(); transcriber.start() }, modifier = Modifier.testTag("transcribe-stop-captions")) {
                    Text(tr("עצירת הכתוביות", "Stop captions"))
                }
            },
            dismissButton = { TextButton(onClick = { stoppingCaptions = false }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
}

@Composable
private fun RecordingPrivacy() {
    Row(horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
        Icon(Icons.Rounded.Lock, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(20.dp))
        Text(
            PRIVACY_LINE,
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.testTag("transcribe-privacy"),
        )
    }
}

@Composable
private fun ChoiceRow(label: String, value: String, tag: String, enabled: Boolean = true, onClick: () -> Unit) {
    val action = if (enabled) Modifier.clickable(role = Role.Button, onClick = onClick) else Modifier.semantics(mergeDescendants = true) {}
    val color = if (enabled) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
    LabelAndValue(
        label = { Text(label, style = MaterialTheme.typography.bodyLarge) },
        value = {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(value, style = MaterialTheme.typography.titleMedium, color = color, modifier = Modifier.weight(1f, fill = false))
                if (enabled) Icon(Icons.Rounded.KeyboardArrowDown, contentDescription = null, tint = color)
            }
        },
        modifier = Modifier.fillMaxWidth().testTag(tag).heightIn(min = OzenSpacing.MinTouch)
            .then(action).padding(vertical = OzenSpacing.Unit),
    )
}

@Composable
private fun PickDialog(title: String, choices: List<Pair<String, Boolean>>, onPick: (Int) -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column(Modifier.selectableGroup().verticalScroll(rememberScrollState())) {
                choices.forEachIndexed { index, (label, chosen) ->
                    Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).selectable(selected = chosen, role = Role.RadioButton, onClick = { onPick(index) }),
                    horizontalArrangement = Arrangement.spacedBy(16.dp), verticalAlignment = Alignment.CenterVertically) {
                        RadioButton(selected = chosen, onClick = null)
                        Text(label)
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = onDismiss) { Text(tr("ביטול", "Cancel")) } },
    )
}

@Composable
private fun WorkingPage(working: FileTranscription.Working, busyNotice: BusyNotice, captionSize: Double, onCancel: () -> Unit) {
    val another by busyNotice.shown.collectAsStateWithLifecycle()
    val refusals by busyNotice.refusals.collectAsStateWithLifecycle()
    val context = LocalContext.current
    LaunchedEffect(refusals) { if (busyNotice.announcementDue()) ScreenReader.said(context, BUSY_LINE) }
    val header: @Composable () -> Unit = {
        Column(verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
            RecordingProgress(working)
            TonalButton(tr("ביטול", "Cancel"), onClick = onCancel, modifier = Modifier.fillMaxWidth().testTag(TRANSCRIBE_CANCEL))
            Text(working.name, style = MaterialTheme.typography.titleMedium.copy(textDirection = TextDirection.Content), modifier = Modifier.semantics { heading() })
            RecordingPrivacy()
        }
    }
    // A long file name must scroll with the details, or it can fill the fixed bar by itself.
    OzenScreen(working.stage.title, closeLabel = "", scrolls = false) {
        // Outside the caption list, so it stays composed (and announced) while the lines scroll.
        if (another) {
            Text(
                BUSY_LINE,
                modifier = Modifier.testTag("transcribe-busy"),
                color = MaterialTheme.colorScheme.error,
            )
        }
        BoxWithConstraints(Modifier.fillMaxWidth().weight(1f)) {
            // The progress stays put above the newest lines while they leave
            // room for two lines. At the largest text on a small phone the
            // progress alone fills the page (and squeezed Cancel), so there
            // the whole page scrolls as one list instead.
            val room = constraints.maxHeight
            val words = savedLineStyle(captionSize)
            val time = MaterialTheme.typography.labelLarge
            val twoLines = with(LocalDensity.current) {
                val extra = if (stackTime(maxWidth, words.fontSize)) time.lineHeight.toPx() else 0f
                2 * (words.lineHeight.toPx() + extra + 10.dp.toPx())
            }
            var oneList by remember(room) { mutableStateOf(false) }
            if (oneList) {
                LinesList(working.lines, working.language.languageCode, captionSize, follow = false, lead = header)
            } else {
                Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                    Box(Modifier.onSizeChanged { if (room - it.height < twoLines) oneList = true }) { header() }
                    LinesList(working.lines, working.language.languageCode, captionSize, follow = true, Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun RecordingProgress(working: FileTranscription.Working) {
    val percent = working.fraction?.let(TranscriptionProgress::percent)
    val fraction = percent?.let { it / 100f }
    Column(
        Modifier.fillMaxWidth().testTag("transcribe-progress").semantics(mergeDescendants = true) {
            progressBarRangeInfo = fraction?.let { ProgressBarRangeInfo(it, 0f..1f) } ?: ProgressBarRangeInfo.Indeterminate
        },
        verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
    ) {
        val model = working.model.displayName
        val remaining = working.timeLeftSeconds?.let { TranscriptionProgress.timeLeftText(it) }
        if (percent != null) {
            val digits = MaterialTheme.typography.titleMedium.copy(fontFeatureSettings = "tnum")
            val fullWidth = rememberTextMeasurer().measure("100%", digits, softWrap = false).size.width
            val slot = with(LocalDensity.current) { fullWidth.toDp() }
            LabelAndValue(
                label = { Text(remaining ?: model, style = MaterialTheme.typography.bodyLarge) },
                value = {
                    Text(
                        "$percent%",
                        style = digits,
                        textAlign = TextAlign.End,
                        color = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.widthIn(min = slot).clearAndSetSemantics {},
                    )
                },
            )
        } else {
            Text(remaining ?: model, style = MaterialTheme.typography.bodyLarge)
        }
        key(working.stage) { RecordingProgressBar(fraction) }
        if (remaining != null) Text(model, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
private fun RecordingProgressBar(fraction: Float?) {
    val bar = Modifier.fillMaxWidth().height(6.dp).clearAndSetSemantics {}
    val track = MaterialTheme.colorScheme.outlineVariant
    val still = ReducedMotion.isOn()
    if (fraction == null) {
        if (still) Box(bar.background(track, CircleShape))
        else LinearProgressIndicator(modifier = bar, trackColor = track)
        return
    }
    val fill = if (still) null else animateFloatAsState(
        targetValue = fraction,
        animationSpec = tween(160, easing = LinearOutSlowInEasing),
        label = "Recording progress",
    )
    // Ease only the tip of the bar. The printed and spoken percentage
    // always use the current reading, even on a large jump or a restart.
    LinearProgressIndicator(
        progress = { fill?.value?.coerceIn(fraction - 0.02f, fraction) ?: fraction },
        modifier = bar,
        trackColor = track,
    )
}

@Composable
private fun DonePage(done: FileTranscription.Done, captionSize: Double, close: () -> Unit, justFinished: Boolean) {
    OzenScreen(done.title, onClose = close, closeLabel = tr("סיום", "Done"), scrolls = false) {
        HeaderAndLines(lines = { LinesList(done.lines, done.language.languageCode, captionSize, follow = false, Modifier.weight(1f)) }) {
            RecordingDetails(done, justFinished)
            ShareRecordingText(done)
            done.endingWarning?.let { RecordingNotice(it, "transcribe-end-missing", warning = true) }
            RecordingNotice(done.history.message, "transcribe-saved", warning = done.leavingLosesText)
            RecordingPrivacy()
        }
    }
}

@Composable
private fun RecordingDetails(done: FileTranscription.Done, justFinished: Boolean) {
    var expanded by rememberSaveable(done.name) { mutableStateOf(false) }
    val warning = done.endMissing || done.leavingLosesText
    val still = ReducedMotion.isOn()
    val angle = if (expanded) 180f else 0f
    val turn = if (still) null else animateFloatAsState(angle, tween(160), label = "Recording details")
    val check = if (justFinished && !warning && !still) {
        val size = remember(done.name) { Animatable(0.78f) }
        LaunchedEffect(size) { size.animateTo(1f, tween(210, easing = LinearOutSlowInEasing)) }
        size
    } else null
    Row(
        modifier = Modifier.fillMaxWidth().testTag("transcribe-name")
            .clickable(role = Role.Button) { expanded = !expanded }
            .semantics {
                heading()
                if (expanded) collapse { expanded = false; true } else expand { expanded = true; true }
            }
            .heightIn(min = OzenSpacing.MinTouch),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
    ) {
        // Even when the notice needs to scroll, keep the warning visible
        // beside the name. The chevron stays in place as the name expands.
        val symbol = Modifier.align(Alignment.Top).padding(top = 12.dp).size(24.dp)
        Icon(
            if (warning) Icons.Rounded.Warning else Icons.Rounded.CheckCircle,
            contentDescription = null,
            tint = if (warning) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.primary,
            modifier = symbol.graphicsLayer {
                scaleX = check?.value ?: 1f
                scaleY = scaleX
            },
        )
        Text(
            done.name,
            style = MaterialTheme.typography.titleMedium.copy(textDirection = TextDirection.Content),
            maxLines = if (expanded) Int.MAX_VALUE else 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Icon(
            Icons.Rounded.KeyboardArrowDown,
            contentDescription = null,
            tint = MaterialTheme.colorScheme.primary,
            modifier = symbol.graphicsLayer { rotationZ = turn?.value ?: angle },
        )
    }
    if (expanded) {
        Text(tr("מודל: %1", "Model: %1", listOf(done.model.displayName)), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
@OptIn(ExperimentalLayoutApi::class)
private fun ShareRecordingText(done: FileTranscription.Done) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val colors = MaterialTheme.colorScheme
    FlowRow(horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        AssistChip(
            onClick = { scope.launch { shareOrSayFull(context) { transcriptShareSheet(context, done.name, done.lines, done.language.languageCode, done.endMissing) } } },
            label = { Text(tr("שיתוף כטקסט", "Share as text")) },
            leadingIcon = { Icon(Icons.Rounded.Share, contentDescription = null, modifier = Modifier.size(AssistChipDefaults.IconSize)) },
            colors = AssistChipDefaults.assistChipColors(
                containerColor = colors.primaryContainer,
                labelColor = colors.onPrimaryContainer,
                leadingIconContentColor = colors.onPrimaryContainer,
            ),
            border = null,
            modifier = Modifier.heightIn(min = OzenSpacing.MinTouch).testTag(TRANSCRIBE_SHARE),
        )
        AssistChip(
            onClick = { scope.launch { shareOrSayFull(context) { subtitleShareSheet(context, done.name, done.lines, done.language.languageCode, SubtitleFormat.Srt) } } },
            label = { Text(tr("כתוביות (SRT)", "Subtitles (SRT)")) },
            leadingIcon = { Icon(Icons.Rounded.Subtitles, contentDescription = null, modifier = Modifier.size(AssistChipDefaults.IconSize)) },
            modifier = Modifier.heightIn(min = OzenSpacing.MinTouch).testTag(TRANSCRIBE_SUBTITLES),
        )
    }
}

@Composable
private fun RecordingNotice(message: String, tag: String, warning: Boolean) {
    Text(
        message,
        style = if (warning) MaterialTheme.typography.bodyLarge else MaterialTheme.typography.bodyMedium,
        color = if (warning) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.testTag(tag),
    )
}

/**
 * At the largest text on a small phone the header above a finished
 * transcript (the name, the share buttons, the notes) filled the whole page
 * and left the lines no room. It keeps at most half the room and scrolls
 * inside it, so the lines always get the other half.
 */
@Composable
private fun HeaderAndLines(lines: @Composable ColumnScope.() -> Unit, header: @Composable ColumnScope.() -> Unit) {
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val room = maxHeight
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Column(
                Modifier.heightIn(max = room / 2).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
                content = header,
            )
            HorizontalDivider()
            lines()
        }
    }
}

// With less than thirteen em across the page, a clock beside the words
// would leave only a few short words per line.
private fun Density.stackTime(width: Dp, fontSize: TextUnit) = width < fontSize.toDp() * 13

@Composable
private fun LinesList(
    lines: List<TranscribedLine>,
    languageCode: String,
    captionSize: Double,
    follow: Boolean,
    modifier: Modifier = Modifier,
    lead: (@Composable () -> Unit)? = null,
) {
    val list = rememberLazyListState()
    val before = if (lead != null) 1 else 0
    LaunchedEffect(lines.size) {
        if (follow && lines.isNotEmpty()) {
            val last = before + lines.lastIndex
            if (ReducedMotion.isOn()) list.scrollToItem(last) else list.animateScrollToItem(last)
        }
    }
    // Sized as a saved line in History: captions turned up for weak eyes
    // were read back here at the body size, a quarter of a 64-point caption.
    val words = savedLineStyle(captionSize).copy(textDirection = TextDirection.Content)
    val clockStyle = MaterialTheme.typography.labelLarge.copy(fontFeatureSettings = "tnum")
    BoxWithConstraints(modifier.fillMaxSize()) {
        val stacked = with(LocalDensity.current) { stackTime(maxWidth, words.fontSize) }
        // Timestamps grow from m:ss to h:mm:ss. Reserve the width of the
        // last one so a reader can scan down a single column of words.
        val clockWidth = if (stacked || lines.isEmpty()) 0.dp else {
            val start = lines.last().startSeconds
            val last = remember(start) { TranscriptFormats.clock(start) }
            val width = rememberTextMeasurer().measure(last, clockStyle, softWrap = false).size.width
            with(LocalDensity.current) { width.toDp() }
        }
        LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = PaddingValues(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (lead != null) item { lead() }
            items(lines) { line ->
                val spoken = TranscriptFormats.spokenLine(line)
                val stop = Modifier.fillMaxWidth().testTag(TRANSCRIBE_LINE).clearAndSetSemantics {
                    CaptionSpeechText.speak(this, spoken, line.text, languageCode)
                }
                LineDirection(CaptionLayout.readsRightToLeft(line.text, languageCode)) {
                    val content: @Composable (Modifier, Modifier) -> Unit = { clock, body ->
                        Text(
                            TranscriptFormats.clock(line.startSeconds),
                            style = clockStyle,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                            modifier = clock,
                        )
                        Text(
                            captionText(CaptionLayout.directed(line.text, languageCode), emphasizeNumbers = true, numberColor = null, languageCode = languageCode),
                            style = words,
                            modifier = body.fillMaxWidth(),
                        )
                    }
                    if (stacked) Column(stop) { content(Modifier, Modifier) }
                    else Row(stop, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        content(Modifier.widthIn(min = clockWidth).alignByBaseline(), Modifier.alignByBaseline())
                    }
                }
            }
        }
    }
}
