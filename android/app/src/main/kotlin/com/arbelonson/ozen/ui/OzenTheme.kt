package com.arbelonson.ozen.ui

import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.OzenTypography

object OzenSpacing {
    val Page = 16.dp
    val Unit = 8.dp
    val Section = 24.dp
    val MinTouch = 48.dp
}

object OzenShapes {
    val Material = Shapes(
        extraSmall = RoundedCornerShape(4.dp),
        small = RoundedCornerShape(8.dp),
        medium = RoundedCornerShape(12.dp),
        large = RoundedCornerShape(22.dp),
        extraLarge = RoundedCornerShape(28.dp),
    )
}

internal val LocalOzenHighContrast = compositionLocalOf { false }

@Composable
fun OzenTheme(dark: Boolean, highContrast: Boolean = false, content: @Composable () -> Unit) {
    CompositionLocalProvider(LocalOzenHighContrast provides highContrast) {
        MaterialTheme(
            colorScheme = OzenColors.scheme(dark, highContrast),
            typography = OzenTypography.of(MaterialTheme.typography),
            shapes = OzenShapes.Material,
            content = content,
        )
    }
}
