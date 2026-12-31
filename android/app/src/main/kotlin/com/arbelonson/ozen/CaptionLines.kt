package com.arbelonson.ozen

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
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ArrowDownward
import androidx.compose.material.icons.rounded.ArrowUpward
import androidx.compose.material.icons.rounded.ChatBubble
import androidx.compose.material.icons.rounded.HelpOutline
import androidx.compose.material.icons.rounded.Notifications
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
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
import androidx.compose.ui.graphics.vector.ImageVector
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
    LaunchedEffect(lines.size, lines.lastOrNull(), following, display, trailing != null, leading != null) {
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
    val room = with(LocalDensity.current) { DisplayPreferences.captionLineSpacing(display.fontSize).sp.toDp() }
    LazyColumn(state = list, modifier = modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(room, Alignment.Bottom)) {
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
internal fun JumpToLatest(title: String, look: CaptionTheme, modifier: Modifier, onTap: () -> Unit) {
    CaptionJump(
        title, Icons.Rounded.ArrowDownward, look, modifier.padding(bottom = 8.dp),
        onClickLabel = tr("מעבר לשורה האחרונה", "Jump to the last line"), onTap = onTap,
    )
}

@Composable
private fun CaptionJump(title: String, icon: ImageVector, look: CaptionTheme, modifier: Modifier, onClickLabel: String? = null, onTap: () -> Unit) {
    val shape = RoundedCornerShape(24.dp)
    Row(
        modifier = modifier
            .heightIn(min = 48.dp)
            .clip(shape)
            .background(look.background)
            .border(width = 1.dp, color = look.chrome.copy(alpha = 0.5f), shape = shape)
            .clickable(onClickLabel = onClickLabel, role = Role.Button, onClick = onTap)
            .padding(horizontal = 18.dp, vertical = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(22.dp), tint = look.chrome)
        Text(text = title, color = look.chrome, fontSize = 18.sp, lineHeight = 1.35.em, fontWeight = FontWeight.SemiBold)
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
        modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).clickable(role = Role.Button) { onOpen(saved) },
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(Icons.Rounded.ChatBubble, contentDescription = null, modifier = Modifier.size(22.dp), tint = look.chrome)
        Text(tr("שורות מוקדמות יותר נשמרו. הקישו כדי לקרוא אותן", "Earlier lines were saved. Tap to read them"), color = look.chrome, fontSize = size, lineHeight = 1.35.em, fontWeight = FontWeight.SemiBold)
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
        Icons.Rounded.ArrowUpward, look, Modifier, onTap = onTap,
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
        val edge = look.keyword?.edge?.colour() ?: starColour(look.isLight)
        val mark = if (line.important) Modifier.drawBehind { drawImportantBar(edge) } else Modifier
        Column(modifier = Modifier.fillMaxWidth().then(mark), verticalArrangement = Arrangement.spacedBy(5.dp)) {
            if (speaker != null && line.showsSpeaker) SpeakerLabel(speaker, line, display, look, onAskToRepeat)
            CaptionLineWords(line, display, look, doubtful, spoken, colour, onAskToRepeat, actions, speaker)
        }
    }
}

/**
 * Like a chat, as on the iPhone: the name heads a run of lines by one
 * person, in their colour. A screen reader hears the name on
 * every line instead, so the label itself is skipped.
 */
@Composable
private fun SpeakerLabel(name: String, line: CaptionLine, display: DisplayPreferences, look: CaptionTheme, onAskToRepeat: (() -> Unit)?) {
    val colour = SpeakerColour.of(line.speakerCluster, name, look.isLight, line.speakerSlot)
    val labelSize = maxOf(16.0, display.fontSize * 0.5).sp
    Row(
        modifier = Modifier.fillMaxWidth()
            .semantics { hideFromAccessibility() },
    ) {
        Box(Modifier.weight(1f, fill = false)) {
            Text(
                name,
                color = colour,
                fontSize = labelSize,
                lineHeight = 1.35.em,
                textAlign = if (LocalLayoutDirection.current == LayoutDirection.Rtl) TextAlign.Right else TextAlign.Left,
                fontWeight = FontWeight.SemiBold,
            )
        }
        LineMarks(line, display, look, onAskToRepeat, inHeading = true)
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
    val numberColor = if (line.isFinal) look.numberText else null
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
    val arriving = !line.isSettled && !ReducedMotion.isOn()
    val fadeLayout = if (arriving) remember { mutableStateOf<TextLayoutResult?>(null) } else null
    val fade = if (arriving) incomingWords(text.text, look.background) { fadeLayout?.value } else Modifier
    val layout = if (boxes || dots) remember { mutableStateOf<TextLayoutResult?>(null) } else null
    // A plain line needs no extra drawing pass. Read the layout of a
    // marked line only while drawing, so a word never composes it twice.
    val marks = if (layout == null) Modifier else Modifier.drawBehind {
        layout?.value?.let {
            if (boxes) drawNumberBoxes(it, look.numberText)
            if (dots) drawDoubtDots(it, colour)
        }
    }
    Row(modifier = Modifier.fillMaxWidth()) {
        if (speaker == null || !line.showsSpeaker) LineMarks(line, display, look, onAskToRepeat, inHeading = false)
        Text(
            text = text,
            style = LocalTextStyle.current.copy(textDirection = TextDirection.Content),
            color = colour,
            fontSize = display.fontSize.sp,
            lineHeight = (display.fontSize * 1.25).sp,
            fontWeight = if (display.boldText) FontWeight.Bold else FontWeight.Medium,
            onTextLayout = {
                layout?.value = it
                fadeLayout?.value = it
            },
            modifier = Modifier
                .weight(1f, fill = false)
                .then(marks).then(fade)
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
private fun LineMarks(line: CaptionLine, display: DisplayPreferences, look: CaptionTheme, onAskToRepeat: (() -> Unit)?, inHeading: Boolean) {
    val visible = remember(line.id) { MutableTransitionState(line.starred) }
    visible.targetState = line.starred
    val star: (@Composable (Modifier) -> Unit)? = if (visible.isIdle && !line.starred) null else {
        { modifier -> CaptionStar(visible, starColour(look.isLight), modifier) }
    }
    CaptionMarks(
        display.fontSize,
        star = star,
        bell = if (line.important) look.keyword?.edge?.colour() ?: starColour(look.isLight) else null,
        unsure = if (display.markUncertainLines && line.unsure) look.pendingText else null,
        onUnsureTap = onAskToRepeat,
        inHeading = inHeading,
    )
}

@Composable
internal fun UnsureMark(fontSize: Double, colour: Color, star: (@Composable (Modifier) -> Unit)? = null) {
    CaptionMarks(fontSize, star = star, unsure = colour)
}

@Composable
private fun CaptionMarks(
    fontSize: Double,
    star: (@Composable (Modifier) -> Unit)? = null,
    bell: Color? = null,
    unsure: Color? = null,
    onUnsureTap: (() -> Unit)? = null,
    inHeading: Boolean = false,
) {
    if (star == null && bell == null && unsure == null) return
    // A speaker heading already has room beside the name. Keep the
    // words below at full width even as a star or an alert arrives.
    if (inHeading) {
        val label = with(LocalDensity.current) { maxOf(16.0, fontSize * 0.5).sp.toDp() }
        val side = label.coerceIn(16.dp, 22.dp)
        val top = maxOf(0.dp, (label * 1.35f - side) / 2)
        Row(Modifier.padding(start = 8.dp, top = top), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            CaptionMarkIcons(star, bell, unsure, onUnsureTap, Modifier.size(side))
        }
        return
    }
    // Adding a star to a marked line should not rewrap the words.
    val count = (if (star != null) 1 else 0) + listOfNotNull(bell, unsure).size
    val width = with(LocalDensity.current) { maxOf(14.0, fontSize * 0.6).sp.toDp() }
    val size = if (count == 1) width else with(LocalDensity.current) { maxOf(14.0, fontSize * 0.5).sp.toDp() }
    val lineHeight = with(LocalDensity.current) { (fontSize * 1.25).sp.toDp() }
    val gap = 2.dp
    val inset = maxOf(0.dp, (lineHeight - size * count - gap * (count - 1)) / 2)
    Column(
        modifier = Modifier.padding(top = inset, end = 8.dp).width(width),
        verticalArrangement = Arrangement.spacedBy(gap),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        CaptionMarkIcons(star, bell, unsure, onUnsureTap, Modifier.size(size))
    }
}

@Composable
private fun CaptionMarkIcons(star: (@Composable (Modifier) -> Unit)?, bell: Color?, unsure: Color?, onUnsureTap: (() -> Unit)?, modifier: Modifier) {
    star?.invoke(modifier)
    if (bell != null) CaptionMark(Icons.Rounded.Notifications, bell, tr("מכילה מילה חשובה", "Contains an important word"), modifier)
    if (unsure == null) return
    // One tap where the doubt is: the hold menu has the same request, but a
    // shaky hand misses it and nothing on screen tells of it. Compose gives
    // a mark this small a finger's room of 48 dp by itself.
    val tap = if (onUnsureTap == null) Modifier else {
        Modifier.testTag("ask-to-repeat-mark").clickable(interactionSource = null, indication = ripple(bounded = false), onClick = onUnsureTap)
    }
    CaptionMark(Icons.Rounded.HelpOutline, unsure, tr("ייתכן שלא נשמעה נכון. ", "May not have been heard correctly. ").trim(), modifier.then(tap))
}

// Start in the line's saved state. Only a change while the row is on
// screen animates, and scaling the icon keeps the word positions steady.
@Composable
internal fun CaptionStar(visible: MutableTransitionState<Boolean>, colour: Color, modifier: Modifier = Modifier) {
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
        CaptionMark(Icons.Rounded.Star, colour, tr("מסומנת כחשובה. ", "Marked as important. ").trim(), modifier)
    }
}

@Composable
private fun CaptionMark(icon: ImageVector, colour: Color, label: String, modifier: Modifier) {
    Icon(
        icon, contentDescription = null, tint = colour,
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
