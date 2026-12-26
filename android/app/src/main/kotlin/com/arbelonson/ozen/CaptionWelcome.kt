package com.arbelonson.ozen

import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.HourglassEmpty
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.LocalOzenHighContrast
import com.arbelonson.ozen.ui.OzenColors
import com.arbelonson.ozen.ui.OzenSpacing
import kotlin.math.abs

/** Only a user pause can safely suggest resuming. A call can hold even a listening pipeline. */
internal enum class CaptionWelcome {
    Preparing, Listening, Paused, Idle, Other;

    val allowsNameOffer: Boolean get() = this == Idle || this == Listening
}

internal val CaptionScreenState.welcome: CaptionWelcome
    get() = when {
        interruptedBySystem || pausedForRecording || pausedForSpeech || soundsOnly -> CaptionWelcome.Other
        captionsRunning -> CaptionWelcome.Listening
        phase.modelGettingReady() -> CaptionWelcome.Preparing
        phase == PipelinePhase.Paused -> CaptionWelcome.Paused
        phase == PipelinePhase.Idle -> CaptionWelcome.Idle
        else -> CaptionWelcome.Other
    }

@Composable
internal fun CaptionWelcomeHeader(state: CaptionScreenState, look: CaptionTheme, compact: Boolean) {
    val mode = state.welcome
    val type = MaterialTheme.typography
    val headingStyle = if (compact) type.headlineSmall else type.headlineMedium
    val title = when (mode) {
        CaptionWelcome.Preparing -> tr("מכינים את הכתוביות", "Preparing captions")
        CaptionWelcome.Listening -> tr("מאזינה.", "Listening.")
        CaptionWelcome.Paused -> tr("הכתוביות מושהות", "Captions paused")
        else -> tr("הכתוביות יופיעו כאן.", "Captions will appear here.")
    }
    val hint = when (mode) {
        CaptionWelcome.Preparing -> tr("כשהמודל יהיה מוכן, ההאזנה תתחיל אוטומטית.", "Listening starts automatically when the model is ready.")
        CaptionWelcome.Listening -> tr("כשמישהו ידבר, המילים יופיעו כאן בזמן אמת.", "When someone talks, the words will appear here in real time.")
        CaptionWelcome.Paused -> null
        else -> tr("אפשר לבחור מיקרופון בכפתור המיקרופון שבתחתית המסך, ולהחליף את מנוע התמלול בהגדרות.", "You can choose a microphone with the microphone button at the bottom, and change the transcription engine in Settings.")
    }
    Column(
        // A short landscape window can use its extra width before scrolling.
        modifier = Modifier.widthIn(max = if (compact) 520.dp else 360.dp),
        verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        if (!compact) WelcomeSignal(mode, state.status, look)
        WholeWordsText(
            title,
            modifier = Modifier.semantics { heading() },
            color = look.text,
            style = headingStyle.copy(fontWeight = FontWeight.SemiBold, lineBreak = LineBreak.Heading),
            textAlign = TextAlign.Center,
        )
        if (hint != null) {
            WholeWordsText(hint, type.bodyLarge.copy(lineBreak = LineBreak.Heading), look.pendingText, textAlign = TextAlign.Center)
        }
        if (mode == CaptionWelcome.Listening) CaptionTips(look)
    }
}

private val waveHeights = floatArrayOf(14f, 30f, 20f, 46f, 28f, 16f, 6f)

@Composable
private fun WelcomeSignal(mode: CaptionWelcome, status: PhasePresentation, look: CaptionTheme) {
    val colors = MaterialTheme.colorScheme
    val contrast = LocalOzenHighContrast.current
    val reduced = ReducedMotion.isOn()
    val duration = if (reduced) 0 else 260
    val accent = when {
        contrast -> look.text
        mode == CaptionWelcome.Listening -> OzenColors.statusGood(!look.isLight)
        status.tint == PhaseTint.Attention -> OzenColors.statusWarn(!look.isLight)
        status.tint == PhaseTint.Problem -> colors.error
        else -> colors.primary
    }
    val edge = when {
        contrast -> look.text
        mode == CaptionWelcome.Listening -> colors.primary
        status.tint == PhaseTint.Attention -> colors.secondary
        status.tint == PhaseTint.Problem -> colors.error
        else -> colors.tertiary
    }
    val icon = when (mode) {
        CaptionWelcome.Preparing -> Icons.Rounded.HourglassEmpty
        CaptionWelcome.Listening, CaptionWelcome.Idle -> Icons.Rounded.Hearing
        CaptionWelcome.Paused -> Icons.Rounded.Pause
        CaptionWelcome.Other -> status.icon
    }
    val (innerColor, outerColor) = key(look.isLight, contrast) {
        animateColorAsState(accent, tween(duration), label = "signal center") to
            animateColorAsState(edge, tween(duration), label = "signal edge")
    }
    val showWave = mode == CaptionWelcome.Listening || mode == CaptionWelcome.Preparing
    val waveScale by animateFloatAsState(if (showWave) 1f else 0.06f, tween(duration), label = "signal rest")
    val entrance = remember { Animatable(if (reduced) 1f else 0f) }
    LaunchedEffect(reduced) {
        if (reduced) entrance.snapTo(1f) else entrance.animateTo(1f, tween(400))
    }
    // The bars are part of the illustration, never a microphone meter.
    // Only light travels outwards. No animation survives the first caption.
    var visible by remember { mutableStateOf(true) }
    val sweep = if (showWave && visible && !reduced && !contrast) {
        rememberInfiniteTransition(label = "signal").animateFloat(
            initialValue = -0.35f,
            targetValue = 1.55f,
            animationSpec = infiniteRepeatable(tween(2600, easing = LinearEasing)),
            label = "wave highlight",
        )
    } else null
    Box(
        modifier = Modifier.size(264.dp, 88.dp).onGloballyPositioned {
            visible = !it.boundsInWindow().isEmpty
        }.graphicsLayer {
            alpha = entrance.value
            scaleX = 0.85f + 0.15f * entrance.value
            scaleY = scaleX
        }.drawWithCache {
            val primary = innerColor.value
            val secondary = outerColor.value
            val radius = size.minDimension / 2
            val diagonal = Offset(radius, radius)
            val origin = Offset(size.width / 2, size.height / 2)
            val gradient = Brush.linearGradient(listOf(primary, secondary), origin - diagonal, origin + diagonal)
            val step = (size.width / 2 - radius) / (waveHeights.size + 1)
            val stroke = step * 0.46f
            val tones = Array(waveHeights.size) { lerp(primary, secondary, it.toFloat() / waveHeights.lastIndex) }
            val line = 2.5.dp.toPx()
            val rim = Stroke(1.dp.toPx())
            onDrawBehind {
                if (!contrast) {
                    drawCircle(gradient, radius, alpha = 0.12f)
                    drawCircle(gradient, radius - rim.width / 2, alpha = 0.42f, style = rim)
                }
                drawCircle(gradient, radius * 0.81f)
                for (index in 0..1) {
                    val offset = Offset(0f, (17 + 5 * index).dp.toPx())
                    val halfWidth = Offset((10 - 3 * index).dp.toPx(), 0f)
                    drawLine(look.background, center + offset - halfWidth, center + offset + halfWidth, line, StrokeCap.Round)
                }
                if (step < 4.dp.toPx()) return@onDrawBehind
                val light = sweep?.value ?: -1f
                waveHeights.forEachIndexed { index, bar ->
                    val position = index.toFloat() / waveHeights.lastIndex
                    val shine = (1f - abs(position - light) / 0.32f).coerceAtLeast(0f)
                    val tint = if (shine > 0f) lerp(tones[index], look.text, shine * 0.36f) else tones[index]
                    val opacity = if (contrast) 1f else (0.75f - 0.42f * position + shine * 0.62f).coerceAtMost(1f)
                    val distance = Offset(radius + (index + 1) * step, 0f)
                    val half = Offset(0f, bar.dp.toPx() * waveScale / 2)
                    drawLine(tint, center + distance - half, center + distance + half, stroke, StrokeCap.Round, alpha = opacity)
                    drawLine(tint, center - distance - half, center - distance + half, stroke, StrokeCap.Round, alpha = opacity)
                }
            }
        },
        contentAlignment = Alignment.Center,
    ) {
        Crossfade(icon, Modifier.offset(y = (-6).dp), tween(duration), label = "welcome symbol") {
            Icon(it, contentDescription = null, tint = look.background, modifier = Modifier.size(38.dp))
        }
    }
}

@Composable
private fun CaptionTips(look: CaptionTheme) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    val angle = if (expanded) 180f else 0f
    val turn = if (ReducedMotion.isOn()) null else animateFloatAsState(angle, tween(160), label = "tips")
    OutlinedButton(
        onClick = { expanded = !expanded },
        modifier = Modifier.heightIn(min = OzenSpacing.MinTouch).semantics {
            if (expanded) collapse { expanded = false; true } else expand { expanded = true; true }
        },
    ) {
        WholeWordsText(
            tr("טיפים", "Tips"), MaterialTheme.typography.titleSmall, LocalContentColor.current,
            modifier = Modifier.weight(1f, fill = false), textAlign = TextAlign.Center,
        )
        Spacer(Modifier.width(OzenSpacing.Unit))
        Icon(
            Icons.Rounded.ExpandMore, contentDescription = null,
            modifier = Modifier.graphicsLayer { rotationZ = turn?.value ?: angle },
        )
    }
    if (expanded) {
        WholeWordsText(
            tr("לחיצה ארוכה על שורה מאפשרת לסמן אותה כחשובה או לתת שם לדובר, וצביטה בשתי אצבעות מגדילה או מקטינה את הטקסט.", "Press and hold a line to mark it as important or name the speaker, and pinch with two fingers to make the text bigger or smaller."),
            color = look.text,
            style = MaterialTheme.typography.bodyLarge,
            textAlign = TextAlign.Start,
        )
    }
}
