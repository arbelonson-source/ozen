package com.arbelonson.ozen.ui

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp

/**
 * One row inside a SettingsGroup: optional leading [icon] (24 dp, primary tint), [title],
 * optional [subtitle], and a [trailing] slot (Switch, value text, Chevron()). With [onClick]
 * the whole row is a 48 dp+ touch target. Rows with icons want SettingsGroup(dividerInset = 56.dp).
 */
@Composable
fun SettingRow(
    title: String,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    subtitle: String? = null,
    onClick: (() -> Unit)? = null,
    enabled: Boolean = true,
    onClickLabel: String? = null,
    trailing: (@Composable () -> Unit)? = null,
) {
    RowLayout(
        modifier.then(if (onClick != null) Modifier.clickable(enabled = enabled, role = Role.Button, onClickLabel = onClickLabel, onClick = onClick) else Modifier),
        title, icon, subtitle, enabled, trailing,
    )
}

/** A row with a Switch at the end; the whole row toggles and is announced as a switch. */
@Composable
fun SettingSwitchRow(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    subtitle: String? = null,
    enabled: Boolean = true,
) {
    RowLayout(
        modifier.toggleable(value = checked, enabled = enabled, role = Role.Switch, onValueChange = onCheckedChange),
        title, icon, subtitle, enabled,
    ) { Switch(checked = checked, onCheckedChange = null, enabled = enabled) }
}

/** Mirrored chevron for rows that open another screen. */
@Composable
fun Chevron() {
    Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
}

/** Grey value text, optionally followed by a Chevron, for a SettingRow trailing slot. */
@Composable
fun TrailingValue(text: String, chevron: Boolean = true) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (chevron) Chevron()
    }
}

@Composable
private fun RowLayout(
    modifier: Modifier,
    title: String,
    icon: ImageVector?,
    subtitle: String?,
    enabled: Boolean,
    trailing: (@Composable () -> Unit)? = null,
) {
    Layout(
        content = {
            if (icon != null) Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.layoutId("icon"))
            Column(Modifier.layoutId("title")) {
                Text(title, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurface)
                if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            if (trailing != null) Box(Modifier.layoutId("trailing")) { trailing() }
        },
        modifier = modifier.fillMaxWidth().heightIn(min = 56.dp).alpha(if (enabled) 1f else 0.5f).padding(horizontal = 16.dp, vertical = 8.dp),
    ) { measurables, constraints ->
        val gap = 16.dp.roundToPx()
        val iconM = measurables.firstOrNull { it.layoutId == "icon" }
        val titleM = measurables.first { it.layoutId == "title" }
        val trailingM = measurables.firstOrNull { it.layoutId == "trailing" }
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val iconP = iconM?.measure(loose)
        val titleStart = if (iconP != null) iconP.width + gap else 0
        val contentWidth = (constraints.maxWidth - titleStart).coerceAtLeast(0)
        val titleFloor = titleM.minIntrinsicWidth(constraints.maxHeight).coerceAtMost(contentWidth)
        val trailingWidth = (contentWidth - titleFloor - gap).coerceAtLeast(0)
        // Give controls and long translated values their own line when neither can fit beside the title.
        val stacked = trailingM != null && trailingM.maxIntrinsicWidth(constraints.maxHeight) > trailingWidth
        val trailingP = trailingM?.measure(loose.copy(maxWidth = if (stacked) contentWidth else trailingWidth))
        val titleWidth = if (stacked || trailingP == null) contentWidth else contentWidth - trailingP.width - gap
        val titleP = titleM.measure(loose.copy(maxWidth = titleWidth.coerceAtLeast(0)))
        val titleHeight = maxOf(titleP.height, iconP?.height ?: 0)
        val trailingHeight = trailingP?.height ?: 0
        val stackGap = 8.dp.roundToPx()
        val contentHeight = if (stacked) titleHeight + stackGap + trailingHeight else maxOf(titleHeight, trailingHeight)
        val height = contentHeight.coerceAtLeast(constraints.minHeight)
        layout(constraints.maxWidth, height) {
            val top = (height - contentHeight) / 2
            val firstLineHeight = if (stacked) titleHeight else contentHeight
            iconP?.placeRelative(0, top + (firstLineHeight - iconP.height) / 2)
            titleP.placeRelative(titleStart, top + (firstLineHeight - titleP.height) / 2)
            if (trailingP != null) {
                val y = if (stacked) top + titleHeight + stackGap else top + (contentHeight - trailingHeight) / 2
                trailingP.placeRelative(constraints.maxWidth - trailingP.width, y)
            }
        }
    }
}
