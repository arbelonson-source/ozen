package com.arbelonson.ozen

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Star
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

@Composable
internal fun fieldDirection() = if (LocalLayoutDirection.current == LayoutDirection.Rtl) TextDirection.ContentOrRtl else TextDirection.ContentOrLtr

@Composable
internal fun replyStyle() = MaterialTheme.typography.titleLarge.copy(
    fontSize = 26.sp, lineHeight = 33.sp, fontWeight = FontWeight.Medium, textDirection = fieldDirection(),
)

@Composable
internal fun PhraseTiles(phrases: List<String>, canSay: (String) -> Boolean, play: String, speak: (String) -> Unit) {
    val colors = MaterialTheme.colorScheme
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val columns = if (maxWidth >= 294.dp * LocalDensity.current.fontScale) 2 else 1
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            for (pair in phrases.chunked(columns)) {
                Row(Modifier.fillMaxWidth().height(IntrinsicSize.Max), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    for (phrase in pair) {
                        val enabled = canSay(phrase)
                        Surface(Modifier.weight(1f).fillMaxHeight(), shape = RoundedCornerShape(18.dp), color = colors.surfaceContainer) {
                            Column(
                                Modifier.clickable(enabled = enabled, onClickLabel = play, role = Role.Button) { speak(phrase) }
                                    .heightIn(min = 68.dp).padding(12.dp),
                                verticalArrangement = Arrangement.Center,
                                horizontalAlignment = Alignment.CenterHorizontally,
                            ) {
                                Text(phrase, style = MaterialTheme.typography.bodyLarge.copy(textDirection = TextDirection.Content),
                                    textAlign = TextAlign.Center, fontWeight = FontWeight.Medium,
                                    color = if (enabled) colors.onSurface else colors.onSurfaceVariant)
                            }
                        }
                    }
                    if (pair.size < columns) Spacer(Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
internal fun ConversationHeading(row: ConversationRow) {
    val soft = MaterialTheme.colorScheme.onSurfaceVariant
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(Modifier.weight(1f)) {
            (row.title ?: row.speakers)?.let { Text(it, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.Bold) }
            if (row.title != null && row.speakers != null) Text(row.speakers, style = MaterialTheme.typography.bodyMedium, color = soft)
        }
        row.starredSpoken?.let { spoken ->
            Row(Modifier.clearAndSetSemantics { contentDescription = spoken }, verticalAlignment = Alignment.CenterVertically) {
                Icon(Icons.Rounded.Star, null, Modifier.size(17.dp), tint = starColour())
                Text("${row.starred}", style = MaterialTheme.typography.labelLarge)
            }
        }
        Text(row.time, style = MaterialTheme.typography.bodyMedium, color = soft)
    }
}
