package com.arbelonson.ozen

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.wrapContentHeight
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Notifications
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.tr
import kotlinx.coroutines.delay

@Composable
internal fun WelcomeCaptions(title: String, privacy: String?) {
    val colors = MaterialTheme.colorScheme
    BoxWithConstraints(Modifier.widthIn(max = 540.dp).fillMaxSize()) {
        val preview = (maxHeight - 222.dp).coerceIn(220.dp, 600.dp)
        Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
            FamilySample(Modifier.fillMaxWidth().height(preview))
            Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(title, fontSize = 36.sp, lineHeight = 42.sp, fontWeight = FontWeight.Bold, modifier = Modifier.semantics { heading() })
                Text(
                    tr("מה שאומרים לידכם מופיע על המסך באותיות גדולות, תוך כדי הדיבור.", "What’s said near you appears on the screen, in large letters, as it’s spoken."),
                    style = MaterialTheme.typography.bodyLarge, color = colors.onSurfaceVariant,
                )
                if (privacy != null) Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Icon(Icons.Rounded.Lock, null, Modifier.size(18.dp), tint = colors.primary)
                    Text(privacy, style = MaterialTheme.typography.bodyMedium, color = colors.primary)
                }
            }
        }
    }
}

@Composable
private fun FamilySample(modifier: Modifier) {
    val label = tr("כתוביות בזמן אמת לכל שיחה.", "Live captions for conversation.")
    val dana = tr("דנה", "Dana")
    val lines = listOf(
        dana to tr("בוקר טוב, איך ישנת הלילה?", "Good morning, how did you sleep?"),
        tr("סבתא", "Grandma") to tr("די טוב, תודה. יש לי תור לרופא ב־10:30, ואני צריכה לקחת שני כדורים לפני כן.", "Pretty good, thanks. I have a doctor’s appointment at 10:30 and I need to take two pills before."),
        dana to tr("אני יכולה לקחת אותך, אין בעיה.", "I can take you, no problem."),
    )
    val still = ReducedMotion.isOn() || ScreenReader.isOn(LocalContext.current)
    var count by remember(lines, still) { mutableIntStateOf(if (still) Int.MAX_VALUE else lines.first().second.length) }
    LaunchedEffect(lines, still) {
        if (!still) for ((_, words) in lines.drop(1)) {
            delay(600)
            for (word in Regex("\\S+\\s*").findAll(words)) {
                delay(240)
                count += word.value.length
            }
        }
    }
    Column(
        modifier.background(Color.Black, RoundedCornerShape(bottomStart = 34.dp, bottomEnd = 34.dp))
            .padding(horizontal = 24.dp, vertical = 20.dp).clearAndSetSemantics { text = androidx.compose.ui.text.AnnotatedString(label) },
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Column(
            Modifier.weight(1f).fillMaxWidth().clipToBounds().wrapContentHeight(Alignment.Bottom, unbounded = true).padding(horizontal = 14.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            var left = count
            for ((name, words) in lines) {
                if (left <= 0) break
                val shown = words.take(left)
                left -= words.length
                val important = name != dana
                Column(if (important) Modifier.fillMaxWidth().drawBehind { drawImportantBar(NUMBER_YELLOW) } else Modifier) {
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(name, color = if (important) Color(0xFF8FC7FF) else Color(0xFFF39AA8), fontSize = 15.sp, fontWeight = FontWeight.Bold)
                        if (important) Icon(Icons.Rounded.Notifications, null, Modifier.size(17.dp), tint = NUMBER_YELLOW)
                    }
                    Text(
                        captionText(shown, true, NUMBER_YELLOW, languageCode = Localization.language.languageCode),
                        color = if (left < 0) Color(0xFFB9C0C9) else Color.White,
                        fontSize = 26.sp, lineHeight = 33.sp, fontWeight = FontWeight.SemiBold,
                    )
                }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            SoundBars(Color(0xFF55D6C6), null, Modifier.size(28.dp, 24.dp), sampleLevel = 0.8f)
            Text(label, color = Color.White, fontSize = 15.sp)
        }
    }
}
