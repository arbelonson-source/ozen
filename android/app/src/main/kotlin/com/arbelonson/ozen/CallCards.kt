package com.arbelonson.ozen

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Call
import androidx.compose.material.icons.rounded.CallEnd
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.MicOff
import androidx.compose.material.icons.rounded.PhoneMissed
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledIconToggleButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.IconButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.isTraversalGroup
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.traversalIndex
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.IncomingCall
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.IconBadge
import com.arbelonson.ozen.ui.LocalOzenHighContrast
import com.arbelonson.ozen.ui.OzenColors
import com.arbelonson.ozen.ui.OzenSpacing

/**
 * Somebody is calling. Over every screen of the app, since the phone may be
 * open anywhere when it rings, and pushing the rest down rather than
 * covering it. The name is only what the caller typed, and the card says so:
 * it carries no picture, no colour of a saved voice and no contact.
 */
@Composable
internal fun RingingCard(call: IncomingCall, onAnswer: () -> Unit, onDecline: () -> Unit, modifier: Modifier = Modifier) {
    val colors = MaterialTheme.colorScheme
    Surface(
        modifier.fillMaxWidth().testTag(RINGING_CARD).semantics { isTraversalGroup = true; traversalIndex = -1f },
        shape = MaterialTheme.shapes.extraLarge,
        color = colors.primaryContainer,
        contentColor = colors.onPrimaryContainer,
        border = BorderStroke(2.dp, colors.primary),
    ) {
        BesideWhenWide(
            Modifier.padding(OzenSpacing.Page),
            words = {
                Row(Modifier.verticalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Page), verticalAlignment = Alignment.CenterVertically) {
                    RingingBadge()
                    Column(Modifier.weight(1f).semantics(mergeDescendants = true) { heading() }, verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        WholeWordsText(CallText.ringing, MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.Bold), colors.onPrimaryContainer)
                        WholeWordsText(CallTexts.who(call), MaterialTheme.typography.titleLarge, colors.onPrimaryContainer)
                    }
                }
            },
            actions = {
                EvenButtons(Modifier.widthIn(max = 480.dp)) {
                    CallButton(CallText.answer, Icons.Rounded.Call, colors.primary, colors.onPrimary, Modifier.testTag(ANSWER_CALL), onAnswer)
                    CallButton(CallText.decline, Icons.Rounded.CallEnd, OzenColors.hangUp(LocalOzenHighContrast.current), OzenColors.onHangUp, Modifier.testTag(DECLINE_CALL), onDecline)
                }
            },
        )
    }
}

@Composable
private fun CallButton(text: String, icon: ImageVector, container: Color, content: Color, modifier: Modifier, onClick: () -> Unit) {
    Button(
        onClick,
        modifier.heightIn(min = 64.dp),
        shape = MaterialTheme.shapes.extraLarge,
        colors = ButtonDefaults.buttonColors(containerColor = container, contentColor = content),
        contentPadding = PaddingValues(horizontal = OzenSpacing.Page, vertical = 12.dp),
    ) {
        Icon(icon, contentDescription = null, modifier = Modifier.size(24.dp))
        Spacer(Modifier.width(OzenSpacing.Unit))
        WholeWordsText(text, MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold), content, textAlign = TextAlign.Center)
    }
}

/** The handset with rings going out from it, which is the ringing made visible; one still ring for a phone that asks for less motion. */
@Composable
private fun RingingBadge() = RingingPicture(64.dp)

@Composable
internal fun RingingPicture(size: Dp) {
    val colors = MaterialTheme.colorScheme
    val still = ReducedMotion.isOn()
    val wave = if (still) null else rememberInfiniteTransition(label = "ringing").animateFloat(
        initialValue = 0f, targetValue = 1f, animationSpec = infiniteRepeatable(tween(1_600), RepeatMode.Restart), label = "ring",
    )
    Box(Modifier.size(size), contentAlignment = Alignment.Center) {
        for (offset in listOf(0f, 0.5f)) {
            Box(
                Modifier.size(size).graphicsLayer {
                    val at = wave?.let { (it.value + offset) % 1f } ?: (0.6f + offset * 0.8f)
                    scaleX = 0.7f + 0.3f * at
                    scaleY = scaleX
                    alpha = if (wave == null) 0.25f else 0.5f * (1f - at)
                }.background(colors.primary, CircleShape),
            )
        }
        IconBadge(Icons.Rounded.Call, size = size * 0.69f, container = colors.primary, content = colors.onPrimary)
    }
}

/**
 * The slim bar of a call: who, how long, whether the microphone is on, and
 * the buttons. [since] is null while the call is still being connected, when
 * the microphone is closed and there is nothing to mute yet.
 */
@Composable
internal fun CallBar(
    call: IncomingCall,
    since: Double?,
    muted: Boolean,
    microphoneOn: Boolean,
    callerUnheard: Boolean,
    roomIsSilent: Boolean,
    nobodySpeaks: Boolean,
    endsSoon: Boolean,
    aloud: Boolean,
    onMute: (Boolean) -> Unit,
    onAloud: (Boolean) -> Unit,
    onHangUp: () -> Unit,
    modifier: Modifier = Modifier,
    /** Little height is left, as over a keyboard: one row, with what is needed most. */
    low: Boolean = false,
    /** Asks for the microphone; null when Ozen may use it. */
    onAllowMicrophone: (() -> Unit)? = null,
    now: () -> Double = ::secondsNow,
) {
    val colors = MaterialTheme.colorScheme
    val dark = colors.surface.luminance() < 0.5f
    val unheard = if (since == null) null else CallTexts.microphoneNote(!microphoneOn && (callerUnheard || roomIsSilent), muted, roomIsSilent, allowed = onAllowMicrophone == null)
    // Without the permission there is nothing to unmute: the button asks for it.
    val toggle = { on: Boolean -> if (onAllowMicrophone != null) onAllowMicrophone() else onMute(on) }
    // Kept while its note goes away.
    val unheardLast = remember { arrayOf("") }.also { if (unheard != null) it[0] = unheard }[0]
    if (low) {
        val note = if (since == null) CallText.connecting else CallTexts.lowNote(onAllowMicrophone != null || (!microphoneOn && (callerUnheard || roomIsSilent)), muted && onAllowMicrophone == null, roomIsSilent, nobodySpeaks, endsSoon)
        LowCallBar(call, since, note, warns = since != null && (!microphoneOn || endsSoon), muted, microphoneOn, toggle, onHangUp, modifier, now)
        return
    }
    Surface(
        modifier.fillMaxWidth().testTag(CALL_BAR).semantics { isTraversalGroup = true; traversalIndex = -1f },
        shape = MaterialTheme.shapes.large,
        color = colors.surfaceContainerHigh,
        contentColor = colors.onSurface,
    ) {
        Column(Modifier.padding(start = OzenSpacing.Page, end = OzenSpacing.Unit, top = 4.dp, bottom = 4.dp)) {
            com.arbelonson.ozen.ui.BesideOrUnder(
                gap = OzenSpacing.Unit,
                underAtEnd = true,
                start = {
                    Column(Modifier.padding(vertical = 4.dp).semantics(mergeDescendants = true) { heading() }) {
                        WholeWordsText(CallTexts.title(call), MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold), colors.onSurface)
                        if (since == null) {
                            Text(CallText.connecting, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                        } else {
                            CallTime(
                                since,
                                // "Microphone off" would be about a button nobody pressed.
                                if (microphoneOn) CallText.microphoneOn else CallText.microphoneOff.takeIf { muted || unheard == null },
                                if (microphoneOn) colors.onSurfaceVariant else OzenColors.statusWarn(dark), now,
                            )
                        }
                    }
                },
                end = {
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
                        if (since != null) {
                            // Lit only while the caller really hears it; a tap still mutes and unmutes.
                            CallToggle(microphoneOn, Icons.Rounded.Mic, Icons.Rounded.MicOff, if (muted) CallText.turnMicrophoneOn else CallText.turnMicrophoneOff, if (microphoneOn) CallText.microphoneOn else CallText.microphoneOff, Modifier.testTag(MUTE_CALL)) { toggle(!muted) }
                            CallToggle(aloud, Icons.AutoMirrored.Rounded.VolumeUp, Icons.AutoMirrored.Rounded.VolumeUp, CallTexts.aloud, if (aloud) CallTexts.on else CallTexts.off, Modifier.testTag(CALL_ALOUD), onAloud)
                        }
                        FilledIconButton(
                            onHangUp,
                            Modifier.size(width = 64.dp, height = OzenSpacing.MinTouch).testTag(HANG_UP).semantics { contentDescription = CallText.hangUp },
                            colors = IconButtonDefaults.filledIconButtonColors(containerColor = OzenColors.hangUp(LocalOzenHighContrast.current), contentColor = OzenColors.onHangUp),
                        ) { Icon(Icons.Rounded.CallEnd, contentDescription = null) }
                    }
                },
            )
            CallNote(unheardLast, unheard != null, ROOM_NOT_HEARD, colors.onSurface)
            if (onAllowMicrophone != null && since != null) TextButton(onAllowMicrophone, Modifier.heightIn(min = OzenSpacing.MinTouch).testTag(ALLOW_MICROPHONE)) { Text(CallTexts.allowMicrophone) }
            CallNote(CallText.nobodySpeaks, nobodySpeaks && unheard == null && since != null, NOBODY_SPEAKS, colors.onSurfaceVariant)
            CallNote(CallText.endsSoon, endsSoon && since != null, CALL_ENDS_SOON, OzenColors.statusWarn(dark), Icons.Rounded.Info)
        }
    }
}

@Composable
private fun LowCallBar(call: IncomingCall, since: Double?, note: String?, warns: Boolean, muted: Boolean, microphoneOn: Boolean, onMute: (Boolean) -> Unit, onHangUp: () -> Unit, modifier: Modifier, now: () -> Double) {
    val colors = MaterialTheme.colorScheme
    val color = if (warns) OzenColors.statusWarn(colors.surface.luminance() < 0.5f) else colors.onSurfaceVariant
    Surface(
        modifier.fillMaxWidth().testTag(CALL_BAR).semantics { isTraversalGroup = true; traversalIndex = -1f },
        shape = MaterialTheme.shapes.large, color = colors.surfaceContainerHigh, contentColor = colors.onSurface,
    ) {
        Row(Modifier.padding(start = OzenSpacing.Page, end = OzenSpacing.Unit).padding(vertical = 2.dp), Arrangement.spacedBy(4.dp), Alignment.CenterVertically) {
            Column(Modifier.weight(1f).semantics(mergeDescendants = true) { heading() }) {
                Text(CallTexts.title(call), maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold))
                if (note != null) Text(note, Modifier.politeAfterAlerts(note), color, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodySmall)
                else if (since != null) CallTime(since, if (microphoneOn) CallText.microphoneOn else CallText.microphoneOff, color, now, oneLine = true)
            }
            if (since != null) CallToggle(microphoneOn, Icons.Rounded.Mic, Icons.Rounded.MicOff, if (muted) CallText.turnMicrophoneOn else CallText.turnMicrophoneOff, if (microphoneOn) CallText.microphoneOn else CallText.microphoneOff, Modifier.testTag(MUTE_CALL)) { onMute(!muted) }
            FilledIconButton(
                onHangUp,
                Modifier.size(width = 64.dp, height = OzenSpacing.MinTouch).testTag(HANG_UP).semantics { contentDescription = CallText.hangUp },
                colors = IconButtonDefaults.filledIconButtonColors(containerColor = OzenColors.hangUp(LocalOzenHighContrast.current), contentColor = OzenColors.onHangUp),
            ) { Icon(Icons.Rounded.CallEnd, contentDescription = null) }
        }
    }
}

@Composable
private fun CallToggle(on: Boolean, onIcon: ImageVector, offIcon: ImageVector, label: String, state: String, modifier: Modifier, onChange: (Boolean) -> Unit) {
    val colors = MaterialTheme.colorScheme
    FilledIconToggleButton(
        checked = on,
        onCheckedChange = onChange,
        modifier = modifier.size(OzenSpacing.MinTouch).semantics {
            contentDescription = label
            stateDescription = state
        },
        colors = IconButtonDefaults.filledIconToggleButtonColors(
            containerColor = colors.surfaceContainerHighest,
            contentColor = colors.onSurface,
            checkedContainerColor = colors.primary,
            checkedContentColor = colors.onPrimary,
        ),
    ) { Icon(if (on) onIcon else offIcon, contentDescription = null) }
}

@Composable
private fun CallTime(since: Double, microphone: String?, color: Color, now: () -> Double, oneLine: Boolean = false) {
    var at by remember(since) { mutableDoubleStateOf(now()) }
    LaunchedEffect(since) {
        while (true) {
            at = now()
            kotlinx.coroutines.delay(1_000)
        }
    }
    // At large text the two would break in the middle, the dot left hanging.
    if (!oneLine && LocalDensity.current.fontScale >= LARGE_TEXT) {
        Column {
            for (text in listOfNotNull(CallTexts.time(at - since), microphone)) WholeWordsText(text, MaterialTheme.typography.bodyMedium, color)
        }
    } else {
        Text(listOfNotNull(CallTexts.time(at - since), microphone).joinToString(" · "), style = MaterialTheme.typography.bodyMedium, color = color)
    }
}

/** What the person has no way to hear: that an alarm in the room would go unnoticed now, that nobody is speaking, both said calmly, or that the longest call is about to end. */
@Composable
private fun CallNote(text: String, shown: Boolean, tag: String, color: Color, icon: ImageVector? = null) {
    val still = ReducedMotion.isOn()
    AnimatedVisibility(
        shown,
        enter = if (still) EnterTransition.None else fadeIn(tween(180)) + expandVertically(tween(220)),
        exit = if (still) ExitTransition.None else fadeOut(tween(120)) + shrinkVertically(tween(180)),
    ) {
        Row(
            Modifier.padding(top = 4.dp, bottom = OzenSpacing.Unit, end = OzenSpacing.Unit).testTag(tag).politeAfterAlerts(text, mergeDescendants = true),
            horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (icon != null) Icon(icon, contentDescription = null, tint = color, modifier = Modifier.size(20.dp))
            WholeWordsText(text, if (icon == null) MaterialTheme.typography.bodyMedium else MaterialTheme.typography.titleSmall, color)
        }
    }
}

/** Why a call is over. After a decline it offers a new link, the way to stop somebody the old one reached. */
@Composable
internal fun CallOverCard(over: CallScreen.Over, onNewLink: (() -> Unit)?, onClose: () -> Unit, modifier: Modifier = Modifier, linkNote: String? = null) {
    val colors = MaterialTheme.colorScheme
    val title = CallTexts.over(over.how)
    val detail = CallTexts.overDetail(over, clockTime(over.at))
    // A screen reader still has to find it and read it.
    val seconds = over.how.seconds(simple = false).takeUnless { screenReaderOn() && over.how != CallOver.HungUp }
    LaunchedEffect(over, seconds, linkNote) {
        if (seconds != null) {
            kotlinx.coroutines.delay((seconds * 1_000).toLong())
            onClose()
        }
    }
    Surface(
        modifier.fillMaxWidth().testTag(CALL_OVER).semantics { isTraversalGroup = true; traversalIndex = -1f },
        shape = MaterialTheme.shapes.large,
        color = colors.surfaceContainerHigh,
        contentColor = colors.onSurface,
    ) {
        Column {
            Row(Modifier.padding(start = OzenSpacing.Page), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                IconBadge(
                    if (over.how == CallOver.Missed) Icons.Rounded.PhoneMissed else Icons.Rounded.CallEnd,
                    Modifier.padding(top = 12.dp),
                    container = colors.surfaceContainerHighest,
                    content = if (over.how == CallOver.Missed || over.how == CallOver.LineLost) colors.error else colors.onSurface,
                )
                Column(
                    Modifier.weight(1f).padding(top = 12.dp, bottom = if (onNewLink == null) 12.dp else 0.dp).politeAfterAlerts(noticeSpeech(title, detail), mergeDescendants = true).semantics { heading() },
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    WholeWordsText(title, MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.SemiBold), colors.onSurface)
                    if (detail.isNotEmpty()) WholeWordsText(detail, MaterialTheme.typography.bodyMedium, colors.onSurfaceVariant)
                }
                IconButton(onClose, Modifier.size(OzenSpacing.MinTouch).semantics { contentDescription = tr("סגירה", "Close") }) { Icon(Icons.Rounded.Close, contentDescription = null) }
            }
            if (linkNote != null) {
                Text(linkNote, Modifier.padding(OzenSpacing.Page).politeAfterAlerts(linkNote), style = MaterialTheme.typography.bodyMedium)
            } else if (onNewLink != null) {
                Text(CallText.newLinkOffer, Modifier.padding(horizontal = OzenSpacing.Page).padding(top = OzenSpacing.Unit), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                TextButton(onNewLink, Modifier.align(Alignment.End).padding(end = OzenSpacing.Unit, bottom = 4.dp).heightIn(min = OzenSpacing.MinTouch).testTag(NEW_LINK_AFTER_DECLINE)) { Text(CallText.newLink) }
            }
        }
    }
}

/**
 * The words with the buttons under them, or beside them where there is
 * width to spare and little height: a phone turned sideways would otherwise
 * give the whole screen to the card. The buttons are measured first, so
 * however long the name or large the text, they are whole and the words
 * scroll in what is left.
 */
@Composable
private fun BesideWhenWide(modifier: Modifier, words: @Composable () -> Unit, actions: @Composable () -> Unit) {
    Layout(contents = listOf(words, actions), modifier = modifier) { (wordsM, actionsM), constraints ->
        val gap = OzenSpacing.Page.roundToPx()
        val width = constraints.maxWidth
        val wordsNeed = wordsM.single().maxIntrinsicWidth(Constraints.Infinity)
        val actionsNeed = actionsM.single().maxIntrinsicWidth(Constraints.Infinity)
        val beside = width >= WIDE_CARD.roundToPx() && wordsNeed + gap + actionsNeed <= width
        val buttons = actionsM.single().measure(Constraints(minWidth = if (beside) 0 else minOf(width, NARROW_BUTTONS.roundToPx()), maxWidth = if (beside) actionsNeed else width))
        val room = if (constraints.hasBoundedHeight) constraints.maxHeight else Constraints.Infinity
        val wordsRoom = when {
            room == Constraints.Infinity -> room
            beside -> room
            else -> (room - buttons.height - gap).coerceAtLeast(0)
        }
        val text = wordsM.single().measure(Constraints(minWidth = 0, maxWidth = if (beside) width - gap - buttons.width else width, maxHeight = wordsRoom))
        val height = if (beside) maxOf(text.height, buttons.height) else text.height + gap + buttons.height
        layout(width, height) {
            if (beside) {
                text.placeRelative(0, (height - text.height) / 2)
                buttons.placeRelative(width - buttons.width, (height - buttons.height) / 2)
            } else {
                text.placeRelative(0, 0)
                buttons.placeRelative((width - buttons.width) / 2, text.height + gap)
            }
        }
    }
}

/** Two buttons of one width, side by side, or one above the other once either would not fit in half. */
@Composable
private fun EvenButtons(modifier: Modifier, content: @Composable () -> Unit) {
    Layout(content = content, modifier = modifier, measurePolicy = EvenButtonsPolicy)
}

private val EvenButtonsPolicy = object : androidx.compose.ui.layout.MeasurePolicy {
    override fun androidx.compose.ui.layout.MeasureScope.measure(measurables: List<androidx.compose.ui.layout.Measurable>, constraints: Constraints): androidx.compose.ui.layout.MeasureResult {
        val gap = 12.dp.roundToPx()
        val widest = measurables.maxOf { it.maxIntrinsicWidth(Constraints.Infinity) }
        val width = if (constraints.hasBoundedWidth) maxOf(constraints.minWidth, minOf(constraints.maxWidth, maxOf(constraints.minWidth, 2 * widest + gap))) else 2 * widest + gap
        val half = (width - gap) / 2
        if (widest <= half) {
            val height = measurables.maxOf { it.minIntrinsicHeight(half) }
            val placed = measurables.map { it.measure(Constraints.fixed(half, maxOf(height, 0))) }
            return layout(width, placed.maxOf { it.height }) {
                placed.forEachIndexed { index, button -> button.placeRelative(index * (half + gap), 0) }
            }
        }
        val placed = measurables.map { it.measure(Constraints(minWidth = width, maxWidth = width)) }
        return layout(width, placed.sumOf { it.height } + gap * (placed.size - 1)) {
            var y = 0
            placed.forEach { it.placeRelative(0, y); y += it.height + gap }
        }
    }

    override fun androidx.compose.ui.layout.IntrinsicMeasureScope.maxIntrinsicWidth(measurables: List<androidx.compose.ui.layout.IntrinsicMeasurable>, height: Int): Int =
        2 * measurables.maxOf { it.maxIntrinsicWidth(height) } + 12.dp.roundToPx()

    override fun androidx.compose.ui.layout.IntrinsicMeasureScope.minIntrinsicWidth(measurables: List<androidx.compose.ui.layout.IntrinsicMeasurable>, height: Int): Int =
        measurables.maxOf { it.minIntrinsicWidth(height) }
}

private const val LARGE_TEXT = 1.3f
private val WIDE_CARD = 560.dp
private val NARROW_BUTTONS = 480.dp

internal const val RINGING_CARD = "ringingCard"
internal const val ANSWER_CALL = "answerCall"
internal const val DECLINE_CALL = "declineCall"
internal const val CALL_BAR = "callBar"
internal const val MUTE_CALL = "muteCall"
internal const val ALLOW_MICROPHONE = "allowMicrophone"
internal const val CALL_ALOUD = "callAloud"
internal const val HANG_UP = "hangUp"
internal const val ROOM_NOT_HEARD = "roomNotHeard"
internal const val NOBODY_SPEAKS = "nobodySpeaks"
internal const val CALL_ENDS_SOON = "callEndsSoon"
internal const val CALL_OVER = "callOver"
internal const val NEW_LINK_AFTER_DECLINE = "newLinkAfterDecline"
