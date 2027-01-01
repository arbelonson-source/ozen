package com.arbelonson.ozen

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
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

@Composable
internal fun StatusLine(
    status: PhasePresentation,
    look: CaptionTheme,
    live: Boolean,
    input: AudioInputDescriptor? = null,
    compact: Boolean = false,
    available: Dp = Dp.Infinity,
    onTap: () -> Unit,
) {
    onScreenPartComposed?.invoke("status line")
    val colors = MaterialTheme.colorScheme
    val strong = LocalStrongButtons.current
    val tone = when (status.tint) {
        PhaseTint.Problem -> colors.error
        PhaseTint.Attention -> OzenColors.statusWarn(!look.isLight)
        else -> colors.onSurfaceVariant
    }
    val spoken = statusAction(status.action)?.first
    val label = when (status.action) {
        PhasePresentation.Action.Start -> tr("התחלה", "Start")
        PhasePresentation.Action.Resume -> tr("המשך", "Resume")
        PhasePresentation.Action.Pause -> tr("השהיה", "Pause")
        else -> spoken
    }
    val device = input?.takeUnless { it.portType == AudioPortType.BuiltInMic }?.portName
    val style = MaterialTheme.typography.labelMedium.copy(lineHeight = 18.sp)
    val measurer = androidx.compose.ui.text.rememberTextMeasurer()
    val linePixels = measurer.measure("Ag", style, softWrap = false).size.height
    val height = with(LocalDensity.current) {
        maxOf(linePixels.toDp(), style.lineHeight.toDp(), style.fontSize.toDp() * 1.4f) * 2 + if (compact) 2.dp else 6.dp
    }
    val stateHeight = minOf(height, (available - STATUS_BUTTON_HEIGHT - 6.dp).coerceAtLeast(0.dp))
    Column(Modifier.fillMaxWidth().padding(horizontal = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        key(status.title, status.detail, device) {
            Column(
                Modifier.fillMaxWidth().height(stateHeight).verticalScroll(rememberScrollState())
                    .testTag(STATUS_STATE).semantics(mergeDescendants = true) {
                        status.progress?.let { progressBarRangeInfo = ProgressBarRangeInfo(it.toFloat(), 0f..1f) }
                    },
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
            ) {
                val tag = when {
                    status.isBusy -> Modifier.testTag(STATUS_BUSY)
                    !live -> Modifier.testTag(STATUS_ICON)
                    else -> Modifier
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(status.title, tag.weight(1f, fill = false), color = tone, style = style, textAlign = TextAlign.Center)
                    if (device != null) Text(" · $device", Modifier.weight(1f, fill = false), maxLines = 1, overflow = TextOverflow.Ellipsis, style = style, color = colors.onSurfaceVariant)
                }
                status.progress?.let { value ->
                    LinearProgressIndicator(
                        progress = { value.toFloat() }, color = colors.primary, trackColor = colors.outline,
                        modifier = Modifier.fillMaxWidth().clearAndSetSemantics {},
                    )
                }
                status.detail?.let { Text(it, style = style, color = colors.onSurfaceVariant, textAlign = TextAlign.Center) }
            }
        }
        Spacer(Modifier.height(4.dp))
        if (label == null) {
            Spacer(Modifier.height(STATUS_BUTTON_HEIGHT))
        } else {
            Button(
                onClick = onTap,
                colors = if (strong) ButtonDefaults.buttonColors() else ButtonDefaults.filledTonalButtonColors(),
                shape = MaterialTheme.shapes.medium, elevation = null, contentPadding = PaddingValues(horizontal = 6.dp),
                modifier = Modifier.fillMaxWidth().heightIn(min = STATUS_BUTTON_HEIGHT).testTag(STATUS_BUTTON).semantics {
                    stateDescription = status.title
                    if (spoken != null && spoken != label) contentDescription = spoken
                },
            ) {
                WholeWordsText(
                    label, MaterialTheme.typography.titleMedium.copy(fontWeight = if (strong) FontWeight.Bold else FontWeight.SemiBold),
                    LocalContentColor.current, textAlign = TextAlign.Center,
                )
            }
        }
    }
}

internal val STATUS_BUTTON_HEIGHT = 60.dp
internal const val STATUS_BUTTON = "statusButton"
internal const val STATUS_STATE = "statusState"
internal const val STATUS_BUSY = "statusBusy"
internal const val STATUS_ICON = "statusIcon"
