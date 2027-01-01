package com.arbelonson.ozen.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.foundation.layout.heightIn
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp

private val ButtonPadding = PaddingValues(horizontal = 24.dp, vertical = 12.dp)

@Composable
fun PrimaryButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, icon: ImageVector? = null, enabled: Boolean = true) {
    ActionButton(text, onClick, modifier, enabled, tonal = false)
}

@Composable
fun TonalButton(text: String, onClick: () -> Unit, modifier: Modifier = Modifier, icon: ImageVector? = null, enabled: Boolean = true) {
    ActionButton(text, onClick, modifier, enabled, tonal = true)
}

@Composable
private fun ActionButton(text: String, onClick: () -> Unit, modifier: Modifier, enabled: Boolean, tonal: Boolean) {
    val strong = LocalStrongButtons.current
    val colors = when {
        !tonal -> ButtonDefaults.buttonColors()
        strong -> ButtonDefaults.textButtonColors()
        LocalInGroup.current -> ButtonDefaults.filledTonalButtonColors(containerColor = MaterialTheme.colorScheme.surface)
        else -> ButtonDefaults.filledTonalButtonColors()
    }
    Button(
        onClick, modifier.heightIn(min = 56.dp), enabled = enabled, colors = colors,
        border = if (tonal && strong) BorderStroke(2.dp, if (enabled) MaterialTheme.colorScheme.onSurface else MaterialTheme.colorScheme.outline) else null,
        shape = MaterialTheme.shapes.medium, contentPadding = ButtonPadding, elevation = null,
    ) {
        Text(text, style = MaterialTheme.typography.labelLarge, fontWeight = if (strong) FontWeight.Bold else FontWeight.SemiBold)
    }
}
