package com.arbelonson.ozen

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.tr

@Composable
internal fun NotSpokenNotice(color: Color, onTryAgain: () -> Unit, modifier: Modifier = Modifier) {
    Column(modifier) {
        Text(tr("לא הושמע.", "Not spoken."), color = color, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        TextButton(onClick = onTryAgain, modifier = Modifier.heightIn(min = 48.dp)) {
            Text(tr("נסו שוב", "Try again"), color = color)
        }
    }
}
