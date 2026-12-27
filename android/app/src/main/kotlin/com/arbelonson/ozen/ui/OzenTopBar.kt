package com.arbelonson.ozen.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.tr

val NoActions: @Composable RowScope.() -> Unit = {}

/**
 * Back sits above the title. On a top-level page the actions fit beside
 * the title or wrap below it. [onBack] and a [closeLabel] of
 * "Back" use a mirrored arrow at the start of the row.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun OzenTopBar(
    title: String,
    modifier: Modifier = Modifier,
    onBack: (() -> Unit)? = null,
    onClose: (() -> Unit)? = null,
    closeLabel: String = tr("סיום", "Done"),
    actions: @Composable RowScope.() -> Unit = NoActions,
    insets: Boolean = true,
) {
    val backLabel = tr("חזרה", "Back")
    val back = onBack ?: onClose.takeIf { closeLabel == backLabel }
    val closeAction = onClose.takeIf { back == null || onBack != null }
    Surface(modifier.fillMaxWidth(), color = MaterialTheme.colorScheme.surface) {
        if (back == null) {
            BesideOrUnder(
                gap = if (closeAction != null || actions !== NoActions) 8.dp else 0.dp,
                modifier = Modifier.then(if (insets) Modifier.windowInsetsPadding(TopAppBarDefaults.windowInsets) else Modifier)
                    .fillMaxWidth().heightIn(min = 64.dp).padding(start = 16.dp, end = 4.dp),
                start = {
                    Text(
                        title,
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.Medium,
                        color = MaterialTheme.colorScheme.onSurface,
                        modifier = Modifier.padding(vertical = 8.dp).semantics { heading() },
                    )
                },
                end = {
                    FlowRow(horizontalArrangement = Arrangement.End) {
                        if (actions !== NoActions) Row(content = actions)
                        if (closeAction != null) {
                            TextButton(onClick = closeAction, modifier = Modifier.heightIn(min = OzenSpacing.MinTouch)) { Text(closeLabel) }
                        }
                    }
                },
                underAtEnd = true,
            )
            return@Surface
        }
        Column(Modifier.then(if (insets) Modifier.windowInsetsPadding(TopAppBarDefaults.windowInsets) else Modifier).padding(horizontal = 4.dp)) {
            Row(Modifier.fillMaxWidth().heightIn(min = 56.dp), verticalAlignment = Alignment.CenterVertically) {
                TextButton(onClick = back, modifier = Modifier.heightIn(min = OzenSpacing.MinTouch)) {
                    Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = null, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.width(8.dp))
                    Text(backLabel, style = MaterialTheme.typography.labelLarge)
                }
                Spacer(Modifier.weight(1f))
                actions()
                if (closeAction != null) {
                    TextButton(onClick = closeAction, modifier = Modifier.heightIn(min = OzenSpacing.MinTouch)) { Text(closeLabel) }
                }
            }
            Text(
                title,
                style = MaterialTheme.typography.titleLarge,
                fontWeight = FontWeight.Medium,
                color = MaterialTheme.colorScheme.onSurface,
                modifier = Modifier.padding(start = 12.dp, end = 12.dp, bottom = 12.dp).semantics { heading() },
            )
        }
    }
}

@Composable
internal fun BesideOrUnder(start: @Composable () -> Unit, end: @Composable () -> Unit, underAtEnd: Boolean, modifier: Modifier = Modifier, gap: Dp = 0.dp) {
    Layout(contents = listOf(start, end), modifier = modifier) { (starts, ends), constraints ->
        val first = starts.single()
        val second = ends.single()
        val width = constraints.maxWidth
        val space = gap.roundToPx()
        if (first.minIntrinsicWidth(Constraints.Infinity) + space + second.maxIntrinsicWidth(Constraints.Infinity) <= width) {
            val after = second.measure(Constraints(maxWidth = width))
            val before = first.measure(Constraints(maxWidth = width - after.width - space))
            val height = maxOf(before.height, after.height, constraints.minHeight)
            layout(width, height) {
                before.placeRelative(0, (height - before.height) / 2)
                after.placeRelative(width - after.width, (height - after.height) / 2)
            }
        } else {
            val above = first.measure(Constraints(maxWidth = width))
            val below = second.measure(Constraints(maxWidth = width))
            layout(width, maxOf(above.height + below.height, constraints.minHeight)) {
                above.placeRelative(0, 0)
                below.placeRelative(if (underAtEnd) width - below.width else 0, above.height)
            }
        }
    }
}
