package com.arbelonson.ozen

import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.foundation.layout.size
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.CaptionLayout
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.WordFixResult
import com.arbelonson.ozen.core.WordFixes
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.BesideOrUnder
import com.arbelonson.ozen.ui.OzenSpacing

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun FixWordDialog(shown: String, languageCode: String, fixes: List<WordFix>, refusal: WordFixResult? = null, onSave: (fix: WordFix, everyTime: Boolean) -> Unit, onDismiss: () -> Unit) {
    val words = remember(shown) { WordFixes.wordsOf(shown) }
    var first by rememberSaveable { mutableStateOf(-1) }
    var last by rememberSaveable { mutableStateOf(-1) }
    var typed by rememberSaveable { mutableStateOf("") }
    var written by rememberSaveable { mutableStateOf("") }
    var everyTime by rememberSaveable { mutableStateOf(false) }
    var submittedHeard by rememberSaveable { mutableStateOf<String?>(null) }
    var submittedWritten by rememberSaveable { mutableStateOf<String?>(null) }
    val pick = FixWordForm.pick(first, last, words.size)
    val picked = pick?.let { words.subList(it.first, it.last + 1).joinToString(" ") } ?: ""
    val heard = if (pick != null) picked else typed.trim()
    // The note describes the last attempt. Save stays available for a retry.
    val standing = refusal.takeIf { heard == submittedHeard && written.trim() == submittedWritten }
    val preview = remember(shown, heard, written, pick) { FixWordForm.preview(shown, heard, written, pick) }
    val ready = preview != null
    val note = FixWordForm.note(shown, typed, heard, written)
    val tooLong = WordFixes.tooLong(heard, written)
    // With the list full, a new fix kept for next time pushed another one
    // off the end without a word. The switch now stays off and says why,
    // as the Words screen does, and Save still fixes this line.
    val keepNote = WordFixes.refusalNote(FixWordForm.keepRefusal(shown, heard, written, fixes))
    val keeps = everyTime && keepNote == null
    val direction = if (CaptionLayout.readsRightToLeft(shown, languageCode)) LayoutDirection.Rtl else LayoutDirection.Ltr
    val everyTimeLabel = tr("תיקון בכל פעם", "Fix it every time")
    AlertDialog(
        onDismissRequest = onDismiss,
        text = {
            CorrectionForm(missing = note == FixWordForm.Note.NotInLine) { scroll ->
                Text(
                    tr("הקישו על המילים שנכתבו לא נכון", "Tap the words that came out wrong"),
                    style = MaterialTheme.typography.titleSmall,
                    color = MaterialTheme.colorScheme.onSurface,
                )
                CompositionLocalProvider(LocalLayoutDirection provides direction) {
                    // Three rows and a glimpse of the next at the default size. A long line
                    // can be browsed without scrolling the correction fields out of reach.
                    val wordScroll = rememberScrollState()
                    FlowRow(
                        modifier = Modifier.fillMaxWidth().heightIn(max = 184.dp)
                            .fadeWhenMoreBelow(wordScroll).verticalScroll(wordScroll),
                        horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
                        verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
                    ) {
                        words.forEachIndexed { index, word ->
                            CorrectionWord(word, languageCode, pick != null && index in pick) {
                                typed = ""
                                val now = WordFixes.tapped(pick, index) { WordFixes.joinedBySpace(shown, it) }
                                first = now?.first ?: -1
                                last = now?.last ?: -1
                            }
                        }
                    }
                }
                WordFixField(
                    label = tr("או הקלידו את המילה השגויה", "Or type the wrong word"),
                    value = if (pick == null) typed else picked,
                    onValueChange = {
                        first = -1
                        last = -1
                        typed = it
                    },
                    imeAction = ImeAction.Next,
                    invalid = note == FixWordForm.Note.NotInLine,
                )
                WrittenCorrection(written, preview.takeIf { standing == null }, languageCode, scroll) {
                    written = it
                }
                if (note == FixWordForm.Note.NowWrite) {
                    CorrectionNote(tr("עכשיו כתבו איך זה צריך להיכתב", "Now type how it should be written"))
                }
                if (tooLong) {
                    WordFixes.refusalNote(WordFixes.Refusal.TooLong)?.let {
                        CorrectionNote(it, error = true)
                    }
                }
                // The same note on the caption screen and in History, as on
                // the iPhone: the line is gone from the captions, is being
                // heard again, or no longer has the word. The caption screen
                // said the line had left the screen while it was still there,
                // and History said to try again when that could not help.
                // Trying again helps only when History couldn't read the
                // conversation just now, and that note says so.
                standing?.note?.let { message ->
                    val notice = remember { BringIntoViewRequester() }
                    LaunchedEffect(message) {
                        withFrameNanos {}
                        notice.bringIntoView()
                    }
                    CorrectionNote(message, error = true, modifier = Modifier.bringIntoViewRequester(notice))
                }
                BesideOrUnder(
                    start = { Text(everyTimeLabel, style = MaterialTheme.typography.bodyLarge) },
                    end = { Switch(checked = keeps, onCheckedChange = null, enabled = keepNote == null) },
                    underAtEnd = true,
                    gap = 12.dp,
                    modifier = Modifier
                        .fillMaxWidth()
                        .defaultMinSize(minHeight = OzenSpacing.MinTouch)
                        .clickable(enabled = keepNote == null, role = Role.Switch) { everyTime = !everyTime }
                        .clearAndSetSemantics {
                            contentDescription = everyTimeLabel
                            role = Role.Switch
                            toggleableState = if (keeps) ToggleableState.On else ToggleableState.Off
                            if (keepNote != null) disabled()
                        },
                )
                keepNote?.let { CorrectionNote(it) }
            }
        },
        confirmButton = {
            TextButton(
                onClick = {
                    submittedHeard = heard
                    submittedWritten = written.trim()
                    onSave(WordFix(heard, written.trim(), pick, pick?.let { shown }), keeps)
                },
                enabled = ready,
            ) { Text(tr("שמירה", "Save")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("ביטול", "Cancel")) } },
    )
}

// Leave the reason beside Save while the keyboard or large text shortens the form.
// The title scrolls with the choices so the active field still has room.
@Composable
private fun CorrectionForm(missing: Boolean, content: @Composable (ScrollState) -> Unit) {
    val scroll = rememberScrollState()
    Column {
        Column(
            modifier = Modifier.weight(1f, fill = false).verticalScroll(scroll),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                tr("תיקון מילה", "Fix a word"),
                style = MaterialTheme.typography.headlineSmall,
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.semantics { heading() },
            )
            content(scroll)
        }
        if (missing) {
            CorrectionNote(tr("המילה הזו לא מופיעה בשורה", "This word is not in the line"), Modifier.padding(top = 8.dp), error = true)
        }
    }
}

@Composable
private fun WrittenCorrection(written: String, preview: String?, languageCode: String, scroll: ScrollState, onChange: (String) -> Unit) {
    val target = remember { BringIntoViewRequester() }
    var focused by remember { mutableStateOf(false) }
    var revealed by remember { mutableStateOf(false) }
    var height by remember { mutableIntStateOf(0) }
    Column(
        modifier = Modifier.bringIntoViewRequester(target).onSizeChanged { height = it.height },
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        WordFixField(
            label = tr("איך זה צריך להיכתב", "How it should be written"),
            value = written,
            onValueChange = onChange,
            imeAction = ImeAction.Done,
            modifier = Modifier.onFocusChanged {
                focused = it.isFocused
                if (!focused) revealed = false
            },
        )
        if (preview != null) {
            // Reveal the field and result together once. Leave later scrolling to the reader.
            LaunchedEffect(focused) {
                if (focused && !revealed) {
                    revealed = true
                    withFrameNanos {}
                    if (height in 1..scroll.viewportSize) target.bringIntoView()
                }
            }
            Text(tr("מה שייכתב", "Written"), style = MaterialTheme.typography.labelLarge)
            val direction = if (CaptionLayout.readsRightToLeft(preview, languageCode)) LayoutDirection.Rtl else LayoutDirection.Ltr
            CompositionLocalProvider(LocalLayoutDirection provides direction) {
                Text(
                    CaptionSpeechText.line(preview, preview, languageCode),
                    style = MaterialTheme.typography.bodyLarge,
                    color = MaterialTheme.colorScheme.onSurface,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@Composable
private fun CorrectionNote(text: String, modifier: Modifier = Modifier, error: Boolean = false) {
    Text(
        text,
        style = MaterialTheme.typography.bodyMedium,
        color = if (error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = modifier.semantics { liveRegion = LiveRegionMode.Polite },
    )
}

@Composable
private fun CorrectionWord(word: String, languageCode: String, chosen: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = MaterialTheme.shapes.medium
    androidx.compose.foundation.layout.Box(
        contentAlignment = androidx.compose.ui.Alignment.Center,
        modifier = Modifier
            .defaultMinSize(minWidth = OzenSpacing.MinTouch, minHeight = OzenSpacing.MinTouch)
            .clip(shape)
            .background(if (chosen) colors.primary else colors.surface)
            .then(if (chosen) Modifier else Modifier.border(1.dp, colors.outline, shape))
            .clickable(role = Role.Checkbox, onClick = onClick)
            .padding(horizontal = 8.dp, vertical = 4.dp)
            .clearAndSetSemantics {
                CaptionSpeechText.speak(this, word, word, languageCode)
                selected = chosen
                role = Role.Checkbox
            },
    ) {
        Text(word, modifier = Modifier.padding(start = 12.dp), style = MaterialTheme.typography.bodyLarge,
            color = if (chosen) colors.onPrimary else colors.onSurface)
        if (chosen) androidx.compose.material3.Checkbox(
            checked = true, onCheckedChange = null,
            modifier = Modifier.align(androidx.compose.ui.Alignment.CenterStart).size(12.dp),
            colors = androidx.compose.material3.CheckboxDefaults.colors(checkedColor = colors.onPrimary, checkmarkColor = colors.primary),
        )
    }
}

@Composable
internal fun WordFixField(label: String, value: String, onValueChange: (String) -> Unit, imeAction: ImeAction, invalid: Boolean = false, modifier: Modifier = Modifier) {
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        label = { Text(label) },
        textStyle = MaterialTheme.typography.bodyLarge.copy(textDirection = TextDirection.Content),
        isError = invalid || WordFixes.tooLong(value),
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = imeAction),
        singleLine = true,
        shape = MaterialTheme.shapes.medium,
        modifier = modifier.fillMaxWidth(),
    )
}

/** What Save and the hints under the fields go by, apart from the drawing. */
internal object FixWordForm {
    enum class Note { NotInLine, NowWrite }

    /**
     * Whether saving changes the line. A typed word that is not in it
     * changed nothing: Save closed the dialog as if it had worked, and the
     * word still went into the names list.
     */
    fun changes(shown: String, heard: String, written: String): Boolean = preview(shown, heard, written) != null

    fun preview(shown: String, heard: String, written: String, picked: IntRange? = null): String? {
        if (WordFixes.tooLong(heard, written)) return null
        val correction = WordFix(heard, written.trim(), picked)
        if (WordFixes.normalized(listOf(correction)).isEmpty()) return null
        return WordFixes.applyingEdit(correction, shown).takeUnless { it == shown }
    }

    /**
     * The words picked, while all of them are still in the line. A line
     * whose text came back shorter under the open dialog left the pick past
     * its end, and the next redraw threw and closed the app; such a pick is
     * dropped, and the next tap starts a new one.
     */
    fun pick(first: Int, last: Int, words: Int): IntRange? = if (first in 0..last && last < words) first..last else null

    /**
     * Why Fix it every time can't keep a fix that changes the line: the
     * Words screen's own refusal, so a full list says so here too.
     */
    fun keepRefusal(shown: String, heard: String, written: String, fixes: List<WordFix>): WordFixes.Refusal? =
        if (changes(shown, heard, written)) WordFixes.refusal(WordFix(heard, written.trim()), fixes) else null

    /**
     * The hint under the relevant box: a typed word the line does not have,
     * often the right word typed in the wrong box, or, once the wrong word
     * is known, where the right one goes.
     */
    fun note(shown: String, typed: String, heard: String, written: String): Note? = when {
        heard.isBlank() || WordFixes.tooLong(heard) -> null
        typed.isNotBlank() && WordFixes.apply(listOf(WordFix(heard, "_")), shown) == shown -> Note.NotInLine
        written.isBlank() -> Note.NowWrite
        else -> null
    }
}
