package com.arbelonson.ozen

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Mic
import androidx.compose.material.icons.rounded.MicOff
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.OutlinedTextFieldDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.ConversationStats
import com.arbelonson.ozen.core.NumberText
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.DialogText
import com.arbelonson.ozen.ui.GroupFootnote
import com.arbelonson.ozen.ui.OzenScreen
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.PrimaryButton
import com.arbelonson.ozen.ui.TonalButton
import java.util.UUID
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.job
import kotlinx.coroutines.launch

private const val RECORDING_SECONDS = 30

/**
 * A voice being recorded, held by the app rather than the screen, as the
 * iPhone's recording task: turning the phone partway through used to stop
 * it, nothing saved and nothing said. Its outcome names the screen that
 * started it, so a later "New speaker" isn't closed by an earlier save.
 * It says a saved voice itself, as the iPhone's task does: Cancel while the
 * voiceprint was being made closed the screen first, and the save that
 * followed was never told to TalkBack.
 */
internal object SpeakerRecordings {
    class Outcome(val screen: String, val saved: Boolean)

    private val scope = MainScope()
    private var job: Job? = null

    /** How far the recording is, 0 to 1, or null while none runs. */
    val progress = MutableStateFlow<Double?>(null)
    val outcome = MutableStateFlow<Outcome?>(null)

    fun start(context: Context, screen: String, speakers: SpeakerBook, name: String) {
        job?.cancel()
        outcome.value = null
        progress.value = 0.0
        job = scope.launch {
            val mine = coroutineContext.job
            try {
                val saved = speakers.recordSpeaker(name, RECORDING_SECONDS.toDouble()) { if (job === mine) progress.value = it }
                if (saved) ScreenReader.said(context, tr("הקול נשמר: %1", "Voice saved: %1", listOf(name)))
                if (saved || isActive) outcome.value = Outcome(screen, saved)
            } finally {
                if (job === mine) {
                    job = null
                    progress.value = null
                }
            }
        }
    }

    fun stop() {
        job?.cancel()
    }

    /** Whether Ozen may use the microphone; device tests stand in for a refusal. */
    var microphoneAllowed: (Context) -> Boolean = { it.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED }

    /** Asks the phone for the microphone; device tests give the answer themselves. */
    var askForMicrophone: (ask: () -> Unit, answer: (Boolean) -> Unit) -> Unit = { ask, _ -> ask() }
}

@Composable
fun SpeakerEnrollmentScreen(speakers: SpeakerBook, onClose: () -> Unit) {
    val screen = rememberSaveable { UUID.randomUUID().toString() }
    var name by rememberSaveable { mutableStateOf("") }
    val progress by SpeakerRecordings.progress.collectAsState()
    val outcome by SpeakerRecordings.outcome.collectAsState()
    val recording = progress != null
    val context = LocalContext.current
    val focus = LocalFocusManager.current
    val largeText = LocalDensity.current.fontScale > LARGEST_ORDINARY_FONT_SCALE
    AnnounceWhenShown(recording, tr("מקליטים, אפשר לדבר עכשיו", "Recording, speak now"))
    val mine = outcome?.takeIf { it.screen == screen }
    LaunchedEffect(mine) {
        if (mine?.saved == true) {
            SpeakerRecordings.outcome.value = null
            onClose()
        }
    }
    // Once the half minute is in, closing leaves the voiceprint to be saved:
    // stopping then threw away a finished recording, nothing said.
    val stop = {
        if ((SpeakerRecordings.progress.value ?: 0.0) < 1.0) SpeakerRecordings.stop()
    }
    val cancel = {
        stop()
        onClose()
    }
    val start = { SpeakerRecordings.start(context.applicationContext, screen, speakers, name.trim()) }
    // Without the microphone the half minute recorded nothing and ended as
    // "too short or too quiet". The phone is asked first, and a refusal
    // says what is missing and where to allow it.
    var noMicrophone by rememberSaveable { mutableStateOf(false) }
    // A second tap while the phone's question is on its way would ask again
    // and start a second recording over the first once both are answered.
    var askingMicrophone by rememberSaveable { mutableStateOf(false) }
    val answered = { granted: Boolean ->
        askingMicrophone = false
        if (granted) start() else noMicrophone = true
    }
    val askMicrophone = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission(), answered)
    val record = {
        focus.clearFocus()
        if (SpeakerRecordings.microphoneAllowed(context)) {
            start()
        } else if (!askingMicrophone) {
            askingMicrophone = true
            SpeakerRecordings.askForMicrophone({ askMicrophone.launch(Manifest.permission.RECORD_AUDIO) }, answered)
        }
    }
    // As the iPhone's sheet, which can't be swiped away mid-recording: a
    // stray back gesture would throw away half a minute of her voice. Read
    // as it is now, not as last drawn: a gesture right after the tap on
    // Record came before the screen showed the recording.
    BackHandler { if (SpeakerRecordings.progress.value == null) cancel() }
    OzenScreen(tr("דובר חדש", "New speaker"), modifier = Modifier.imePadding(), onClose = cancel, closeLabel = tr("ביטול", "Cancel")) {
        OutlinedTextField(
            value = name,
            onValueChange = { name = it },
            label = { Text(tr("שם", "Name")) },
            placeholder = { Text(tr("לדוגמה: סבתא", "For example: Grandma")) },
            singleLine = true,
            enabled = !recording && !askingMicrophone,
            shape = MaterialTheme.shapes.medium,
            colors = OutlinedTextFieldDefaults.colors(
                disabledTextColor = MaterialTheme.colorScheme.onSurface,
                disabledLabelColor = MaterialTheme.colorScheme.onSurfaceVariant,
            ),
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Words, autoCorrectEnabled = false, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { focus.clearFocus() }),
            modifier = Modifier.fillMaxWidth().padding(top = OzenSpacing.Unit),
        )
        if (recording) {
            RecordingControls(progress ?: 0.0, speakers, stop)
        } else {
            Text(
                tr("הקלטה", "Recording"),
                style = MaterialTheme.typography.titleMedium,
                modifier = Modifier.padding(top = OzenSpacing.Unit).semantics { heading() },
            )
        }
        // Read before Record is pressed, not after: the half minute is
        // running by then, and a screen reader reading it out goes into the
        // recording.
        Text(
            tr("בקשו מהאדם לדבר בטבעיות, במרחק רגיל מהמיקרופון שנבחר. אם הפס לא זז כשמדברים, המיקרופון לא קולט כלום. הכתוביות והתראות הצליל מושהות בזמן ההקלטה.", "Ask the person to speak naturally, at a normal distance from the selected microphone. If the bar doesn’t move while the person speaks, the microphone isn’t hearing anything. Captions and sound alerts are paused during recording."),
            style = MaterialTheme.typography.bodyLarge,
        )
        if (!recording) {
            PrimaryButton(
                tr("הקלטה ושמירה (%1 שניות)", "Record and save (%1 seconds)", listOf(NumberText.numeral(RECORDING_SECONDS))),
                record,
                Modifier.fillMaxWidth().padding(vertical = OzenSpacing.Unit),
                icon = if (largeText) null else Icons.Rounded.Mic,
                enabled = name.isNotBlank() && !askingMicrophone,
            )
        }
        GroupFootnote(
            tr("ההקלטה עצמה לא נשמרת — רק ״טביעת קול״ מספרית קצרה שממנה אי אפשר לשחזר את הדיבור.", "The recording itself isn’t saved — only a short numeric “voiceprint” that the speech can’t be reconstructed from."),
        )
        GroupFootnote(
            tr("כדי לשפר את הזיהוי, הקליטו כל אדם 3–4 פעמים תחת אותו שם, בימים שונים ובמקומות שונים: בחדר שקט, כשהטלוויזיה פועלת ברקע ומהצד השני של החדר.", "For better recognition, record each person 3–4 times under the same name, on different days and in different places: a quiet room, with the TV on, from across the room."),
            modifier = Modifier.padding(bottom = OzenSpacing.Section),
        )
    }
    if (noMicrophone) {
        AlertDialog(
            onDismissRequest = { noMicrophone = false },
            icon = { Icon(Icons.Rounded.MicOff, contentDescription = null) },
            title = { Text(tr("אין גישה למיקרופון", "No microphone access")) },
            text = { DialogText(tr("כדי להקליט קול צריך גישה למיקרופון. אפשר לאשר אותה בהגדרות הטלפון.", "Recording a voice needs microphone access. You can allow it in the phone’s Settings.")) },
            confirmButton = {
                TextButton(onClick = {
                    noMicrophone = false
                    context.startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null)))
                }) { Text(tr("פתיחת הגדרות הטלפון", "Open the phone’s settings")) }
            },
            dismissButton = { TextButton(onClick = { noMicrophone = false }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
    if (mine?.saved == false) {
        AlertDialog(
            onDismissRequest = { SpeakerRecordings.outcome.value = null },
            icon = { Icon(Icons.Rounded.Warning, contentDescription = null) },
            title = { Text(tr("ההקלטה קצרה או שקטה מדי", "The recording is too short or too quiet")) },
            text = { DialogText(tr("לא הצלחנו להפיק טביעת קול. ודאו שהמיקרופון הנכון נבחר ושהאדם מדבר לאורך כל ההקלטה.", "A voiceprint couldn’t be made. Make sure the right microphone is selected and the person speaks throughout the recording.")) },
            confirmButton = { TextButton(onClick = { SpeakerRecordings.outcome.value = null }) { Text(tr("אישור", "OK")) } },
        )
    }
}

@Composable
private fun RecordingControls(fraction: Double, speakers: SpeakerBook, stop: () -> Unit) {
    val controls = remember { BringIntoViewRequester() }
    val saving = fraction >= 1.0
    LaunchedEffect(saving) {
        withFrameNanos {}
        controls.bringIntoView()
    }
    Column(
        modifier = Modifier.fillMaxWidth().bringIntoViewRequester(controls).padding(vertical = OzenSpacing.Unit),
        verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
    ) {
        if (saving) {
            Text(
                tr("שומרים את טביעת הקול…", "Saving the voiceprint…"),
                style = MaterialTheme.typography.titleLarge,
                modifier = Modifier.semantics {
                    heading()
                    liveRegion = LiveRegionMode.Polite
                },
            )
            if (!ReducedMotion.isOn()) LinearProgressIndicator(modifier = Modifier.fillMaxWidth().height(8.dp).clearAndSetSemantics {})
        } else {
            RecordingTime((fraction * RECORDING_SECONDS).toInt())
            RecordingProgress(fraction)
            LevelMeter(level = { speakers.inputLevel }, active = true, modifier = Modifier.padding(top = OzenSpacing.Unit))
            TonalButton(
                tr("עצירה בלי לשמור", "Stop without saving"),
                stop,
                Modifier.fillMaxWidth().padding(top = OzenSpacing.Unit),
                icon = if (LocalDensity.current.fontScale > LARGEST_ORDINARY_FONT_SCALE) null else Icons.Rounded.Stop,
            )
        }
    }
}

@Composable
private fun RecordingProgress(fraction: Double) {
    val reducedMotion = ReducedMotion.isOn()
    val recorded = if (reducedMotion) (fraction * RECORDING_SECONDS).toInt() / RECORDING_SECONDS.toFloat() else fraction.toFloat()
    val fill = if (reducedMotion) null else animateFloatAsState(
        targetValue = recorded,
        animationSpec = tween(80, easing = LinearEasing),
        label = "Voice recording",
    )
    val colors = MaterialTheme.colorScheme
    Canvas(Modifier.fillMaxWidth().height(10.dp).clearAndSetSemantics {}) {
        // Only ease the last tenth of a second. Never advance ahead of received audio.
        val progress = fill?.value?.coerceIn(recorded - 0.1f / RECORDING_SECONDS, recorded) ?: recorded
        val ends = CornerRadius(size.height / 2)
        drawRoundRect(colors.surfaceContainerHighest, cornerRadius = ends)
        scale(scaleX = if (layoutDirection == LayoutDirection.Rtl) -1f else 1f, scaleY = 1f) {
            drawRoundRect(colors.primary, size = Size(size.width * progress, size.height), cornerRadius = ends)
            for (second in 5 until RECORDING_SECONDS step 5) {
                val mark = second.toFloat() / RECORDING_SECONDS
                drawCircle(
                    color = if (mark <= progress) colors.onPrimary else colors.outline,
                    radius = 1.5.dp.toPx(),
                    center = Offset(size.width * mark, size.height / 2),
                )
            }
        }
    }
}

@Composable
private fun RecordingTime(seconds: Int) {
    val label = tr("הקלטה", "Recording")
    val spoken = tr("%1 מתוך %2", "%1 of %2", listOf(ConversationStats.secondsText(seconds), ConversationStats.secondsText(RECORDING_SECONDS)))
    Text(
        tr("מקליטים… %1/%2 שניות", "Recording… %1/%2 seconds", listOf(NumberText.numeral(seconds), NumberText.numeral(RECORDING_SECONDS))),
        style = MaterialTheme.typography.titleLarge.copy(fontFeatureSettings = "tnum"),
        fontWeight = FontWeight.SemiBold,
        color = MaterialTheme.colorScheme.primary,
        modifier = Modifier.semantics {
            heading()
            contentDescription = label
            stateDescription = spoken
            progressBarRangeInfo = ProgressBarRangeInfo(seconds.toFloat(), 0f..RECORDING_SECONDS.toFloat())
        },
    )
}
