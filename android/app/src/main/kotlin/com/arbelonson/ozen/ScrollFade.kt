package com.arbelonson.ozen

import androidx.compose.foundation.ScrollState
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

internal val DefaultScrollFade = 56.dp

internal fun Modifier.fadeWhenMoreBelow(scroll: ScrollState, fadeHeight: Dp = DefaultScrollFade): Modifier =
    drawWithCache {
        onDrawWithContent {
            drawContent()
            if (scroll.canScrollForward && fadeHeight > 0.dp) {
                val edge = 2.dp.toPx()
                drawRect(Color.Gray, androidx.compose.ui.geometry.Offset(0f, size.height - edge), androidx.compose.ui.geometry.Size(size.width, edge))
            }
        }
    }
