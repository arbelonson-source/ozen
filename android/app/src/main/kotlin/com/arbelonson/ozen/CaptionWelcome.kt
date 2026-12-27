package com.arbelonson.ozen

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.HourglassEmpty
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenColors
import com.arbelonson.ozen.ui.OzenSpacing

/** Only a user pause can safely suggest resuming. A call can hold even a listening pipeline. */
internal enum class CaptionWelcome {
    Preparing, Listening, Paused, Idle, Other;

    val allowsNameOffer: Boolean get() = this == Idle || this == Listening
}

internal val CaptionScreenState.welcome: CaptionWelcome
    get() = when {
        interruptedBySystem || pausedForRecording || pausedForSpeech || soundsOnly -> CaptionWelcome.Other
        captionsRunning -> CaptionWelcome.Listening
        phase.modelGettingReady() -> CaptionWelcome.Preparing
        phase == PipelinePhase.Paused -> CaptionWelcome.Paused
        phase == PipelinePhase.Idle -> CaptionWelcome.Idle
        else -> CaptionWelcome.Other
    }

@Composable
internal fun CaptionWelcomeHeader(state: CaptionScreenState, look: CaptionTheme, compact: Boolean) {
    val mode = state.welcome
    val colors = MaterialTheme.colorScheme
    val accent = when (mode) {
        CaptionWelcome.Listening -> OzenColors.statusGood(!look.isLight)
        CaptionWelcome.Paused -> OzenColors.statusWarn(!look.isLight)
        else -> colors.primary
    }
    val icon = when (mode) {
        CaptionWelcome.Preparing -> Icons.Rounded.HourglassEmpty
        CaptionWelcome.Listening -> Icons.Rounded.GraphicEq
        CaptionWelcome.Paused -> Icons.Rounded.Pause
        else -> state.status.icon
    }
    val title = when (mode) {
        CaptionWelcome.Preparing -> tr("מכינים את הכתוביות", "Preparing captions")
        CaptionWelcome.Listening -> tr("מאזינה.", "Listening.")
        CaptionWelcome.Paused -> tr("הכתוביות מושהות", "Captions paused")
        else -> tr("הכתוביות יופיעו כאן.", "Captions will appear here.")
    }
    val hint = when (mode) {
        CaptionWelcome.Preparing -> tr("כשהמודל יהיה מוכן, ההאזנה תתחיל אוטומטית.", "Listening starts automatically when the model is ready.")
        CaptionWelcome.Listening -> tr("כשמישהו ידבר, המילים יופיעו כאן בזמן אמת.", "When someone talks, the words will appear here in real time.")
        CaptionWelcome.Paused -> null
        else -> tr("אפשר לבחור מיקרופון בכפתור המיקרופון שבתחתית המסך, ולהחליף את מנוע התמלול בהגדרות.", "You can choose a microphone with the microphone button at the bottom, and change the transcription engine in Settings.")
    }
    // A static symbol, never a simulated input level. Progress belongs to the status control.
    Column(
        modifier = Modifier.widthIn(max = 360.dp),
        verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        if (!compact) Box(
            modifier = Modifier.size(88.dp).border(1.dp, accent.copy(alpha = 0.24f), CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Box(Modifier.size(72.dp).background(accent.copy(alpha = 0.14f), CircleShape), contentAlignment = Alignment.Center) {
                Icon(icon, contentDescription = null, tint = accent, modifier = Modifier.size(36.dp))
            }
        }
        Text(
            title,
            modifier = Modifier.semantics { heading() },
            color = look.text,
            style = if (compact) MaterialTheme.typography.headlineSmall else MaterialTheme.typography.headlineMedium,
            fontWeight = FontWeight.SemiBold,
            textAlign = TextAlign.Center,
        )
        if (hint != null) Text(hint, color = look.pendingText, style = MaterialTheme.typography.bodyLarge, textAlign = TextAlign.Center)
        if (mode == CaptionWelcome.Listening) {
            var expanded by remember { mutableStateOf(false) }
            FilterChip(
                selected = expanded,
                onClick = { expanded = !expanded },
                label = { Text(tr("טיפים", "Tips")) },
                trailingIcon = { Icon(if (expanded) Icons.Rounded.ExpandLess else Icons.Rounded.ExpandMore, contentDescription = null) },
                modifier = Modifier.heightIn(min = OzenSpacing.MinTouch),
                shape = CircleShape,
            )
            if (expanded) {
                Text(
                    tr("לחיצה ארוכה על שורה מאפשרת לסמן אותה כחשובה או לתת שם לדובר, וצביטה בשתי אצבעות מגדילה או מקטינה את הטקסט.", "Press and hold a line to mark it as important or name the speaker, and pinch with two fingers to make the text bigger or smaller."),
                    color = look.text,
                    style = MaterialTheme.typography.bodyLarge,
                )
            }
        }
    }
}
