package com.arbelonson.ozen

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextLayoutResult

@Composable
internal fun incomingWords(text: String, background: Color, layout: () -> TextLayoutResult?): Modifier {
    val previous = remember { StringBuilder() }
    val start = remember(text) { text.commonPrefixWith(previous.toString()).length }
    val fade = remember(text) { Animatable(0.38f) }
    LaunchedEffect(text) {
        previous.clear().append(text)
        fade.animateTo(0f, tween(180))
    }
    return Modifier.drawWithContent {
        drawContent()
        val alpha = fade.value
        if (alpha > 0f && start < text.length) {
            val result = layout() ?: return@drawWithContent
            if (result.layoutInput.text.text == text) {
                drawPath(result.getPathForRange(start, text.length), background, alpha = alpha)
            }
        }
    }
}
