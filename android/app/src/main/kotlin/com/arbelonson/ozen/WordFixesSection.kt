package com.arbelonson.ozen

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowForward
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.WordFixes
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.GroupFootnote
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.TonalButton

@Composable
internal fun WordFixesSection(fixes: List<WordFix>, onChange: ((List<WordFix>) -> List<WordFix>) -> Unit) {
    val context = LocalContext.current
    var heard by rememberSaveable { mutableStateOf("") }
    var written by rememberSaveable { mutableStateOf("") }
    val list = rememberLazyListState()
    var reveal by remember { mutableStateOf<WordFix?>(null) }
    val refusal = WordFixes.refusal(WordFix(heard, written), fixes)
    WordListHeader(tr("תיקוני מילים", "Word fixes"), fixes.size, WordFixes.MAXIMUM_FIXES)
    GroupFootnote(tr("מילה שזוהתה לא נכון תיכתב תמיד כפי שתכתבו כאן.", "A word heard wrongly is always written the way you set here."))
    WordFixField(tr("מה שנשמע", "Heard"), heard, { heard = it }, ImeAction.Next, invalid = refusal == WordFixes.Refusal.HeardWords)
    WordFixField(tr("מה שייכתב", "Written"), written, { written = it }, ImeAction.Done, invalid = refusal == WordFixes.Refusal.SameWord)
    TonalButton(tr("הוספת תיקון", "Add fix"), onClick = {
        val fix = WordFix(heard, written)
        val entry = WordFixes.normalized(listOf(fix)).firstOrNull() ?: return@TonalButton
        var isNew = false
        val watched = WatchedEdit<WordFix>(refusedWhen = { WordFixes.refusal(fix, it) == WordFixes.Refusal.Full }) {
            isNew = entry !in it
            WordFixes.addingIfRoom(fix, it)
        }
        onChange(watched::apply)
        if (watched.accepted == true && isNew) ScreenReader.said(context, tr("התיקון נוסף", "Fix added"))
        if (watched.accepted != false) {
            reveal = entry
            heard = ""
            written = ""
        }
    }, modifier = Modifier.fillMaxWidth(), enabled = refusal == null)
    WordFixes.refusalNote(refusal)?.let { WordEntryNote(it, error = true) }
    if (fixes.isNotEmpty()) {
        // An immediate scroll can land on the old first row, which the keyed list then keeps in view.
        if (fixes.first() == reveal) {
            LaunchedEffect(reveal) {
                list.scrollToItem(0)
                reveal = null
            }
        }
        Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer) {
            LazyColumn(Modifier.heightIn(max = 240.dp), state = list) {
                itemsIndexed(fixes, key = { _, fix -> fix.heard }) { at, fix ->
                    if (at > 0) HorizontalDivider(Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outlineVariant)
                    val spoken = tr("נשמע %1, ייכתב %2", "Heard %1, written %2", listOf(fix.heard, fix.written))
                    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                        WordFixPair(fix, Modifier.weight(1f).padding(vertical = 12.dp).clearAndSetSemantics { contentDescription = spoken })
                        val remove = tr("מחיקת התיקון %1", "Delete the fix %1", listOf(spoken))
                        IconButton(onClick = { onChange { it - fix } }, modifier = Modifier.semantics { contentDescription = remove }) {
                            Icon(
                                Icons.Rounded.Close,
                                contentDescription = null,
                                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun WordFixPair(fix: WordFix, modifier: Modifier) {
    val body = MaterialTheme.typography.bodyLarge.copy(textDirection = TextDirection.Content)
    val firstLine = with(LocalDensity.current) { body.lineHeight.toDp() }
    val direction = if (WordFixes.arrow(fix.heard) == "\u2190") LayoutDirection.Rtl else LayoutDirection.Ltr
    Box(modifier) {
        CompositionLocalProvider(LocalLayoutDirection provides direction) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(fix.heard, style = body, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Row(horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                    Icon(
                        Icons.AutoMirrored.Rounded.ArrowForward,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(width = 20.dp, height = firstLine),
                    )
                    Text(fix.written, style = body, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
}
