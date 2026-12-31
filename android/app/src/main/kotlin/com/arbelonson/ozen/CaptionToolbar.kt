package com.arbelonson.ozen

import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Box
import androidx.compose.ui.Alignment
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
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
    val listening: PhasePresentation? = null,
    val selected: Boolean = false,
    val alternateLabel: String? = null,
)

@Composable
internal fun CaptionToolbar(
    input: AudioInputDescriptor?,
    speaking: Boolean,
    status: PhasePresentation?,
    level: () -> Float,
    onHistory: () -> Unit,
    onMicrophone: () -> Unit,
    onSay: () -> Unit,
    onStatus: () -> Unit,
    onSettings: () -> Unit,
) {
    val microphone = input?.let(::inputShortName)?.takeIf { it.length <= 12 } ?: tr("מיקרופון", "Microphone")
    val choose = tr("בחירת מיקרופון", "Choose microphone")
    val say = if (speaking) tr("עצירת הדיבור", "Stop speaking") else tr("להגיד משהו בקול", "Say something out loud")
    val sayLabel = tr("להגיד", "Say")
    val stopLabel = tr("עצירה", "Stop")
    val tools = listOfNotNull(
        CaptionTool(Icons.Rounded.Settings, tr("הגדרות", "Settings"), onSettings),
        CaptionTool(
            if (speaking) Icons.Rounded.Stop else Icons.Rounded.Keyboard,
            if (speaking) stopLabel else sayLabel,
            onSay,
            Modifier.semantics { contentDescription = say },
            selected = speaking,
            alternateLabel = if (speaking) sayLabel else stopLabel,
        ),
        status?.let { CaptionTool(it.icon, it.title, onStatus, listening = it) },
        CaptionTool(Icons.Rounded.History, tr("היסטוריה", "History"), onHistory),
        CaptionTool(
            Icons.Rounded.Mic, microphone, onMicrophone,
            Modifier.semantics {
                contentDescription = choose
                stateDescription = input?.portName ?: ""
            },
        ),
    )
    val density = LocalDensity.current
    val minimum = with(density) { 60.dp.roundToPx() }
    val padding = with(density) { 2 * ToolbarLabelPadding.roundToPx() }
    val measurer = rememberTextMeasurer(cacheSize = 16)
    val style = MaterialTheme.typography.labelMedium
    val compact = style.copy(fontSize = ToolbarLabelMinimum)
    fun width(tool: CaptionTool, textStyle: TextStyle): Int {
        fun measure(label: String) = measurer.measure(label, textStyle, softWrap = false).size.width
        return maxOf(minimum, maxOf(measure(tool.label), tool.alternateLabel?.let(::measure) ?: 0) + padding)
    }
    val sizes = tools.map {
        if (it.listening != null) return@map with(density) { ListeningDiameter.roundToPx().let { size -> size..size } }
        val smallest = width(it, compact)
        smallest..maxOf(smallest, width(it, style))
    }
    BoxWithConstraints(Modifier.fillMaxWidth().padding(horizontal = OzenSpacing.Unit / 2).padding(bottom = 4.dp)) {
        val room = constraints.maxWidth
        val wing = if (status == null) 0 else (room - sizes[2].first) / 2
        val rows = if (status != null && sizes.take(2).sumOf { it.first } <= wing && sizes.takeLast(2).sumOf { it.first } <= wing) {
            listOf(captionRowWidths(wing, sizes.take(2)) + (room - 2 * wing) + captionRowWidths(wing, sizes.takeLast(2)))
        } else captionToolRows(room, sizes)
        Column {
            var next = 0
            for (widths in rows) {
                val start = next
                next += widths.size
                Row(verticalAlignment = Alignment.CenterVertically) {
                    widths.forEachIndexed { index, pixels ->
                        val tool = tools[start + index]
                        val slot = with(density) { pixels.toDp() }
                        if (tool.listening != null) {
                            Box(Modifier.width(slot), contentAlignment = Alignment.Center) {
                                ListeningControl(tool.listening, level, tool.onClick)
                            }
                        } else ToolbarButton(
                            tool.icon, tool.label, tool.onClick, Modifier.width(slot).then(tool.modifier),
                            selected = tool.selected, compact = rows.size > 1,
                            alternateLabel = tool.alternateLabel,
                        )
                    }
                }
            }
        }
    }
}

// If four fit, prefer three then two so History and Microphone stay together.
internal fun captionToolColumns(room: Int, sizes: List<IntRange>): Int =
    listOf(5, 3, 2).firstOrNull { count -> sizes.chunked(count).all { row -> row.sumOf { it.first } <= room } } ?: 1

internal fun captionToolRows(room: Int, sizes: List<IntRange>): List<List<Int>> {
    val columns = captionToolColumns(room, sizes)
    if (columns == 5) return listOf(captionRowWidths(room, sizes))
    if (columns == 3) {
        // Move the centre action down if that saves shrinking the first three labels.
        val moveCenter = sizes.take(3).sumOf { it.last } > room && sizes.drop(2).sumOf { it.last } <= room
        val split = if (moveCenter) 2 else 3
        return listOf(captionRowWidths(room, sizes.take(split)), captionRowWidths(room, sizes.drop(split)))
    }

    // A long microphone name can rule out a fixed grid. Pack from the end
    // to keep History and Microphone together and leave more room for captions.
    val rows = mutableListOf<List<Int>>()
    var end = sizes.size
    while (end > 0) {
        var start = end - 1
        var spare = room - sizes[start].first
        while (start > 0 && end - start < 3 && sizes[start - 1].first <= spare) {
            start--
            spare -= sizes[start].first
        }
        rows.add(0, captionRowWidths(room, sizes.subList(start, end)))
        end = start
    }
    return rows
}

// Space icons evenly wherever possible. Only a label wider than an equal
// share needs its own width. In a tight row preserve every readable minimum.
private fun captionRowWidths(room: Int, row: List<IntRange>): List<Int> {
    if (row.sumOf { it.last } > room) return captionToolWidths(room, row)
    var remaining = room
    val widths = IntArray(row.size)
    row.indices.sortedByDescending { row[it].last }.forEachIndexed { placed, index ->
        val slot = maxOf(row[index].last, remaining / (row.size - placed))
        widths[index] = slot
        remaining -= slot
    }
    return widths.asList()
}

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
