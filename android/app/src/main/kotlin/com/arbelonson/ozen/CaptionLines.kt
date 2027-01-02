package com.arbelonson.ozen

import com.arbelonson.ozen.ui.wordFrame
import com.arbelonson.ozen.ui.wordWeight

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.MutableTransitionState
import androidx.compose.animation.core.keyframes
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.FlowRow
import com.arbelonson.ozen.ui.LocalStrongButtons
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.Text
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.hideFromAccessibility
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.arbelonson.ozen.core.ConversationStats
import com.arbelonson.ozen.core.DisplayPreferences
import com.arbelonson.ozen.core.EnginePreparationProgress
import com.arbelonson.ozen.core.PhoneNumbers
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.UncertainWords
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenColors
import java.util.UUID
import kotlinx.coroutines.flow.distinctUntilChanged

@Composable
internal fun CaptionLines(
    readLines: () -> List<CaptionLine>,
    away: AwayMark?,
    earlier: EarlierLines?,
    display: DisplayPreferences,
    look: CaptionTheme,
    list: LazyListState,
    following: Boolean,
    marks: FollowMarks,
    modifier: Modifier,
    trailing: (@Composable () -> Unit)?,
    onStar: (UUID) -> Unit,
    onOpen: (conversation: UUID, line: UUID) -> Unit,
    onFix: (CaptionLine) -> Unit,
    onName: (CaptionLine) -> Unit,
    onAskToRepeat: (() -> Unit)?,
    onMarkProblem: (line: UUID) -> Unit,
    leading: (@Composable () -> Unit)? = null,
) {
    // Read here, not by the screen that holds the list: a new word composes the list alone.
    val lines = readLines()
    val lastIndex = if (trailing != null) lines.size else lines.lastIndex
    // A speaker label, a line mark or the saved-conversation card can
    // arrive after the words and push them below the screen.
    LaunchedEffect(lines.size, lines.lastOrNull(), lines.getOrNull(lines.lastIndex - 1)?.speaker, following, display, trailing != null, leading != null) {
        if (following && lastIndex >= 0) list.follow(lastIndex, marks, waitForLayout = true)
    }
    // The buttons coming back, or a turn of the phone, change the room the
    // lines have; the list keeps its top, so the newest line was left under
    // the buttons until the next word, a long time in a quiet room. The
    // iPhone follows again on both. The move waits for the next frame: the
    // new size is reported while the screen is still being measured (a turn
    // or a text size change rebuilds it), and a collector resumed at once,
    // as the Compose test rule's does, scrolled in the middle of that
    // measuring, which throws.
    LaunchedEffect(list, following) {
        if (!following) return@LaunchedEffect
        snapshotFlow { list.layoutInfo.viewportSize }
            .distinctUntilChanged()
            .collect {
                withFrameNanos { }
                if (list.layoutInfo.totalItemsCount > 0) list.follow(list.layoutInfo.totalItemsCount - 1, marks)
            }
    }
    // A late speaker name on an earlier line can push unchanged words off
    // the bottom. Only follow if the reader is still where we left them.
    LaunchedEffect(list, following) {
        if (!following) return@LaunchedEffect
        snapshotFlow { list.canScrollForward }.collect { clipped ->
            if (!clipped || list.isScrollInProgress) return@collect
            withFrameNanos { }
            if (list.isScrollInProgress || !list.canScrollForward || list.place() != marks.at) return@collect
            val last = list.layoutInfo.totalItemsCount - 1
            if (last >= 0) list.follow(last, marks)
        }
    }
    // In sp, as the words are: a larger text size set on the phone grows the
    // room between lines along with the words. In dp it stayed the same.
    val spacing = if (display.showSpeakerNames) {
        display.fontSize * 0.28
    } else DisplayPreferences.captionLineSpacing(display.fontSize)
    val room = with(LocalDensity.current) { spacing.sp.toDp() }
    LazyColumn(state = list, modifier = modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(room)) {
        items(lines, key = { it.id }) { line ->
            val row = @Composable {
                CaptionLineRow(
                    line,
                    display,
                    look,
                    onStar = { onStar(line.id) },
                    onOpen = { conversation -> onOpen(conversation, line.id) },
                    onFix = { onFix(line) },
                    onName = { onName(line) },
                    onAskToRepeat = onAskToRepeat,
                    onMarkProblem = { onMarkProblem(line.id) },
                )
            }
            val gap = line.afterQuiet
            val first = line.id == lines.first().id
            val card = leading?.takeIf { first }
            val note = earlier?.takeIf { first }
            val missed = away?.takeIf { line.id == it.line }
            if (card != null || note != null || missed != null || gap != null) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    card?.invoke()
                    if (note != null) EarlierLinesNote(note, display.fontSize, look) { conversation -> onOpen(conversation, note.line) }
                    if (missed != null) AwayDivider(missed.count, display.fontSize, look) else if (gap != null) QuietGapDivider(gap, display.fontSize, look)
                    row()
                }
            } else {
                row()
            }
        }
        if (trailing != null) item(key = "model-fit-offer") { trailing() }
    }
}

/** A speech model on the phone downloading, checking, loading or warming up; the home computer and the cloud only check support. */
internal fun PipelinePhase.modelGettingReady(): Boolean {
    val stage = (this as? PipelinePhase.PreparingEngine)?.progress?.stage ?: return false
    return stage != EnginePreparationProgress.Stage.CheckingSupport && stage != EnginePreparationProgress.Stage.RequestingPermission
}

/** Where the screen's own following last left the list, and how many of its moves are under way. */
internal class FollowMarks(val stillFollowing: () -> Boolean = { true }) {
    var scrolling = 0
    var at: Pair<Any?, Int>? = null
}

/** The first line in sight and how far it is scrolled: lines added below or dropped above leave it alone. */
internal fun LazyListState.place(): Pair<Any?, Int> = layoutInfo.visibleItemsInfo.firstOrNull()?.key to firstVisibleItemScrollOffset

private suspend fun LazyListState.follow(lastIndex: Int, marks: FollowMarks, waitForLayout: Boolean = false) {
    // An editor can rebuild the list during measurement. While we wait,
    // a reader can still move back with TalkBack or the keyboard.
    if (waitForLayout) withFrameNanos { }
    if (!marks.stillFollowing() || isScrollInProgress) return
    marks.scrolling++
    try {
        scrollToEnd(lastIndex)
    } finally {
        marks.at = place()
        marks.scrolling--
    }
}

/**
 * To the bottom of the newest line, not its top: a long line at a large
 * size can be taller than the screen, and its newest words come last.
 */
private suspend fun LazyListState.scrollToEnd(lastIndex: Int) {
    scrollToItem(lastIndex)
    val last = layoutInfo.visibleItemsInfo.lastOrNull() ?: return
    val hidden = last.offset + last.size - layoutInfo.viewportEndOffset
    if (hidden > 0) scrollBy(hidden.toFloat())
}

@Composable
internal fun CaptionViewport(fontSize: Double, content: @Composable () -> Unit) {
    androidx.compose.ui.layout.Layout(content = content, modifier = Modifier.fillMaxSize()) { children, bounds ->
        val line = (fontSize * 1.25).sp.roundToPx()
        val button = children.getOrNull(1)?.measure(bounds.copy(minWidth = 0, minHeight = 0))
            ?.takeIf { it.height + line <= bounds.maxHeight }
        val height = bounds.maxHeight - (button?.height ?: 0)
        val captions = children.first().measure(bounds.copy(minHeight = height, maxHeight = height))
        layout(bounds.maxWidth, bounds.maxHeight) {
            captions.place(0, 0)
            button?.place((bounds.maxWidth - button.width) / 2, height)
        }
    }
}

@Composable
internal fun JumpToLatest(title: String, look: CaptionTheme, modifier: Modifier, onTap: () -> Unit) {
    CaptionJump(
        title, look, modifier.padding(bottom = 8.dp),
        onClickLabel = tr("מעבר לשורה האחרונה", "Jump to the last line"), onTap = onTap,
    )
}

@Composable
private fun CaptionJump(title: String, look: CaptionTheme, modifier: Modifier, onClickLabel: String? = null, onTap: () -> Unit) {
    val shape = MaterialTheme.shapes.medium
    Row(
        modifier = modifier
            .heightIn(min = 48.dp)
            .clip(shape)
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .wordFrame().clickable(onClickLabel = onClickLabel, role = Role.Button, onClick = onTap)
            .padding(horizontal = 18.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(text = title, color = look.chrome, fontSize = 18.sp, lineHeight = 1.35.em, fontWeight = wordWeight(FontWeight.SemiBold))
    }
}

/**
 * Above the oldest line kept, as on the iPhone: the earlier ones are a
 * tap away while they are saved, opened at the newest of them.
 */
@Composable
private fun EarlierLinesNote(earlier: EarlierLines, captionSize: Double, look: CaptionTheme, onOpen: (UUID) -> Unit) {
    val size = maxOf(15.0, captionSize * 0.5).sp
    val saved = earlier.conversation
    if (saved == null) {
        Text(tr("שורות מוקדמות יותר כבר לא מוצגות", "Earlier lines are no longer shown"), color = look.pendingText, fontSize = size, lineHeight = 1.35.em, modifier = Modifier.fillMaxWidth())
        return
    }
    Row(
        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).wordFrame().clickable(role = Role.Button) { onOpen(saved) },
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(tr("שורות מוקדמות יותר נשמרו. הקישו כדי לקרוא אותן", "Earlier lines were saved. Tap to read them"), color = look.chrome, fontSize = size, lineHeight = 1.35.em, fontWeight = wordWeight(FontWeight.SemiBold))
    }
}

@Composable
private fun AwayDivider(count: Int, captionSize: Double, look: CaptionTheme) {
    val lines = ConversationStats.linesText(count)
    val spoken = tr("מכאן, מה שנאמר כשהאפליקציה לא הייתה על המסך: %1", "From here, what was said while the app wasn’t on the screen: %1", listOf(lines))
    Row(
        modifier = Modifier.fillMaxWidth().padding(top = 8.dp).clearAndSetSemantics { contentDescription = spoken },
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = tr("נאמר כשהאפליקציה לא הייתה על המסך · %1", "Said while the app wasn’t on the screen · %1", listOf(lines)),
            color = look.pendingText,
            fontSize = maxOf(15.0, captionSize * 0.5).sp,
            lineHeight = 1.35.em,
            fontWeight = FontWeight.SemiBold,
        )
        Box(modifier = Modifier.weight(1f).height(2.dp).background(look.pendingText))
    }
}

/**
 * Between two lines with a quiet stretch of five minutes or more, as on the
 * iPhone: the clock time talk picked up again, so a sentence from half an
 * hour ago isn't read as the one before the words just said.
 */
@Composable
private fun QuietGapDivider(gap: QuietGap, captionSize: Double, look: CaptionTheme) {
    val time = resumedTime(gap)
    val spoken = tr("אחרי הפסקה, מהשעה %1", "After a break, from %1", listOf(time))
    Row(
        modifier = Modifier.fillMaxWidth().padding(top = 8.dp).clearAndSetSemantics { contentDescription = spoken },
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Box(modifier = Modifier.weight(1f).height(1.dp).background(look.pendingText.copy(alpha = 0.5f)))
        Text(
            text = time,
            modifier = Modifier.padding(horizontal = 10.dp),
            color = look.pendingText,
            fontSize = maxOf(15.0, captionSize * 0.45).sp,
            lineHeight = 1.35.em,
            textAlign = TextAlign.Center,
            fontWeight = FontWeight.Medium,
            style = LocalTextStyle.current.copy(fontFeatureSettings = "tnum", lineBreak = LineBreak.Heading),
        )
        Box(modifier = Modifier.weight(1f).height(1.dp).background(look.pendingText.copy(alpha = 0.5f)))
    }
}

/** Back at the newest line after a while away, a way up to where the lines she missed begin, until she goes there or sees the mark. */
@Composable
internal fun AwayJump(count: Int, look: CaptionTheme, onTap: () -> Unit) {
    CaptionJump(
        tr("מה שנאמר בינתיים · %1", "What was said meanwhile · %1", listOf(ConversationStats.linesText(count))),
        look, Modifier, onTap = onTap,
    )
}

/**
 * One caption line, laid out in its own reading direction as on the iPhone,
 * so a Hebrew line starts at the right whatever language the buttons are
 * in. A line the engine wasn't sure of gets a question mark at its start
 * and dots under the words it doubted, without changing their colour: the
 * words stay as readable as any other line. Held, as on the iPhone, it can
 * be marked as important (a star), its speaker named ("Who is speaking?")
 * or copied, and, with a voice on the phone
 * for it, the phone asks them aloud to repeat it; "Captions not good?" keeps
 * what was running in the diagnostics journal. A screen reader has these too.
 */
/** Told each time a caption line is composed; only device tests set it, to count the lines composed again per new word. */
@Volatile
internal var onCaptionRowComposed: ((UUID) -> Unit)? = null

/** Told by name each time a part of the caption screen around the lines is composed; only device tests set it, to count what a new word composes again. */
@Volatile
internal var onScreenPartComposed: ((String) -> Unit)? = null

@Composable
private fun CaptionLineRow(
    line: CaptionLine,
    display: DisplayPreferences,
    look: CaptionTheme,
    onStar: () -> Unit,
    onOpen: (UUID) -> Unit,
    onFix: () -> Unit,
    onName: () -> Unit,
    onAskToRepeat: (() -> Unit)?,
    onMarkProblem: () -> Unit,
) {
    onCaptionRowComposed?.invoke(line.id)
    val doubtful = if (display.markUncertainLines) line.doubtfulWords else emptyList()
    val spoken = remember(line.text, doubtful) {
        if (doubtful.isEmpty()) emptyList() else UncertainWords.spoken(line.text, doubtful)
    }
    val colour = if (line.isSettled) look.text else look.pendingText
    val star = if (line.starred) tr("ביטול הסימון", "Remove mark") else tr("סימון כחשובה", "Mark as important")
    val copy = tr("העתקה", "Copy")
    val fix = tr("תיקון מילה", "Fix a word")
    val ask = tr("לבקש שיחזרו על זה", "Ask them to repeat that")
    val who = tr("מי מדבר?", "Who is speaking?")
    val open = tr("פתיחת השיחה כולה, לשיתוף או לחיפוש", "Open the whole conversation, to share or search")
    val problem = tr("הכתוביות לא טובות? לסמן בעיה", "Captions not good? Mark a problem")
    val context = LocalContext.current
    val copyLine = { context.copySensitiveText(copy, line.copied) }
    val openExternal = rememberOpenExternal()
    var menu by remember { mutableStateOf(false) }
    Box(modifier = Modifier.fillMaxWidth().onHold { menu = true }) {
        CaptionLineContent(
            line = line,
            display = display,
            look = look,
            doubtful = doubtful,
            spoken = spoken,
            colour = colour,
            onAskToRepeat = onAskToRepeat,
            actions = buildList {
                add(CustomAccessibilityAction(star) { onStar(); true })
                onAskToRepeat?.let { say -> add(CustomAccessibilityAction(ask) { say(); true }) }
                add(CustomAccessibilityAction(who) { onName(); true })
                if (line.isFinal) add(CustomAccessibilityAction(fix) { onFix(); true })
                add(CustomAccessibilityAction(copy) { copyLine(); true })
                line.conversation?.let { conversation -> add(CustomAccessibilityAction(open) { onOpen(conversation); true }) }
                add(CustomAccessibilityAction(problem) { onMarkProblem(); true })
                for (phone in line.phones) {
                    val call = tr("להתקשר ל־%1", "Call %1", listOf(PhoneNumbers.spokenForm(phone, line.spoken)))
                    add(CustomAccessibilityAction(call) { openExternal(phone.url) })
                }
            },
        )
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            DropdownMenuItem(text = { Text(star) }, onClick = { menu = false; onStar() })
            onAskToRepeat?.let { say -> DropdownMenuItem(text = { Text(ask) }, onClick = { menu = false; say() }) }
            DropdownMenuItem(text = { Text(who) }, onClick = { menu = false; onName() })
            if (line.isFinal) DropdownMenuItem(text = { Text(fix) }, onClick = { menu = false; onFix() })
            DropdownMenuItem(text = { Text(copy) }, onClick = { menu = false; copyLine() })
            line.conversation?.let { conversation ->
                DropdownMenuItem(text = { Text(open) }, onClick = { menu = false; onOpen(conversation) })
            }
            DropdownMenuItem(text = { Text(problem) }, onClick = { menu = false; onMarkProblem() })
        }
    }
}

@Composable
private fun CaptionLineContent(
    line: CaptionLine,
    display: DisplayPreferences,
    look: CaptionTheme,
    doubtful: List<String>,
    spoken: List<String>,
    colour: Color,
    onAskToRepeat: (() -> Unit)?,
    actions: List<CustomAccessibilityAction>,
) {
    val speaker = line.speaker?.takeIf { display.showSpeakerNames }
    CompositionLocalProvider(LocalLayoutDirection provides if (line.rightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr) {
        val edge = if (!line.important) Modifier else Modifier.drawBehind {
            val step = 4.dp.toPx()
            val x = if (layoutDirection == LayoutDirection.Rtl) size.width + 5.dp.toPx() else -5.dp.toPx()
            drawLine(look.text, Offset(x, 0f), Offset(x, size.height), step)
        }
        Column(modifier = Modifier.fillMaxWidth().then(edge)) {
            val named = speaker != null && line.showsSpeaker
            val unsure = display.markUncertainLines && line.unsure
            val star = remember(line.id) { MutableTransitionState(line.starred) }
            star.targetState = line.starred
            val marks = named || line.important || line.starred || !star.isIdle
            val size = maxOf(15.0, display.fontSize * 0.5)
            val heading: @Composable androidx.compose.foundation.layout.FlowRowScope.() -> Unit = {
                FlowRow(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    if (speaker != null && named) {
                        val ink = if (display.colorEachSpeaker) SpeakerColour.of(line.speakerCluster, speaker, look.isLight, line.speakerSlot) else look.pendingText
                        Box(Modifier.semantics { hideFromAccessibility() }) {
                            Text(speaker, color = ink, fontSize = maxOf(16.0, size).sp, lineHeight = 1.25.em, fontWeight = wordWeight(FontWeight.SemiBold))
                        }
                    }
                    if (line.important) CaptionMark((if (named) "· " else "") + tr("חשוב", "Important"), look.text,
                        tr("מכילה מילה חשובה", "Contains an important word"), Modifier, size, FontWeight.Bold)
                    if (!star.isIdle || line.starred) CaptionStar(star, look.pendingText, size = size)
                }
            }
            val words = @Composable {
                CaptionLineWords(line, display, look, doubtful, spoken, colour, onAskToRepeat, actions, speaker)
            }
            if (marks) {
                FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    heading()
                    if (unsure) DoubtLabel(look.pendingText, onAskToRepeat, size)
                }
                androidx.compose.foundation.layout.Spacer(Modifier.height(1.dp))
                words()
            } else if (unsure) {
                androidx.compose.ui.layout.Layout(content = {
                    words()
                    DoubtLabel(look.pendingText, onAskToRepeat, size)
                }) { children, constraints ->
                    val mark = children[1].measure(constraints.copy(minWidth = 0))
                    val gap = 8.dp.roundToPx()
                    val room = constraints.maxWidth - mark.width - gap
                    val fits = children[0].maxIntrinsicWidth(androidx.compose.ui.unit.Constraints.Infinity) <= room
                    val body = children[0].measure(constraints.copy(minWidth = 0, maxWidth = if (fits) room else constraints.maxWidth))
                    val top = if (fits) 0 else mark.height
                    layout(constraints.maxWidth, maxOf(mark.height, body.height + top)) {
                        body.placeRelative(0, top)
                        mark.placeRelative(if (fits) constraints.maxWidth - mark.width else 0, 0)
                    }
                }
            } else words()
        }
    }
}

@Composable
private fun CaptionLineWords(
    line: CaptionLine,
    display: DisplayPreferences,
    look: CaptionTheme,
    doubtful: List<String>,
    spoken: List<String>,
    colour: Color,
    onAskToRepeat: (() -> Unit)?,
    actions: List<CustomAccessibilityAction>,
    speaker: String?,
) {
    val languageCode = line.languageCode ?: LocalSpokenLanguage.current
    val decimalComma = line.languageCode?.let { usesDecimalComma(it) } ?: LocalDecimalComma.current
    val numberColor = if (line.isSettled) look.text else null
    val openPhone = if (line.phones.isNotEmpty()) rememberOpenExternal() else null
    val text = remember(line.text, display.emphasizeNumbers, numberColor, doubtful, openPhone, decimalComma, languageCode, look.boxesNumbers) {
        captionText(
            line.text,
            display.emphasizeNumbers,
            numberColor = numberColor,
            doubtfulWords = doubtful,
            openPhone = openPhone,
            decimalComma = decimalComma,
            languageCode = languageCode,
            boxNumbers = look.boxesNumbers,
        )
    }
    val boxes = look.boxesNumbers && text.hasStringAnnotations(BOXED_NUMBER, 0, text.length)
    val dots = doubtful.isNotEmpty() && text.hasStringAnnotations(DOUBTFUL_WORD, 0, text.length)
    val layout = if (boxes || dots) remember { mutableStateOf<TextLayoutResult?>(null) } else null
    // A plain line needs no extra drawing pass. Read the layout of a
    // marked line only while drawing, so a word never composes it twice.
    val marks = if (layout == null) Modifier else Modifier.drawBehind {
        layout?.value?.let {
            if (boxes) drawNumberBoxes(it, look.numberText)
            if (dots) drawDoubtDots(it, colour)
        }
    }
    val pending = if (line.isSettled) Modifier else Modifier.drawBehind {
        drawPendingMarker(look.pendingText)
    }
    Row(modifier = Modifier.fillMaxWidth().then(pending)) {
        Text(
            text = text,
            style = LocalTextStyle.current.copy(textDirection = TextDirection.Content),
            color = colour,
            fontSize = display.fontSize.sp,
            lineHeight = (display.fontSize * 1.25).sp,
            fontWeight = if (display.boldText) FontWeight.Bold else FontWeight.Medium,
            onTextLayout = { layout?.value = it },
            modifier = Modifier
                .weight(1f, fill = false)
                .then(marks)
                // One stop for a screen reader, as on the iPhone: the marks
                // beside the words are heard here, not each on its own.
                .semantics {
                    val label = CaptionLineSpeech.label(line.spoken, speaker, line.starred, display.markUncertainLines && line.unsure)
                    CaptionSpeechText.speak(this, label, line.spoken, languageCode, line.text, describe = label != line.text)
                    CaptionLineSpeech.state(line.important, spoken)?.let { stateDescription = it }
                    customActions = actions
                },
        )
    }
}

@Composable
internal fun UnsureMark(fontSize: Double, colour: Color, star: (@Composable (Modifier) -> Unit)? = null) {
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        star?.invoke(Modifier)
        DoubtLabel(colour, null, maxOf(15.0, fontSize * 0.5))
    }
}

@Composable
private fun DoubtLabel(colour: Color, onTap: (() -> Unit)?, size: Double) {
    val text = tr("לא ברור", "Unclear")
    val label = tr("ייתכן שלא נשמעה נכון. ", "May not have been heard correctly. ").trim()
    val shape = MaterialTheme.shapes.medium
    val action = if (onTap == null) Modifier.clearAndSetSemantics {
        contentDescription = label
        hideFromAccessibility()
    } else Modifier.testTag("ask-to-repeat-mark")
        .clip(shape).background(MaterialTheme.colorScheme.surfaceContainer).wordFrame()
        .clickable(role = Role.Button, onClickLabel = tr("לבקש שיחזרו על זה", "Ask them to repeat that"), onClick = onTap)
        .semantics { contentDescription = "$text. $label" }
    Text(text, modifier = action.padding(horizontal = 6.dp), fontSize = size.sp,
        lineHeight = 1.25.em, fontWeight = wordWeight(FontWeight.SemiBold),
        color = if (onTap == null) colour else MaterialTheme.colorScheme.onSurface)
}

@Composable
internal fun CaptionStar(visible: MutableTransitionState<Boolean>, colour: Color, modifier: Modifier = Modifier, size: Double = 15.0) {
    val still = ReducedMotion.isOn()
    AnimatedVisibility(
        visibleState = visible,
        enter = if (still) EnterTransition.None else fadeIn(tween(80)) + scaleIn(
            initialScale = 0.55f,
            animationSpec = keyframes {
                durationMillis = 220
                1.16f at 110
            },
        ),
        exit = if (still) ExitTransition.None else fadeOut(tween(140)) + scaleOut(tween(140), targetScale = 0.5f),
    ) {
        CaptionMark("· " + tr("מסומן", "Starred"), colour, tr("מסומנת כחשובה. ", "Marked as important. ").trim(), modifier, size)
    }
}

@Composable
private fun CaptionMark(word: String, colour: Color, label: String, modifier: Modifier, size: Double, weight: FontWeight = FontWeight.SemiBold) {
    Text(
        word, color = colour, fontWeight = weight, fontSize = size.sp, lineHeight = 1.25.em,
        modifier = modifier.clearAndSetSemantics {
            contentDescription = label
            hideFromAccessibility()
        },
    )
}

/** A row of dots under each doubted word, line by line where a word wraps. */
private fun DrawScope.drawDoubtDots(layout: TextLayoutResult, colour: Color) {
    val text = layout.layoutInput.text
    val radius = 1.5.dp.toPx()
    for (word in text.getStringAnnotations(DOUBTFUL_WORD, 0, text.length)) {
        (word.start until word.end)
            .filterNot { text[it].isWhitespace() }
            .groupBy { layout.getLineForOffset(it) }
            .forEach { (row, offsets) ->
                val boxes = offsets.map { layout.getBoundingBox(it) }
                val left = boxes.minOf { it.left }
                val right = boxes.maxOf { it.right }
                val y = minOf(layout.getLineBaseline(row) + radius * 3, layout.getLineBottom(row) - radius)
                var x = left + radius
                while (x <= right - radius) {
                    drawCircle(colour, radius, Offset(x, y))
                    x += radius * 3.5f
                }
            }
    }
}
