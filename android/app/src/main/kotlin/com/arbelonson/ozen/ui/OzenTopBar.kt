package com.arbelonson.ozen.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.IntrinsicSize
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
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.TextButton
import com.arbelonson.ozen.core.tr

val NoActions: @Composable RowScope.() -> Unit = {}

/**
 * Keep the heading below Back on nested pages. If the actions cannot
 * share a line with Back or the main heading, give them the full width.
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
        Column(if (insets) Modifier.windowInsetsPadding(TopAppBarDefaults.windowInsets) else Modifier) {
            BesideOrUnder(
                modifier = Modifier.fillMaxWidth()
                    .heightIn(min = if (back == null) 64.dp else 56.dp)
                    .padding(horizontal = 16.dp),
                gap = OzenSpacing.Unit,
                start = {
                    if (back == null) {
                        TopBarTitle(title, Modifier.padding(vertical = OzenSpacing.Unit))
                    } else {
                        TextButton(onClick = back, modifier = Modifier.width(IntrinsicSize.Max)) {
                            Icon(Icons.AutoMirrored.Rounded.ArrowBack, contentDescription = null, modifier = Modifier.size(20.dp))
                            Spacer(Modifier.width(OzenSpacing.Unit))
                            Text(backLabel)
                        }
                    }
                },
                end = {
                    FlowRow(
                        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.End),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                        itemVerticalAlignment = Alignment.CenterVertically,
                    ) {
                        actions()
                        if (closeAction != null) TextButton(onClick = closeAction) { Text(closeLabel) }
                    }
                },
                underAtEnd = true,
            )
            if (back != null) {
                TopBarTitle(title, Modifier.padding(start = OzenSpacing.Page, end = OzenSpacing.Page, bottom = 12.dp))
            }
        }
    }
}

@Composable
private fun TopBarTitle(title: String, modifier: Modifier) {
    Text(
        title,
        style = MaterialTheme.typography.titleLarge.copy(lineBreak = LineBreak.Heading),
        fontWeight = FontWeight.Medium,
        color = MaterialTheme.colorScheme.onSurface,
        modifier = modifier.semantics { heading() },
    )
}

@Composable
internal fun BesideOrUnder(start: @Composable () -> Unit, end: @Composable () -> Unit, underAtEnd: Boolean, modifier: Modifier = Modifier, gap: Dp = 0.dp) {
    Layout(contents = listOf(start, end), modifier = modifier) { (starts, ends), constraints ->
        val first = starts.single()
        val second = ends.single()
        val width = constraints.maxWidth
        val full = Constraints(maxWidth = width)
        val requested = second.maxIntrinsicWidth(Constraints.Infinity)
        val after = second.measure(full)
        val space = if (after.width == 0) 0 else gap.roundToPx()
        // An icon's tap target can be wider than its intrinsic size.
        val room = width - space - maxOf(requested, after.width)
        if (first.minIntrinsicWidth(Constraints.Infinity) <= room) {
            val before = first.measure(Constraints(maxWidth = width - after.width - space))
            val height = maxOf(before.height, after.height, constraints.minHeight)
            layout(width, height) {
                before.placeRelative(0, (height - before.height) / 2)
                after.placeRelative(width - after.width, (height - after.height) / 2)
            }
        } else {
            val above = first.measure(full)
            layout(width, maxOf(above.height + after.height, constraints.minHeight)) {
                above.placeRelative(0, 0)
                after.placeRelative(if (underAtEnd) width - after.width else 0, above.height)
            }
        }
    }
}
