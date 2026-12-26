package com.arbelonson.ozen

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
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
import androidx.compose.material.icons.rounded.Flip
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
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenSpacing

/**
 * Words in letters big enough to read across a table, as on the iPhone.
 * Where captions can't keep up, the other person types on her phone and
 * she reads it here; and what she typed can be turned upside down to her,
 * so the person facing her reads it instead of hearing it. It edits the
 * Say screen's own field, so nothing typed on either is lost on the other.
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
    val context = LocalContext.current
    val empty = text.isBlank()
    // Never smaller than her own captions, which can be set larger.
    val words = TextStyle(
        color = look.text,
        fontSize = maxOf(FONT_SIZE, captionSize).sp,
        fontWeight = FontWeight.Bold,
        lineHeight = 1.25.em,
        textDirection = TextDirection.Content,
    )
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
                    modifier = Modifier.verticalScroll(rememberScrollState()).fillMaxWidth().heightIn(min = maxHeight).padding(24.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(text, modifier = Modifier.fillMaxWidth(), style = words, textAlign = TextAlign.Center)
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
            cleared = BigTextClear.cleared(text, cleared)
            onText("")
            flipped = false
            if (cleared != null && ScreenReader.isOn(context)) {
                ScreenReader.announce(context, tr("הטקסט נוקה. אפשר לשחזר אותו", "Text cleared. It can be restored"))
            }
        }
        val previous = cleared
        val clearTitle = tr("ניקוי", "Clear")
        val restoreTitle = tr("שחזור", "Restore")
        val backTitle = tr("חזרה", "Back")
        val flipTitle = tr("היפוך", "Flip")
        val buttons = buildList<BigAction> {
            // Clear is disabled once the text is gone, so Restore takes its
            // place, as on the iPhone: one more button would squeeze the rest.
            if (previous != null && BigTextClear.restorable(text, previous)) {
                add(BigAction(Icons.AutoMirrored.Rounded.Undo, restoreTitle, null, { onText(previous); cleared = null }, clearTitle))
            } else {
                add(BigAction(Icons.Rounded.Delete, clearTitle, null, clear.takeUnless { empty }, restoreTitle))
            }
            add(
                BigAction(
                    if (flipped) Icons.AutoMirrored.Rounded.ArrowBack else Icons.Rounded.Flip,
                    if (flipped) backTitle else flipTitle,
                    flipHint.takeUnless { flipped },
                    { flipped = !flipped }.takeUnless { empty },
                    if (flipped) flipTitle else backTitle,
                ),
            )
            if (canSpeak) add(BigAction(Icons.AutoMirrored.Rounded.VolumeUp, tr("השמעה", "Speak"), null, onSpeak.takeUnless { empty }))
            add(BigAction(Icons.Rounded.Close, tr("סגירה", "Close"), null, onClose))
        }
        if (notSpoken || canSpeak) {
            BoxWithConstraints(Modifier.fillMaxWidth()) {
                Column(
                    Modifier.heightIn(max = maxHeight / 3)
                        .verticalScroll(rememberScrollState())
                        .padding(horizontal = OzenSpacing.Page),
                ) {
                    if (notSpoken) NotSpokenNotice(look.text, onTryAgain)
                    if (canSpeak) MediaVolumeNotice()
                }
            }
        }
        HorizontalDivider(color = look.chrome.copy(alpha = 0.2f))
        BigTextControls(buttons, look)
    }
}

@Composable
private fun BigTextControls(buttons: List<BigAction>, look: CaptionTheme) {
    val style = MaterialTheme.typography.labelLarge
    val density = LocalDensity.current
    val minimum = with(density) { OzenSpacing.MinTouch.roundToPx() }
    val pad = with(density) { 2 * 4.dp.roundToPx() }
    val measurer = rememberTextMeasurer(cacheSize = 16)
    val compact = style.copy(fontSize = 12.sp)
    fun width(title: String, labelStyle: TextStyle) = measurer.measure(title, labelStyle, softWrap = false).size.width
    // Leave room for both names so Clear and Flip stay under the same finger.
    val widths = buttons.map { button ->
        fun slot(labelStyle: TextStyle): Int {
            val label = maxOf(width(button.title, labelStyle), button.alternateTitle?.let { width(it, labelStyle) } ?: 0)
            return maxOf(minimum, label + pad + 1)
        }
        slot(compact)..slot(style)
    }
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = OzenSpacing.Unit, vertical = 4.dp)) {
        val room = constraints.maxWidth
        val split = widths.sumOf { it.last } > room
        val columns = when {
            !split -> buttons.size
            widths.chunked(2).all { row -> row.sumOf { it.first } <= room } -> 2
            else -> 1
        }
        Column {
            buttons.indices.chunked(columns).forEach { row ->
                val slots = captionToolWidths(room, row.map { widths[it] })
                Row(verticalAlignment = Alignment.CenterVertically) {
                    row.forEachIndexed { slot, index ->
                        val button = buttons[index]
                        val tint = look.chrome.copy(alpha = if (button.action != null) 1f else 0.6f)
                        val slotWidth = with(density) { slots[slot].toDp() }
                        val labelStyle = if (width(button.title, style) + pad < slots[slot]) style else compact
                        Column(
                            modifier = Modifier
                                .width(slotWidth)
                                .heightIn(min = if (split) OzenSpacing.MinTouch else 64.dp)
                                .clip(MaterialTheme.shapes.medium)
                                .clickable(enabled = button.action != null, role = Role.Button, onClickLabel = button.hint) { button.action?.invoke() }
                                .padding(horizontal = 4.dp, vertical = if (split) 4.dp else OzenSpacing.Unit),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically),
                        ) {
                            if (!split) Icon(button.icon, contentDescription = null, tint = tint)
                            Text(button.title, modifier = Modifier.fillMaxWidth(), style = labelStyle, color = tint, textAlign = TextAlign.Center)
                        }
                    }
                }
            }
        }
    }
}

private class BigAction(
    val icon: ImageVector,
    val title: String,
    val hint: String?,
    val action: (() -> Unit)?,
    val alternateTitle: String? = null,
)

private const val FONT_SIZE = 52.0
