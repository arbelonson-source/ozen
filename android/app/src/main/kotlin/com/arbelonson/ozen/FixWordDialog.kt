package com.arbelonson.ozen

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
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

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun FixWordDialog(shown: String, languageCode: String, fixes: List<WordFix>, refusal: WordFixResult? = null, onSave: (heard: String, written: String, everyTime: Boolean) -> Unit, onDismiss: () -> Unit) {
    val words = remember(shown) { WordFixes.wordsOf(shown) }
    var first by rememberSaveable { mutableStateOf(-1) }
    var last by rememberSaveable { mutableStateOf(-1) }
    var typed by rememberSaveable { mutableStateOf("") }
    var written by rememberSaveable { mutableStateOf("") }
    var everyTime by rememberSaveable { mutableStateOf(false) }
    val pick = FixWordForm.pick(first, last, words.size)
    val picked = pick?.let { words.subList(it.first, it.last + 1).joinToString(" ") } ?: ""
    val heard = if (pick != null) picked else typed.trim()
    val ready = FixWordForm.changes(shown, heard, written)
    val note = FixWordForm.note(shown, typed, heard, written)
    val tooLong = heard.length > WordFixes.MAXIMUM_LENGTH || written.trim().length > WordFixes.MAXIMUM_LENGTH
    // With the list full, a new fix kept for next time pushed another one
    // off the end without a word. The switch now stays off and says why,
    // as the Words screen does, and Save still fixes this line.
    val keepNote = WordFixes.refusalNote(FixWordForm.keepRefusal(shown, heard, written, fixes))
    val keeps = everyTime && keepNote == null
    val direction = if (CaptionLayout.readsRightToLeft(shown, languageCode)) LayoutDirection.Rtl else LayoutDirection.Ltr
    val everyTimeLabel = tr("תיקון בכל פעם", "Fix it every time")
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("תיקון מילה", "Fix a word"), modifier = Modifier.semantics { heading() }) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.verticalScroll(rememberScrollState())) {
                Text(tr("הקישו על המילים שנכתבו לא נכון", "Tap the words that came out wrong"), style = MaterialTheme.typography.titleSmall)
                CompositionLocalProvider(LocalLayoutDirection provides direction) {
                    FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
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
                note?.let {
                    Text(
                        when (it) {
                            FixWordForm.Note.NotInLine -> tr("המילה הזו לא מופיעה בשורה", "This word is not in the line")
                            FixWordForm.Note.NowWrite -> tr("עכשיו כתבו איך זה צריך להיכתב", "Now type how it should be written")
                        },
                        style = MaterialTheme.typography.bodyMedium,
                        color = if (it == FixWordForm.Note.NotInLine) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                    )
                }
                WordFixField(
                    label = tr("איך זה צריך להיכתב", "How it should be written"),
                    value = written,
                    onValueChange = { written = it },
                    imeAction = ImeAction.Done,
                )
                if (tooLong) {
                    WordFixes.refusalNote(WordFixes.Refusal.TooLong)?.let {
                        Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
                    }
                }
                // The same note on the caption screen and in History, as on
                // the iPhone: the line is gone from the captions, is being
                // heard again, or no longer has the word. The caption screen
                // said the line had left the screen while it was still there,
                // and History said to try again when that could not help.
                // Trying again helps only when History couldn't read the
                // conversation just now, and that note says so.
                refusal?.note?.let { Text(it, color = MaterialTheme.colorScheme.error, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }) }
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier
                        .fillMaxWidth()
                        .defaultMinSize(minHeight = 48.dp)
                        .clickable(enabled = keepNote == null, role = Role.Switch) { everyTime = !everyTime }
                        .clearAndSetSemantics {
                            contentDescription = everyTimeLabel
                            role = Role.Switch
                            toggleableState = if (keeps) ToggleableState.On else ToggleableState.Off
                            if (keepNote != null) disabled()
                        },
                ) {
                    Text(everyTimeLabel, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f).padding(end = 12.dp))
                    Switch(checked = keeps, onCheckedChange = null, enabled = keepNote == null)
                }
                keepNote?.let { Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite }) }
            }
        },
        confirmButton = { TextButton(onClick = { onSave(heard, written.trim(), keeps) }, enabled = ready) { Text(tr("שמירה", "Save")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("ביטול", "Cancel")) } },
    )
}

@Composable
private fun CorrectionWord(word: String, languageCode: String, chosen: Boolean, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shape = MaterialTheme.shapes.medium
    Text(
        word,
        style = MaterialTheme.typography.bodyLarge,
        textAlign = TextAlign.Center,
        color = if (chosen) colors.onPrimaryContainer else colors.onSurface,
        modifier = Modifier
            .defaultMinSize(minWidth = 48.dp, minHeight = 48.dp)
            .clip(shape)
            .background(if (chosen) colors.primaryContainer else colors.surfaceContainerHighest)
            .then(if (chosen) Modifier.border(2.dp, colors.onPrimaryContainer, shape) else Modifier)
            .clickable(role = Role.Checkbox, onClick = onClick)
            .padding(12.dp)
            .clearAndSetSemantics {
                CaptionSpeechText.speak(this, word, word, languageCode)
                selected = chosen
                role = Role.Checkbox
            },
    )
}

@Composable
internal fun WordFixField(label: String, value: String, onValueChange: (String) -> Unit, imeAction: ImeAction, invalid: Boolean = false) {
    OutlinedTextField(
        value = value,
        onValueChange = onValueChange,
        label = { Text(label) },
        textStyle = MaterialTheme.typography.bodyLarge.copy(textDirection = TextDirection.Content),
        isError = invalid || value.trim().length > WordFixes.MAXIMUM_LENGTH,
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = imeAction),
        singleLine = true,
        shape = MaterialTheme.shapes.medium,
        modifier = Modifier.fillMaxWidth(),
    )
}

/** What Save and the note under the first box go by, apart from the drawing. */
internal object FixWordForm {
    enum class Note { NotInLine, NowWrite }

    /**
     * Whether saving changes the line. A typed word that is not in it
     * changed nothing: Save closed the dialog as if it had worked, and the
     * word still went into the names list.
     */
    fun changes(shown: String, heard: String, written: String): Boolean {
        val fits = heard.length <= WordFixes.MAXIMUM_LENGTH && written.trim().length <= WordFixes.MAXIMUM_LENGTH
        return fits && WordFixes.normalized(listOf(WordFix(heard, written))).isNotEmpty() &&
            WordFixes.apply(listOf(WordFix(heard, written.trim())), shown) != shown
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
     * The line under the first box: a typed word the line does not have,
     * often the right word typed in the wrong box, or, once the wrong word
     * is known, where the right one goes.
     */
    fun note(shown: String, typed: String, heard: String, written: String): Note? = when {
        heard.isBlank() || heard.length > WordFixes.MAXIMUM_LENGTH -> null
        typed.isNotBlank() && WordFixes.apply(listOf(WordFix(heard, "_")), shown) == shown -> Note.NotInLine
        written.isBlank() -> Note.NowWrite
        else -> null
    }
}
