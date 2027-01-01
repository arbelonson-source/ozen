package com.arbelonson.ozen

import android.animation.ValueAnimator
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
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
import androidx.compose.material3.Icon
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
import androidx.compose.ui.draw.clip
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
import com.arbelonson.ozen.ui.IconBadge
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
        soundIcon(alert.event.systemImage),
        soundTone(alert.event.importance),
        alert.displayName,
        alert.explanation ?: if (critical) tr("שימו לב!", "Attention!") else tr("נשמע עכשיו", "Heard just now"),
        Modifier
            .dismissSound(onDismiss)
            .semantics { contentDescription = tr("התראה: %1", "Alert: %1", listOf(alert.spokenName)) },
        promoteDetail = critical,
    ) { Icon(Icons.Rounded.Close, contentDescription = null) }
}

internal fun missedSoundNote(at: String) =
    TimeArticle.agreeing(tr("נשמע ב־%1, כשהאפליקציה לא הייתה על המסך", "Heard at %1, while the app wasn’t on the screen", listOf(at)), at)

@Composable
internal fun MissedSoundBanner(missed: MissedSound, onDismiss: () -> Unit) {
    NoticeBanner(
        soundIcon(missed.alert.event.systemImage),
        soundTone(missed.alert.event.importance),
        missed.alert.displayName,
        listOfNotNull(missed.alert.explanation, missedSoundNote(missed.at)).joinToString("\n"),
        Modifier
            .testTag(MISSED_SOUND)
            .dismissSound(onDismiss),
    ) { Icon(Icons.Rounded.Close, contentDescription = null) }
}

internal const val MISSED_SOUND = "missedSound"

internal enum class NoticeTone { Emergency, Warning, Info, Quiet }

internal fun soundTone(importance: SoundEvent.Importance): NoticeTone = when (importance) {
    SoundEvent.Importance.Critical -> NoticeTone.Emergency
    SoundEvent.Importance.High -> NoticeTone.Warning
    SoundEvent.Importance.Medium -> NoticeTone.Info
    SoundEvent.Importance.Low -> NoticeTone.Quiet
}

/**
 * The one notice card above the captions: a 16 dp rounded card tinted by [tone]
 * (tonal containers, never a saturated fill), an icon in a 40 dp circle, a title,
 * a line under it that wraps in full (the banner area scrolls when several are showing), and an optional [trailing]
 * mark. An emergency also has a strong edge on its leading side, and a phone that
 * asks for more contrast gets a 2 dp outline. Clicking and TalkBack words come in on [modifier].
 */
@Composable
internal fun NoticeBanner(
    icon: ImageVector,
    tone: NoticeTone,
    title: String,
    detail: String,
    modifier: Modifier = Modifier,
    promoteDetail: Boolean = false,
    trailing: (@Composable () -> Unit)? = null,
) {
    val colors = MaterialTheme.colorScheme
    val dark = colors.surface.luminance() < 0.5f
    val (container, content) = when (tone) {
        NoticeTone.Emergency -> colors.errorContainer to colors.onErrorContainer
        NoticeTone.Warning -> OzenColors.warningContainer(dark) to OzenColors.onWarningContainer(dark)
        NoticeTone.Info -> colors.secondaryContainer to colors.onSecondaryContainer
        NoticeTone.Quiet -> colors.surfaceContainerHigh to colors.onSurface
    }
    val shape = MaterialTheme.shapes.large
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(container)
            .then(if (phoneAsksForMoreContrast()) Modifier.border(2.dp, content, shape) else Modifier)
            .then(modifier)
            .semantics { heading() },
    ) {
        if (tone == NoticeTone.Emergency) {
            Box(Modifier.matchParentSize()) {
                Box(Modifier.width(4.dp).fillMaxHeight().background(colors.error))
            }
        }
        Layout(content = {
            if (tone == NoticeTone.Emergency) {
                IconBadge(icon, size = 40.dp, container = colors.error, content = colors.onError)
            } else {
                IconBadge(icon, size = 40.dp, container = content.copy(alpha = 0.12f), content = content)
            }
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                WholeWordsText(title, MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold), content)
                if (!promoteDetail && detail.isNotBlank()) WholeWordsText(detail, MaterialTheme.typography.bodyMedium, content)
            }
            if (promoteDetail) WholeWordsText(detail, MaterialTheme.typography.bodyMedium, content)
            if (trailing != null) {
                Box(Modifier.size(OzenSpacing.MinTouch), contentAlignment = Alignment.Center) {
                    CompositionLocalProvider(LocalContentColor provides content) { trailing() }
                }
            }
        }) { children, constraints ->
            val width = constraints.maxWidth
            val page = OzenSpacing.Page.roundToPx()
            val inset = 4.dp.roundToPx()
            val top = OzenSpacing.Unit.roundToPx()
            val badge = children[0].measure(Constraints(maxWidth = width))
            val words = children[1]
            val prompt = if (promoteDetail) children[2] else null
            val action = if (trailing != null) children.last().measure(Constraints(maxWidth = width)) else null
            val textStart = page + badge.width + 12.dp.roundToPx()
            val textEnd = if (action == null) page else action.width + 2 * inset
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
            // On a tall alarm, use the empty space beside the icon for
            // “Attention!” to keep it away from the scroll fade.
            val besideIcon = stacked && prompt != null && promptWidth <= inlineWidth
            val cue = prompt?.measure(Constraints(maxWidth = if (besideIcon) inlineWidth else room))
            val controlsHeight = maxOf(badge.height, action?.height ?: 0, cue?.takeIf { besideIcon }?.height ?: 0)
            val gap = 2.dp.roundToPx()
            val wordsHeight = text.height + if (cue != null && !besideIcon) gap + cue.height else 0
            val height = if (stacked) {
                top + controlsHeight + inset + wordsHeight + 12.dp.roundToPx()
            } else {
                2 * top + maxOf(controlsHeight, wordsHeight)
            }
            layout(width, constraints.constrainHeight(height)) {
                badge.placeRelative(page, top + (controlsHeight - badge.height) / 2)
                action?.let { it.placeRelative(width - inset - it.width, top + (controlsHeight - it.height) / 2) }
                val x = if (stacked) page else textStart
                val y = if (stacked) top + controlsHeight + inset else top + ((controlsHeight - wordsHeight) / 2).coerceAtLeast(0)
                text.placeRelative(x, y)
                if (cue != null && besideIcon) {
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
    Box(
        contentAlignment = Alignment.Center,
        modifier = Modifier.size(OzenSpacing.MinTouch).clickable(role = Role.Button, onClick = onClick).semantics { contentDescription = label },
    ) {
        Icon(Icons.Rounded.Close, contentDescription = null, tint = tint)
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
