package com.arbelonson.ozen

import android.os.Build
import androidx.compose.animation.core.LinearOutSlowInEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.FactCheck
import androidx.compose.material.icons.rounded.PauseCircle
import androidx.compose.material.icons.rounded.Speed
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.ByteSize
import com.arbelonson.ozen.core.CaptionProblemText
import com.arbelonson.ozen.core.PhoneCheckState
import com.arbelonson.ozen.core.PhoneModel
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelChoice
import com.arbelonson.ozen.core.PhoneModelDeletion
import com.arbelonson.ozen.core.PhoneModelEstimate
import com.arbelonson.ozen.core.PhoneModelFit
import com.arbelonson.ozen.core.PhoneModelLanguage
import com.arbelonson.ozen.core.PhoneModelShelf
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.TranscriptionProgress
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.DialogText
import com.arbelonson.ozen.ui.OzenColors
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.SettingsGroup
import com.arbelonson.ozen.ui.TonalButton
import kotlinx.coroutines.launch

internal fun recommendedPhoneModel(language: UILanguage, measuredGflops: Double?, memory: Long?): PhoneModel =
    PhoneModelEstimate.recommend(language, measuredGflops, memory)

@Composable
internal fun PhoneModelPicker(settings: AppSettings, models: PhoneModels, chooseBestAfterTest: Boolean) {
    val installed by models.installed.collectAsStateWithLifecycle()
    val partial by models.partial.collectAsStateWithLifecycle()
    val switching by models.switching.collectAsStateWithLifecycle()
    val check by models.check.collectAsStateWithLifecycle()
    val busy by models.captionsBusy.collectAsStateWithLifecycle()
    val memory = models.totalMemoryBytes
    val language = settings.spokenLanguage
    // A speed that came over from another phone with the settings is not
    // this phone's: it rated the models and recommended one for the old
    // phone, and its test counted as already taken here.
    val speed = settings.gflopsOn(Build.MODEL.orEmpty())
    // A model refused for too little memory is never used: the one in use
    // stays chosen, and the refusal shows under the refused model's row.
    val chosen = switching.takeIf { it !is PhoneModelSwitch.TooLittleMemory }?.fileOrNull ?: settings.phoneModel.file
    val best = recommendedPhoneModel(language, speed, memory)
    Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
        PhoneTest(check, tested = speed != null, captionsBusy = busy) { models.runCheck(chooseBestAfterTest) }
        val hidden = PhoneModelShelf.notOffered(language, installed, partial)
        val listed = PhoneModelCatalog.offered(language) + hidden
        PhoneModelLanguage.everyModelNote(language)?.let {
            Text(it, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.testTag("phone-model-language-note"))
        }
        SettingsGroup(modifier = Modifier.selectableGroup().testTag("phone-model-list")) {
            val downloading = (switching as? PhoneModelSwitch.Downloading)?.file
            for (model in listed) {
                item {
                    val deletable = PhoneModelShelf.canDelete(model.file, installed, partial, model.file == settings.phoneModel.file, downloading)
                    ModelRow(model, language, speed, memory, best, model.file == chosen, model.file in installed, partial[model.file], model !in hidden, deletable, switching, onDelete = { models.delete(model.file) }) { models.choose(model.file, byHand = true) }
                }
            }
        }
        val picked = PhoneModelCatalog.effective(language, chosen)
        if (speed != null && PhoneModelEstimate.fit(picked, speed, memory) != PhoneModelFit.KeepsUp) {
            Caution(tr("בטלפון הזה ייתכן שהמודל הזה לא יעמוד בקצב הדיבור. אפשר להשתמש בו בכל זאת.", "On this phone this model may lag behind the speech. You can still use it."))
        }
        // A cheap phone lands on a model that gets much of the speech wrong,
        // and nothing said that a computer at home or a cloud service would
        // do far better.
        val phoneOwn = settings.engine == TranscriptionEngineKind.WhisperKit || settings.engine == TranscriptionEngineKind.AppleSpeech
        if (speed != null && phoneOwn && PhoneModelLanguage.writes(best.variant, language) && PhoneModelEstimate.onlyLightModelsFit(language, speed, memory)) {
            Text(
                tr(
                    "בטלפון הזה המודלים המדויקים כבדים מדי, והקלים טועים לא מעט. מחשב בבית או שירות ענן יכולים לכתוב כתוביות מדויקות יותר. אפשר לחבר אחד מהם בהגדרות.",
                    "On this phone the accurate models are too heavy, and the light ones make quite a few mistakes. A home computer or a cloud service can write more accurate captions. You can connect one in Settings.",
                ),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.testTag("light-model-note"),
            )
        }
        // After a language change, the switch may no longer have a row.
        if (listed.none { it.file == switching.fileOrNull }) SwitchNote(switching, PhoneModelChoice.canRetry(switching, language)) { models.choose(it, byHand = true) }
    }
}

internal val PhoneModelSwitch.fileOrNull: String?
    get() = when (this) {
        PhoneModelSwitch.Idle -> null
        is PhoneModelSwitch.Downloading -> file
        is PhoneModelSwitch.NotEnoughRoom -> file
        is PhoneModelSwitch.TooLittleMemory -> file
        is PhoneModelSwitch.WaitingForWiFi -> file
        is PhoneModelSwitch.Offline -> file
        is PhoneModelSwitch.Retrying -> file
        is PhoneModelSwitch.Failed -> file
    }

@Composable
private fun PhoneTest(check: PhoneCheckState, tested: Boolean, captionsBusy: Boolean, onTest: () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
        val running = check as? PhoneCheckState.Running
        val label = if (tested) tr("בדיקה חוזרת של הטלפון", "Test this phone again") else tr("בדיקת הטלפון הזה", "Test this phone")
        TonalButton(label, onTest, Modifier.fillMaxWidth().testTag("phone-test"), icon = Icons.Rounded.Speed, enabled = running == null && !captionsBusy)
        if (running != null) {
            val percent = TranscriptionProgress.percent(running.fraction)
            val text = tr("בודקים את הטלפון… %1%", "Testing this phone… %1%", listOf("$percent"))
            ModelProgress(running.fraction)
            Text(text, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        } else if (check == PhoneCheckState.Failed) {
            Warning(tr("לא היה אפשר להריץ את הבדיקה. נסו שוב.", "The test could not run. Try again."))
        } else if (captionsBusy) {
            Text(
                tr("כדי לבדוק את הטלפון, צריך לעצור את הכתוביות: הבדיקה צריכה את כל כוח העיבוד שלו.", "Stop the captions to test this phone. The test needs all of its power."),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        } else {
            Text(
                tr("הבדיקה לוקחת כעשר שניות ולא מורידה שום דבר.", "The test takes about ten seconds and downloads nothing."),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
    }
}

@Composable
private fun ModelRow(
    model: PhoneModel,
    language: UILanguage,
    speed: Double?,
    memory: Long?,
    best: PhoneModel,
    selected: Boolean,
    onPhone: Boolean,
    leftoverBytes: Long?,
    choosable: Boolean,
    deletable: Boolean,
    switching: PhoneModelSwitch,
    onDelete: suspend () -> PhoneModelDeletion.Result,
    onSelect: () -> Unit,
) {
    val tag = when {
        best.file != model.file || !PhoneModelLanguage.writes(model.variant, language) -> null
        speed != null -> tr("מומלץ לטלפון הזה", "Recommended for this phone")
        else -> tr("מומלץ", "Recommended")
    }
    val progress = (switching as? PhoneModelSwitch.Downloading)?.takeIf { it.file == model.file }
    val notice = switching.takeIf { it.fileOrNull == model.file }?.let(::switchNoteText)
    var asking by rememberSaveable(model.file) { mutableStateOf(false) }
    var failed by rememberSaveable(model.file) { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val colors = MaterialTheme.colorScheme
    val row = key(model.file) { Modifier.fillMaxWidth().modelHighlight(selected) }
    Column(row) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 56.dp)
                .selectable(selected = selected, enabled = choosable, onClick = onSelect, role = Role.RadioButton)
                .testTag("phone-model-" + model.file)
                .padding(horizontal = OzenSpacing.Page, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                Text(
                    model.displayName,
                    modifier = Modifier.weight(1f),
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                    color = if (selected) colors.onPrimaryContainer else colors.onSurface,
                )
                RadioButton(selected = selected, onClick = null, enabled = choosable)
            }
            tag?.let { Text(it, style = MaterialTheme.typography.labelLarge, fontWeight = FontWeight.SemiBold, color = colors.primary) }
            Text(com.arbelonson.ozen.core.phoneVoiceDestination(), style = MaterialTheme.typography.bodyMedium)
            ModelFileStatus(model, choosable, onPhone, leftoverBytes, progress)
            if (choosable) {
                ModelComparison(model, language, speed?.let { PhoneModelEstimate.fit(model, it, memory) })
            } else {
                Text(tr("מתאים לעברית בלבד, ולכן אי אפשר לבחור בו בשפה הזו.", "For Hebrew only, so it can’t be chosen in this language."), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant, modifier = Modifier.testTag("phone-model-hebrew-only-note-" + model.file))
            }
            Text(model.note, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
            // Where no phone model can write the language, the note above the list says it once.
            if (choosable && PhoneModelLanguage.anyModelWrites(language)) {
                PhoneModelLanguage.note(model.variant, language)?.let { Text(it, style = MaterialTheme.typography.bodyMedium) }
            }
        }
        // Outside the row's merged radio button, so TalkBack reads it out when
        // it appears instead of folding it silently into the row.
        notice?.let {
            Text(
                it,
                style = MaterialTheme.typography.bodyMedium,
                color = if (progress != null) colors.onSurfaceVariant else OzenColors.statusWarn(dark = !onLightScreen()),
                modifier = Modifier
                    .padding(start = 16.dp, end = 16.dp, bottom = 8.dp)
                    .then(if (progress == null) Modifier.testTag("phone-model-trouble-" + model.file) else Modifier)
                    .semantics { liveRegion = LiveRegionMode.Polite },
            )
            if (choosable && switching is PhoneModelSwitch.Failed) ModelSwitchRetry(onRetry = onSelect)
        }
        if (deletable) {
            val action = tr("מחיקת המודל ״\u2068%1\u2069״", "Delete model “%1”", listOf(model.displayName))
            TextButton(
                onClick = { asking = true },
                modifier = Modifier.align(Alignment.End).padding(horizontal = OzenSpacing.Unit)
                    .heightIn(min = OzenSpacing.MinTouch).widthIn(min = OzenSpacing.MinTouch)
                    .testTag("phone-model-delete-" + model.file).semantics { contentDescription = action },
            ) { Text(tr("מחיקה", "Delete"), Modifier.clearAndSetSemantics {}) }
        }
    }
    if (asking) {
        AlertDialog(
            onDismissRequest = { asking = false },
            title = { Text(tr("למחוק את המודל ״\u2068%1\u2069״ מהטלפון?", "Delete %1 from the phone?", listOf(model.displayName))) },
            text = { DialogText(tr("אפשר להוריד אותו שוב בכל עת.", "It can be downloaded again anytime.")) },
            confirmButton = {
                TextButton(
                    onClick = {
                        asking = false
                        scope.launch { if (onDelete() == PhoneModelDeletion.Result.Failed) failed = true }
                    },
                    modifier = Modifier.testTag("phone-model-delete-confirm"),
                ) { Text(tr("מחיקה", "Delete"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { asking = false }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
    if (failed) {
        AlertDialog(
            onDismissRequest = { failed = false },
            title = { Text(tr("המחיקה נכשלה", "Delete failed")) },
            confirmButton = { TextButton(onClick = { failed = false }) { Text(tr("אישור", "OK")) } },
        )
    }
}

// Keep the choice visible when large text pushes its radio button above the viewport.
// Only the new mark grows. Remove the old one as soon as the selection changes.
@Composable
private fun Modifier.modelHighlight(selected: Boolean): Modifier {
    val colors = MaterialTheme.colorScheme
    val reveal = if (ReducedMotion.isOn()) null else animateFloatAsState(
        targetValue = if (selected) 1f else 0f,
        animationSpec = if (selected) tween(200, easing = LinearOutSlowInEasing) else snap(),
        label = "Phone model selection",
    )
    if (!selected) return this
    return drawBehind {
        val amount = reveal?.value ?: 1f
        drawRect(colors.primaryContainer.copy(alpha = 0.2f + 0.4f * amount))
        val radius = (center.y - 12.dp.toPx()) * (0.2f + 0.8f * amount)
        val margin = OzenSpacing.Unit.toPx()
        val x = if (layoutDirection == LayoutDirection.Rtl) size.width - margin else margin
        drawLine(colors.primary, Offset(x, center.y - radius), Offset(x, center.y + radius), strokeWidth = 3.dp.toPx(), cap = StrokeCap.Round)
    }
}

@Composable
private fun ModelFileStatus(
    model: PhoneModel,
    choosable: Boolean,
    onPhone: Boolean,
    leftoverBytes: Long?,
    progress: PhoneModelSwitch.Downloading?,
) {
    val colors = MaterialTheme.colorScheme
    val fraction = progress?.fraction?.toFloat()
    val (place, icon, tint) = when {
        progress?.checking == true -> Triple(tr("בודקים את הקובץ…", "Checking the file…"), Icons.Rounded.FactCheck, colors.primary)
        fraction != null -> {
            val percent = TranscriptionProgress.percent(fraction)
            Triple(tr("מורידים… %1%", "Downloading… %1%", listOf("$percent")), Icons.Rounded.Download, colors.primary)
        }
        onPhone -> Triple(tr("כבר בטלפון", "Already on the phone"), Icons.Rounded.CheckCircle, if (choosable) savedGreen() else colors.onSurfaceVariant)
        leftoverBytes != null -> Triple(
            tr("הורדה שלא הושלמה, %1 בטלפון", "Unfinished download, %1 on the phone", listOf(ByteSize.text(leftoverBytes))),
            Icons.Rounded.PauseCircle,
            OzenColors.statusWarn(dark = !onLightScreen()),
        )
        else -> Triple(tr("הורדה של %1", "Download of %1", listOf(ByteSize.text(model.bytes))), Icons.Rounded.Download, colors.onSurfaceVariant)
    }
    val hebrewOnly = if (model.isHebrewOnly && choosable) " · " + tr("עברית בלבד", "Hebrew only") else ""
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(18.dp))
        Text(place + hebrewOnly, style = MaterialTheme.typography.labelLarge, color = if (progress != null) colors.primary else colors.onSurface)
    }
    if (fraction != null) key(model.file) { ModelProgress(fraction, checking = progress?.checking == true) }
}

@Composable
private fun ModelProgress(fraction: Float, checking: Boolean = false) {
    val bar = Modifier.fillMaxWidth().height(6.dp).clearAndSetSemantics {}
    val track = MaterialTheme.colorScheme.outlineVariant
    val still = ReducedMotion.isOn()
    if (checking && !still) {
        LinearProgressIndicator(modifier = bar, trackColor = track)
    } else {
        val fill = if (still) null else animateFloatAsState(
            targetValue = fraction,
            animationSpec = tween(150, easing = LinearOutSlowInEasing),
            label = "Phone model progress",
        )
        // Ease the last percentage point only. Resuming a partial file must not
        // replay the earlier download, and a retry must never show extra bytes.
        LinearProgressIndicator(
            progress = { fill?.value?.coerceIn(fraction - 0.01f, fraction) ?: fraction },
            modifier = bar,
            trackColor = track,
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ModelComparison(model: PhoneModel, language: UILanguage, fit: PhoneModelFit?) {
    FlowRow(
        horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Page),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Rating(if (language == UILanguage.Hebrew) tr("עברית", "Hebrew") else tr("דיוק", "Accuracy"), model.quality(language))
        fit?.let { FitLabel(it) }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Rating(label: String, value: Int) {
    val spoken = tr("%1 %2 מתוך 5", "%1 %2 out of 5", listOf(label, "$value"))
    val colors = MaterialTheme.colorScheme
    val diameter = with(LocalDensity.current) { 9.sp.toDp() }
    FlowRow(
        modifier = Modifier.clearAndSetSemantics { contentDescription = spoken },
        horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text(label, style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant)
        Row(Modifier.align(Alignment.CenterVertically), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            repeat(5) { index ->
                val mark = if (index < value) Modifier.background(colors.primary, CircleShape) else Modifier.border(1.5.dp, colors.outline, CircleShape)
                Box(Modifier.size(diameter).then(mark))
            }
        }
    }
}

@Composable
private fun FitLabel(fit: PhoneModelFit) {
    when (fit) {
        PhoneModelFit.KeepsUp -> Text(tr("עומד בקצב", "Keeps up"), style = MaterialTheme.typography.labelLarge, color = savedGreen())
        PhoneModelFit.ALittleBehind -> Text(tr("מתעכב קצת", "A little behind"), style = MaterialTheme.typography.labelLarge, color = OzenColors.statusWarn(dark = !onLightScreen()))
        PhoneModelFit.TooSlow -> Text(tr("איטי מדי בטלפון הזה", "Too slow on this phone"), style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.error)
    }
}

@Composable
private fun SwitchNote(switching: PhoneModelSwitch, canRetry: Boolean, onRetry: (String) -> Unit) {
    switchNoteText(switching)?.let {
        val cautious = switching !is PhoneModelSwitch.Downloading
        if (cautious) Column {
            Caution(it)
            if (canRetry && switching is PhoneModelSwitch.Failed) ModelSwitchRetry { onRetry(switching.file) }
        } else Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
    }
}

private fun switchNoteText(switching: PhoneModelSwitch): String? =
    when (switching) {
        PhoneModelSwitch.Idle -> null
        is PhoneModelSwitch.Downloading -> tr("הכתוביות ממשיכות עם המודל הנוכחי עד שהחדש יהיה מוכן.", "Captions keep using the current model until the new one is ready.")
        is PhoneModelSwitch.NotEnoughRoom -> tr("אין מקום להורדה. צריך לפנות עוד %1 MB.", "There is no room to download it. Free up %1 MB more.", listOf("${switching.megabytes}"))
        is PhoneModelSwitch.TooLittleMemory -> CaptionProblemText.notEnoughMemory()
        is PhoneModelSwitch.WaitingForWiFi -> tr("ממתינים ל־Wi‑Fi כדי להוריד. בהגדרות אפשר לאשר הורדה גם בחבילת הגלישה.", "Waiting for Wi‑Fi to download it. Downloads on mobile data can be allowed in Settings.")
        is PhoneModelSwitch.Offline -> tr("אין חיבור לאינטרנט, ולכן אי אפשר להוריד.", "There is no internet connection to download it.")
        is PhoneModelSwitch.Retrying -> tr("ההורדה נעצרה. מנסים שוב אוטומטית.", "The download stopped. Trying again on its own.")
        is PhoneModelSwitch.Failed -> tr("ההורדה נכשלה. כדי לנסות שוב, בחרו את המודל מחדש.", "The download failed. Choose the model again to try again.")
    }
