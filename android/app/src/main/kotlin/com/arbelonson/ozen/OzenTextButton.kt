package com.arbelonson.ozen

import androidx.compose.foundation.BorderStroke
import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.text.font.FontWeight
import com.arbelonson.ozen.ui.LocalStrongButtons
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.ProvideTextStyle
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.ui.OzenSpacing

internal val TextButtonShape: Shape = RoundedCornerShape(12.dp)
private val ButtonLabel = TextStyle(textAlign = TextAlign.Center, lineBreak = LineBreak.Heading)

@Composable
internal fun TextButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    contentPadding: PaddingValues = ButtonDefaults.TextButtonContentPadding,
    content: @Composable RowScope.() -> Unit,
) = androidx.compose.material3.TextButton(
    onClick = onClick,
    modifier = modifier.heightIn(min = OzenSpacing.MinTouch),
    enabled = enabled,
    colors = ButtonDefaults.textButtonColors(
        containerColor = if (com.arbelonson.ozen.ui.LocalInGroup.current) MaterialTheme.colorScheme.surface else MaterialTheme.colorScheme.secondaryContainer,
        disabledContainerColor = MaterialTheme.colorScheme.secondaryContainer,
    ),
    shape = TextButtonShape,
    border = if (LocalStrongButtons.current) BorderStroke(2.dp, if (enabled) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.outline) else null,
    contentPadding = contentPadding,
) {
    ProvideTextStyle(if (LocalStrongButtons.current) ButtonLabel.copy(fontWeight = FontWeight.Bold) else ButtonLabel) { content() }
}

internal fun spokenWithLabel(label: String, spoken: String) =
    if (spoken.contains(label, ignoreCase = true)) spoken else "$label. $spoken"
