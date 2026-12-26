package com.arbelonson.ozen

import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.DeleteSweep
import androidx.compose.material.icons.rounded.History
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.ToolbarButton
import com.arbelonson.ozen.ui.ToolbarLabelMinimum
import com.arbelonson.ozen.ui.ToolbarLabelPadding

private data class CaptionTool(
    val icon: ImageVector,
    val label: String,
    val onClick: () -> Unit,
    val modifier: Modifier = Modifier,
    val enabled: Boolean = true,
    val selected: Boolean = false,
    val alternateLabel: String? = null,
)

@Composable
internal fun CaptionToolbar(
    input: AudioInputDescriptor?,
    speaking: Boolean,
    hasLines: Boolean,
    onHistory: () -> Unit,
    onMicrophone: () -> Unit,
    onSay: () -> Unit,
    onClear: () -> Unit,
    onSettings: () -> Unit,
) {
    val microphone = input?.let(::inputShortName)?.takeIf { it.length <= 12 } ?: tr("מיקרופון", "Microphone")
    val choose = tr("בחירת מיקרופון", "Choose microphone")
    val say = if (speaking) tr("עצירת הדיבור", "Stop speaking") else tr("להגיד משהו בקול", "Say something out loud")
    val sayLabel = tr("להגיד", "Say")
    val stopLabel = tr("עצירה", "Stop")
    val tools = listOf(
        CaptionTool(Icons.Rounded.History, tr("היסטוריה", "History"), onHistory),
        CaptionTool(
            Icons.Rounded.Mic, microphone, onMicrophone,
            Modifier.semantics {
                contentDescription = choose
                stateDescription = input?.portName ?: ""
            },
        ),
        // Reserve the wider of the two labels. Clear must not move under a
        // finger when the phone starts or finishes speaking.
        CaptionTool(
            if (speaking) Icons.Rounded.Stop else Icons.Rounded.Keyboard,
            if (speaking) stopLabel else sayLabel,
            onSay,
            Modifier.semantics { contentDescription = say },
            selected = speaking,
            alternateLabel = if (speaking) sayLabel else stopLabel,
        ),
        CaptionTool(Icons.Rounded.DeleteSweep, tr("ניקוי", "Clear"), onClear, enabled = hasLines),
        CaptionTool(Icons.Rounded.Settings, tr("הגדרות", "Settings"), onSettings),
    )
    val density = LocalDensity.current
    val minimum = with(density) { OzenSpacing.MinTouch.roundToPx() }
    val padding = with(density) { 2 * ToolbarLabelPadding.roundToPx() }
    val measurer = rememberTextMeasurer(cacheSize = 16)
    val style = MaterialTheme.typography.labelMedium
    val compact = style.copy(fontSize = ToolbarLabelMinimum)
    fun width(tool: CaptionTool, textStyle: TextStyle): Int {
        fun measure(label: String) = measurer.measure(label, textStyle, softWrap = false).size.width
        return maxOf(minimum, maxOf(measure(tool.label), tool.alternateLabel?.let(::measure) ?: 0) + padding)
    }
    val sizes = tools.map {
        val smallest = width(it, compact)
        smallest..maxOf(smallest, width(it, style))
    }
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = OzenSpacing.Unit / 2).padding(bottom = 4.dp)) {
        val room = constraints.maxWidth
        val columns = captionToolColumns(room, sizes)
        Column {
            for (start in tools.indices step columns) {
                val row = sizes.subList(start, minOf(start + columns, tools.size))
                val widths = captionToolWidths(room, row)
                Row {
                    widths.forEachIndexed { index, pixels ->
                        val tool = tools[start + index]
                        val slot = with(density) { pixels.toDp() }
                        ToolbarButton(
                            tool.icon, tool.label, tool.onClick, Modifier.width(slot).then(tool.modifier),
                            selected = tool.selected, enabled = tool.enabled, compact = columns < tools.size,
                        )
                    }
                }
            }
        }
    }
}

// If four fit, prefer three then two so Clear and Settings stay together.
internal fun captionToolColumns(room: Int, sizes: List<IntRange>): Int =
    listOf(5, 3, 2).firstOrNull { count -> sizes.chunked(count).all { row -> row.sumOf { it.first } <= room } } ?: 1

// A weight based on letter count let a long name shrink neighbouring targets
// below 48 dp. Give each its minimum readable width first, then share spare
// pixels by measured need. Once every label fits, share any surplus equally.
internal fun captionToolWidths(room: Int, sizes: List<IntRange>): List<Int> {
    if (sizes.size == 1) return listOf(room)
    var spare = room - sizes.sumOf { it.first }
    var demand = sizes.sumOf { it.last - it.first }
    return sizes.mapIndexed { index, size ->
        val wanted = size.last - size.first
        val extra = if (spare >= demand) {
            wanted + (spare - demand) / (sizes.size - index)
        } else {
            (spare.toLong() * wanted / demand).toInt()
        }
        spare -= extra
        demand -= wanted
        size.first + extra
    }
}
