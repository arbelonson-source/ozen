package com.arbelonson.ozen

import android.animation.ValueAnimator
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Alarm
import androidx.compose.material.icons.rounded.Air
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Call
import androidx.compose.material.icons.rounded.Celebration
import androidx.compose.material.icons.rounded.ChildCare
import androidx.compose.material.icons.rounded.Cloud
import androidx.compose.material.icons.rounded.CleaningServices
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.DirectionsCar
import androidx.compose.material.icons.rounded.DoorFront
import androidx.compose.material.icons.rounded.Emergency
import androidx.compose.material.icons.rounded.Plumbing
import androidx.compose.material.icons.rounded.GraphicEq
import androidx.compose.material.icons.rounded.LocalFireDepartment
import androidx.compose.material.icons.rounded.LocalPolice
import androidx.compose.material.icons.rounded.Masks
import androidx.compose.material.icons.rounded.MedicalServices
import androidx.compose.material.icons.rounded.Microwave
import androidx.compose.material.icons.rounded.MusicNote
import androidx.compose.material.icons.rounded.NotificationsActive
import androidx.compose.material.icons.rounded.PanTool
import androidx.compose.material.icons.rounded.Pets
import androidx.compose.material.icons.rounded.RecordVoiceOver
import androidx.compose.material.icons.rounded.SentimentSatisfied
import androidx.compose.material.icons.rounded.Thunderstorm
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material.icons.rounded.Wc
import androidx.compose.material.icons.rounded.WaterDrop
import androidx.compose.material.icons.rounded.Whatshot
import androidx.compose.material3.Text
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.dismiss
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.constrainHeight
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.AlertFlash
import com.arbelonson.ozen.core.CaptionColours
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.core.TimeArticle
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenColors
import com.arbelonson.ozen.ui.OzenSpacing
import kotlinx.coroutines.delay

private fun Modifier.dismissSound(onDismiss: () -> Unit): Modifier =
    clickable(onClickLabel = tr("סגירה", "Close"), role = Role.Button, onClick = onDismiss)
        .semantics {
            dismiss {
                onDismiss()
                true
            }
        }

@Composable
internal fun SoundAlertBanner(alert: SoundAlert, onDismiss: () -> Unit) {
    val critical = alert.event.importance == SoundEvent.Importance.Critical
    NoticeBanner(
        soundTone(alert.event.importance),
        alert.event.name,
        if (critical) tr("שימו לב!", "Attention!") else tr("נשמע עכשיו", "Heard just now"),
        Modifier
            .dismissSound(onDismiss)
            .semantics { contentDescription = tr("התראה: %1", "Alert: %1", listOf(alert.event.name)) },
        sound = true,
        promoteDetail = critical,
    ) { SoundCloseLabel() }
}

internal fun missedSoundNote(at: String) =
    TimeArticle.agreeing(tr("נשמע ב־%1, כשהאפליקציה לא הייתה על המסך", "Heard at %1, while the app wasn’t on the screen", listOf(at)), at)

@Composable
internal fun MissedSoundBanner(missed: MissedSound, onDismiss: () -> Unit) {
    val critical = missed.alert.event.importance == SoundEvent.Importance.Critical
    val note = missedSoundNote(missed.at)
    NoticeBanner(
        soundTone(missed.alert.event.importance),
        missed.alert.event.name,
        if (critical) missed.at else note,
        Modifier
            .testTag(MISSED_SOUND)
            .dismissSound(onDismiss)
            .then(if (critical) Modifier.semantics {
                contentDescription = "${missed.alert.event.name}. $note. " + tr("סגירה", "Close")
            } else Modifier),
        promoteDetail = critical,
        sound = true,
    ) { SoundCloseLabel() }
}

@Composable
private fun SoundCloseLabel() {
    val ink = LocalContentColor.current
    val shape = MaterialTheme.shapes.medium
    val frame = if (com.arbelonson.ozen.ui.LocalStrongButtons.current) Modifier.border(2.dp, ink, shape)
        else Modifier.background(ink.copy(alpha = 0.10f), shape)
    Text(tr("סגירה", "Close"), frame.padding(horizontal = 8.dp, vertical = 4.dp), fontWeight = FontWeight.Bold)
}

internal const val MISSED_SOUND = "missedSound"

internal enum class NoticeTone { Emergency, Warning, Info, Quiet }

internal fun soundTone(importance: SoundEvent.Importance): NoticeTone = when (importance) {
    SoundEvent.Importance.Critical -> NoticeTone.Emergency
    SoundEvent.Importance.High -> NoticeTone.Warning
    SoundEvent.Importance.Medium -> NoticeTone.Info
    SoundEvent.Importance.Low -> NoticeTone.Quiet
}

internal val AlarmRed = Color(0xFF980015)

internal fun Modifier.alertRules(ink: Color) = drawBehind {
    val thickness = 4.dp.toPx()
    drawRect(ink, size = androidx.compose.ui.geometry.Size(size.width, thickness))
    drawRect(ink, topLeft = androidx.compose.ui.geometry.Offset(0f, size.height - thickness),
        size = androidx.compose.ui.geometry.Size(size.width, thickness))
}

@Composable
internal fun NoticeBanner(
    tone: NoticeTone,
    title: String,
    detail: String,
    modifier: Modifier = Modifier,
    promoteDetail: Boolean = false,
    sound: Boolean = false,
    trailing: (@Composable () -> Unit)? = null,
) {
    val colors = MaterialTheme.colorScheme
    val dark = colors.surface.luminance() < 0.5f
    val strong = com.arbelonson.ozen.ui.LocalStrongButtons.current
    val alarm = sound && tone == NoticeTone.Emergency
    val content = when {
        alarm -> Color.White
        sound -> colors.onSurface
        tone == NoticeTone.Emergency -> colors.error
        tone == NoticeTone.Warning -> OzenColors.statusWarn(dark)
        else -> colors.onSurface
    }
    val detailStyle = MaterialTheme.typography.bodyMedium.let { if (alarm) it.copy(fontWeight = FontWeight.Bold) else it }
    Box(
        modifier = Modifier.fillMaxWidth()
            .background(if (alarm) AlarmRed else colors.surface)
            .then(if (alarm) Modifier else Modifier.alertRules(content))
            .then(modifier)
            .semantics { heading() },
    ) {
        Layout(content = {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                WholeWordsText(title, MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold), content)
                if (!promoteDetail && detail.isNotBlank()) WholeWordsText(detail, detailStyle, content)
            }
            if (promoteDetail) WholeWordsText(detail, detailStyle, content)
            if (trailing != null) {
                Box(Modifier.heightIn(min = OzenSpacing.MinTouch), contentAlignment = Alignment.Center) {
                    CompositionLocalProvider(LocalContentColor provides content) { trailing() }
                }
            }
        }) { children, constraints ->
            val width = constraints.maxWidth
            val page = OzenSpacing.Page.roundToPx()
            val inset = 4.dp.roundToPx()
            val top = if (promoteDetail) 2.dp.roundToPx() else OzenSpacing.Unit.roundToPx()
            val words = children[0]
            val prompt = if (promoteDetail) children[1] else null
            val action = if (trailing != null) children.last().measure(Constraints(maxWidth = width)) else null
            val textStart = page
            val endMargin = if (sound || strong) page else inset
            val textEnd = if (action == null) page else action.width + endMargin + inset
            val inlineWidth = width - textStart - textEnd
            // Reflow before WholeWordsText has to shrink the longest word. At
            // large type keep the compact layout only if both lines fit in full.
            val required = if (fontScale > LARGE_TEXT_FONT_SCALE) {
                words.maxIntrinsicWidth(Constraints.Infinity)
            } else {
                words.minIntrinsicWidth(Constraints.Infinity)
            }
            val promptWidth = prompt?.maxIntrinsicWidth(Constraints.Infinity) ?: 0
            val stacked = maxOf(required, promptWidth) > inlineWidth
            val room = (if (stacked) width - 2 * page else inlineWidth).coerceAtLeast(0)
            val text = words.measure(Constraints(maxWidth = room))
            // On a tall alarm, use the empty space beside Close for
            // “Attention!” to keep it away from the scroll fade.
            val besideAction = stacked && prompt != null && promptWidth <= inlineWidth
            val cue = prompt?.measure(Constraints(maxWidth = if (besideAction) inlineWidth else room))
            val controlsHeight = maxOf(action?.height ?: 0, cue?.takeIf { besideAction }?.height ?: 0)
            val gap = 2.dp.roundToPx()
            val wordsHeight = text.height + if (cue != null && !besideAction) gap + cue.height else 0
            val height = if (stacked) {
                top + controlsHeight + inset + wordsHeight + 12.dp.roundToPx()
            } else {
                2 * top + maxOf(controlsHeight, wordsHeight)
            }
            layout(width, constraints.constrainHeight(height)) {
                action?.let { it.placeRelative(width - endMargin - it.width, top + (controlsHeight - it.height) / 2) }
                val x = if (stacked) page else textStart
                val y = if (stacked) top + controlsHeight + inset else top + ((controlsHeight - wordsHeight) / 2).coerceAtLeast(0)
                text.placeRelative(x, y)
                if (cue != null && besideAction) {
                    cue.placeRelative(textStart, top + (controlsHeight - cue.height) / 2)
                } else {
                    cue?.placeRelative(x, y + text.height + gap)
                }
            }
        }
    }
}

private const val LARGE_TEXT_FONT_SCALE = 1.3f

/** A 48 dp close button for the end of a banner, named for TalkBack by [label]. */
@Composable
internal fun BannerClose(label: String, tint: Color, onClick: () -> Unit) {
    TextButton(onClick = onClick, modifier = Modifier.semantics { contentDescription = label }) {
        Text(label, color = tint)
    }
}

/** Whether the phone asks for less motion: animations switched off in its settings. */
internal object ReducedMotion {
    var isOn: () -> Boolean = { !ValueAnimator.areAnimatorsEnabled() }
}

/**
 * The colour and strength of the screen-edge flash for a safety or door
 * sound (see `AlertFlash`), as on the iPhone, so it is noticed without
 * looking at the banner. Only a sound raised while the screen is showing
 * flashes, not one already there when it appeared; a weaker sound heard
 * during a siren's flash does not cut it short.
 */
@Composable
internal fun alertFlash(heard: SoundAlert?): Pair<Color, Float> {
    val reduceMotion = ReducedMotion.isOn()
    val before = remember { heard?.id }
    var flashing by remember { mutableStateOf<SoundAlert?>(null) }
    var tint by remember { mutableStateOf(SoundEvent.Importance.Critical) }
    var lit by remember { mutableStateOf(false) }
    LaunchedEffect(heard?.id) {
        val alert = heard ?: return@LaunchedEffect
        if (alert.id == before || !AlertFlash.takesOver(flashing?.event?.importance, alert.event.importance, reduceMotion)) return@LaunchedEffect
        flashing = alert
        tint = alert.event.importance
    }
    LaunchedEffect(flashing?.id) {
        val alert = flashing ?: return@LaunchedEffect
        val flash = AlertFlash.pattern(alert.event.importance, reduceMotion) ?: return@LaunchedEffect
        // A newer sound cancels this run, and a cancelled run still ends:
        // only the run for the sound still flashing may touch the light.
        try {
            repeat(flash.count) {
                lit = true
                delay((flash.litSeconds * 1_000).toLong())
                lit = false
                delay((flash.darkSeconds * 1_000).toLong())
            }
        } finally {
            if (flashing?.id == alert.id) {
                lit = false
                flashing = null
            }
        }
    }
    val strength by animateFloatAsState(if (lit) 1f else 0f, tween(if (lit) 80 else 150), label = "alert flash")
    return soundTint(tint) to strength
}

internal fun soundTint(importance: SoundEvent.Importance): Color = CaptionColours.flashTint(importance).colour()

internal fun soundIcon(systemImage: String): ImageVector = when {
    systemImage == "drop.triangle.fill" -> Icons.Rounded.Whatshot
    else -> when (systemImage.substringBefore('.')) {
        "light" -> Icons.Rounded.Emergency
        "flame" -> Icons.Rounded.LocalFireDepartment
        "carbon" -> Icons.Rounded.Cloud
        "cross" -> Icons.Rounded.MedicalServices
        "shield" -> Icons.Rounded.LocalPolice
        "exclamationmark" -> Icons.Rounded.Warning
        "person" -> Icons.Rounded.RecordVoiceOver
        "car" -> Icons.Rounded.DirectionsCar
        "figure" -> Icons.Rounded.ChildCare
        "drop" -> Icons.Rounded.WaterDrop
        "hand" -> Icons.Rounded.PanTool
        "hands" -> Icons.Rounded.Celebration
        "phone" -> Icons.Rounded.Call
        "alarm" -> Icons.Rounded.Alarm
        "dog", "cat" -> Icons.Rounded.Pets
        "cloud" -> Icons.Rounded.Thunderstorm
        "sparkles" -> Icons.Rounded.AutoAwesome
        "door" -> Icons.Rounded.DoorFront
        "waveform" -> Icons.Rounded.GraphicEq
        "microwave" -> Icons.Rounded.Microwave
        "sink" -> Icons.Rounded.Plumbing
        "toilet" -> Icons.Rounded.Wc
        "fan" -> Icons.Rounded.CleaningServices
        "lungs" -> Icons.Rounded.Masks
        "wind" -> Icons.Rounded.Air
        "face" -> Icons.Rounded.SentimentSatisfied
        "music" -> Icons.Rounded.MusicNote
        else -> Icons.Rounded.NotificationsActive
    }
}
