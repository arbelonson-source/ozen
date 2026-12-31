package com.arbelonson.ozen

import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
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
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.CallText
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.ui.LocalOzenHighContrast
import com.arbelonson.ozen.ui.OzenColors
import com.arbelonson.ozen.ui.OzenSpacing

@Composable
internal fun StatusLine(status: PhasePresentation, look: CaptionTheme, live: Boolean, inCall: Boolean = false, onTap: () -> Unit) {
    onScreenPartComposed?.invoke("status line")
    val colors = MaterialTheme.colorScheme
    // As on the iPhone: paused, off or stopped shows its own icon and colour.
    // Only the small green dot went away before, and the old lines stayed,
    // so a glance at the phone took the silence for nobody talking.
    val quiet = !status.isBusy && !live
    val tone = when (status.tint) {
        PhaseTint.Problem -> colors.error
        PhaseTint.Attention -> OzenColors.statusWarn(dark = !look.isLight)
        PhaseTint.Inactive -> colors.onSurfaceVariant
        else -> colors.onSurface
    }
    // The state on its own line, what a tap does on a real button beside it:
    // a green "Listening" with "Tap to pause" in small print didn't look
    // like a button, and the hint went away with large text.
    // In a call Hang up is in the call's bar, and a Pause here would end it too.
    val button = statusAction(status.action).takeUnless { inCall && status.action == PhasePresentation.Action.Pause }
    val title = if (inCall && live) CallText.listeningToCall else status.title
    val detail = status.stateDetail
    val largeText = LocalDensity.current.fontScale > 1.3f
    val titleStyle = MaterialTheme.typography.titleSmall.copy(fontWeight = FontWeight.SemiBold, lineBreak = LineBreak.Heading)
    val actionStyle = MaterialTheme.typography.titleMedium.copy(lineBreak = LineBreak.Heading)
    val stateIconSize = if (largeText) 24.dp else 20.dp
    val actionIconSize = 22.dp
    val state = @Composable { modifier: Modifier ->
        Column(
            // A download's bar is read with the state, in one stop: the bar
            // alone is an item of its own to TalkBack.
            modifier = modifier.testTag(STATUS_STATE).semantics(mergeDescendants = true) { status.progress?.let { progressBarRangeInfo = ProgressBarRangeInfo(it.toFloat(), 0f..1f) } },
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                // The title already says what it is busy with; only a download's bar is read out.
                if (status.isBusy) {
                    val busy = Modifier.size(stateIconSize).testTag(STATUS_BUSY).clearAndSetSemantics {}
                    if (status.progress != null || ReducedMotion.isOn()) {
                        Icon(status.icon, contentDescription = null, tint = colors.primary, modifier = busy)
                    } else {
                        // With no track the shortest arc looked like a stray
                        // comma beside a two-line preparation message.
                        CircularProgressIndicator(color = colors.primary, trackColor = colors.outlineVariant, strokeWidth = 2.5.dp, modifier = busy)
                    }
                } else if (live) {
                    LiveDot(OzenColors.statusGood(dark = !look.isLight), stateIconSize)
                } else {
                    Icon(status.icon, contentDescription = null, tint = tone, modifier = Modifier.size(stateIconSize).testTag(STATUS_ICON))
                }
                WholeWordsText(
                    text = title,
                    color = if (quiet) tone else colors.onSurface,
                    style = titleStyle,
                    textAlign = TextAlign.Center,
                    modifier = Modifier.weight(1f, fill = false),
                )
            }
            if (detail != null) {
                WholeWordsText(detail, MaterialTheme.typography.bodyMedium.copy(lineBreak = LineBreak.Heading), colors.onSurfaceVariant, textAlign = TextAlign.Center)
            }
            status.progress?.let { progress ->
                LinearProgressIndicator(progress = { progress.toFloat() }, color = colors.primary, trackColor = colors.outlineVariant, modifier = Modifier.padding(top = 8.dp).widthIn(max = 280.dp).fillMaxWidth().clearAndSetSemantics {})
            }
        }
    }
    val action = @Composable { modifier: Modifier ->
        button?.let { (label, icon) ->
            val contrast = LocalOzenHighContrast.current
            val pausing = status.action == PhasePresentation.Action.Pause && !contrast
            val duration = if (ReducedMotion.isOn()) 0 else 200
            // A light/dark switch inverts the text and fill. Snap both
            // together so they never cross at the same brightness.
            val buttonColors = key(look.isLight, contrast) {
                val fill by animateColorAsState(if (pausing) colors.tertiary else colors.primary, tween(duration), label = "action fill")
                val ink by animateColorAsState(if (pausing) colors.onTertiary else colors.onPrimary, tween(duration), label = "action label")
                ButtonDefaults.buttonColors(containerColor = fill, contentColor = ink)
            }
            Button(
                onClick = onTap,
                colors = buttonColors,
                contentPadding = PaddingValues(horizontal = OzenSpacing.Page, vertical = OzenSpacing.Unit),
                modifier = modifier.heightIn(min = STATUS_BUTTON_HEIGHT).testTag(STATUS_BUTTON).semantics { stateDescription = status.title },
            ) {
                Crossfade(icon, Modifier.size(actionIconSize), tween(duration), label = "action symbol") {
                    Icon(it, contentDescription = null, modifier = Modifier.size(actionIconSize))
                }
                Spacer(Modifier.width(OzenSpacing.Unit))
                WholeWordsText(label, actionStyle, LocalContentColor.current, textAlign = TextAlign.Center)
            }
        }
    }
    val padding = Modifier.fillMaxWidth().heightIn(min = OzenSpacing.MinTouch).padding(horizontal = OzenSpacing.Page, vertical = OzenSpacing.Unit)
    BoxWithConstraints(padding, contentAlignment = Alignment.Center) {
        val inlineWidth = if (button == null || largeText || detail != null) {
            null
        } else {
            // Let both halves of Pause / Continue fit before sharing a row.
            // Changing the label must not move the target under the finger.
            val other = when (status.action) {
                PhasePresentation.Action.Pause -> PipelinePhase.Paused
                PhasePresentation.Action.Resume -> PipelinePhase.Listening
                else -> null
            }?.let { PhasePresentation(it, engine = null, interruptedBySystem = false) }
            val measurer = rememberTextMeasurer()
            fun titleWidth(text: String) = measurer.measure(text, titleStyle, softWrap = false).size.width
            fun actionWidth(text: String) = measurer.measure(text, actionStyle, softWrap = false).size.width
            val title = maxOf(titleWidth(status.title), other?.title?.let(::titleWidth) ?: 0)
            val label = maxOf(actionWidth(button.first), other?.let { statusAction(it.action) }?.first?.let(::actionWidth) ?: 0)
            with(LocalDensity.current) {
                val stateWidth = title + stateIconSize.roundToPx() + OzenSpacing.Unit.roundToPx()
                val target = label + actionIconSize.roundToPx() + OzenSpacing.Unit.roundToPx() + 2 * OzenSpacing.Page.roundToPx()
                if (stateWidth + OzenSpacing.Unit.roundToPx() + target <= constraints.maxWidth) target.toDp() else null
            }
        }
        if (inlineWidth != null) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                state(Modifier.weight(1f))
                action(Modifier.width(inlineWidth))
            }
        } else {
            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                state(Modifier)
                action(Modifier.fillMaxWidth())
            }
        }
    }
}

internal val STATUS_BUTTON_HEIGHT = 56.dp

internal const val STATUS_BUTTON = "statusButton"

internal const val STATUS_STATE = "statusState"

internal const val STATUS_BUSY = "statusBusy"

internal const val STATUS_ICON = "statusIcon"

/**
 * A dot beside "Listening" that breathes while the microphone is on, as
 * a recording light does; still for a phone that asks for less motion.
 */
@Composable
private fun LiveDot(colour: Color, size: Dp) {
    val glow = if (!ReducedMotion.isOn()) {
        rememberInfiniteTransition(label = "live").animateFloat(
            initialValue = 1f,
            targetValue = 0.3f,
            animationSpec = infiniteRepeatable(tween(900), RepeatMode.Reverse),
            label = "live dot",
        )
    } else {
        null
    }
    // Keep the centre solid for contrast. Only the halo animates, with
    // its value read in the layer so each frame skips composition.
    Box(Modifier.size(size).clearAndSetSemantics {}, contentAlignment = Alignment.Center) {
        Box(
            Modifier.size(size).graphicsLayer {
                val pulse = glow?.value ?: 0.6f
                alpha = pulse * 0.3f
                scaleX = 0.76f + pulse * 0.24f
                scaleY = scaleX
            }.background(colour, CircleShape),
        )
        Box(Modifier.size(size / 2).background(colour, CircleShape))
    }
}
