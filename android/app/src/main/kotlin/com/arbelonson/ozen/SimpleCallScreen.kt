package com.arbelonson.ozen

import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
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
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.ui.OzenSpacing
import java.util.UUID
import kotlin.math.abs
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
    /** An alarm in the room would go unnoticed now, though the caller's words still come. */
    roomIsSilent: Boolean,
    /** The person can't hear that. Said where the next words will appear, and gone with them. */
    nobodySpeaks: Boolean,
    look: CaptionTheme,
    chosenSize: Double,
    onAnswer: (String) -> Unit,
    onDecline: (String) -> Unit,
    onHangUp: (String) -> Unit,
    onDone: () -> Unit,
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
        LaunchedEffect(screen) {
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
    val words = TextStyle(fontSize = size, lineHeight = 1.25.em, fontWeight = FontWeight.Bold)
    val label = with(density) { TextStyle(fontSize = (narrow * 0.07f).coerceIn(24.dp, 40.dp).toSp(), lineHeight = 1.25.em, fontWeight = FontWeight.SemiBold) }

    val who = @Composable {
        Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) { heading() }, horizontalAlignment = Alignment.CenterHorizontally) {
            if (screen is CallScreen.Ringing) WholeWordsText(CallText.ringing, label.copy(fontWeight = FontWeight.Medium), look.pendingText, textAlign = TextAlign.Center)
            WholeWordsText(CallTexts.who(call), label, look.pendingText, textAlign = TextAlign.Center)
        }
    }
    val calm = CallTexts.calmLine(roomIsSilent, nobodySpeaks)
    val room = CallText.roomUnheard.takeIf { roomIsSilent }
    val saying = when (screen) {
        is CallScreen.Connecting -> Saying(CallText.connecting, waiting = true)
        is CallScreen.Over -> Saying(CallTexts.over(screen.how), if (screen.how == CallOver.LineLost) CallText.connectionLost else CallTexts.overDetail(screen, clockTime(screen.at)))
        is CallScreen.Talking -> when {
            failure != null -> Saying(CallText.noWords, listOfNotNull(CallTexts.noWords(failure), room).joinToString(" "))
            lines.isNotEmpty() -> calm?.let { Saying(null, it) }
            captionsRun -> Saying(CallText.wordsWillAppear, calm, waiting = calm == null)
            else -> Saying(CallText.wordsOnTheirWay, room, waiting = true)
        }
        is CallScreen.Ringing, CallScreen.None -> null
    }
    val middle = @Composable { modifier: Modifier ->
        when {
            screen is CallScreen.Ringing -> Box(modifier, contentAlignment = Alignment.Center) { RingingPicture(narrow * 0.42f) }
            lines.isNotEmpty() -> CallCaptionLines(lines, saying, screen is CallScreen.Over, words, look, modifier)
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
                is CallScreen.Connecting, is CallScreen.Talking, is CallScreen.Over -> HangUp(label, gone = screen is CallScreen.Over) { onHangUp(call.id) }
                CallScreen.None -> Unit
            }
        }
    }
    Column(
        Modifier.fillMaxSize().background(look.background).windowInsetsPadding(WindowInsets.safeDrawing).padding(horizontal = OzenSpacing.Page, vertical = 12.dp).testTag(SIMPLE_CALL),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        alert()
        if (window.width > window.height && narrow < SIDEWAYS) {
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
 * Only what the caller said in this call, the newest at the bottom. A
 * finger can pull earlier words back; a few seconds after it lets go the
 * newest are there again, so a stray touch can't leave the person on old
 * words.
 */
@Composable
private fun CallCaptionLines(lines: List<CaptionLine>, saying: Saying?, isOver: Boolean, style: TextStyle, look: CaptionTheme, modifier: Modifier) {
    val list = rememberLazyListState()
    val held by list.interactionSource.collectIsDraggedAsState()
    var following by remember { mutableStateOf(true) }
    LaunchedEffect(held) {
        if (held) {
            following = false
        } else if (!following) {
            delay(BACK_TO_NEWEST_MILLIS)
            following = true
        }
    }
    val last = if (saying == null) lines.lastIndex else lines.size
    // That the call is over is always shown, also over words pulled back.
    LaunchedEffect(last, lines.lastOrNull()?.text, following, isOver, list.layoutInfo.viewportSize) {
        if (following || isOver) list.scrollToItem(last, Int.MAX_VALUE / 2)
    }
    LazyColumn(modifier.testTag(SIMPLE_CAPTIONS), list, verticalArrangement = Arrangement.spacedBy(OzenSpacing.Page, Alignment.Bottom)) {
        items(lines, key = { it.id }) { line ->
            WholeWordsText(
                line.text,
                style.copy(textDirection = if (line.rightToLeft) TextDirection.Rtl else TextDirection.Ltr),
                if (line.isFinal) look.text else look.pendingText,
                Modifier.fillMaxWidth().semantics { contentDescription = line.spoken },
                if (line.rightToLeft) TextAlign.Right else TextAlign.Left,
            )
        }
        if (saying != null) item(key = SIMPLE_SAYING) { SayingView(saying, style, look, Modifier.padding(vertical = OzenSpacing.Page)) }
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
private const val BACK_TO_NEWEST_MILLIS = 8_000L
private val SIDEWAYS = 500.dp
