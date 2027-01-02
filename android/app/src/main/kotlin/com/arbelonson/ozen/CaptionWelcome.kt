package com.arbelonson.ozen

import androidx.compose.animation.Crossfade
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.HourglassEmpty
import androidx.compose.material.icons.rounded.Pause
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.semantics.collapse
import androidx.compose.ui.semantics.expand
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.LocalOzenHighContrast
import com.arbelonson.ozen.ui.OzenColors
import com.arbelonson.ozen.ui.OzenSpacing
import kotlin.math.abs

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
    val type = MaterialTheme.typography
    val headingStyle = if (compact) type.headlineSmall else type.headlineMedium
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
        else -> tr("בהגדרות אפשר לבחור מיקרופון ולהחליף את מנוע התמלול.", "You can choose a microphone and change the transcription engine in Settings.")
    }
    Column(
        // A short landscape window can use its extra width before scrolling.
        modifier = Modifier.widthIn(max = if (compact) 520.dp else 360.dp),
        verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        WholeWordsText(
            title,
            modifier = Modifier.semantics { heading() },
            color = look.text,
            style = headingStyle.copy(fontWeight = FontWeight.SemiBold, lineBreak = LineBreak.Heading),
            textAlign = TextAlign.Center,
        )
        if (hint != null) {
            WholeWordsText(hint, type.bodyLarge.copy(lineBreak = LineBreak.Heading), look.pendingText, textAlign = TextAlign.Center)
        }
        if (mode == CaptionWelcome.Listening) CaptionTips(look)
    }
}

@Composable
private fun CaptionTips(look: CaptionTheme) {
    var expanded by rememberSaveable { mutableStateOf(false) }
    TextButton(
        onClick = { expanded = !expanded },
        modifier = Modifier.heightIn(min = OzenSpacing.MinTouch).semantics {
            if (expanded) collapse { expanded = false; true } else expand { expanded = true; true }
        },
    ) {
        WholeWordsText(
            tr("טיפים", "Tips"), MaterialTheme.typography.titleSmall, LocalContentColor.current,
            modifier = Modifier.weight(1f, fill = false), textAlign = TextAlign.Center,
        )
        val direction = androidx.compose.ui.platform.LocalLayoutDirection.current
        androidx.compose.foundation.layout.Box(Modifier.graphicsLayer {
            rotationZ = (if (expanded) -90f else 90f) * (if (direction == androidx.compose.ui.unit.LayoutDirection.Rtl) -1 else 1)
        }) { com.arbelonson.ozen.ui.Chevron() }
    }
    if (expanded) {
        WholeWordsText(
            tr("לחיצה ארוכה על שורה מאפשרת לסמן אותה כחשובה או לתת שם לדובר, וצביטה בשתי אצבעות מגדילה או מקטינה את הטקסט.", "Press and hold a line to mark it as important or name the speaker, and pinch with two fingers to make the text bigger or smaller."),
            color = look.text,
            style = MaterialTheme.typography.bodyLarge,
            textAlign = TextAlign.Start,
        )
    }
}
