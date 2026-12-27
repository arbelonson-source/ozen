package com.arbelonson.ozen

import android.os.SystemClock
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Bluetooth
import androidx.compose.foundation.layout.height
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.material.icons.rounded.SettingsInputAntenna
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.Headset
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material.icons.rounded.MicOff
import androidx.compose.material.icons.rounded.Refresh
import androidx.compose.material.icons.rounded.Usb
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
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
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPortType
import com.arbelonson.ozen.core.PhoneSound
import com.arbelonson.ozen.core.RoutedElsewhere
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.EmptyState
import com.arbelonson.ozen.ui.SettingsGroup
import kotlin.math.roundToInt
import kotlinx.coroutines.delay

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
    LaunchedEffect(Unit) { onRefresh() }
    SettingsPageFrame(
        tr("בחירת מיקרופון", "Choose microphone"),
        onClose = onClose,
        closeLabel = tr("סגירה", "Close"),
        actions = {
            val refresh = tr("רענון", "Refresh")
            if (largeText) {
                IconButton(onClick = onRefresh) {
                    Icon(Icons.Rounded.Refresh, contentDescription = refresh)
                }
            } else {
                TextButton(onClick = onRefresh) {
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
            val rows = MicPickerText.rows(inputs, selected)
            val marked = rows.firstOrNull { it.uid == selected?.uid }
            SettingsGroup(modifier = Modifier.selectableGroup(), dividerInset = if (largeText) 16.dp else 56.dp) {
                for (input in rows) {
                    item {
                        val title = MicPickerText.title(input)
                        ChoiceRow(
                            title,
                            inputSummary(input),
                            selected = input.uid == marked?.uid,
                            icon = if (largeText) null else inputIcon(input),
                        ) {
                            refused = if (onChoose(input)) null else title
                            refusedUid = input.uid
                        }
                    }
                }
            }
            val failure = MicPickerText.refusal(refused, refusedUid, marked)
            val notices = if (failure != null && marked == null) {
                listOf(tr("הטלפון לא עבר ל־״%1״. נסו לחבר אותו מחדש.", "The phone did not switch to “%1”. Try reconnecting it.", listOf(failure))) +
                    MicPickerText.notices(null, phoneSoundStopped, routedElsewhere)
            } else {
                MicPickerText.notices(failure, phoneSoundStopped, routedElsewhere)
            }
            if (notices.isNotEmpty()) {
                Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Icon(Icons.Rounded.Warning, contentDescription = null, tint = MaterialTheme.colorScheme.error)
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
            if (marked != null) Footnote(MicPickerText.listNote(listening, phoneSound))
        }

        SectionHeader(tr("עוצמת קליטה", "Input level"))
        SettingsGroup {
            item {
                Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    if (listening) {
                        key(selected?.uid) { LevelMeter(level, active = true) }
                    }
                    Text(
                        MicPickerText.meterNote(listening, phoneSound),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
            }
        }

        SectionHeader(tr("טיפים", "Tips"))
        SettingsGroup {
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
 * Read every 50 ms while active (captions running, or a voice being
 * recorded); empty, and said so, otherwise.
 * A screen reader says every change of the meter it is on, the bar's own
 * progress included, so what it is given moves at most once a second: the
 * loudest level of that second. The iPhone reads the value only when asked.
 */
@Composable
internal fun LevelMeter(level: () -> Float, active: Boolean) {
    var shown by remember { mutableFloatStateOf(0f) }
    var said by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(active) {
        val spoken = SpokenLevel()
        while (active) {
            shown = level().coerceIn(0f, 1f)
            said = spoken.heard(shown, SystemClock.uptimeMillis())
            delay(50)
        }
        shown = 0f
        said = 0f
    }
    val label = tr("עוצמת קליטה", "Input level")
    val percent = tr("%1 אחוז", "%1 percent", listOf("${(said * 100).roundToInt()}"))
    Box(
        Modifier.fillMaxWidth().height(12.dp).clearAndSetSemantics {
            contentDescription = label
            stateDescription = percent
            progressBarRangeInfo = ProgressBarRangeInfo(said, 0f..1f)
        },
    ) {
        LinearProgressIndicator(
            progress = { shown },
            color = MaterialTheme.colorScheme.primary,
            trackColor = MaterialTheme.colorScheme.surfaceContainerHighest,
            strokeCap = StrokeCap.Round,
            gapSize = 0.dp,
            drawStopIndicator = {},
            modifier = Modifier.fillMaxSize(),
        )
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
