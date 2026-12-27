package com.arbelonson.ozen

import androidx.compose.foundation.ScrollState
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.dp

internal fun Modifier.fadeWhenMoreBelow(scroll: ScrollState): Modifier =
    graphicsLayer {
        compositingStrategy = if (scroll.canScrollForward) CompositingStrategy.Offscreen else CompositingStrategy.Auto
    }.drawWithCache {
        val fade = minOf(56.dp.toPx(), size.height / 4)
        val shade = Brush.verticalGradient(listOf(Color.Black, Color.Transparent), startY = size.height - fade, endY = size.height)
        onDrawWithContent {
            drawContent()
            if (scroll.canScrollForward && fade > 0f) {
                drawRect(shade, blendMode = BlendMode.DstIn)
            }
        }
    }
