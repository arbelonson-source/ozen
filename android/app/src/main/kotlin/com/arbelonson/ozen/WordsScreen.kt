package com.arbelonson.ozen

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.PersonAdd
import androidx.compose.material.icons.rounded.Spellcheck
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.VocabularyHints
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.EmptyState
import com.arbelonson.ozen.ui.GroupFootnote
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.SettingRow
import com.arbelonson.ozen.ui.SettingsGroup
import com.arbelonson.ozen.ui.TonalButton

@Composable
internal fun WordsScreen(words: List<String>, speakerNames: List<String>, onChange: ((List<String>) -> List<String>) -> Unit, wordFixes: List<WordFix>, onWordFixes: ((List<WordFix>) -> List<WordFix>) -> Unit, onClose: () -> Unit) {
    BackHandler(onBack = onClose)
    var draft by rememberSaveable { mutableStateOf("") }
    val list = rememberLazyListState()
    val listed = VocabularyHints.listedEntry(draft, words)
    val full = words.size >= VocabularyHints.maximumTerms
    val canAdd = draft.isNotBlank() && listed == null && !full
    val context = LocalContext.current
    val add = {
        if (canAdd) {
            val added = draft
            val watched = WatchedEdit<String>(refusedWhen = { it.size >= VocabularyHints.maximumTerms && VocabularyHints.listedEntry(added, it) == null }) { VocabularyHints.adding(added, it) }
            onChange(watched::apply)
            if (watched.accepted == false) {
                ScreenReader.said(context, tr("הרשימה מלאה. מחקו מילה כדי להוסיף אחרת.", "The list is full. Delete a word to add another."))
            } else {
                ScreenReader.saidAdded(context, draft.trim())
                draft = ""
                list.requestScrollToItem(0)
            }
        }
    }
    val typing = remember { FocusRequester() }
    LaunchedEffect(Unit) { if (words.isEmpty()) typing.requestFocus() }
    SettingsPageFrame(tr("שמות ומילים", "Names and words"), onClose = onClose, closeLabel = tr("חזרה", "Back")) {
        WordEntry(
            label = tr("שם או מילה", "Name or word"),
            draft = draft,
            onDraft = { draft = it },
            action = tr("הוספה", "Add"),
            enabled = canAdd,
            onAdd = add,
            fieldModifier = Modifier.focusRequester(typing),
        )
        val note = when {
            listed != null -> tr("״%1״ כבר ברשימה.", "“%1” is already in the list.", listOf(listed))
            full -> tr("הרשימה מלאה. מחקו מילה כדי להוסיף אחרת.", "The list is full. Delete a word to add another.")
            else -> null
        }
        note?.let { WordEntryNote(it) }
        if (VocabularyHints.normalized(words + speakerNames) != words) {
            SettingsGroup(dividerInset = 56.dp) {
                item { SettingRow(tr("הוספת שמות הדוברים השמורים", "Add the saved speaker names"), icon = Icons.Rounded.PersonAdd, onClick = { onChange { it + speakerNames } }) }
            }
        }
        WordListHeader(tr("הרשימה", "List"), words.size, VocabularyHints.maximumTerms)
        if (words.isEmpty()) {
            EmptyState(Icons.Rounded.Spellcheck, tr("עדיין אין שמות", "No names yet"), tr("הוסיפו את השמות שנאמרים הכי הרבה בבית.", "Add the names said most often at home."))
        } else {
            Surface(modifier = Modifier.heightIn(max = 320.dp), shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainer) {
                LazyColumn(state = list) {
                    itemsIndexed(words, key = { _, word -> word }) { at, word ->
                        if (at > 0) HorizontalDivider(Modifier.padding(horizontal = 16.dp), color = MaterialTheme.colorScheme.outlineVariant)
                        val reveal = remember { BringIntoViewRequester() }
                        var revealAt by remember { mutableStateOf<Int?>(null) }
                        if (revealAt == at) {
                            LaunchedEffect(at) {
                                withFrameNanos {}
                                reveal.bringIntoView()
                                revealAt = null
                            }
                        }
                        val move = { step: Int ->
                            revealAt = at + step
                            onChange { movingWord(word, step, it) }
                            val first = minOf(at, at + step)
                            val layout = list.layoutInfo
                            val row = layout.visibleItemsInfo.find { it.key == word }
                            val next = layout.visibleItemsInfo.find { it.index == at + 1 }
                            if (step > 0 && row != null && (next == null || next.offset + next.size > layout.viewportEndOffset)) {
                                list.requestScrollToItem(at + 1, (row.size - layout.viewportEndOffset).coerceAtMost(0))
                            } else if (first <= list.firstVisibleItemIndex) {
                                list.requestScrollToItem(first)
                            }
                        }
                        WordRow(
                            word,
                            modifier = Modifier.bringIntoViewRequester(reveal),
                            onMoveUp = { move(-1) }.takeIf { at > 0 },
                            onMoveDown = { move(1) }.takeIf { at < words.lastIndex },
                            onDelete = { onChange { it - word } },
                        )
                    }
                }
            }
            GroupFootnote(tr("לחיצה ארוכה על שם מאפשרת להזיז אותו או למחוק אותו.", "Press and hold a name to move it or delete it."))
        }
        GroupFootnote(
            tr(
                "שמות של בני משפחה, שכנים ורופאים, שמות של תרופות ומקומות — כל מילה שהכתוביות מתקשות בה. המילים הראשונות ברשימה הן החשובות ביותר.",
                "Names of family members, neighbors, doctors, medicines, places — any word the captions struggle with. The first ones on the list matter most.",
            ),
        )
        WordFixesSection(wordFixes, onWordFixes)
        GroupFootnote(
            tr("השינויים חלים מהמשפט הבא, בלי צורך להפעיל מחדש.", "Changes take effect from the next sentence, without restarting."),
            modifier = Modifier.padding(bottom = OzenSpacing.Unit),
        )
    }
}

@Composable
internal fun WordEntry(
    label: String,
    draft: String,
    onDraft: (String) -> Unit,
    action: String,
    enabled: Boolean,
    onAdd: () -> Unit,
    fieldModifier: Modifier = Modifier,
    invalid: Boolean = false,
) {
    val body = MaterialTheme.typography.bodyLarge
    val labelWidth = rememberTextMeasurer().measure(label, style = body, softWrap = false).size.width
    Layout(
        modifier = Modifier.fillMaxWidth(),
        content = {
            OutlinedTextField(
                value = draft,
                onValueChange = onDraft,
                label = { Text(label) },
                textStyle = body.copy(textDirection = TextDirection.Content),
                isError = invalid,
                singleLine = true,
                shape = MaterialTheme.shapes.medium,
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Done),
                keyboardActions = KeyboardActions(onDone = { if (enabled) onAdd() else defaultKeyboardAction(ImeAction.Done) }),
                modifier = fieldModifier,
            )
            TonalButton(action, onClick = onAdd, enabled = enabled, icon = Icons.Rounded.Add, modifier = Modifier.semantics { contentDescription = action })
        },
    ) { (field, button), constraints ->
        val width = constraints.maxWidth
        val gap = OzenSpacing.Unit.roundToPx()
        val buttonWidth = button.maxIntrinsicWidth(Constraints.Infinity)
        // Use the label and room for a name, never the changing draft, to keep the keyboard row steady.
        val fieldWidth = maxOf(labelWidth, (body.fontSize.toPx() * 8).toInt()) + 32.dp.roundToPx()
        val stacked = fieldWidth + gap + buttonWidth > width
        val input = field.measure(Constraints.fixedWidth(if (stacked) width else width - gap - buttonWidth))
        val add = button.measure(Constraints.fixedWidth(if (stacked) width else buttonWidth))
        val height = if (stacked) input.height + gap + add.height else maxOf(input.height, add.height)
        layout(width, height) {
            input.placeRelative(0, if (stacked) 0 else height - input.height)
            add.placeRelative(width - add.width, height - add.height)
        }
    }
}

@Composable
internal fun WordEntryNote(text: String, error: Boolean = false) {
    Text(
        text,
        style = MaterialTheme.typography.bodyMedium,
        color = if (error) MaterialTheme.colorScheme.error else MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(horizontal = 16.dp).semantics { liveRegion = LiveRegionMode.Polite },
    )
}

@Composable
internal fun WordListHeader(title: String, count: Int, limit: Int) {
    LabelAndValue(
        label = { Text(title, style = MaterialTheme.typography.titleMedium) },
        value = {
            Text(
                "$count / $limit",
                style = MaterialTheme.typography.labelLarge.copy(textDirection = TextDirection.Ltr),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        },
        modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = OzenSpacing.Section - OzenSpacing.Unit)
            .semantics(mergeDescendants = true) { heading() },
    )
}

@Composable
private fun WordRow(word: String, modifier: Modifier, onMoveUp: (() -> Unit)?, onMoveDown: (() -> Unit)?, onDelete: () -> Unit) {
    val choices = listOfNotNull(
        onMoveUp?.let { tr("הזזה למעלה", "Move up") to it },
        onMoveDown?.let { tr("הזזה למטה", "Move down") to it },
        tr("מחיקה", "Delete") to onDelete,
    )
    var menu by remember { mutableStateOf(false) }
    Box(modifier) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 56.dp)
                .onHold { menu = true }
                .clickable(onClickLabel = tr("הזזה או מחיקה", "Move or delete"), role = Role.Button) { menu = true }
                .semantics { customActions = choices.map { (label, act) -> CustomAccessibilityAction(label) { act(); true } } }
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
        ) {
            Text(word, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
            Icon(Icons.Rounded.MoreHoriz, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            for ((label, act) in choices) {
                DropdownMenuItem(text = { Text(label) }, onClick = { menu = false; act() })
            }
        }
    }
}

internal fun movingWord(word: String, by: Int, words: List<String>): List<String> {
    val from = words.indexOf(word)
    val to = from + by
    if (from < 0 || to !in words.indices) return words
    return words.toMutableList().apply { add(to, removeAt(from)) }
}
