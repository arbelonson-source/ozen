package com.arbelonson.ozen

import androidx.activity.compose.BackHandler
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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.Subtitles
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.CaptionLayout
import com.arbelonson.ozen.core.ConversationStats
import com.arbelonson.ozen.core.FileTranscription
import com.arbelonson.ozen.core.HistorySave
import com.arbelonson.ozen.core.PhoneModelLanguage
import com.arbelonson.ozen.core.TranscribedLine
import com.arbelonson.ozen.core.TranscriptFormats
import com.arbelonson.ozen.core.TranscriptionProgress
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.announcement
import com.arbelonson.ozen.core.endMissingMessage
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
    var confirmingStop by rememberSaveable { mutableStateOf(false) }
    var confirmingLeave by rememberSaveable { mutableStateOf(false) }
    val working = state is FileTranscription.Working
    val close = {
        when {
            working -> confirmingStop = true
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
        is FileTranscription.Working -> WorkingPage(state, transcriber.busyNotice, captionSize, onCancel = { confirmingStop = true })
        is FileTranscription.Done -> DonePage(state, captionSize, close)
        is FileTranscription.Failed -> OzenScreen(tr("המרת הקלטה לטקסט", "Transcribe a recording"), onClose = close, closeLabel = tr("סגירה", "Close")) {
            Text(state.name, style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
            Text(state.problem.message, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.error, modifier = Modifier.testTag("transcribe-problem"))
            if (state.textKept) Text(tr("הטקסט שנכתב עד כה נשמר בהיסטוריה.", "The text written so far is saved in History."), modifier = Modifier.testTag("transcribe-kept"))
            Text(PRIVACY_LINE, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            if (state.problem.canTryAgain) {
                PrimaryButton(tr("נסו שוב", "Try again"), onClick = transcriber::retry, modifier = Modifier.fillMaxWidth().testTag(TRANSCRIBE_RETRY))
            }
        }
    }
    if (confirmingStop) {
        AlertDialog(
            onDismissRequest = { confirmingStop = false },
            title = { Text(tr("לעצור את ההמרה לטקסט?", "Stop turning the recording into text?")) },
            text = { DialogText(tr("הטקסט שכבר נוצר לא יישמר.", "What was already turned into text won’t be saved.")) },
            confirmButton = { TextButton(onClick = { confirmingStop = false; transcriber.cancel() }) { Text(tr("עצירה", "Stop")) } },
            dismissButton = { TextButton(onClick = { confirmingStop = false }) { Text(tr("להמשיך", "Keep going")) } },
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
        Text(ready.name, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() }.testTag("transcribe-name"))
        ready.durationSeconds?.let {
            val spokenLength = tr("אורך: %1", "Length: %1", listOf(ConversationStats.spokenDuration(it)))
            Text(tr("אורך: %1", "Length: %1", listOf(TranscriptFormats.clock(it))), modifier = Modifier.semantics { contentDescription = spokenLength })
        }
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
        Text(
            tr("הקלטה ארוכה לוקחת זמן. כדאי להשאיר את אוזן פתוחה ואת הטלפון בטעינה.", "A long recording takes a while. Keep Ozen open, and the phone charging."),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Text(PRIVACY_LINE, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.testTag("transcribe-privacy"))
        PrimaryButton(
            if (model != null) tr("המרה לטקסט", "Transcribe") else tr("הורדה והמרה לטקסט", "Download and transcribe"),
            onClick = { if (ready.captionsRunning) stoppingCaptions = true else transcriber.start() },
            modifier = Modifier.fillMaxWidth().testTag(TRANSCRIBE_START),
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
private fun ChoiceRow(label: String, value: String, tag: String, enabled: Boolean = true, onClick: () -> Unit) {
    LabelAndValue(
        label = { Text(label, style = MaterialTheme.typography.bodyLarge) },
        value = { Text(value, style = MaterialTheme.typography.titleMedium, color = if (enabled) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant) },
        modifier = Modifier.fillMaxWidth().testTag(tag).heightIn(min = OzenSpacing.MinTouch)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick).padding(vertical = 12.dp),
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
            Text(working.name, style = MaterialTheme.typography.titleMedium, modifier = Modifier.semantics { heading() })
            Text(PRIVACY_LINE, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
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
    val bar = Modifier.fillMaxWidth().clearAndSetSemantics {}
    Column(
        Modifier.fillMaxWidth().testTag("transcribe-progress").semantics(mergeDescendants = true) {
            progressBarRangeInfo = percent?.let { ProgressBarRangeInfo(it / 100f, 0f..1f) } ?: ProgressBarRangeInfo.Indeterminate
        },
        verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
    ) {
        val model = working.model.displayName
        if (percent != null) {
            LabelAndValue(
                label = { Text(model, style = MaterialTheme.typography.bodyLarge) },
                value = { Text("$percent%", style = MaterialTheme.typography.titleMedium, modifier = Modifier.clearAndSetSemantics {}) },
            )
            LinearProgressIndicator(progress = { percent / 100f }, modifier = bar)
        } else {
            Text(model, style = MaterialTheme.typography.bodyLarge)
            if (!ReducedMotion.isOn()) LinearProgressIndicator(modifier = bar)
        }
        working.timeLeftSeconds?.let { Text(TranscriptionProgress.timeLeftText(it), style = MaterialTheme.typography.bodyMedium) }
    }
}

@Composable
@OptIn(ExperimentalLayoutApi::class)
private fun DonePage(done: FileTranscription.Done, captionSize: Double, close: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    OzenScreen(tr("ההקלטה הומרה לטקסט", "Recording turned into text"), onClose = close, closeLabel = tr("סיום", "Done"), scrolls = false) {
        HeaderAndLines(lines = { LinesList(done.lines, done.language.languageCode, captionSize, follow = false, Modifier.weight(1f)) }) {
        Text(done.name, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() }.testTag("transcribe-name"))
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            AssistChip(
                onClick = { scope.launch { shareOrSayFull(context) { transcriptShareSheet(context, done.name, done.lines, done.language.languageCode, done.endMissing) } } },
                label = { Text(tr("שיתוף כטקסט", "Share as text")) },
                leadingIcon = { Icon(Icons.Rounded.Share, contentDescription = null) },
                modifier = Modifier.heightIn(min = OzenSpacing.MinTouch).testTag(TRANSCRIBE_SHARE),
            )
            AssistChip(
                onClick = { scope.launch { shareOrSayFull(context) { subtitleShareSheet(context, done.name, done.lines, done.language.languageCode, SubtitleFormat.Srt) } } },
                label = { Text(tr("כתוביות (SRT)", "Subtitles (SRT)")) },
                leadingIcon = { Icon(Icons.Rounded.Subtitles, contentDescription = null) },
                modifier = Modifier.heightIn(min = OzenSpacing.MinTouch).testTag(TRANSCRIBE_SUBTITLES),
            )
        }
        val notSaved = done.history !is HistorySave.Saved
        Text(
            done.history.message,
            style = if (notSaved) MaterialTheme.typography.bodyLarge else MaterialTheme.typography.bodyMedium,
            color = if (notSaved) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.testTag("transcribe-saved"),
        )
        if (done.endMissing) {
            Text(
                endMissingMessage,
                style = MaterialTheme.typography.bodyLarge,
                color = MaterialTheme.colorScheme.error,
                modifier = Modifier.testTag("transcribe-end-missing"),
            )
        }
        Text(tr("מודל: %1", "Model: %1", listOf(done.model.displayName)), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(PRIVACY_LINE, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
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
        Column(Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
            Column(
                Modifier.heightIn(max = room / 2).verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
                content = header,
            )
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
    BoxWithConstraints(modifier.fillMaxSize()) {
        val stacked = with(LocalDensity.current) { stackTime(maxWidth, words.fontSize) }
        LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = PaddingValues(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (lead != null) item { lead() }
            items(lines) { line ->
                val spoken = TranscriptFormats.spokenLine(line)
                val stop = Modifier.fillMaxWidth().testTag(TRANSCRIBE_LINE).clearAndSetSemantics {
                    CaptionSpeechText.speak(this, spoken, line.text, languageCode)
                }
                LineDirection(CaptionLayout.readsRightToLeft(line.text, languageCode)) {
                    val content: @Composable () -> Unit = {
                        Text(
                            TranscriptFormats.clock(line.startSeconds),
                            style = MaterialTheme.typography.labelLarge,
                            color = MaterialTheme.colorScheme.primary,
                            modifier = if (stacked) Modifier else Modifier.padding(top = 4.dp),
                        )
                        Text(
                            captionText(CaptionLayout.directed(line.text, languageCode), emphasizeNumbers = true, numberColor = null, languageCode = languageCode),
                            style = words,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    if (stacked) Column(stop) { content() }
                    else Row(stop, horizontalArrangement = Arrangement.spacedBy(12.dp)) { content() }
                }
            }
        }
    }
}
