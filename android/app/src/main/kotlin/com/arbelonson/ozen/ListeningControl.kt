package com.arbelonson.ozen

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive

internal val ListeningDiameter = 74.dp

@Composable
internal fun ListeningControl(status: PhasePresentation, level: () -> Float, onTap: () -> Unit) {
    val (label, icon) = statusAction(status.action) ?: return
    val colors = MaterialTheme.colorScheme
    Box(
        Modifier.size(ListeningDiameter).clip(CircleShape).background(colors.primary)
            .testTag(STATUS_BUTTON).semantics {
                text = AnnotatedString(label)
                stateDescription = status.title
            }.clickable(role = Role.Button, onClick = onTap),
        contentAlignment = Alignment.Center,
    ) {
        if (status.action == PhasePresentation.Action.Pause) {
            SoundBars(colors.onPrimary, level, Modifier.size(34.dp))
        } else {
            Icon(icon, null, Modifier.size(36.dp), tint = colors.onPrimary)
        }
    }
}

@Composable
internal fun SoundBars(color: Color, level: (() -> Float)?, modifier: Modifier, count: Int = 5, sampleLevel: Float? = null) {
    val source = rememberUpdatedState(level)
    val meter = remember { mutableFloatStateOf(0f) }
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val active = level != null
    val still = ReducedMotion.isOn()
    LaunchedEffect(active, lifecycle, still) {
        if (!active || still) return@LaunchedEffect
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (isActive) {
                val sample = source.value?.invoke()?.takeIf { it.isFinite() }?.coerceIn(0f, 1f) ?: 0f
                meter.floatValue = maxOf(sample, meter.floatValue * 0.7f)
                delay(80)
            }
        }
    }
    Canvas(modifier) {
        val step = size.width / count
        val stroke = minOf(step * 0.58f, 5.dp.toPx())
        val gain = sampleLevel ?: if (!active) 0f else if (still) 0.85f else meter.floatValue
        repeat(count) { index ->
            val x = (index + 0.5f) * step
            val envelope = 1f - kotlin.math.abs(x / size.width - 0.5f)
            val length = (size.height - stroke) * gain * envelope * (if (index % 2 == 0) 0.5f else 0.31f)
            drawLine(color, Offset(x, center.y - length), Offset(x, center.y + length + 0.1f), stroke, StrokeCap.Round)
        }
    }
}
