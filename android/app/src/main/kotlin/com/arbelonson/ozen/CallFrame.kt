package com.arbelonson.ozen

import android.media.AudioManager
import androidx.activity.compose.BackHandler
import androidx.activity.compose.LocalActivity
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.arbelonson.ozen.core.AlertFlash
import com.arbelonson.ozen.core.CallSource
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.DialogText
import com.arbelonson.ozen.ui.OzenSpacing
import kotlinx.coroutines.delay

/** How much of the window's height a call's card or bar takes from the screen under it. */
internal val LocalCallRoom = compositionLocalOf { 0.dp }

/**
 * A call, over whichever screen of the app is open: its card or bar stands
 * above the screen and moves it down, so nothing under it is covered. With
 * no call the screen has the whole window and nothing here takes room.
 * With the simple call screen on, the call has the whole window instead.
 */
@Composable
internal fun CallFrame(captions: CaptionSession, look: CaptionTheme, background: Color, simple: Boolean, captionSize: Double, onAnswer: (String) -> Unit, content: @Composable () -> Unit) {
    val calls = captions.calls
    val screen by calls.screen.collectAsStateWithLifecycle()
    val pulses by calls.pulses.collectAsStateWithLifecycle()
    val muted by calls.muted.collectAsStateWithLifecycle()
    val nobodySpeaks by calls.nobodySpeaks.collectAsStateWithLifecycle()
    val roomIsSilent by captions.roomIsSilent.collectAsStateWithLifecycle()
    val callerUnheard by calls.callerUnheard.collectAsStateWithLifecycle()
    val aloud by calls.aloud.collectAsStateWithLifecycle()
    val endsSoon by calls.endsSoon.collectAsStateWithLifecycle()
    val microphoneOn by captions.callMicrophoneOn.collectAsStateWithLifecycle()
    val linkChange by captions.linkChange.step.collectAsStateWithLifecycle()
    var askingNewLink by rememberSaveable { mutableStateOf(false) }
    val whole = simple && screen != CallScreen.None
    CallVolumeKeys(screen.inCall)
    val density = LocalDensity.current
    val window = LocalWindowInfo.current
    val keyboard = WindowInsets.ime
    val low by remember(window, keyboard, density) { derivedStateOf { callRoomIsLow(with(density) { (window.containerSize.height - keyboard.getBottom(density)).toDp() }) } }
    val notAllowed by captions.microphoneIsNotAllowed.collectAsStateWithLifecycle()
    val askForMicrophone = rememberMicrophoneAsk()
    var wasNotAllowed by remember { mutableStateOf(notAllowed) }
    LaunchedEffect(notAllowed) {
        if (wasNotAllowed && !notAllowed) captions.microphoneCameInCall()
        wasNotAllowed = notAllowed
    }
    CallLayout(if (whole) CallScreen.None else screen, background, pulses, card = { shown ->
        CallCardText(low && shown !is CallScreen.Ringing) { when (shown) {
            is CallScreen.Ringing -> RingingCard(shown.call, onAnswer = { onAnswer(shown.call.id) }, onDecline = { calls.decline(shown.call.id) })
            is CallScreen.Connecting -> CallBar(
                shown.call, since = null, muted = false, microphoneOn = false, callerUnheard = false, roomIsSilent = false, nobodySpeaks = false, endsSoon = false, aloud = false,
                onMute = {}, onAloud = {}, onHangUp = { calls.hangUp(shown.call.id) }, low = low,
            )
            is CallScreen.Talking -> CallBar(
                shown.call, shown.since, muted, microphoneOn, callerUnheard, roomIsSilent, nobodySpeaks, endsSoon, aloud,
                calls::setMuted, calls::setAloud, onHangUp = { calls.hangUp(shown.call.id) }, low = low, onAllowMicrophone = askForMicrophone.takeIf { notAllowed },
            )
            is CallScreen.Over -> CallOverCard(
                shown,
                onNewLink = { askingNewLink = true }.takeIf { shown.how == CallOver.Declined && shown.call.source == CallSource.Link },
                onClose = {
                    captions.linkChange.forget()
                    calls.putAway()
                },
                linkNote = LinkChange.words(linkChange).takeIf { shown.how == CallOver.Declined },
            )
            CallScreen.None -> Unit
        } }
    }) {
        Box(if (whole) Modifier.clearAndSetSemantics {} else Modifier) { content() }
        if (whole) {
            BackHandler {}
            Box(Modifier.pointerInput(Unit) { awaitPointerEventScope { while (true) awaitPointerEvent() } }) {
                SimpleCall(captions, screen, look, captionSize, onAnswer, onDone = calls::putAway)
            }
        }
    }
    if (askingNewLink) NewLinkDialog(
        onMake = {
            askingNewLink = false
            captions.linkChange.make()
        },
        onDismiss = { askingNewLink = false },
    )
}

/** In a call the phone's volume keys change the caller's voice, not the music that isn't playing. */
@Composable
private fun CallVolumeKeys(inCall: Boolean) {
    val activity = LocalActivity.current ?: return
    DisposableEffect(activity, inCall) {
        if (inCall) activity.volumeControlStream = AudioManager.STREAM_VOICE_CALL
        onDispose { if (inCall) activity.volumeControlStream = AudioManager.USE_DEFAULT_STREAM_TYPE }
    }
}

@Composable
internal fun NewLinkDialog(onMake: () -> Unit, onDismiss: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(CallText.newLinkQuestion) },
        text = { DialogText(CallText.newLinkWarning) },
        confirmButton = { TextButton(onClick = onMake) { Text(CallText.newLink, color = MaterialTheme.colorScheme.error) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("ביטול", "Cancel")) } },
    )
}

@Composable
internal fun CallLayout(screen: CallScreen, background: Color, pulses: Int, card: @Composable (CallScreen) -> Unit, content: @Composable () -> Unit) {
    val density = LocalDensity.current
    var taken by remember { mutableIntStateOf(0) }
    val (flash, strength) = callFlash(pulses)
    val kept = remember { arrayOf<CallScreen>(CallScreen.None) }
    if (screen != CallScreen.None) kept[0] = screen
    val still = ReducedMotion.isOn()
    val windowHeight = with(density) { LocalWindowInfo.current.containerSize.height.toDp() }
    Box(
        Modifier.fillMaxSize().drawWithContent {
            drawContent()
            if (strength > 0f) {
                drawRect(flash, alpha = 0.2f * strength)
                drawRect(flash, alpha = strength, style = Stroke(width = 44.dp.toPx()))
            }
        }.then(if (taken > 0) Modifier.background(background) else Modifier),
    ) {
        val most = windowHeight * if (screen is CallScreen.Ringing) RINGING_SHARE else CALL_SHARE
        Column(Modifier.fillMaxSize()) {
            Box(Modifier.fillMaxWidth().onSizeChanged { taken = it.height }, contentAlignment = Alignment.TopCenter) {
                androidx.compose.animation.AnimatedVisibility(
                    visible = screen != CallScreen.None,
                    enter = if (still) EnterTransition.None else expandVertically(tween(240), expandFrom = Alignment.Top) + fadeIn(tween(160)),
                    exit = if (still) ExitTransition.None else shrinkVertically(tween(200), shrinkTowards = Alignment.Top) + fadeOut(tween(120)),
                ) {
                    Box(
                        Modifier.windowInsetsPadding(WindowInsets.safeDrawing.only(WindowInsetsSides.Top + WindowInsetsSides.Horizontal))
                            .padding(start = OzenSpacing.Page, end = OzenSpacing.Page, top = OzenSpacing.Unit)
                            .widthIn(max = com.arbelonson.ozen.core.CaptionLayout.TABLET_MAX_WIDTH.dp)
                            .heightIn(max = most),
                    ) {
                        // The ringing card folds into the bar, and the bar into why it ended, in one place.
                        AnimatedContent(
                            kept[0],
                            transitionSpec = {
                                if (still) {
                                    (EnterTransition.None togetherWith ExitTransition.None).using(null)
                                } else {
                                    (fadeIn(tween(180, delayMillis = 80)) togetherWith fadeOut(tween(90))).using(SizeTransform(clip = true) { _, _ -> tween(240) })
                                }
                            },
                            contentAlignment = Alignment.TopCenter,
                            contentKey = { shown -> if (shown.inCall) "bar" else shown::class },
                            label = "call",
                        ) { card(it) }
                    }
                }
            }
            val room = with(density) { taken.toDp() }
            Box(Modifier.weight(1f).fillMaxWidth().then(if (taken > 0) Modifier.consumeWindowInsets(PaddingValues(top = room)) else Modifier)) {
                CompositionLocalProvider(LocalCallRoom provides room) { content() }
            }
        }
    }
}

/**
 * The flash urgent sounds use, in the app's own colour: the same rhythm is
 * as hard to miss, and red stays for danger. It never runs faster than
 * [AlertFlash.MAXIMUM_FLASHES_PER_SECOND].
 */
@Composable
private fun callFlash(pulses: Int): Pair<Color, Float> {
    val reduceMotion = ReducedMotion.isOn()
    val before = remember { pulses }
    var lit by remember { mutableStateOf(false) }
    LaunchedEffect(pulses) {
        val flash = AlertFlash.pattern(SoundEvent.Importance.Critical, reduceMotion)
        if (pulses == before || flash == null) return@LaunchedEffect
        try {
            repeat(flash.count) {
                lit = true
                delay((flash.litSeconds * 1_000).toLong())
                lit = false
                delay((flash.darkSeconds * 1_000).toLong())
            }
        } finally {
            lit = false
        }
    }
    val strength by animateFloatAsState(if (lit) 1f else 0f, tween(if (lit) 80 else 150), label = "call flash")
    return MaterialTheme.colorScheme.primary to strength
}

/** Sideways, or over a keyboard on a small phone: every row the call takes is missing in what is open under it. */
internal fun callRoomIsLow(height: Dp): Boolean = height < 440.dp

/** In a low room the call's text grows no further than a third: what is open under it has to stay usable. */
@Composable
internal fun CallCardText(low: Boolean, content: @Composable () -> Unit) {
    val density = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides if (low) Density(density.density, minOf(density.fontScale, 1.3f)) else density, content = content)
}

private const val RINGING_SHARE = 0.9f
private const val CALL_SHARE = 0.6f
