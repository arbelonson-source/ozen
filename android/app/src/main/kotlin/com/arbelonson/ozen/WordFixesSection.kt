package com.arbelonson.ozen

import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.WordFixes
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.GroupFootnote
import com.arbelonson.ozen.ui.TonalButton
import com.arbelonson.ozen.ui.SectionHeader as GroupHeader

@Composable
internal fun WordFixesSection(fixes: List<WordFix>, onChange: ((List<WordFix>) -> List<WordFix>) -> Unit) {
    var heard by rememberSaveable { mutableStateOf("") }
    var written by rememberSaveable { mutableStateOf("") }
    var refused by rememberSaveable { mutableStateOf(false) }
    val fits = heard.trim().length <= WordFixes.MAXIMUM_LENGTH && written.trim().length <= WordFixes.MAXIMUM_LENGTH
    val canAdd = fits && WordFixes.canAdd(WordFix(heard, written), fixes)
    Row(verticalAlignment = Alignment.Bottom) {
        GroupHeader(tr("תיקוני מילים", "Word fixes"), modifier = Modifier.weight(1f))
        Text("${fixes.size} / ${WordFixes.MAXIMUM_FIXES}", color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(end = 16.dp))
    }
    GroupFootnote(tr("מילה שזוהתה לא נכון תיכתב תמיד כפי שתכתבו כאן.", "A word heard wrongly is always written the way you set here."))
    WordFixField(tr("מה שנשמע", "Heard"), heard, { heard = it; refused = false }, ImeAction.Next)
    WordFixField(tr("מה שייכתב", "Written"), written, { written = it; refused = false }, ImeAction.Done)
    TonalButton(tr("הוספת תיקון", "Add fix"), onClick = {
        val fix = WordFix(heard, written)
        val watched = WatchedEdit<WordFix>(refusedWhen = { WordFixes.refusal(fix, it) == WordFixes.Refusal.Full }) { WordFixes.addingIfRoom(fix, it) }
        onChange(watched::apply)
        refused = watched.accepted == false
        if (!refused) {
            heard = ""
            written = ""
        }
    }, modifier = Modifier.fillMaxWidth(), enabled = canAdd)
    WordFixes.refusalNote(WordFixes.refusal(WordFix(heard, written), fixes))?.let {
        Text(it, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(horizontal = 16.dp).semantics { liveRegion = LiveRegionMode.Polite })
    }
    if (fixes.isNotEmpty()) {
        Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer) {
            LazyColumn(Modifier.heightIn(max = 240.dp)) {
                itemsIndexed(fixes, key = { _, fix -> fix.heard }) { at, fix ->
                    if (at > 0) HorizontalDivider(Modifier.padding(start = 16.dp), color = MaterialTheme.colorScheme.outlineVariant)
                    val spoken = tr("נשמע %1, ייכתב %2", "Heard %1, written %2", listOf(fix.heard, fix.written))
                    Row(Modifier.fillMaxWidth().heightIn(min = 56.dp).padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                        val pair = buildAnnotatedString {
                            append("${fix.heard} ${WordFixes.arrow(fix.heard)} ")
                            withStyle(SpanStyle(fontWeight = FontWeight.SemiBold)) { append(fix.written) }
                        }
                        Text(
                            pair,
                            style = MaterialTheme.typography.bodyLarge,
                            modifier = Modifier.weight(1f).padding(vertical = 12.dp).clearAndSetSemantics { contentDescription = spoken },
                        )
                        IconButton(onClick = { onChange { it - fix } }) {
                            Icon(Icons.Rounded.Close, contentDescription = tr("מחיקת התיקון %1", "Delete the fix %1", listOf(spoken)))
                        }
                    }
                }
            }
        }
    }
}
