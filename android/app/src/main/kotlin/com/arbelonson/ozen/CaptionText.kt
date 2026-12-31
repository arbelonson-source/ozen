package com.arbelonson.ozen

import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.CaptionColours
import com.arbelonson.ozen.core.NumberEmphasis
import com.arbelonson.ozen.core.PhoneNumbers
import com.arbelonson.ozen.core.Rgb
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.UncertainWords

val NUMBER_YELLOW = CaptionColours.yellow.colour()

internal fun Rgb.colour() = Color(red = first.toFloat(), green = second.toFloat(), blue = third.toFloat())

fun usesDecimalComma(language: UILanguage): Boolean = when (language) {
    UILanguage.French, UILanguage.Spanish, UILanguage.German, UILanguage.Portuguese,
    UILanguage.Russian, UILanguage.Ukrainian -> true
    else -> false
}

fun usesDecimalComma(languageCode: String): Boolean = usesDecimalComma(UILanguage.match(languageCode) ?: UILanguage.Hebrew)

val LocalDecimalComma = staticCompositionLocalOf { false }

val LocalSpokenLanguage = staticCompositionLocalOf { "he" }

const val DOUBTFUL_WORD = "doubtful"

const val BOXED_NUMBER = "boxed-number"

fun captionText(
    shown: String,
    emphasizeNumbers: Boolean,
    numberColor: Color?,
    doubtfulWords: List<String> = emptyList(),
    openPhone: ((String) -> Boolean)? = null,
    decimalComma: Boolean? = null,
    languageCode: String,
    boxNumbers: Boolean = false,
): AnnotatedString {
    val ranges = if (emphasizeNumbers) NumberEmphasis.ranges(shown, languageCode, decimalComma ?: usesDecimalComma(languageCode)) else emptyList()
    val doubted = if (doubtfulWords.isEmpty()) emptyList() else UncertainWords.ranges(shown, doubtfulWords)
    val phones = if (openPhone != null) PhoneNumbers.matches(shown) else emptyList()
    if (ranges.isEmpty() && doubted.isEmpty() && phones.isEmpty()) return AnnotatedString(shown)
    return buildAnnotatedString {
        append(shown)
        for (range in ranges) {
            addStyle(SpanStyle(fontWeight = FontWeight.ExtraBold, color = numberColor ?: Color.Unspecified), range.start, range.endExclusive)
        }
        if (boxNumbers && numberColor != null) {
            for ((start, end) in boxSpans(ranges, shown)) addStringAnnotation(BOXED_NUMBER, "", start, end)
        }
        for (range in doubted) {
            addStringAnnotation(DOUBTFUL_WORD, "", range.start, range.endExclusive)
        }
        if (openPhone != null) {
            val styles = TextLinkStyles(SpanStyle(textDecoration = TextDecoration.Underline))
            for (phone in phones) {
                addLink(LinkAnnotation.Url(phone.url, styles) { openPhone(phone.url) }, phone.start, phone.end)
            }
        }
    }
}

private fun boxSpans(ranges: List<OpenEndRange<Int>>, text: String): List<Pair<Int, Int>> {
    val boxes = mutableListOf<Pair<Int, Int>>()
    for (range in ranges.sortedBy { it.start }) {
        val last = boxes.lastOrNull()
        if (last != null && (range.start < last.second || text.substring(last.second, range.start).all { it == ' ' || it == Char(0xA0) })) {
            boxes[boxes.lastIndex] = last.first to maxOf(last.second, range.endExclusive)
        } else {
            boxes.add(range.start to range.endExclusive)
        }
    }
    return boxes
}

// Both cues fit inside the first 16 dp of the reading margin. Drawing them there
// leaves the full line width intact when a name arrives or the words settle.
private fun DrawScope.captionMarginX(): Float {
    val distance = 11.dp.toPx()
    return if (layoutDirection == LayoutDirection.Rtl) size.width + distance else -distance
}

internal fun DrawScope.drawSpeakerDot(colour: Color, labelSize: TextUnit) {
    val firstLineCenter = minOf(size.height / 2, labelSize.toPx() * 1.35f / 2)
    drawCircle(colour, radius = 5.dp.toPx(), center = Offset(captionMarginX(), firstLineCenter))
}

internal fun DrawScope.drawPendingMarker(colour: Color) {
    val x = captionMarginX()
    val inset = minOf(5.dp.toPx(), size.height * 0.2f)
    drawLine(colour, Offset(x, inset), Offset(x, size.height - inset), strokeWidth = 3.dp.toPx(), cap = StrokeCap.Round)
}

// Draw the field into the surrounding space so a keyword does not
// narrow the caption or move its words onto different lines.
internal fun DrawScope.drawKeywordField(light: Boolean, keyword: CaptionColours.Keyword? = null) {
    val side = 6.dp.toPx()
    val edge = 3.dp.toPx()
    val radius = 8.dp.toPx()
    val bounds = Size(size.width + side * 2, size.height + edge * 2)
    val field = keyword?.field ?: CaptionColours.highlightField(dark = !light)
    drawRoundRect(field.colour(), Offset(-side, -edge), bounds, CornerRadius(radius))
    if (keyword != null) {
        val stroke = 1.5.dp.toPx()
        val inset = stroke / 2
        drawRoundRect(
            keyword.edge.colour(), Offset(-side + inset, -edge + inset),
            Size(bounds.width - stroke, bounds.height - stroke), CornerRadius(radius - inset), Stroke(stroke),
        )
    }
}

fun DrawScope.drawNumberBoxes(layout: TextLayoutResult, colour: Color) {
    val text = layout.layoutInput.text
    val em = layout.layoutInput.style.fontSize.toPx()
    val stroke = maxOf(2.dp.toPx(), em / 16)
    for (number in text.getStringAnnotations(BOXED_NUMBER, 0, text.length)) {
        (number.start until number.end).groupBy { layout.getLineForOffset(it) }.forEach { (row, offsets) ->
            val letters = offsets.map { layout.getBoundingBox(it) }
            val left = letters.minOf { it.left }
            val right = letters.maxOf { it.right }
            val baseline = layout.getLineBaseline(row)
            val top = maxOf(baseline - em * 0.95f, layout.getLineTop(row) + stroke / 2)
            val bottom = minOf(baseline + em * 0.25f, layout.getLineBottom(row) - stroke / 2)
            drawRoundRect(colour, Offset(left, top), Size(right - left, bottom - top), CornerRadius(4.dp.toPx()), Stroke(stroke))
        }
    }
}
