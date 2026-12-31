package com.arbelonson.ozen

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.width
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.tr

@Composable
internal fun CaptionStatusRow(
    status: PhasePresentation,
    look: CaptionTheme,
    live: Boolean,
    central: Boolean,
    onTap: () -> Unit,
    onClear: (() -> Unit)?,
    inlineLevel: (() -> Float)? = null,
) {
    BoxWithConstraints(Modifier.padding(horizontal = 8.dp)) {
        val centered = central && inlineLevel == null && onClear != null && status.stateDetail == null &&
            maxWidth >= 300.dp * LocalDensity.current.fontScale
        val side = if (centered) Modifier.width(80.dp) else Modifier.widthIn(min = 60.dp, max = 128.dp)
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (centered) Spacer(side)
            Box(Modifier.weight(1f)) {
                StatusLine(status, look, live, stateOnly = central, onTap = onTap)
            }
            if (inlineLevel != null) ListeningControl(status, inlineLevel, onTap)
            if (onClear != null) {
                TextButton(onClick = onClear, modifier = side.heightIn(min = 48.dp)) {
                    Text(tr("ניקוי", "Clear"), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}
