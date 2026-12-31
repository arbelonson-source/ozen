package com.arbelonson.ozen

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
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
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Call
import androidx.compose.material.icons.rounded.CallEnd
import androidx.compose.material.icons.rounded.Check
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.ScrollAxisRange
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.scrollBy
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.semantics.verticalScrollAxisRange
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.Hyphens
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.SpeakingRoute
import com.arbelonson.ozen.ui.OzenSpacing
import java.util.UUID
import kotlin.math.abs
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
    /** Whether the caller's voice is on the loudspeaker; null where there is no such choice. */
    aloud: Boolean? = null,
    onAloud: (Boolean) -> Unit = {},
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
    val words = TextStyle(fontSize = size, lineHeight = 1.25.em, fontWeight = FontWeight.Bold)
    val label = with(density) { TextStyle(fontSize = (narrow * 0.07f).coerceIn(24.dp, 40.dp).toSp(), lineHeight = 1.25.em, fontWeight = FontWeight.SemiBold) }

    val who = @Composable {
        Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) { heading() }, horizontalAlignment = Alignment.CenterHorizontally) {
            if (screen is CallScreen.Ringing) WholeWordsText(CallText.ringing, label.copy(fontWeight = FontWeight.Medium), look.pendingText, textAlign = TextAlign.Center)
            WholeWordsText(CallTexts.who(call), label, look.pendingText, textAlign = TextAlign.Center)
        }
    }
    val calm = CallTexts.calmLine(callerUnheard, nobodySpeaks, endsSoon)
    val unheard = CallTexts.calmLine(callerUnheard, nobodySpeaks = false, endsSoon)
    val saying = when (screen) {
        is CallScreen.Connecting -> Saying(CallText.connecting, waiting = true)
        is CallScreen.Over -> Saying(CallTexts.over(screen.how), if (screen.how == CallOver.LineLost) CallText.connectionLost else CallTexts.overDetail(screen, clockTime(screen.at)))
        is CallScreen.Talking -> when {
            failure != null -> Saying(CallText.noWords, listOfNotNull(CallTexts.noWords(failure), unheard).joinToString(" "))
            lines.isNotEmpty() -> calm?.let { Saying(null, it) }
            captionsRun -> Saying(CallText.wordsWillAppear, calm, waiting = calm == null)
            else -> Saying(CallText.wordsOnTheirWay, unheard, waiting = true)
        }
        is CallScreen.Ringing, CallScreen.None -> null
    }
    val middle = @Composable { modifier: Modifier ->
        when {
            screen is CallScreen.Ringing -> Box(modifier, contentAlignment = Alignment.Center) { RingingPicture(narrow * 0.42f) }
            lines.isNotEmpty() -> CallCaptionLines(lines, paragraphs, times, saying, words, look, sideways, modifier)
            saying != null -> Box(modifier.verticalScroll(rememberScrollState()), contentAlignment = Alignment.Center) { SayingView(saying, words, look) }
        }
    }
    val buttons = @Composable {
        val colors = MaterialTheme.colorScheme
        Column(verticalArrangement = Arrangement.spacedBy(OzenSpacing.Page)) {
            when (screen) {
                is CallScreen.Ringing -> {
                    BigButton(CallText.answer, Icons.Rounded.Call, colors.primary, colors.onPrimary, label, Modifier.testTag(ANSWER_CALL)) { onAnswer(call.id) }
                    BigButton(CallText.decline, Icons.Rounded.CallEnd, colors.error, colors.onError, label, Modifier.testTag(DECLINE_CALL)) { onDecline(call.id) }
                }
                is CallScreen.Connecting, is CallScreen.Talking, is CallScreen.Over -> {
                    val gone = screen is CallScreen.Over
                    if (aloud != null && screen !is CallScreen.Connecting) AloudButton(aloud, label, look, gone, onAloud)
                    HangUp(label, gone) { onHangUp(call.id) }
                }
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
                Column(Modifier.weight(0.36f).fillMaxHeight(), verticalArrangement = Arrangement.SpaceBetween) {
                    who()
                    buttons()
                }
            }
        } else {
            who()
            middle(Modifier.weight(1f).fillMaxWidth())
            buttons()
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
        if (saying.line != null) WholeWordsText(saying.line, style.copy(fontSize = style.fontSize * 0.72f), look.text, textAlign = TextAlign.Center)
        if (!saying.detail.isNullOrEmpty()) WholeWordsText(saying.detail, style.copy(fontSize = style.fontSize * 0.55f, fontWeight = FontWeight.Medium), look.pendingText, textAlign = TextAlign.Center)
        if (saying.waiting) WaitingDots(with(LocalDensity.current) { style.fontSize.toDp() } * 0.24f, look.pendingText)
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
 * once the room is full all of it moves up by whole lines.
 *
 * A finger pulls earlier words back, line by line. A few seconds after it lets
 * go the newest are there again, so a stray touch can't leave the person on old
 * words.
 */
@Composable
private fun CallCaptionLines(lines: List<CaptionLine>, paragraphs: CallParagraphs, times: Map<UUID, Pair<Double, Double>>, saying: Saying?, style: TextStyle, look: CaptionTheme, sideways: Boolean, modifier: Modifier) {
    val density = LocalDensity.current
    BoxWithConstraints(modifier.padding(bottom = OzenSpacing.Unit)) {
        // An alarm over the words takes some of the room and must not change
        // their size, so the most there ever was counts.
        val most = remember(constraints.maxWidth, density, style.fontSize) { floatArrayOf(0f) }
        most[0] = maxOf(most[0], maxHeight.value)
        val size = with(density) { CallWords.size(style.fontSize.toDp().value.toDouble(), most[0].toDouble(), sideways) { it * style.lineHeight.value }.dp.toSp() }
        val said = paragraphs.join(
            lines.map { line ->
                val (first, last) = times[line.id] ?: (0.0 to 0.0)
                CallParagraphs.Row(line.id, line.text, first, last, line.spoken, line.rightToLeft)
            },
        )
        Column(Modifier.fillMaxSize()) {
            FlowingWords(said, style.copy(fontSize = size), look.text, Modifier.weight(1f).fillMaxWidth())
            if (saying != null) SayingView(
                saying, style, look,
                Modifier.heightIn(max = this@BoxWithConstraints.maxHeight * 0.6f).verticalScroll(rememberScrollState()).padding(vertical = OzenSpacing.Page),
            )
        }
    }
}

/** One whole line: its place among the words of the call, in pixels from their beginning. */
private class WordsRow(val paragraph: Int, val line: Int, val top: Float, val bottom: Float)

@Composable
private fun FlowingWords(paragraphs: List<CallParagraphs.Paragraph>, style: TextStyle, color: Color, modifier: Modifier) {
    val measurer = rememberTextMeasurer(cacheSize = 0)
    BoxWithConstraints(modifier.testTag(SIMPLE_CAPTIONS)) {
        if (paragraphs.isEmpty()) return@BoxWithConstraints
        val width = constraints.maxWidth
        val room = constraints.maxHeight.toFloat()
        // Only a paragraph that changed is laid out again.
        val known = remember(width, style) { HashMap<UUID, Pair<String, TextLayoutResult>>() }
        val laid = paragraphs.map { paragraph ->
            known[paragraph.id]?.takeIf { it.first == paragraph.text }?.second ?: measurer.measure(
                paragraph.text,
                style.copy(
                    textDirection = if (paragraph.rightToLeft) TextDirection.Rtl else TextDirection.Ltr,
                    textAlign = if (paragraph.rightToLeft) TextAlign.Right else TextAlign.Left,
                    hyphens = Hyphens.Auto,
                ),
                constraints = Constraints(minWidth = width, maxWidth = width),
            ).also { known[paragraph.id] = paragraph.text to it }
        }
        // Every line is as high as the next, whatever its letters: a Hebrew one
        // comes from another font, and Android makes room for that font's height.
        val step = with(LocalDensity.current) { style.fontSize.toPx() } * style.lineHeight.value
        val rows = buildList {
            var top = 0f
            laid.forEachIndexed { paragraph, layout ->
                if (paragraph > 0) top += step * CallWords.PARAGRAPH_GAP.toFloat()
                for (line in 0 until layout.lineCount) {
                    add(WordsRow(paragraph, line, top, top + step))
                    top += step
                }
            }
        }

        val height = rows.last().bottom
        val tallest = remember(width, style) { floatArrayOf(0f) }
        val empty = CallWords.emptyBelow(height, tallest[0], step)
        tallest[0] = height + empty
        val newest = (rows.size - CallWords.linesShown((room - empty).toDouble(), step.toDouble(), laid.map { it.lineCount })).coerceIn(0, rows.lastIndex)

        // The row at the top while a finger holds earlier words; null at the newest.
        var pulled by remember(width, style) { mutableStateOf<Int?>(null) }
        val newestNow by rememberUpdatedState(newest)
        val pull = remember(width, style) {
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
        val target = if (back != null) rows[back].top else height + empty - room
        val at = remember(width, style) { Animatable(target) }
        val still = ReducedMotion.isOn()
        LaunchedEffect(target, still, back != null) {
            if (still || back != null || abs(target - at.value) > room) at.snapTo(target) else at.animateTo(target, tween(MOVE_MILLIS))
        }
        // At rest only whole lines stand; on the way the ones that leave are still seen.
        val moves = abs(at.value - target) > 0.5f
        val shown = when {
            moves -> rows.filter { it.bottom > at.value && it.top < at.value + room }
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
            for ((paragraph, part) in shown.groupBy { it.paragraph }) {
                val layout = laid[paragraph]
                val words = layout.layoutInput.text.text.substring(layout.getLineStart(part.first().line), layout.getLineEnd(part.last().line, visibleEnd = true))
                Box(
                    Modifier.offset { IntOffset(0, (part.first().top - at.value).roundToInt()) }
                        .fillMaxWidth().height(with(LocalDensity.current) { (step * part.size).toDp() })
                        .drawBehind {
                            part.forEachIndexed { at, row ->
                                clipRect(top = step * at, bottom = step * (at + 1)) { drawText(layout, color, Offset(0f, step * (at + BASELINE) - layout.getLineBaseline(row.line))) }
                            }
                        }
                        .semantics {
                            text = AnnotatedString(words)
                            contentDescription = paragraphs[paragraph].spoken
                        },
                )
            }
        }
    }
}

/** In words, quiet in colour and well apart from the red one. Its room stays once the call is over. */
@Composable
private fun AloudButton(on: Boolean, style: TextStyle, look: CaptionTheme, gone: Boolean, onChange: (Boolean) -> Unit) {
    val shape = RoundedCornerShape(24.dp)
    val shown = if (gone) Modifier.alpha(0f).clearAndSetSemantics {} else Modifier
    Box(shown.fillMaxWidth().padding(horizontal = 32.dp), contentAlignment = Alignment.Center) {
        Row(
            Modifier.widthIn(max = 420.dp).fillMaxWidth().heightIn(min = 64.dp).clip(shape)
                .background(if (on) look.chrome else look.chrome.copy(alpha = 0.12f)).border(1.dp, look.chrome.copy(alpha = 0.6f), shape)
                .toggleable(on, enabled = !gone, role = Role.Switch, onValueChange = onChange)
                .padding(horizontal = OzenSpacing.Page, vertical = OzenSpacing.Unit).testTag(CALL_ALOUD),
            Arrangement.spacedBy(12.dp, Alignment.CenterHorizontally), Alignment.CenterVertically,
        ) {
            val color = if (on) look.background else look.chrome
            Icon(if (on) Icons.Rounded.Check else Icons.AutoMirrored.Rounded.VolumeUp, contentDescription = null, tint = color, modifier = Modifier.size(28.dp))
            WholeWordsText(SpeakingRoute.speakerButton(), style.copy(fontSize = style.fontSize * 0.75f), color, textAlign = TextAlign.Center)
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
    val colors = MaterialTheme.colorScheme
    val shown = if (gone) Modifier.alpha(0f).clearAndSetSemantics {} else Modifier
    Box(shown.fillMaxWidth().padding(horizontal = 32.dp).padding(bottom = 32.dp), contentAlignment = Alignment.Center) {
        BigButton(
            CallText.hangUp, Icons.Rounded.CallEnd, colors.error, colors.onError, style,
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
private const val MOVE_MILLIS = 300
private val SIDEWAYS = 500.dp
