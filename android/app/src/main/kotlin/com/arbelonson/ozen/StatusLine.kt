package com.arbelonson.ozen

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPortType
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.LocalStrongButtons
import com.arbelonson.ozen.ui.OzenColors

internal fun statusLabel(action: PhasePresentation.Action, spoken: String) = when (action) {
        PhasePresentation.Action.Start -> tr("התחלה", "Start")
        PhasePresentation.Action.Resume -> tr("המשך", "Resume")
        PhasePresentation.Action.Pause -> tr("השהיה", "Pause")
        else -> spoken
    }

@Composable
internal fun StatusLine(
    status: PhasePresentation,
    look: CaptionTheme,
    live: Boolean,
    input: AudioInputDescriptor? = null,
    destination: String? = null,
    sideways: Boolean = false,
    tools: (@Composable () -> Unit)? = null,
    visibleHeight: Dp = Dp.Infinity,
    onTap: () -> Unit,
) {
    onScreenPartComposed?.invoke("status line")
    val colors = MaterialTheme.colorScheme
    val strong = LocalStrongButtons.current
    val tone = when (status.tint) {
        PhaseTint.Problem -> colors.error
        PhaseTint.Attention -> if (status.action == PhasePresentation.Action.Retry && !status.isBusy) colors.error else OzenColors.statusWarn(!look.isLight)
        else -> colors.onSurfaceVariant
    }
    val spoken = statusAction(status.action)
    val label = spoken?.let { statusLabel(status.action, it) }
    val device = input?.takeUnless { it.portType == AudioPortType.BuiltInMic }?.portName
    val style = if (status.action == PhasePresentation.Action.Resume && LocalDensity.current.fontScale > 1.2f) {
        MaterialTheme.typography.labelMedium.copy(fontSize = 13.sp, lineHeight = 16.sp)
    } else MaterialTheme.typography.labelMedium.copy(lineHeight = 18.sp)
    val paused = status.action == PhasePresentation.Action.Resume
    val titleStyle = if (paused) style.copy(fontWeight = FontWeight.Bold) else style
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        val state = @Composable {
            BoxWithConstraints(Modifier.fillMaxWidth().testTag(STATUS_STATE).semantics(mergeDescendants = true) {
                device?.let { stateDescription = it }
                status.progress?.let { progressBarRangeInfo = ProgressBarRangeInfo(it.toFloat(), 0f..1f) }
            }) {
                val measure = androidx.compose.ui.text.rememberTextMeasurer()
                val tag = when {
                    status.isBusy -> Modifier.testTag(STATUS_BUSY)
                    !live -> Modifier.testTag(STATUS_ICON)
                    else -> Modifier
                }
                val detail = if (live && destination != null) {
                    listOfNotNull(status.stateDetail, destination).joinToString(" · ")
                } else status.detail
                val name = device?.let { " · $it" }.orEmpty()
                val titleWidth = measure.measure(status.title, titleStyle, softWrap = false).size.width
                val detailWidth = detail?.let { measure.measure(it, style, softWrap = false).size.width } ?: 0
                val gap = with(LocalDensity.current) { 8.dp.roundToPx() }
                val slack = with(LocalDensity.current) { 2.dp.roundToPx() }
                val titleSlot = minOf(titleWidth + slack, constraints.maxWidth)
                val room = constraints.maxWidth - titleSlot
                val inline = (!sideways || status.tint == PhaseTint.Problem || status.tint == PhaseTint.Attention) && detail != null && status.progress == null && detailWidth + gap + slack <= room
                val reserve = if (device != null && !sideways && maxWidth < 320.dp &&
                    (status.action == PhasePresentation.Action.Pause || status.action == PhasePresentation.Action.StopSpeaking)) {
                    val talking = PhasePresentation(com.arbelonson.ozen.core.PipelinePhase.Paused, null, false, pausedForSpeech = true)
                    val available = androidx.compose.ui.unit.Constraints(maxWidth = constraints.maxWidth)
                    val lines = listOfNotNull(talking.title, talking.detail).sumOf {
                        measure.measure(it, style, constraints = available).size.height
                    }
                    with(LocalDensity.current) { lines.toDp() }
                } else 0.dp
                Column(Modifier.fillMaxWidth().heightIn(min = reserve), horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(status.title, tag.width(with(LocalDensity.current) { titleSlot.toDp() }), color = tone, style = titleStyle, textAlign = TextAlign.Center)
                        if (inline) Text(detail.orEmpty(), Modifier.padding(start = 8.dp).width(with(LocalDensity.current) { (detailWidth + slack).toDp() }), color = tone, style = style)
                        val spare = room - if (inline) detailWidth + gap + slack else 0
                        if (device != null && spare > gap * 4) {
                            Text(name, Modifier.weight(1f, fill = false).clearAndSetSemantics {}, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                style = style, color = colors.onSurfaceVariant)
                        }
                    }
                    status.progress?.let { value ->
                        LinearProgressIndicator(
                            progress = { value.toFloat() }, color = colors.primary, trackColor = colors.outline,
                            modifier = Modifier.fillMaxWidth().clearAndSetSemantics {},
                        )
                    }
                    if (!inline && detail != null) Text(detail, Modifier.fillMaxWidth(), style = style, color = tone, textAlign = TextAlign.Center)
                }
            }
        }
        val action = @Composable {
            if (label == null) {
                Spacer(Modifier.height(STATUS_BUTTON_HEIGHT))
            } else {
                Button(
                    onClick = onTap,
                    colors = if (strong) ButtonDefaults.buttonColors() else ButtonDefaults.filledTonalButtonColors(),
                    shape = MaterialTheme.shapes.medium, elevation = null, contentPadding = PaddingValues(horizontal = 6.dp),
                    modifier = Modifier.fillMaxWidth().heightIn(min = STATUS_BUTTON_HEIGHT).testTag(STATUS_BUTTON).semantics {
                        stateDescription = status.title
                        if (spoken != null && spoken != label) contentDescription = spokenWithLabel(label, spoken)
                    },
                ) {
                    WholeWordsText(
                        label, MaterialTheme.typography.titleMedium.copy(fontWeight = if (strong) FontWeight.Bold else FontWeight.SemiBold),
                        LocalContentColor.current, textAlign = TextAlign.Center,
                    )
                }
            }
        }
        val wide = sideways && tools != null
        val explain = paused || status.isBusy || status.tint == PhaseTint.Problem || status.tint == PhaseTint.Attention
        val buttons = @Composable {
            if (wide && tools != null) {
                Row(verticalAlignment = if (paused) Alignment.Top else Alignment.CenterVertically) {
                    if (!explain) {
                        Box(Modifier.weight(0.18f)) { state() }
                        Spacer(Modifier.width(8.dp))
                    }
                    if (label != null) {
                        Box(Modifier.weight(if (explain) 0.26f else 0.18f)) { action() }
                        Spacer(Modifier.width(8.dp))
                    }
                    Box(Modifier.weight(0.64f)) { tools() }
                }
            } else {
                action()
                if (tools != null) {
                    Spacer(Modifier.height(8.dp))
                    tools()
                }
            }
        }
        val gap = if (wide) 8.dp else 4.dp
        if (paused && visibleHeight != Dp.Infinity) {
            // Let the reason scroll below the controls before losing a button.
            Layout(content = {
                state()
                Column { buttons() }
            }) { children, constraints ->
                val reason = children[0].measure(constraints)
                val controls = children[1].measure(constraints)
                val space = gap.roundToPx()
                val height = reason.height + space + controls.height
                val controlsFirst = height > visibleHeight.roundToPx()
                layout(maxOf(reason.width, controls.width), height) {
                    reason.placeRelative(0, if (controlsFirst) controls.height + space else 0)
                    controls.placeRelative(0, if (controlsFirst) 0 else reason.height + space)
                }
            }
        } else {
            if (!wide || explain) {
                state()
                Spacer(Modifier.height(gap))
            }
            buttons()
        }
    }
}

internal val STATUS_BUTTON_HEIGHT = 60.dp
internal const val STATUS_BUTTON = "statusButton"
internal const val STATUS_STATE = "statusState"
internal const val STATUS_BUSY = "statusBusy"
internal const val STATUS_ICON = "statusIcon"
