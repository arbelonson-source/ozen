package com.arbelonson.ozen.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.scale
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.arbelonson.ozen.ReducedMotion

internal val ToolbarLabelMinimum = 13.sp
internal val ToolbarLabelPadding = 5.dp

@Composable
fun ToolbarButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    selected: Boolean = false,
    enabled: Boolean = true,
    compact: Boolean = false,
    alternateLabel: String? = null,
) {
    val colors = MaterialTheme.colorScheme
    val target = if (selected) 1f else 0f
    val progress = if (ReducedMotion.isOn()) target else animateFloatAsState(target, tween(160), label = "toolbar selection").value
    val selectionColor = if (enabled) colors.primary else colors.secondaryContainer
    val iconColor = when {
        selected -> if (enabled) colors.onPrimary else colors.onSecondaryContainer
        !enabled -> colors.onSurface.copy(alpha = 0.52f)
        else -> colors.onSurfaceVariant
    }
    Column(
        modifier
            .defaultMinSize(minWidth = OzenSpacing.MinTouch, minHeight = if (compact) 52.dp else 64.dp)
            .clip(MaterialTheme.shapes.medium)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .then(if (selected) Modifier.semantics { this.selected = true } else Modifier)
            .padding(horizontal = ToolbarLabelPadding, vertical = if (compact) 4.dp else OzenSpacing.Unit),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(if (compact) 2.dp else 4.dp, Alignment.CenterVertically),
    ) {
        Box(
            Modifier.size(width = 56.dp, height = if (compact) 22.dp else 32.dp)
                .drawBehind {
                    if (selected) {
                        val inset = (size.width - size.height).coerceAtLeast(0f) * (1f - progress) / 2f
                        drawRoundRect(
                            color = selectionColor,
                            topLeft = Offset(inset, 0f),
                            size = Size(size.width - 2f * inset, size.height),
                            cornerRadius = CornerRadius(size.height / 2f),
                        )
                    }
                },
            contentAlignment = Alignment.Center,
        ) {
            // Draw only the current action. Its symbol settles with the selection highlight.
            Icon(
                icon,
                contentDescription = null,
                modifier = Modifier.size(if (compact) 20.dp else 24.dp).scale(if (selected) 0.82f + 0.18f * progress else 1f),
                tint = iconColor,
            )
        }
        val style = MaterialTheme.typography.labelMedium
        @Composable
        fun Label(text: String, labelModifier: Modifier) = Text(
            text,
            modifier = labelModifier,
            style = style,
            color = if (enabled) lerp(colors.onSurface, colors.primary, progress) else colors.onSurface.copy(alpha = 0.68f),
            textAlign = TextAlign.Center,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            autoSize = if (style.fontSize > ToolbarLabelMinimum) TextAutoSize.StepBased(minFontSize = ToolbarLabelMinimum, maxFontSize = style.fontSize) else null,
        )
        if (alternateLabel == null) {
            Label(label, Modifier)
        } else {
            // Auto-sizing can give the two labels different line heights.
            // Measure both at the actual slot width, but only place the active one.
            Layout(content = {
                Label(label, Modifier)
                Label(alternateLabel, Modifier.clearAndSetSemantics {})
            }) { (active, alternate), constraints ->
                val visible = active.measure(constraints)
                val height = maxOf(visible.height, alternate.measure(constraints).height)
                layout(visible.width, height) {
                    visible.placeRelative(0, (height - visible.height) / 2)
                }
            }
        }
    }
}

@Composable
fun OzenBottomToolbar(modifier: Modifier = Modifier, content: @Composable RowScope.() -> Unit) {
    Surface(modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.surfaceContainer) {
        Row(
            Modifier.navigationBarsPadding().padding(horizontal = OzenSpacing.Unit, vertical = 4.dp),
            horizontalArrangement = Arrangement.SpaceEvenly,
            verticalAlignment = Alignment.Top,
            content = content,
        )
    }
}
