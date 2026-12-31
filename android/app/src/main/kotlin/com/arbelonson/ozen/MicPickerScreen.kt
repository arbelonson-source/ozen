package com.arbelonson.ozen

import android.os.SystemClock
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bluetooth
import androidx.compose.material.icons.rounded.Headset
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.MicOff
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.SettingsInputAntenna
import androidx.compose.material.icons.rounded.Usb
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPortType
import com.arbelonson.ozen.core.NumberText
import com.arbelonson.ozen.core.PhoneSound
import com.arbelonson.ozen.core.RoutedElsewhere
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.EmptyState
import com.arbelonson.ozen.ui.OzenColors
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.SettingsGroup
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * The iPhone's microphone picker: the microphones the phone offers, the
 * one recording marked, and a meter to see that it hears. A choice is kept
 * for next time even when the phone refuses to switch, and the refusal is
 * said, since the marked microphone keeps recording, until the phone
 * switches to it after all. A switch the phone made and then took back is
 * said here too, as on the caption screen it covers. The phone's own
 * bottom and back microphones are one row, named for the phone rather than
 * its model code. The phone's sound ending is said here too: the picker
 * covers the captions screen, where its banner is. The tips are the
 * iPhone's, for Android: a USB-C microphone the phone doesn't list is the
 * phone's doing, and a Bluetooth headset records worse than a wire.
 */
@Composable
internal fun MicPickerScreen(
    inputs: List<AudioInputDescriptor>,
    selected: AudioInputDescriptor?,
    listening: Boolean,
    phoneSoundStopped: Boolean,
    level: () -> Float,
    onChoose: (AudioInputDescriptor) -> Boolean,
    onRefresh: () -> Unit,
    onClose: () -> Unit,
    routedElsewhere: RoutedElsewhere? = null,
) {
    BackHandler(onBack = onClose)
    var refused by rememberSaveable { mutableStateOf<String?>(null) }
    var refusedUid by rememberSaveable { mutableStateOf<String?>(null) }
    val phoneSound = PhoneSound.isPhoneSound(selected?.uid)
    val largeText = LocalDensity.current.fontScale > LARGEST_ORDINARY_FONT_SCALE
    val textInset = if (largeText) 16.dp else 56.dp
    val rows = MicPickerText.rows(inputs, selected)
    val marked = rows.firstOrNull { it.uid == selected?.uid }
    LaunchedEffect(Unit) { onRefresh() }
    SettingsPageFrame(
        tr("בחירת מיקרופון", "Choose microphone"),
        onClose = onClose,
        closeLabel = tr("סגירה", "Close"),
        actions = {
            val refresh = tr("רענון", "Refresh")
            if (largeText) {
                IconButton(onClick = onRefresh, modifier = Modifier.size(OzenSpacing.MinTouch)) {
                    Icon(Icons.Rounded.Refresh, contentDescription = refresh, tint = MaterialTheme.colorScheme.primary)
                }
            } else {
                TextButton(onClick = onRefresh, modifier = Modifier.heightIn(min = OzenSpacing.MinTouch)) {
                    Icon(Icons.Rounded.Refresh, contentDescription = null, modifier = Modifier.padding(end = 4.dp))
                    Text(refresh)
                }
            }
        },
    ) {
        if (inputs.isEmpty()) {
            EmptyState(
                Icons.Rounded.MicOff,
                tr("אין מיקרופונים זמינים", "No microphones available"),
                tr("אם האפליקציה עדיין עולה, חכו רגע. אחרת, חברו אוזניות או מיקרופון חיצוני והקישו על רענון.", "If the app is still starting up, wait a moment. Otherwise, connect headphones or an external microphone and tap refresh."),
            )
        } else {
            SectionHeader(tr("מיקרופונים זמינים", "Available microphones"))
            val failure = MicPickerText.refusal(refused, refusedUid, marked)
            val refusal = when {
                failure == null -> emptyList()
                marked == null -> listOf(tr("הטלפון לא עבר ל־״%1״. נסו לחבר אותו מחדש.", "The phone did not switch to “%1”. Try reconnecting it.", listOf(failure)))
                else -> MicPickerText.notices(failure, phoneSoundStopped = false)
            }
            val failedInput = rows.firstOrNull { refusal.isNotEmpty() && it.uid == refusedUid }
            SettingsGroup(modifier = Modifier.selectableGroup(), dividerInset = textInset) {
                for (input in rows) {
                    item {
                        val title = MicPickerText.title(input)
                        val chosen = input.uid == marked?.uid
                        val background = if (chosen) Modifier.background(MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.8f)) else Modifier
                        Column(background) {
                            ChoiceRow(
                                title,
                                inputSummary(input),
                                selected = chosen,
                                icon = if (largeText) null else inputIcon(input),
                            ) {
                                refused = if (onChoose(input)) null else title
                                refusedUid = input.uid
                            }
                            if (chosen && listening) {
                                key(input.uid) {
                                    LevelMeter(
                                        level,
                                        active = true,
                                        modifier = Modifier.padding(start = textInset, top = 4.dp, end = 16.dp, bottom = 16.dp),
                                    )
                                }
                            }
                            if (input == failedInput) MicNotices(refusal, Modifier.padding(top = 4.dp, bottom = 12.dp))
                        }
                    }
                }
            }
            val notices = MicPickerText.notices(null, phoneSoundStopped, routedElsewhere)
            MicNotices(if (failedInput == null) refusal + notices else notices)
            if (!listening && marked != null) Footnote(MicPickerText.listNote(listening, phoneSound))
        }
        if (!listening) {
            SectionHeader(tr("עוצמת קליטה", "Input level"))
        } else if (marked == null) {
            key(selected?.uid) { LevelMeter(level, active = true, modifier = Modifier.padding(horizontal = 16.dp)) }
        }
        Text(
            MicPickerText.meterNote(listening, phoneSound),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurface,
            modifier = Modifier.padding(horizontal = 16.dp),
        )
        if (listening && marked != null) Footnote(MicPickerText.listNote(listening, phoneSound))

        SectionHeader(tr("טיפים", "Tips"))
        SettingsGroup(dividerInset = textInset) {
            item {
                Tip(
                    Icons.Rounded.Usb,
                    tr("מיקרופון USB‑C צריך להיות מסוג ״USB Audio״ (כמו רוב מיקרופוני הדש). אם הוא לא מופיע ברשימה, הטלפון עצמו לא מזהה אותו, ולא רק האפליקציה.", "A USB‑C microphone needs to be of the “USB Audio” type (like most lapel mics). If it doesn’t appear in the list, the phone isn’t recognizing it at all, not just the app."),
                )
            }
            item {
                Tip(
                    Icons.Rounded.Bluetooth,
                    tr("אוזניות Bluetooth מופיעות כשהן מחוברות. איכות ההקלטה דרכן נמוכה יותר מאשר במיקרופון חוטי.", "A Bluetooth headset appears once it’s connected. Recording quality through it is lower than through a wired microphone."),
                )
            }
        }
    }
}

@Composable
private fun MicNotices(notices: List<String>, modifier: Modifier = Modifier) {
    if (notices.isEmpty()) return
    Row(modifier.fillMaxWidth().padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        if (LocalDensity.current.fontScale <= LARGEST_ORDINARY_FONT_SCALE) {
            Icon(Icons.Rounded.Warning, contentDescription = null, tint = MaterialTheme.colorScheme.error)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            for (notice in notices) {
                Text(
                    notice,
                    color = MaterialTheme.colorScheme.error,
                    style = MaterialTheme.typography.bodyMedium,
                    modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                )
            }
        }
    }
}

@Composable
private fun Tip(icon: ImageVector, text: String) {
    Row(
        modifier = Modifier.fillMaxWidth().padding(16.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        if (LocalDensity.current.fontScale <= LARGEST_ORDINARY_FONT_SCALE) {
            Icon(icon, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
        }
        Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface, modifier = Modifier.weight(1f))
    }
}

/**
 * Short dashes grow into full bars so the signal is distinct from elapsed
 * time even without color. A focused screen reader speaks every change:
 * it and the reduced-motion display get the loudest level once a second.
 */
@Composable
internal fun LevelMeter(level: () -> Float, active: Boolean, modifier: Modifier = Modifier) {
    val currentLevel by rememberUpdatedState(level)
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val reducedMotion = ReducedMotion.isOn()
    val shown = remember { Animatable(0f) }
    var peak by remember { mutableFloatStateOf(0f) }
    var said by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(active, lifecycle, reducedMotion) {
        if (!active) {
            shown.snapTo(0f)
            peak = 0f
            said = 0f
            return@LaunchedEffect
        }
        lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            val spoken = SpokenLevel()
            var nextWindow = 0L
            while (isActive) {
                val sample = currentLevel().let { if (it.isFinite()) it.coerceIn(0f, 1f) else 0f }
                val now = SystemClock.uptimeMillis()
                said = spoken.heard(sample, now)
                if (!reducedMotion) {
                    if (nextWindow == 0L) {
                        shown.snapTo(sample)
                    } else if (sample != shown.targetValue) {
                        // Finish within the sampling interval without delaying the next read.
                        launch { shown.animateTo(sample, tween(30, easing = LinearEasing)) }
                    }
                    if (now >= nextWindow) {
                        peak = sample
                        nextWindow = now + 1_000
                    } else {
                        peak = maxOf(peak, sample)
                    }
                }
                delay(50)
            }
        }
    }
    val label = tr("עוצמת קליטה", "Input level")
    val percent = tr("%1 אחוז", "%1 percent", listOf(NumberText.numeral((said * 100).roundToInt())))
    val teal = if (onLightScreen()) Color(0xFF00687B) else Color(0xFF57D7E8)
    val signal = savedGreen()
    // The peak is a signal color. High-contrast warning text can be nearly white.
    val hot = OzenColors.statusWarn(dark = !onLightScreen())
    val tones = remember(teal, signal, hot) {
        Brush.horizontalGradient(0f to teal, 0.52f to signal, 0.80f to signal, 0.86f to hot, 1f to hot)
    }
    val track = MaterialTheme.colorScheme.outline
    val marker = MaterialTheme.colorScheme.onSurface
    Column(
        modifier.fillMaxWidth().clearAndSetSemantics {
            contentDescription = label
            stateDescription = percent
            progressBarRangeInfo = ProgressBarRangeInfo(said, 0f..1f)
        },
        verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
    ) {
        Text(label, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurface)
        Canvas(Modifier.fillMaxWidth().height(20.dp)) {
            val levelNow = if (reducedMotion) said else shown.value
            val count = (size.width / 10.dp.toPx()).roundToInt().coerceAtLeast(1)
            val step = size.width / count
            val width = step * 0.7f
            val radius = CornerRadius(3.dp.toPx())
            scale(scaleX = if (layoutDirection == LayoutDirection.Rtl) -1f else 1f, scaleY = 1f) {
                repeat(count) { index ->
                    val amount = (levelNow * count - index).coerceIn(0f, 1f)
                    val height = size.height * (0.25f + 0.75f * amount)
                    val topLeft = Offset(step * index + (step - width) / 2, (size.height - height) / 2)
                    if (amount > 0f) {
                        drawRoundRect(tones, topLeft, Size(width, height), radius)
                    } else {
                        drawRoundRect(track, topLeft, Size(width, height), radius)
                    }
                }
                if (!reducedMotion && peak > maxOf(levelNow, shown.targetValue) + 1f / count) {
                    val tick = minOf(2.dp.toPx(), size.width)
                    val left = (peak * size.width - tick / 2).coerceIn(0f, size.width - tick)
                    drawRoundRect(marker, Offset(left, 0f), Size(tick, size.height), radius)
                }
            }
        }
    }
}

private fun inputSummary(input: AudioInputDescriptor): String =
    if (PhoneSound.isPhoneSound(input.uid)) PhoneSound.summary else inputTypeName(input.portType)

private fun inputIcon(input: AudioInputDescriptor): ImageVector = if (PhoneSound.isPhoneSound(input.uid)) Icons.Rounded.PhoneAndroid else inputIcon(input.portType)

private fun inputIcon(type: AudioPortType): ImageVector = when (type) {
    AudioPortType.BuiltInMic -> Icons.Rounded.Mic
    AudioPortType.Bluetooth -> Icons.Rounded.Bluetooth
    AudioPortType.Wired -> Icons.Rounded.Headset
    AudioPortType.Usb -> Icons.Rounded.Usb
    AudioPortType.HearingAid -> Icons.Rounded.Hearing
    AudioPortType.RemoteMic -> Icons.Rounded.SettingsInputAntenna
    AudioPortType.Other -> Icons.Rounded.Mic
}

internal fun inputTypeName(type: AudioPortType): String = when (type) {
    AudioPortType.BuiltInMic -> tr("מובנה", "Built-in")
    AudioPortType.Bluetooth -> "Bluetooth"
    AudioPortType.Wired -> tr("חוטי", "Wired")
    AudioPortType.Usb -> "USB"
    AudioPortType.HearingAid -> tr("מכשיר שמיעה", "Hearing aid")
    AudioPortType.RemoteMic -> tr("מיקרופון מרוחק", "Remote microphone")
    AudioPortType.Other -> tr("אחר", "Other")
}

/** What the caption bar's microphone button says: the phone's own is just "Phone". */
internal fun inputShortName(input: AudioInputDescriptor): String =
    if (input.portType == AudioPortType.BuiltInMic) tr("טלפון", "Phone") else input.portName
