package com.arbelonson.ozen

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Undo
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Delete
import androidx.compose.material.icons.rounded.SwapVert
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenSpacing

/**
 * Words in letters big enough to read across a table, as on the iPhone.
 * Both people can use the Say screen's draft. Flipping the message lets
 * the person opposite read it without turning the phone around.
 * Clear can be taken back with Restore until something new is typed.
 */
@Composable
internal fun BigTextScreen(
    text: String,
    onText: (String) -> Unit,
    look: CaptionTheme,
    captionSize: Double,
    canSpeak: Boolean,
    onSpeak: () -> Unit,
    onClose: () -> Unit,
    notSpoken: Boolean = false,
    onTryAgain: () -> Unit = {},
) {
    BackHandler(onBack = onClose)
    var flipped by rememberSaveable { mutableStateOf(false) }
    var cleared by rememberSaveable { mutableStateOf<String?>(null) }
    var hadSpeakWhenCleared by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current
    val empty = text.isBlank()
    // Never smaller than the chosen caption size.
    val words = TextStyle(
        color = look.text,
        fontSize = maxOf(FONT_SIZE, captionSize).sp,
        fontWeight = FontWeight.Bold,
        lineHeight = 1.25.em,
        textDirection = TextDirection.Content,
    )
    val lineHeight = with(LocalDensity.current) { words.fontSize.toDp() * words.lineHeight.value }
    val focus = remember { FocusRequester() }
    // Opened on what the Say pad holds, or given it back by Restore: typing
    // goes on after it, where a plain text field would put it in front. Text
    // set from outside becomes the field's own, so Restore after Clear
    // doesn't bring back a cursor left inside the words.
    var typing by rememberSaveable(stateSaver = TextFieldValue.Saver) { mutableStateOf(TextFieldValue()) }
    val typed = typingValue(text, typing)
    SideEffect { typing = typed }
    LaunchedEffect(flipped) { if (!flipped) focus.requestFocus() }
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(look.background)
            .windowInsetsPadding(WindowInsets.safeDrawing),
    ) {
        if (flipped) {
            // Read-only while upside down: a cursor drawn rotated would sit
            // where no one expects it. Centred, so a short phrase isn't left
            // against the buttons with the rest of the screen blank above it.
            BoxWithConstraints(Modifier.weight(1f).fillMaxWidth().rotate(180f)) {
                Box(
                    modifier = Modifier.verticalScroll(rememberScrollState()).fillMaxWidth().heightIn(min = maxHeight)
                        .padding(horizontal = OzenSpacing.Page, vertical = OzenSpacing.Unit),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text, modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center,
                        style = words.copy(lineBreak = LineBreak.Heading),
                    )
                }
            }
        } else {
            BasicTextField(
                value = typed,
                onValueChange = {
                    typing = it
                    if (it.text != text) {
                        cleared = BigTextClear.typed(it.text, cleared)
                        onText(it.text)
                    }
                },
                textStyle = words,
                cursorBrush = SolidColor(look.text),
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .padding(horizontal = OzenSpacing.Page, vertical = OzenSpacing.Unit)
                    .focusRequester(focus)
                    .semantics { contentDescription = tr("טקסט גדול", "Big text") },
                decorationBox = { field ->
                    Box {
                        if (empty) {
                            Text(
                                tr("כתבו כאן…", "Type here…"),
                                style = words.copy(color = look.pendingText),
                                maxLines = 2,
                                autoSize = TextAutoSize.StepBased(minFontSize = 20.sp, maxFontSize = words.fontSize),
                            )
                        }
                        field()
                    }
                },
            )
        }
        // As on the iPhone, a screen reader hears what flipping is for.
        val flipHint = tr("היפוך הטקסט כדי שמי שיושב מולכם יוכל לקרוא אותו", "Flip the text so the person sitting across from you can read it")
        val clear = {
            hadSpeakWhenCleared = canSpeak
            cleared = BigTextClear.cleared(text, cleared)
            onText("")
            flipped = false
            if (cleared != null && ScreenReader.isOn(context)) {
                ScreenReader.announce(context, tr("הטקסט נוקה. אפשר לשחזר אותו", "Text cleared. It can be restored"))
            }
        }
        val previous = cleared?.takeIf { BigTextClear.restorable(text, it) }
        // An empty draft falls back to the interface language, which may have
        // a different voice available. Keep the same controls until the next edit.
        val showSpeak = if (previous != null) hadSpeakWhenCleared else canSpeak
        val clearTitle = tr("ניקוי", "Clear")
        val restoreTitle = tr("שחזור", "Restore")
        val backTitle = tr("חזרה", "Back")
        val flipTitle = tr("היפוך", "Flip")
        val buttons = buildList<BigAction> {
            // Clear is disabled once the text is gone, so Restore takes its
            // place, as on the iPhone: one more button would squeeze the rest.
            if (previous != null) {
                add(BigAction(Icons.AutoMirrored.Rounded.Undo, restoreTitle, null, { onText(previous); cleared = null }, clearTitle, primary = true))
            } else {
                add(BigAction(Icons.Rounded.Delete, clearTitle, null, clear.takeUnless { empty }, restoreTitle))
            }
            add(
                BigAction(
                    if (flipped) Icons.AutoMirrored.Rounded.ArrowBack else Icons.Rounded.SwapVert,
                    if (flipped) backTitle else flipTitle,
                    flipHint.takeUnless { flipped },
                    { flipped = !flipped }.takeUnless { empty },
                    if (flipped) flipTitle else backTitle,
                    primary = true,
                ),
            )
            if (showSpeak) add(BigAction(Icons.AutoMirrored.Rounded.VolumeUp, tr("השמעה", "Speak"), null, onSpeak.takeUnless { empty }))
            add(BigAction(Icons.Rounded.Close, tr("סגירה", "Close"), null, onClose))
        }
        if (notSpoken || showSpeak) {
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                Column(
                    Modifier.fillMaxWidth().heightIn(max = minOf(maxHeight / 3, (maxHeight - 216.dp).coerceAtLeast(40.dp)))
                        .background(if (look.isLight) MaterialTheme.colorScheme.surfaceContainerLow else MaterialTheme.colorScheme.secondaryContainer)
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = OzenSpacing.Page),
                ) {
                    if (notSpoken) NotSpokenNotice(look.text, onTryAgain)
                    if (showSpeak) MediaVolumeNotice()
                }
            }
        }
        HorizontalDivider(color = look.chrome.copy(alpha = 0.35f))
        BigTextControls(buttons, look, lineHeight)
    }
}

@Composable
private fun BigTextControls(buttons: List<BigAction>, look: CaptionTheme, lineHeight: Dp) {
    val style = com.arbelonson.ozen.ui.toolbarStyle()
    val density = LocalDensity.current
    val minimum = with(density) { (OzenSpacing.MinTouch + 8.dp).roundToPx() }
    val pad = with(density) { 2 * 8.dp.roundToPx() }
    val measurer = rememberTextMeasurer(cacheSize = 16)
    val compact = style.copy(fontSize = 14.sp, lineHeight = 17.sp)
    fun width(title: String, labelStyle: TextStyle) = measurer.measure(title, labelStyle, softWrap = false).size.width
    // Leave room for both names so Clear and Flip stay under the same finger.
    val widths = buttons.map { button ->
        fun slot(labelStyle: TextStyle): Int {
            val label = maxOf(width(button.title, labelStyle), button.alternateTitle?.let { width(it, labelStyle) } ?: 0)
            return maxOf(minimum, label + pad + 1)
        }
        slot(compact)..slot(style)
    }
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp)) {
        val room = constraints.maxWidth
        val labelColumns = when {
            widths.sumOf { it.first } <= room -> buttons.size
            widths.chunked(2).all { row -> row.sumOf { it.first } <= room } -> 2
            else -> 1
        }
        // This height already excludes the keyboard and any speech warning.
        // Keep a line of the message before spending space on a second row.
        val rows = (buttons.size + labelColumns - 1) / labelColumns
        val labelHeight = with(density) { style.lineHeight.toDp() }
        val rowHeight = maxOf(OzenSpacing.MinTouch, labelHeight + 8.dp)
        val available = maxHeight - lineHeight - OzenSpacing.Unit * 2
        val scrollLabels = rows > 1 && (rowHeight * rows > available || widths.any { it.first > room })
        val columns = if (scrollLabels) buttons.size else labelColumns
        if (scrollLabels && maxHeight >= 195.dp && room >= minimum * 2) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                buttons.chunked(2).forEach { pair ->
                    Row {
                        pair.forEach { button ->
                            BigTextButton(button, look, compact.copy(fontSize = 13.sp, lineHeight = 16.sp), Modifier.weight(1f), scrollTitle = true)
                        }
                    }
                }
            }
        } else if (scrollLabels) {
            val close = widths.last().first.coerceAtMost(room / 2)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Row(Modifier.weight(1f).horizontalScroll(rememberScrollState())) {
                    buttons.dropLast(1).forEachIndexed { index, button ->
                        BigTextButton(button, look, compact, Modifier.width(with(density) { widths[index].first.toDp() }))
                    }
                }
                BigTextButton(buttons.last(), look, compact, Modifier.width(with(density) { close.toDp() }))
            }
        } else Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            buttons.indices.chunked(columns).forEach { row ->
                val sizes = row.map { widths[it] }
                val labelStyle = when {
                    sizes.sumOf { it.last } <= room -> style
                    else -> compact
                }
                val needed = sizes.sumOf { it.first }
                val slots = captionToolWidths(maxOf(room, needed), sizes)
                val scroll = if (needed > room) Modifier.horizontalScroll(rememberScrollState()) else Modifier
                Row(scroll, verticalAlignment = Alignment.CenterVertically) {
                    row.forEachIndexed { slot, index ->
                        val slotWidth = with(density) { slots[slot].toDp() }
                        BigTextButton(buttons[index], look, labelStyle, Modifier.width(slotWidth))
                    }
                }
            }
        }
    }
}

@Composable
private fun BigTextButton(button: BigAction, look: CaptionTheme, labelStyle: TextStyle, modifier: Modifier, scrollTitle: Boolean = false) {
    val enabled = button.action != null
    val tint = look.chrome.copy(alpha = if (enabled) 1f else 0.6f)
    val shape = MaterialTheme.shapes.medium
    val highlight = if (com.arbelonson.ozen.ui.LocalStrongButtons.current) Modifier.border(2.dp, tint, shape) else Modifier.background(MaterialTheme.colorScheme.secondaryContainer, shape)
    Column(
        modifier = modifier
            .padding(horizontal = 4.dp)
            .heightIn(min = OzenSpacing.MinTouch)
            .clip(shape)
            .then(highlight)
            .clickable(enabled = enabled, role = Role.Button, onClickLabel = button.hint) { button.action?.invoke() }
            .padding(horizontal = 4.dp, vertical = 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically),
    ) {
        val label = if (scrollTitle) Modifier.horizontalScroll(rememberScrollState()) else Modifier
        Text(button.title, modifier = Modifier.fillMaxWidth().then(label), style = labelStyle, fontWeight = if (com.arbelonson.ozen.ui.LocalStrongButtons.current) androidx.compose.ui.text.font.FontWeight.Bold else labelStyle.fontWeight, color = tint, textAlign = TextAlign.Center)
    }
}

private class BigAction(
    val icon: ImageVector,
    val title: String,
    val hint: String?,
    val action: (() -> Unit)?,
    val alternateTitle: String? = null,
    val primary: Boolean = false,
)

private const val FONT_SIZE = 52.0
