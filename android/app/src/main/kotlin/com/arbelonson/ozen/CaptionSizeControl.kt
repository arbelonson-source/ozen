package com.arbelonson.ozen

import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.heightIn
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.OzenSlider
import com.arbelonson.ozen.ui.SettingsGroup
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.arbelonson.ozen.core.DrawnCaptionSize
import com.arbelonson.ozen.core.SliderSpeech
import com.arbelonson.ozen.core.DisplayPreferences
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.tr
import kotlin.math.roundToInt

@Composable
internal fun CaptionSizeControl(display: DisplayPreferences, previewHeight: Dp = 112.dp, onSize: (Double) -> Unit) {
    var size by remember(display.fontSize) { mutableFloatStateOf(display.fontSize.toFloat()) }
    val density = LocalDensity.current
    val drawnSize = DrawnCaptionSize.label(size.roundToInt().toDouble()) { with(density) { it.sp.toDp().value.toDouble() } }
    val sizeLabel = tr("גודל טקסט", "Text size")
    val look = CaptionTheme.of(display.theme, isSystemInDarkTheme(), phoneAsksForMoreContrast())
    val letter = tr("א", "A")
    val small = density.fontScale > 1.3f
    val limited = small && previewHeight > 112.dp
    SettingsGroup {
        item {
            var sample by remember { mutableStateOf<TextLayoutResult?>(null) }
            Box(Modifier.fillMaxWidth().background(look.background)
                .heightIn(min = if (small) 100.dp else previewHeight, max = if (limited) 194.dp else Dp.Infinity)
                .padding(vertical = OzenSpacing.Page)
                .then(if (limited) Modifier.verticalScroll(rememberScrollState()) else Modifier), contentAlignment = Alignment.CenterStart) {
                Text(
                    captionText(
                        tr("שלום סבתא, נגיע בשש עם שלושה ילדים.", "Hello, Grandma, we’ll arrive at six with three kids."),
                        display.emphasizeNumbers,
                        look.numberText,
                        decimalComma = LocalDecimalComma.current,
                        languageCode = Localization.language.languageCode,
                        boxNumbers = look.boxesNumbers,
                    ),
                    onTextLayout = { sample = it },
                    color = look.text,
                    fontSize = size.sp,
                    lineHeight = (size * 1.25f).sp,
                    fontWeight = if (display.boldText) FontWeight.Bold else FontWeight.Medium,
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(look.background)
                        .padding(horizontal = OzenSpacing.Page)
                        .drawBehind { sample?.let { drawNumberBoxes(it, look.numberText) } },
                )
            }
        }
        item {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(letter, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.clearAndSetSemantics {})
                    OzenSlider(
                        value = size,
                        onValueChange = { size = it },
                        onValueChangeFinished = { onSize(size.roundToInt().toDouble()) },
                        valueRange = DisplayPreferences.minimumFontSize.toFloat()..DisplayPreferences.maximumFontSize.toFloat(),
                        steps = ((DisplayPreferences.maximumFontSize - DisplayPreferences.minimumFontSize) / 2).toInt() - 1,
                        modifier = Modifier.weight(1f).semantics {
                            contentDescription = sizeLabel
                            stateDescription = SliderSpeech.textSize(drawnSize.toDouble())
                        },
                    )
                    Text(letter, style = MaterialTheme.typography.titleLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.clearAndSetSemantics {})
                    if (!small) Text("$drawnSize", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.clearAndSetSemantics {})
                }
                if (size.roundToInt() != DisplayPreferences.default.fontSize.roundToInt()) {
                    TextButton(
                        onClick = { onSize(DisplayPreferences.default.fontSize) },
                    ) { Text(tr("חזרה לגודל הרגיל", "Back to the usual size")) }
                }
            }
        }
    }
}
