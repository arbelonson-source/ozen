package com.arbelonson.ozen.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.border
import androidx.compose.ui.text.font.FontWeight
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
internal val ToolbarLabelPadding = 8.dp

@Composable
internal fun toolbarStyle() = MaterialTheme.typography.bodyLarge.copy(
    fontWeight = if (LocalStrongButtons.current) FontWeight.Bold else FontWeight.Normal,
)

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
    val strong = LocalStrongButtons.current
    val target = if (selected) 1f else 0f
    val progress = if (ReducedMotion.isOn()) target else animateFloatAsState(target, tween(160), label = "Stop").value
    val frame = Modifier.padding(horizontal = 4.dp).then(
        if (strong) Modifier.border(2.dp, if (enabled) colors.onSurface else colors.outline, MaterialTheme.shapes.medium)
        else Modifier.background(colors.surfaceContainer, MaterialTheme.shapes.medium)
    )
    Column(
        modifier
            .defaultMinSize(minWidth = 60.dp, minHeight = 60.dp)
            .clip(MaterialTheme.shapes.medium)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .then(if (selected) Modifier.semantics { this.selected = true } else Modifier)
            .then(frame)
            .drawBehind {
                if (selected && enabled) {
                    val inset = size.width * 0.08f * (1f - progress)
                    drawRoundRect(
                        colors.primary, Offset(inset, 0f), Size(size.width - inset * 2, size.height),
                        CornerRadius(12.dp.toPx()),
                    )
                }
            }
            .padding(horizontal = ToolbarLabelPadding - 4.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        val style = toolbarStyle()
        @Composable
        fun Label(text: String, labelModifier: Modifier) = Text(
            text,
            modifier = if (selected) labelModifier.scale(0.86f + 0.14f * progress) else labelModifier,
            style = style,
            color = when {
                !enabled -> colors.onSurface.copy(alpha = 0.68f)
                selected -> colors.onPrimary
                else -> colors.onSurface
            },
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

@Composable
internal fun Modifier.wordFrame(enabled: Boolean = true): Modifier =
    if (enabled && LocalStrongButtons.current) border(2.dp, MaterialTheme.colorScheme.onSurface, MaterialTheme.shapes.medium) else this

@Composable
internal fun wordWeight(normal: FontWeight? = null): FontWeight? =
    if (LocalStrongButtons.current) FontWeight.Bold else normal
