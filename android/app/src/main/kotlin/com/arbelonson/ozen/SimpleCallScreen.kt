package com.arbelonson.ozen

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.rememberScrollableState
import androidx.compose.foundation.gestures.scrollable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Call
import androidx.compose.material.icons.rounded.CallEnd
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.ScrollAxisRange
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.scrollBy
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.semantics.verticalScrollAxisRange
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.CaptionLayout
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.ui.LocalOzenHighContrast
import com.arbelonson.ozen.ui.OzenColors
import com.arbelonson.ozen.ui.OzenSpacing
import java.util.UUID
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.roundToInt
import kotlinx.coroutines.delay

/**
 * A call for a person who should only have to answer and read: who it is,
 * their words as large as the screen allows, and one button. It asks
 * nothing, has nothing to close, and puts itself away when the call ends.
 */
@Composable
internal fun SimpleCallScreen(
    screen: CallScreen,
    lines: List<CaptionLine>,
    /** Words can be heard now; false while the speech model or the connection is still getting ready. */
    captionsRun: Boolean,
    /** The call goes on, but captions can't, and why. */
    failure: PipelineFailure?,
    /** Nothing from the microphone reaches the caller. */
    callerUnheard: Boolean,
    /** The person can't hear that. Said where the next words will appear, and gone with them. */
    nobodySpeaks: Boolean,
    endsSoon: Boolean,
    look: CaptionTheme,
    chosenSize: Double,
    onAnswer: (String) -> Unit,
    onDecline: (String) -> Unit,
    onHangUp: (String) -> Unit,
    onDone: () -> Unit,
    paragraphs: CallParagraphs = remember { CallParagraphs() },
    /** When each line's first and latest words came. */
    times: Map<UUID, Pair<Double, Double>> = emptyMap(),
    alert: @Composable () -> Unit = {},
) {
    val call = when (screen) {
        CallScreen.None -> return
        is CallScreen.Ringing -> screen.call
        is CallScreen.Connecting -> screen.call
        is CallScreen.Talking -> screen.call
        is CallScreen.Over -> screen.call
    }
    if (screen is CallScreen.Over) {
        // Not over the caller's last words, which can come a moment after the end.
        LaunchedEffect(screen, lines.lastOrNull()?.text) {
            delay(((screen.how.seconds(simple = true) ?: 5.0) * 1_000).toLong())
            onDone()
        }
    }
    val window = LocalWindowInfo.current.containerSize
    val density = LocalDensity.current
    // Sized by the screen, two or three words to a line, and not by the
    // phone's text size on top of that, which would leave part of a word.
    val narrow = with(density) { minOf(window.width, window.height).toDp() }
    val size = maxOf(narrow * 0.142f, 50.dp).coerceAtMost(96.dp).let { with(density) { maxOf(it, chosenSize.sp.toDp()).toSp() } }
    val sideways = window.width > window.height && narrow < SIDEWAYS
    val large = with(density) { chosenSize.sp.toDp() }.value > CallWords.LARGE_CAPTIONS
    val words = TextStyle(fontSize = size, lineHeight = 1.25.em, fontWeight = FontWeight.Bold)
    val label = with(density) { TextStyle(fontSize = (narrow * 0.07f).coerceIn(24.dp, 40.dp).toSp(), lineHeight = 1.25.em, fontWeight = FontWeight.SemiBold) }

    val who = @Composable {
        Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) { heading() }, horizontalAlignment = Alignment.CenterHorizontally) {
            if (screen is CallScreen.Ringing) WholeWordsText(CallText.ringing, label.copy(fontWeight = FontWeight.Medium), look.pendingText, textAlign = TextAlign.Center)
            // Before answering it matters that the name is only what somebody typed. After that the quotation marks say it.
            WholeWordsText(if (screen is CallScreen.Ringing) CallTexts.who(call) else CallTexts.title(call), label, look.pendingText, textAlign = TextAlign.Center)
        }
    }
    val over = screen is CallScreen.Over
    val calm = if (over) null else CallTexts.calmLine(callerUnheard, nobodySpeaks, endsSoon)
    val unheard = if (over) null else CallTexts.calmLine(callerUnheard, nobodySpeaks = false, endsSoon)
    val saying = when (screen) {
        is CallScreen.Connecting -> Saying(CallText.connecting, waiting = true)
        is CallScreen.Over -> Saying(CallTexts.over(screen.how), if (screen.how == CallOver.LineLost) CallText.connectionLost else CallTexts.overDetail(screen, clockTime(screen.at)))
        is CallScreen.Talking -> when {
            failure != null -> Saying(CallText.noWords, listOfNotNull(CallTexts.noWords(failure), unheard).joinToString(" "))
            captionsRun -> Saying(CallText.wordsWillAppear, calm, waiting = calm == null)
            else -> Saying(CallText.wordsOnTheirWay, unheard, waiting = true)
        }
        is CallScreen.Ringing, CallScreen.None -> null
    }
    // While captions can't go on, that is what has to be read.
    val showsWords = lines.isNotEmpty() && (over || failure == null)
    val broken = remember(call.id) { BrokenWords() }
    val middle = @Composable { modifier: Modifier ->
        when {
            screen is CallScreen.Ringing -> Box(modifier, contentAlignment = Alignment.Center) { RingingPicture(narrow * 0.42f) }
            showsWords -> CallCaptionLines(lines, paragraphs, times, broken, words, look, sideways, large, modifier)
            saying != null -> Box(modifier.verticalScroll(rememberScrollState()), contentAlignment = Alignment.Center) { SayingView(saying, words, look) }
        }
    }
    val note = @Composable { modifier: Modifier -> Box(modifier) { if (calm != null) FittingSaying(Saying(null, calm), words, look) } }
    val buttons = @Composable {
        val colors = MaterialTheme.colorScheme
        Column(verticalArrangement = Arrangement.spacedBy(OzenSpacing.Page)) {
            when (screen) {
                is CallScreen.Ringing -> {
                    BigButton(CallText.answer, Icons.Rounded.Call, colors.primary, colors.onPrimary, label, Modifier.testTag(ANSWER_CALL)) { onAnswer(call.id) }
                    BigButton(CallText.decline, Icons.Rounded.CallEnd, OzenColors.hangUp(LocalOzenHighContrast.current), OzenColors.onHangUp, label, Modifier.testTag(DECLINE_CALL)) { onDecline(call.id) }
                }
                is CallScreen.Connecting, is CallScreen.Talking, is CallScreen.Over -> HangUp(label, over) { onHangUp(call.id) }
                CallScreen.None -> Unit
            }
        }
    }
    Column(
        Modifier.fillMaxSize().background(look.background).windowInsetsPadding(WindowInsets.safeDrawing).padding(horizontal = OzenSpacing.Page, vertical = 12.dp).testTag(SIMPLE_CALL),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        alert()
        if (sideways) {
            Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Page)) {
                middle(Modifier.weight(0.64f).fillMaxHeight())
                Column(Modifier.weight(0.36f).fillMaxHeight(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    who()
                    if (showsWords && over && saying != null) {
                        FittingSaying(saying, words, look, Modifier.weight(1f))
                    } else {
                        if (showsWords) note(Modifier.weight(1f).fillMaxWidth()) else Spacer(Modifier.weight(1f))
                        buttons()
                    }
                }
            }
        } else {
            who()
            middle(Modifier.weight(1f).fillMaxWidth())
            // The line under the words has its room also while it is empty, and
            // that the call is over stands where the button was: what is being
            // read doesn't move for either.
            Box {
                Column {
                    if (showsWords) note(Modifier.fillMaxWidth().height(with(density) { size.toDp() } * (NOTE_SIZE * 1.25f * 2)).padding(bottom = OzenSpacing.Unit))
                    buttons()
                }
                if (showsWords && over && saying != null) FittingSaying(saying, words, look, Modifier.matchParentSize())
            }
        }
    }
}

/** What Ozen itself says: alone while there are no words, or after the last ones, which stay to be read. */
private data class Saying(val line: String?, val detail: String? = null, val waiting: Boolean = false)

@Composable
private fun SayingView(saying: Saying, style: TextStyle, look: CaptionTheme, modifier: Modifier = Modifier) {
    Column(
        modifier.fillMaxWidth().testTag(SIMPLE_SAYING).semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(OzenSpacing.Page),
    ) {
        if (saying.line != null) WholeWordsText(saying.line, style.copy(fontSize = style.fontSize * LINE_SIZE), look.text, textAlign = TextAlign.Center)
        if (!saying.detail.isNullOrEmpty()) WholeWordsText(saying.detail, style.copy(fontSize = style.fontSize * NOTE_SIZE, fontWeight = FontWeight.Medium), look.pendingText, textAlign = TextAlign.Center)
        if (saying.waiting) WaitingDots(with(LocalDensity.current) { style.fontSize.toDp() } * 0.24f, look.pendingText)
    }
}

/** [SayingView] in a room that it can't make larger: smaller letters then, until all of it is there. */
@Composable
private fun FittingSaying(saying: Saying, style: TextStyle, look: CaptionTheme, modifier: Modifier = Modifier) {
    val measurer = rememberTextMeasurer()
    BoxWithConstraints(modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val between = with(LocalDensity.current) { OzenSpacing.Page.roundToPx() }
        val fitting = remember(saying, style, constraints) {
            fun fits(size: TextUnit): Boolean {
                val laid = listOfNotNull(
                    saying.line?.let { it to style.copy(fontSize = size * LINE_SIZE) },
                    saying.detail?.takeIf(String::isNotEmpty)?.let { it to style.copy(fontSize = size * NOTE_SIZE, fontWeight = FontWeight.Medium) },
                ).map { (text, its) -> measurer.measure(text, its, constraints = Constraints(maxWidth = constraints.maxWidth)) }
                return laid.none { it.breaksAWord() } && laid.sumOf { it.size.height } + between * (laid.size - 1) <= constraints.maxHeight
            }
            generateSequence(style.fontSize) { it * 0.94f }.take(16).run { firstOrNull(::fits) ?: last() }
        }
        SayingView(saying, style.copy(fontSize = fitting), look)
    }
}

/** Something is about to come. Still for a phone that asks for less motion. */
@Composable
private fun WaitingDots(size: Dp, color: Color) {
    val still = ReducedMotion.isOn()
    val breath = if (still) null else rememberInfiniteTransition(label = "waiting").animateFloat(
        initialValue = 0f, targetValue = 1f, animationSpec = infiniteRepeatable(tween(2_200), RepeatMode.Restart), label = "breath",
    )
    Row(horizontalArrangement = Arrangement.spacedBy(size)) {
        repeat(3) { index ->
            Box(
                Modifier.size(size).graphicsLayer {
                    val at = breath?.let { (it.value - index * 0.14f + 1f) % 1f } ?: 0f
                    alpha = 1f - 0.75f * (1f - abs(2f * at - 1f))
                }.background(color, CircleShape),
            )
        }
    }
}

/**
 * Only what the caller said in this call, flowing like captions on television
 * (see [CallWords]): in one size and one colour, the newest at the bottom, and
 * each new line moves the ones before it up by one. Nothing else moves: words
 * that change do it in their place.
 *
 * A finger pulls earlier words back, line by line. A few seconds after it lets
 * go the newest are there again, so a stray touch can't leave the person on old
 * words.
 */
@Composable
private fun CallCaptionLines(
    lines: List<CaptionLine>, paragraphs: CallParagraphs, times: Map<UUID, Pair<Double, Double>>, broken: BrokenWords,
    style: TextStyle, look: CaptionTheme, sideways: Boolean, large: Boolean, modifier: Modifier,
) {
    val density = LocalDensity.current
    BoxWithConstraints(modifier.padding(bottom = OzenSpacing.Unit)) {
        // An alarm over the words takes some of the room and must not change
        // their size, so the most there ever was counts.
        val most = remember(constraints.maxWidth, density, style.fontSize) { floatArrayOf(0f) }
        most[0] = maxOf(most[0], maxHeight.value)
        val size = with(density) { CallWords.size(style.fontSize.toDp().value.toDouble(), most[0].toDouble(), sideways, large) { it * style.lineHeight.value }.dp.toSp() }
        val said = paragraphs.join(
            lines.map { line ->
                val (first, last) = times[line.id] ?: (0.0 to 0.0)
                CallParagraphs.Row(line.id, line.spoken, first, last, line.rightToLeft)
            },
        )
        val language = lines.last().let { it.languageCode ?: if (it.rightToLeft) "he" else "en" }
        FlowingWords(said, language, broken, style.copy(fontSize = size), look.text, Modifier.fillMaxSize())
    }
}

/**
 * The lines of a call's words, which stay as they are while the words come in
 * (see [CallLines]). Not observed: they follow from the words, the size and
 * the width.
 */
private class BrokenWords {
    private var brokenFor: Any? = null
    private var newest: UUID? = null
    private val lines = HashMap<UUID, CallLines>()
    private val fitting = HashMap<String, Boolean>()

    /** The lowest place that any words had, in pixels from the first ones. */
    var lowest = 0f

    fun of(paragraphs: List<CallParagraphs.Paragraph>, language: String, room: Any, fits: (String) -> Boolean): List<List<String>> {
        if (room != brokenFor) {
            brokenFor = room
            lines.clear()
            fitting.clear()
            lowest = 0f
        }
        val last = paragraphs.lastOrNull()?.id
        if (newest != last) newest?.let { lines[it]?.finish() }
        newest = last
        if (fitting.size > MEASURED) fitting.clear()
        return paragraphs.map { paragraph ->
            // Without the breaks that a long caption gets elsewhere after a sentence.
            lines.getOrPut(paragraph.id, ::CallLines).apply { update(CaptionLayout.flowingText(paragraph.text, language)) { fitting.getOrPut(it) { fits(it) } } }.lines
        }
    }

    companion object {
        const val MEASURED = 5_000
    }
}

/** One whole line: its place among the words of the call, in pixels from their beginning. */
private class WordsRow(val paragraph: CallParagraphs.Paragraph, val text: String, val top: Float, val bottom: Float)

private fun TextStyle.reading(rightToLeft: Boolean) =
    copy(textDirection = if (rightToLeft) TextDirection.Rtl else TextDirection.Ltr, textAlign = if (rightToLeft) TextAlign.Right else TextAlign.Left)

@Composable
private fun FlowingWords(paragraphs: List<CallParagraphs.Paragraph>, language: String, broken: BrokenWords, style: TextStyle, color: Color, modifier: Modifier) {
    val measurer = rememberTextMeasurer(cacheSize = 32)
    BoxWithConstraints(modifier.testTag(SIMPLE_CAPTIONS)) {
        if (paragraphs.isEmpty()) return@BoxWithConstraints
        val width = constraints.maxWidth
        val room = constraints.maxHeight.toFloat()
        val lines = broken.of(paragraphs, language, Triple(width, style, LocalDensity.current)) { measurer.measure(it, style, softWrap = false, skipCache = true).size.width <= width }
        // Every line is as high as the next, whatever its letters: a Hebrew one
        // comes from another font, and Android makes room for that font's height.
        // In whole pixels, or the last line would lose one.
        val step = floor(with(LocalDensity.current) { style.fontSize.toPx() } * style.lineHeight.value)
        val rows = buildList {
            var top = 0f
            paragraphs.forEachIndexed { at, paragraph ->
                if (at > 0) top += floor(step * CallWords.PARAGRAPH_GAP.toFloat())
                for (line in lines[at]) {
                    add(WordsRow(paragraph, line, top, top + step))
                    top += step
                }
            }
        }

        // Lines only move up. Words that are taken back leave their place empty for the next ones.
        broken.lowest = maxOf(broken.lowest, rows.last().bottom)
        val empty = broken.lowest - rows.last().bottom
        val newest = (rows.size - CallWords.linesShown((room - empty).toDouble(), step.toDouble(), lines.map { it.size })).coerceIn(0, rows.lastIndex)

        // The row at the top while a finger holds earlier words; null at the newest.
        var pulled by remember(width, style, broken) { mutableStateOf<Int?>(null) }
        val newestNow by rememberUpdatedState(newest)
        val pull = remember(width, style, broken) {
            var way = 0f
            { delta: Float ->
                way += delta
                val by = (way / step).toInt()
                way -= by * step
                if (by != 0) pulled = ((pulled ?: newestNow) - by).coerceIn(0, newestNow)
                delta
            }
        }
        var held by remember { mutableStateOf(false) }
        LaunchedEffect(held, pulled) {
            // What comes while a finger is on the words must not push them away under it.
            if (held && pulled == null) pulled = newestNow
            if (held || pulled == null) return@LaunchedEffect
            if (pulled == newestNow) {
                pulled = null
                return@LaunchedEffect
            }
            delay((CallWords.RETURNS_AFTER_SECONDS * 1_000).toLong())
            pulled = null
        }

        // Where in the words the room begins, on its way to where it should.
        val back = pulled?.takeIf { it < newest }
        val target = if (back != null) rows[back].top else broken.lowest - room
        // An alarm at the top takes the room of the oldest lines, and the others stay where they are.
        val at = remember(width, style, room, broken) { Animatable(target) }
        val still = ReducedMotion.isOn()
        LaunchedEffect(target, still, back != null) {
            if (still || back != null || abs(target - at.value) > room) at.snapTo(target) else at.animateTo(target, tween(MOVE_MILLIS))
        }
        // At rest only whole lines stand. On the way the ones that leave are still
        // seen, and a new one appears in its place once the others have made room.
        val moves = abs(at.value - target) > 0.5f
        val shown = when {
            moves -> rows.filter { it.bottom > at.value && it.bottom <= at.value + room + 0.5f }
            back != null -> rows.drop(back).takeWhile { it.bottom - target <= room + 0.5f }
            else -> rows.drop(newest)
        }
        Box(
            Modifier.fillMaxSize().clipToBounds()
                .pointerInput(Unit) { awaitPointerEventScope { while (true) held = awaitPointerEvent(PointerEventPass.Initial).changes.any { it.pressed } } }
                .scrollable(rememberScrollableState(pull), Orientation.Vertical)
                .semantics {
                    verticalScrollAxisRange = ScrollAxisRange({ (back ?: newest).toFloat() }, { newest.toFloat() })
                    scrollBy { _, y -> pull(-y); true }
                },
        ) {
            for (part in shown.groupBy { it.paragraph.id }.values) {
                val paragraph = part.first().paragraph
                val words = part.joinToString(" ") { it.text }.trim()
                Box(
                    Modifier.offset { IntOffset(0, (part.first().top - at.value).roundToInt()) }
                        .fillMaxWidth().height(with(LocalDensity.current) { (step * part.size).toDp() })
                        .drawBehind {
                            part.forEachIndexed { at, row ->
                                val laid = measurer.measure(row.text, style.reading(paragraph.rightToLeft), softWrap = false, constraints = Constraints(minWidth = width, maxWidth = width))
                                clipRect(top = step * at, bottom = step * (at + 1)) { drawText(laid, color, Offset(0f, step * (at + BASELINE) - laid.firstBaseline)) }
                            }
                        }
                        .semantics {
                            text = AnnotatedString(words)
                            contentDescription = paragraph.text
                        },
                )
            }
        }
    }
}

/**
 * One tap, like any telephone. It stands clear of the edges, where the hand
 * that holds the phone rests, and doesn't hear a tap in its first moments:
 * it appears where Answer just was, and a second tap there would end the
 * call that the first one took. Its room stays once the call is over, so
 * the words don't jump.
 */
@Composable
private fun HangUp(style: TextStyle, gone: Boolean, onHangUp: () -> Unit) {
    val start = remember { FirstTouches() }
    val shown = Modifier.layout { button, room ->
        val measured = button.measure(room)
        layout(measured.width, measured.height) { if (!gone) measured.place(0, 0) }
    }
    Box(shown.fillMaxWidth().padding(horizontal = 32.dp).padding(bottom = 32.dp), contentAlignment = Alignment.Center) {
        BigButton(
            CallText.hangUp, Icons.Rounded.CallEnd, OzenColors.hangUp(LocalOzenHighContrast.current), OzenColors.onHangUp, style,
            Modifier.widthIn(max = 420.dp).heightIn(min = 104.dp).testTag(HANG_UP),
        ) { if (!gone && start.counts()) onHangUp() }
    }
}

@Composable
private fun BigButton(text: String, icon: ImageVector, container: Color, content: Color, style: TextStyle, modifier: Modifier, onClick: () -> Unit) {
    Button(
        onClick,
        modifier.fillMaxWidth().heightIn(min = 80.dp),
        shape = MaterialTheme.shapes.extraLarge,
        colors = ButtonDefaults.buttonColors(containerColor = container, contentColor = content),
        contentPadding = PaddingValues(OzenSpacing.Page),
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(36.dp))
        Spacer(Modifier.width(OzenSpacing.Page))
        WholeWordsText(text, style, content, textAlign = TextAlign.Center)
    }
}

/** The lines after [before], the newest line from before the call. */
internal fun callLines(lines: List<CaptionLine>, before: UUID?): List<CaptionLine> =
    if (before == null) lines else lines.drop(lines.indexOfFirst { it.id == before } + 1)

/**
 * This call's own words: none before it connects, and once captions hear
 * the room again, the ones [kept] from its end. A call that never
 * connected ([talkedIn] is the last that did) has none.
 */
internal fun wordsOf(screen: CallScreen, lines: List<CaptionLine>, before: UUID?, kept: List<CaptionLine>?, talkedIn: String?): List<CaptionLine> = when (screen) {
    is CallScreen.Talking -> callLines(lines, before)
    is CallScreen.Over -> if (screen.call.id == talkedIn) kept ?: callLines(lines, before) else emptyList()
    CallScreen.None, is CallScreen.Ringing, is CallScreen.Connecting -> emptyList()
}

internal const val SIMPLE_CALL = "simpleCall"
internal const val SIMPLE_CAPTIONS = "simpleCaptions"
internal const val SIMPLE_SAYING = "simpleSaying"
/** Where the letters stand in the height of their line. */
private const val BASELINE = 0.775f

/** What Ozen says and the calm line below it, against the words of the call. */
private const val LINE_SIZE = 0.72f
private const val NOTE_SIZE = 0.5f
private const val MOVE_MILLIS = 300
private val SIDEWAYS = 500.dp
