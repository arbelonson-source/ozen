package com.arbelonson.ozen

import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.isSpecified

@Composable
internal fun WholeWordsText(text: String, style: TextStyle, color: Color, modifier: Modifier = Modifier, textAlign: TextAlign? = null) {
    val width = LocalWindowInfo.current.containerSize.width
    var step by remember(text, style.fontSize, width, LocalDensity.current) { mutableIntStateOf(0) }
    val shrunk = if (step > 0 && style.fontSize.isSpecified) {
        val factor = Math.pow(STEP.toDouble(), step.toDouble()).toFloat()
        style.copy(
            fontSize = style.fontSize * factor,
            lineHeight = if (style.lineHeight.isSpecified) style.lineHeight * factor else style.lineHeight,
        )
    } else {
        style
    }
    Text(
        text,
        modifier,
        color = color,
        style = shrunk,
        textAlign = textAlign ?: TextAlign.Unspecified,
        onTextLayout = { if (step < STEPS && it.breaksAWord()) step += 1 },
    )
}

internal fun TextLayoutResult.breaksAWord(): Boolean {
    val text = layoutInput.text.text
    return (0 until lineCount - 1).any { line -> splitsAWord(text, getLineEnd(line)) }
}

internal fun splitsAWord(text: String, end: Int): Boolean =
    end in 1 until text.length && !text[end - 1].isWhitespace() && !text[end].isWhitespace() && text[end - 1] !in WORD_JOINS &&
        !wrapsBetweenCharacters(text, end)

private fun wrapsBetweenCharacters(text: String, end: Int): Boolean {
    val before = Character.UnicodeScript.of(text.codePointBefore(end))
    val after = Character.UnicodeScript.of(text.codePointAt(end))
    return before in UNSPACED_SCRIPTS || after in UNSPACED_SCRIPTS
}

private val UNSPACED_SCRIPTS = setOf(
    Character.UnicodeScript.HAN,
    Character.UnicodeScript.HIRAGANA,
    Character.UnicodeScript.KATAKANA,
    Character.UnicodeScript.THAI,
    Character.UnicodeScript.LAO,
    Character.UnicodeScript.KHMER,
    Character.UnicodeScript.MYANMAR,
)

private const val WORD_JOINS = "-‐־/"

private const val STEPS = 8

private const val STEP = 0.92f
