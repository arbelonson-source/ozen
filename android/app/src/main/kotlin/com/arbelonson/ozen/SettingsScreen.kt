package com.arbelonson.ozen

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.EnterTransition
import androidx.compose.animation.ExitTransition
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.snap
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.List
import androidx.compose.material.icons.automirrored.rounded.OpenInNew
import androidx.compose.material.icons.automirrored.rounded.VolumeUp
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.ArrowDropDown
import androidx.compose.material.icons.rounded.ExpandLess
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material.icons.rounded.Error
import androidx.compose.material.icons.rounded.Update
import androidx.compose.material.icons.rounded.Warning
import androidx.compose.material.icons.rounded.Bedtime
import androidx.compose.material.icons.rounded.NightsStay
import androidx.compose.material.icons.rounded.BugReport
import androidx.compose.material.icons.rounded.Code
import androidx.compose.material.icons.rounded.Computer
import androidx.compose.material.icons.rounded.DeleteSweep
import androidx.compose.material.icons.rounded.Download
import androidx.compose.material.icons.rounded.Favorite
import androidx.compose.material.icons.rounded.FormatBold
import androidx.compose.material.icons.rounded.HelpOutline
import androidx.compose.material.icons.rounded.Hearing
import androidx.compose.material.icons.rounded.Info
import androidx.compose.material.icons.rounded.LightMode
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Memory
import androidx.compose.material.icons.rounded.NotificationsActive
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.PhoneAndroid
import androidx.compose.material.icons.rounded.Pin
import androidx.compose.material.icons.rounded.PlayArrow
import androidx.compose.material.icons.rounded.PrivacyTip
import androidx.compose.material.icons.rounded.RecordVoiceOver
import androidx.compose.material.icons.rounded.Remove
import androidx.compose.material.icons.rounded.Replay
import androidx.compose.material.icons.rounded.Spellcheck
import androidx.compose.material.icons.rounded.Translate
import androidx.compose.material.icons.rounded.VisibilityOff
import androidx.compose.material.icons.rounded.Wifi
import androidx.compose.material3.Icon
import androidx.compose.ui.graphics.vector.ImageVector
import com.arbelonson.ozen.core.HomeServerUpdateNotice
import com.arbelonson.ozen.core.NumberText
import com.arbelonson.ozen.core.PhoneModelLanguage
import com.arbelonson.ozen.ui.BesideOrUnder
import com.arbelonson.ozen.ui.Chevron
import com.arbelonson.ozen.ui.DialogText
import com.arbelonson.ozen.ui.LocalOzenHighContrast
import com.arbelonson.ozen.ui.OzenColors
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.OzenSlider
import com.arbelonson.ozen.ui.OzenTopBar
import com.arbelonson.ozen.ui.PrimaryButton
import com.arbelonson.ozen.ui.GroupFootnote
import com.arbelonson.ozen.ui.SettingRow
import com.arbelonson.ozen.ui.SettingSwitchRow
import com.arbelonson.ozen.ui.SettingsGroup
import com.arbelonson.ozen.ui.TonalButton
import com.arbelonson.ozen.ui.TrailingValue
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.input.InputMode
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onPlaced
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalInputModeManager
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.arbelonson.ozen.core.AlertNotificationContent
import com.arbelonson.ozen.core.AlertVibration
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.DrawnCaptionSize
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.BackgroundAlertPolicy
import com.arbelonson.ozen.core.BackupModel
import com.arbelonson.ozen.core.BackupModelStatus
import com.arbelonson.ozen.core.CaptionProblemText
import com.arbelonson.ozen.core.CloudKeyCheck
import com.arbelonson.ozen.core.CloudProvider
import com.arbelonson.ozen.core.SliderSpeech
import com.arbelonson.ozen.core.SpokenLanguageNote
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.CloudSpeech
import com.arbelonson.ozen.core.DisplayPreferences
import com.arbelonson.ozen.core.HomeServer
import com.arbelonson.ozen.core.HomeServerCheck
import com.arbelonson.ozen.core.KeywordAlert
import com.arbelonson.ozen.core.KeywordHit
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.QuietHours
import com.arbelonson.ozen.core.SoundAlertPreferences
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.core.SavingTroubleNotice
import com.arbelonson.ozen.core.SoundNearMisses
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
fun SettingsScreen(
    engineSettings: EngineSettings,
    settings: SettingsHolder,
    onClose: () -> Unit,
    onWords: ((List<String>) -> List<String>) -> Unit,
    onWordFixes: ((List<WordFix>) -> List<WordFix>) -> Unit,
    onImportantWords: ((List<KeywordAlert>) -> List<KeywordAlert>) -> Unit,
    canSay: (String) -> Boolean,
    onSpeak: (String) -> Unit,
    diagnostics: DiagnosticsSource,
    heard: List<KeywordHit> = emptyList(),
    heardBy: (KeywordHit) -> String? = { null },
    onAppLanguage: (AppLanguage) -> Unit = {},
    onShowWalkthrough: () -> Unit = {},
    onClearCaptions: ClearAgain.(keepingHistory: Boolean) -> Boolean = { true },
    historySaveFailing: () -> Boolean = { false },
    voiceNotice: String? = null,
    onSoundAlerts: (SoundAlertPreferences) -> Unit = {},
    onSoundsOnly: () -> Unit = {},
    soundNearMiss: (SoundEvent) -> SoundNearMisses.Entry? = { null },
    onFeel: (AlertVibration, SoundEvent.Importance?) -> Unit = { _, _ -> },
    onTryLight: (refused: () -> Unit) -> Unit = {},
    speakers: SpeakerBook,
    onCellularDownloads: (Boolean) -> Unit,
    backup: PhoneBackup? = null,
    scrollToBackup: Boolean = false,
    onScrolledToBackup: () -> Unit = {},
    phoneModels: PhoneModels? = null,
    microphone: com.arbelonson.ozen.core.AudioInputDescriptor? = null,
    onMicrophone: (() -> Unit)? = null,
) {
    val current = settings.current.collectAsStateWithLifecycle().value
    val cloudKeyDraft = rememberSaveable(current.cloudProvider) { mutableStateOf("") }
    val pairings by engineSettings.computerPairings.collectAsStateWithLifecycle()
    val addressDraft = key(pairings) {
        rememberSaveable(current.homeServerAddress) { mutableStateOf(current.homeServerAddress) }
    }
    val codeDraft = key(pairings) { rememberSaveable { mutableStateOf("") } }
    // As on the iPhone, what was typed but never saved with Done or its
    // button is kept as Settings closes instead of silently dropped.
    val closing = rememberCoroutineScope()
    LaunchedEffect(Unit) { engineSettings.loadKeyState() }
    // A key the phone failed to store keeps Settings open with the reason,
    // rather than closing as if the cloud were set up.
    var keyNotStored by rememberSaveable { mutableStateOf(false) }
    var addressNotKept by rememberSaveable { mutableStateOf(false) }
    var addressLost by rememberSaveable { mutableStateOf(true) }
    var codeLost by rememberSaveable { mutableStateOf(false) }
    var keyAlsoLost by rememberSaveable { mutableStateOf(false) }
    val finishClosing: (Boolean) -> Unit = { withKey ->
        closing.launch {
            var addressKept = true
            var codeKept = true
            var keyKept = true
            val typedCode = codeDraft.value
            val kept = engineSettings.saveUnsavedEntries(
                if (withKey) cloudKeyDraft.value else "",
                addressDraft.value,
                typedCode,
                target = current,
                onStored = {
                    addressKept = it.addressKept
                    codeKept = it.codeKept
                    // A code that is saved is not sent again on a retry, which would restart captions again.
                    if (it.codeStored && codeDraft.value == typedCode) codeDraft.value = ""
                },
                onKeyKept = { keyKept = it },
            )
            if (kept) {
                onClose()
            } else if (!addressKept || !codeKept) {
                addressLost = !addressKept
                codeLost = !codeKept
                keyAlsoLost = !keyKept
                addressNotKept = true
            } else {
                keyNotStored = true
            }
        }
    }
    if (addressNotKept) {
        AlertDialog(
            onDismissRequest = { addressNotKept = false },
            title = { Text(SavingTroubleNotice.title) },
            text = {
                val lost = listOfNotNull(
                    tr("הכתובת של המחשב בבית לא נשמרה בטלפון, ותיעלם אחרי הפעלה מחדש.", "The home computer’s address wasn’t kept on the phone, and will be lost after a restart.").takeIf { addressLost },
                    tr("הקוד לא נשמר. נסו שוב.", "The code wasn’t saved. Try again.").takeIf { codeLost },
                    tr("המפתח לא נשמר. נסו שוב.", "The key wasn’t saved. Try again.").takeIf { keyAlsoLost },
                )
                Text(lost.joinToString(" "))
            },
            confirmButton = {
                TextButton(onClick = {
                    addressNotKept = false
                    finishClosing(true)
                }) { Text(tr("נסו שוב", "Try again")) }
            },
            dismissButton = { TextButton(onClick = { addressNotKept = false; onClose() }) { Text(tr("לסגור בכל זאת", "Close anyway")) } },
        )
    }
    if (keyNotStored) {
        AlertDialog(
            onDismissRequest = { keyNotStored = false },
            text = { Text(tr("המפתח לא נשמר. נסו שוב.", "The key wasn’t saved. Try again.")) },
            confirmButton = {
                TextButton(onClick = {
                    keyNotStored = false
                    finishClosing(true)
                }) { Text(tr("נסו שוב", "Try again")) }
            },
            dismissButton = {
                TextButton(onClick = {
                    keyNotStored = false
                    finishClosing(false)
                }) { Text(tr("סגירה", "Close")) }
            },
        )
    }
    // A key pasted for a service she hasn't agreed to send the audio to
    // can't be saved without that OK, and was dropped without a word as
    // Settings closed: she believed the cloud was set up. She is asked first.
    var askingBeforeClosing by rememberSaveable { mutableStateOf(false) }
    val close: () -> Unit = {
        if (CloudKeyCheck.cleanedKey(cloudKeyDraft.value) != null && !engineSettings.cloudSoundAcknowledged()) askingBeforeClosing = true else finishClosing(true)
    }
    if (askingBeforeClosing) {
        CloudConsentDialog(
            current.cloudProvider,
            onAllow = {
                askingBeforeClosing = false
                engineSettings.acknowledgeCloud(current.cloudProvider)
                finishClosing(true)
            },
            onCancel = {
                askingBeforeClosing = false
                finishClosing(false)
            },
            onDismiss = { askingBeforeClosing = false },
        )
    }
    var showingWords by rememberSaveable { mutableStateOf(false) }
    var showingDiagnostics by rememberSaveable { mutableStateOf(false) }
    var showingGuide by rememberSaveable { mutableStateOf(false) }
    var showingSupport by rememberSaveable { mutableStateOf(false) }
    var showingSounds by rememberSaveable { mutableStateOf(false) }
    var showingImportantWords by rememberSaveable { mutableStateOf(false) }
    var showingEnrollment by rememberSaveable { mutableStateOf(false) }
    var showingNight by rememberSaveable { mutableStateOf(false) }
    val page = when {
        showingWords -> SettingsPage.Words
        showingDiagnostics -> SettingsPage.Diagnostics
        showingGuide -> SettingsPage.Guide
        showingSupport -> SettingsPage.Support
        showingSounds -> SettingsPage.Sounds
        showingImportantWords -> SettingsPage.ImportantWords
        showingEnrollment -> SettingsPage.Enrollment
        showingNight -> SettingsPage.Night
        else -> SettingsPage.Main
    }
    // Kept out here, so back from a page of its own Settings is where it was
    // left, not at its top again.
    val scroll = rememberScrollState()
    val still = ReducedMotion.isOn()
    val shift = with(LocalDensity.current) { 30.dp.roundToPx() } * if (LocalLayoutDirection.current == LayoutDirection.Rtl) -1 else 1
    AnimatedContent(
        targetState = page,
        transitionSpec = {
            if (still) {
                (EnterTransition.None togetherWith ExitTransition.None).using(null)
            } else {
                val way = if (targetState == SettingsPage.Main) -1 else 1
                (fadeIn(tween(210, delayMillis = 90)) + slideInHorizontally(tween(300)) { way * shift }) togetherWith
                    (fadeOut(tween(90)) + slideOutHorizontally(tween(300)) { -way * shift })
            }
        },
        label = "settings page",
    ) { shown ->
        when (shown) {
            SettingsPage.Words -> WordsScreen(current.vocabulary, current.speakerProfiles.map { it.name }, onWords, current.wordFixes, onWordFixes, onClose = { showingWords = false })
            SettingsPage.Diagnostics -> DiagnosticsScreen(diagnostics, onClose = { showingDiagnostics = false })
            SettingsPage.Guide -> HomeServerGuideScreen(current.spokenLanguage, onClose = { showingGuide = false })
            SettingsPage.Support -> SupportScreen(onClose = { showingSupport = false })
            SettingsPage.Sounds -> SoundAlertsScreen(
                current.soundAlerts,
                onSoundAlerts,
                soundNearMiss,
                onFeel,
                onSoundsOnly,
                onClose = { showingSounds = false },
                flashLight = current.flashCameraLight,
                onFlashLight = { on -> settings.change { it.flashCameraLight = on } },
                onTryLight = onTryLight,
            )
            SettingsPage.ImportantWords -> ImportantWordsScreen(current.keywordAlerts, current.vocabulary, current.languageCode, current.spokenLanguage, heard, onImportantWords, onClose = { showingImportantWords = false }, heardBy = heardBy)
            SettingsPage.Enrollment -> SpeakerEnrollmentScreen(speakers, onClose = { showingEnrollment = false })
            SettingsPage.Night -> NightAlertsScreen(current.soundAlerts.isEnabled, onSounds = { showingSounds = true }, onClose = { showingNight = false })
            SettingsPage.Main -> {
                BackHandler(onBack = close)
                MainSettingsFrame(scroll, close) {
                    if (onMicrophone != null) {
                        val choose = tr("בחירת מיקרופון", "Choose microphone")
                        SettingsGroup {
                            item {
                                SettingRow(
                                    tr("מיקרופון", "Microphone"),
                                    modifier = Modifier.semantics {
                                        contentDescription = choose
                                        stateDescription = microphone?.portName.orEmpty()
                                    },
                                    onClick = onMicrophone,
                                    trailing = { TrailingValue(microphone?.let(::inputShortName).orEmpty()) },
                                )
                            }
                        }
                    }
                    DisplaySection(settings, current.display, current.engine)
                    AlertsSection(
                        current.keywordAlerts.count { it.isEnabled },
                        listed = current.keywordAlerts.isNotEmpty(),
                        onOpen = { showingImportantWords = true },
                        sounds = current.soundAlerts,
                        onSounds = { showingSounds = true },
                        onNight = { showingNight = true },
                        notifyInBackground = current.notifyWhenInBackground,
                        onNotifyInBackground = { on -> settings.change { it.notifyWhenInBackground = on } },
                        quietHours = current.quietHours,
                        onQuietHours = { hours -> settings.change { it.quietHours = hours } },
                    )
                    SpeechSection(current.speechRate, onRate = { rate -> settings.change { it.speechRate = rate } }, canSay, onSpeak, voiceNotice)
                    SpokenLanguageSection(current.spokenLanguage, engineSettings::chooseSpokenLanguage)
                    LanguageSection(current.appLanguage, onAppLanguage)
                    HelperPhoneSection(current.helperPhone) { typed -> settings.change { it.helperPhone = typed } }
                    EngineSection(engineSettings, current, onCellularDownloads, modelsOnPhone = phoneModels != null)
                    if (phoneModels != null) PhoneModelSection(current, phoneModels)
                    val reveal = if (still) EnterTransition.None else fadeIn(tween(180)) + expandVertically(tween(240), expandFrom = Alignment.Top)
                    val hide = if (still) ExitTransition.None else fadeOut(tween(120)) + shrinkVertically(tween(180), shrinkTowards = Alignment.Top)
                    AnimatedVisibility(current.engine == TranscriptionEngineKind.Cloud, enter = reveal, exit = hide) {
                        Column(verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) { CloudSection(engineSettings, current, cloudKeyDraft) }
                    }
                    AnimatedVisibility(current.engine == TranscriptionEngineKind.HomeServer, enter = reveal, exit = hide) {
                        Column(verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) { HomeComputerSection(engineSettings, current, addressDraft, codeDraft, backup, scrollToBackup, onScrolledToBackup, onGuide = { showingGuide = true }) }
                    }
                    WordsSection(current.vocabulary.size, onOpen = { showingWords = true })
                    SavedSpeakersSection(
                        current.speakerProfiles,
                        speakers,
                        onAdd = { showingEnrollment = true },
                        settingsWereReset = settings.settingsWereReset.collectAsStateWithLifecycle().value,
                    )
                    BehaviourSection(
                        current.hapticOnSpeechResume,
                        onBuzz = { on -> settings.change { it.hapticOnSpeechResume = on } },
                        current.speakerSimilarityThreshold,
                        onSeparation = speakers::setSpeakerSeparation,
                    )
                    MaintenanceSection(
                        onDiagnostics = { showingDiagnostics = true },
                        onWalkthrough = onShowWalkthrough,
                        saving = current.saveHistory,
                        saveFailing = historySaveFailing,
                        onClear = onClearCaptions,
                    )
                    AboutSection(onSupport = { showingSupport = true })
                }
            }
        }
    }
}

/** The pages Settings opens over itself. */
private enum class SettingsPage { Main, Words, Diagnostics, Guide, Support, Sounds, ImportantWords, Enrollment, Night }

// Index the headings actually on the page. The engine, language and text size
// can all change the destination order or positions while Settings is open.
private class SettingsSections {
    val headings = mutableStateMapOf<String, LayoutCoordinates>()
    var viewport: LayoutCoordinates? = null
    var keyboardDestination by mutableStateOf<String?>(null)
}

private val LocalSettingsSections = staticCompositionLocalOf<SettingsSections?> { null }

@Composable
private fun Modifier.settingsAnchor(title: String): Modifier {
    val sections = LocalSettingsSections.current ?: return this
    DisposableEffect(sections, title) {
        onDispose {
            sections.headings.remove(title)
            if (sections.keyboardDestination == title) sections.keyboardDestination = null
        }
    }
    val anchor = onPlaced { sections.headings[title] = it }
    if (sections.keyboardDestination != title || !LocalWindowInfo.current.isWindowFocused) return anchor

    // Once the popup gives focus back, start Tab traversal here and immediately
    // advance to the first control. Headings never stay in the regular Tab order.
    val start = remember { FocusRequester() }
    val focus = LocalFocusManager.current
    LaunchedEffect(start) {
        if (start.requestFocus(FocusDirection.Enter)) focus.moveFocus(FocusDirection.Next)
        sections.keyboardDestination = null
    }
    return anchor.focusRequester(start).focusTarget()
}

@Composable
private fun MainSettingsFrame(scroll: ScrollState, close: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val sections = remember { SettingsSections() }
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.surface) {
        Column(Modifier.windowInsetsPadding(WindowInsets.safeDrawing)) {
            Box(Modifier.weight(1f).onPlaced { sections.viewport = it }) {
                CompositionLocalProvider(LocalSettingsSections provides sections) {
                    SettingsPageFrame(tr("הגדרות", "Settings"), scroll, close, tr("סגירה", "Close"), content = content)
                }
            }
            if (WindowInsets.ime.getBottom(LocalDensity.current) == 0) {
                SettingsSectionMenu(sections, scroll)
            }
        }
    }
}

@Composable
private fun SettingsSectionMenu(sections: SettingsSections, scroll: ScrollState) {
    val scope = rememberCoroutineScope()
    var open by remember { mutableStateOf(false) }
    // On a tall screen several final sections can share the same scroll limit.
    var bottomChoice by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(scroll.canScrollForward) {
        if (scroll.canScrollForward) bottomChoice = null
    }
    HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
    Box {
        Row(
            modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)
                .clickable(role = Role.Button) { open = true }
                .padding(horizontal = OzenSpacing.Page, vertical = OzenSpacing.Unit),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(Icons.AutoMirrored.Rounded.List, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
            Text(
                tr("חלקי ההגדרות", "Settings sections"),
                style = MaterialTheme.typography.titleMedium,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.weight(1f),
            )
            Icon(Icons.Rounded.ExpandLess, contentDescription = null, tint = MaterialTheme.colorScheme.primary)
        }
        DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            val input = LocalInputModeManager.current
            val destinations = sections.headings.filterValues { it.isAttached }.toList().sortedBy { it.second.positionInRoot().y }
            val top = sections.viewport?.takeIf { it.isAttached }?.positionInRoot()?.y ?: 0f
            val current = when {
                !scroll.canScrollBackward -> 0
                !scroll.canScrollForward -> destinations.indexOfFirst { it.first == bottomChoice }.takeIf { it >= 0 } ?: destinations.lastIndex
                else -> destinations.indexOfLast { it.second.positionInRoot().y <= top + 1f }.coerceAtLeast(0)
            }
            val marker = remember { BringIntoViewRequester() }
            LaunchedEffect(open) {
                if (open) {
                    withFrameNanos {}
                    marker.bringIntoView()
                }
            }
            destinations.forEachIndexed { index, (title, target) ->
                SettingsMenuChoice(
                    title,
                    current = index == current,
                    modifier = if (index == current) Modifier.bringIntoViewRequester(marker) else Modifier,
                ) {
                    val keyboard = input.inputMode == InputMode.Keyboard
                    open = false
                    scope.launch {
                        val viewport = sections.viewport ?: return@launch
                        if (!viewport.isAttached || !target.isAttached) return@launch
                        val distance = viewport.localPositionOf(target, Offset.Zero).y.roundToInt()
                        scroll.scrollTo(if (index == 0) 0 else scroll.value + distance)
                        bottomChoice = title.takeUnless { scroll.canScrollForward }
                        if (keyboard) sections.keyboardDestination = title
                    }
                }
            }
        }
    }
}

@Composable
private fun SettingsMenuChoice(title: String, current: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    DropdownMenuItem(
        modifier = modifier
            .background(if (current) scheme.secondaryContainer else Color.Transparent)
            .semantics { selected = current },
        text = {
            Text(
                title,
                style = MaterialTheme.typography.bodyLarge,
                color = if (current) scheme.onSecondaryContainer else scheme.onSurface,
                fontWeight = if (current) FontWeight.SemiBold else FontWeight.Normal,
                modifier = Modifier.padding(vertical = OzenSpacing.Unit),
            )
        },
        trailingIcon = if (current) {
            { Icon(Icons.Rounded.Check, contentDescription = null, tint = scheme.onSecondaryContainer) }
        } else null,
        onClick = onClick,
    )
}

/**
 * How the captions look, first as on the iPhone: the size is kept when the
 * slider is let go, not at every step of a drag, and the sample line shows
 * the size, weight and colours as they will be.
 */
@Composable
internal fun CaptionSizeControl(display: DisplayPreferences, onSize: (Double) -> Unit) {
    var size by remember(display.fontSize) { mutableFloatStateOf(display.fontSize.toFloat()) }
    val density = LocalDensity.current
    val drawnSize = DrawnCaptionSize.label(size.roundToInt().toDouble()) { with(density) { it.sp.toDp().value.toDouble() } }
    val sizeLabel = tr("גודל טקסט", "Text size")
    val look = CaptionTheme.of(display.theme, isSystemInDarkTheme(), phoneAsksForMoreContrast())
    SettingsGroup(modifier = Modifier.border(1.dp, MaterialTheme.colorScheme.outlineVariant, MaterialTheme.shapes.large)) {
        item {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                LabelAndValue(
                    label = { Text(sizeLabel, style = MaterialTheme.typography.bodyLarge) },
                    value = {
                        Text(
                            "$drawnSize",
                            style = MaterialTheme.typography.titleMedium,
                            color = MaterialTheme.colorScheme.onSecondaryContainer,
                            modifier = Modifier.background(MaterialTheme.colorScheme.secondaryContainer, CircleShape).padding(horizontal = 12.dp, vertical = 4.dp),
                        )
                    },
                    modifier = Modifier.clearAndSetSemantics {},
                )
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text("A", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.clearAndSetSemantics {})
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
                    Text("A", style = MaterialTheme.typography.titleLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.clearAndSetSemantics {})
                }
                if (size.roundToInt() != DisplayPreferences.default.fontSize.roundToInt()) {
                    TextButton(
                        onClick = { onSize(DisplayPreferences.default.fontSize) },
                    ) { Text(tr("חזרה לגודל הרגיל", "Back to the usual size")) }
                }
            }
        }
        item {
            var sample by remember { mutableStateOf<TextLayoutResult?>(null) }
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
                    .padding(OzenSpacing.Page)
                    .drawBehind { sample?.let { drawNumberBoxes(it, look.numberText) } },
            )
        }
    }
}

@Composable
private fun CaptionThemeChoices(display: DisplayPreferences, onChoose: (DisplayPreferences.Theme) -> Unit) {
    val systemDark = isSystemInDarkTheme()
    val themes = DisplayPreferences.Theme.entries
    BoxWithConstraints(Modifier.fillMaxWidth().selectableGroup()) {
        val tileWidth = 138.dp * LocalDensity.current.fontScale.coerceAtLeast(1f)
        val gap = 12.dp
        val columns = when {
            themes.size % 3 == 0 && maxWidth >= tileWidth * 3 + gap * 2 -> 3
            maxWidth >= tileWidth * 2 + gap -> 2
            else -> 1
        }
        Column(verticalArrangement = Arrangement.spacedBy(gap)) {
            for (line in themes.chunked(columns)) {
                Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(gap)) {
                    for (theme in line) key(theme) {
                        CaptionThemeChoice(
                            theme, display, systemDark,
                            modifier = Modifier.weight(1f).fillMaxHeight(),
                            onClick = { onChoose(theme) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun CaptionThemeChoice(
    theme: DisplayPreferences.Theme,
    display: DisplayPreferences,
    systemDark: Boolean,
    modifier: Modifier,
    onClick: () -> Unit,
) {
    val name = CaptionTheme.name(theme)
    val selected = display.theme == theme
    val amount by animateFloatAsState(
        targetValue = if (selected) 1f else 0f,
        animationSpec = if (ReducedMotion.isOn()) snap() else tween(220),
        label = "caption theme selection",
    )
    val scheme = MaterialTheme.colorScheme
    val shape = MaterialTheme.shapes.large
    val look = CaptionTheme.of(theme, systemDark)
    val timeLook = if (theme == DisplayPreferences.Theme.MatchPhone) CaptionTheme.of(theme, !systemDark) else look
    val weight = if (display.boldText) FontWeight.Bold else FontWeight.Medium
    val timeInk = if (display.emphasizeNumbers) timeLook.numberText else timeLook.text
    Column(
        modifier.clip(shape)
            .background(lerp(scheme.surfaceContainer, scheme.primaryContainer, amount))
            .border((1f + 2f * amount).dp, lerp(scheme.outlineVariant, scheme.primary, amount), shape)
            .selectable(selected, role = Role.RadioButton, onClick = onClick)
            .clearAndSetSemantics { text = AnnotatedString(name) },
    ) {
        Column(Modifier.fillMaxWidth()) {
            Text(
                tr("היום", "Today"),
                modifier = Modifier.fillMaxWidth().background(look.background).padding(start = 8.dp, end = 8.dp, top = 12.dp, bottom = 4.dp),
                color = look.text,
                textAlign = TextAlign.Center,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = weight,
            )
            Box(
                Modifier.fillMaxWidth().background(timeLook.background).padding(top = 4.dp, bottom = 12.dp),
                contentAlignment = Alignment.Center,
            ) {
                val outline = if (display.emphasizeNumbers && timeLook.boxesNumbers) {
                    Modifier.border(2.dp, timeInk, MaterialTheme.shapes.extraSmall)
                } else Modifier
                Text(
                    "18:30",
                    modifier = outline.padding(horizontal = 6.dp, vertical = 2.dp),
                    color = timeInk,
                    style = MaterialTheme.typography.titleLarge,
                    fontWeight = if (display.emphasizeNumbers) FontWeight.ExtraBold else weight,
                )
            }
        }
        Row(
            Modifier.fillMaxWidth().fillMaxHeight().heightIn(min = 56.dp).padding(horizontal = 12.dp, vertical = OzenSpacing.Unit),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
        ) {
            Text(
                name,
                style = MaterialTheme.typography.bodyLarge,
                color = if (selected) scheme.onPrimaryContainer else scheme.onSurface,
                modifier = Modifier.weight(1f),
            )
            Box(
                Modifier.size(22.dp)
                    .border(2.dp, lerp(scheme.outline, scheme.primary, amount), CircleShape)
                    .background(scheme.primary.copy(alpha = amount), CircleShape),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    Icons.Rounded.Check,
                    contentDescription = null,
                    tint = scheme.onPrimary,
                    modifier = Modifier.size(18.dp).graphicsLayer {
                        alpha = amount
                        scaleX = 0.5f + amount * 0.5f
                        scaleY = scaleX
                    },
                )
            }
        }
    }
}

@Composable
private fun DisplaySection(settings: SettingsHolder, display: DisplayPreferences, engine: TranscriptionEngineKind) {
    SectionHeader(tr("תצוגה", "Display"))
    val lockScreenBlocked = lockScreenNotificationsBlocked()
    val lockScreenBlockedText = tr("ההתראות של אוזן כבויות בהגדרות הטלפון, ולכן הכתוביות לא יופיעו במסך הנעילה.", "Ozen’s notifications are turned off in the phone’s settings, so captions won’t appear on the lock screen.")
    AnnounceWhenShown(display.lockScreenCaptions && lockScreenBlocked, lockScreenBlockedText)
    CaptionSizeControl(display) { size -> settings.change { it.display = it.display.copy(fontSize = size) } }
    SettingsGroup(dividerInset = 56.dp) {
        item {
            val system = phoneAsksForMoreContrast()
            SettingSwitchRow(
                tr("כפתורים בניגודיות גבוהה", "High-contrast buttons"),
                display.usesHighContrastButtons(system),
                { on -> settings.change { it.display = it.display.copy(highContrastButtons = on) } },
                modifier = Modifier.testTag("highContrastButtons"),
                enabled = !system,
                subtitle = if (system) tr("מופעל בהגדרות הניגודיות של הטלפון", "Enabled by the phone’s contrast setting") else null,
            )
        }
        item {
            SettingSwitchRow(tr("טקסט מודגש", "Bold text"), display.boldText, { on -> settings.change { it.display = it.display.copy(boldText = on) } }, icon = Icons.Rounded.FormatBold)
        }
        item {
            SettingSwitchRow(tr("הדגשת מספרים (שעות, כמויות ומספרי טלפון)", "Bold numbers (times, amounts, phone numbers)"), display.emphasizeNumbers, { on -> settings.change { it.display = it.display.copy(emphasizeNumbers = on) } }, icon = Icons.Rounded.Pin)
        }
    }
    SectionHeader(tr("צבעים", "Colors"))
    CaptionThemeChoices(display) { theme -> settings.change { it.display = it.display.copy(theme = theme) } }
    SectionHeader(tr("בזמן ההאזנה", "While listening"))
    SettingsGroup(dividerInset = 56.dp) {
        item {
            SettingSwitchRow(tr("הצגת שמות הדוברים", "Show speaker names"), display.showSpeakerNames, { on -> settings.change { it.display = it.display.copy(showSpeakerNames = on) } }, icon = Icons.Rounded.RecordVoiceOver)
        }
        item {
            SettingSwitchRow(
                tr("צבע לכל דובר", "A color for each speaker"), display.colorEachSpeaker,
                { on -> settings.change { it.display = it.display.copy(colorEachSpeaker = on) } },
            )
        }
        item {
            SettingSwitchRow(tr("המסך לא נכבה בזמן ההאזנה", "Screen doesn’t turn off while listening"), display.keepScreenAwake, { on -> settings.change { it.display = it.display.copy(keepScreenAwake = on) } }, icon = Icons.Rounded.LightMode)
        }
        item {
            SettingSwitchRow(tr("הסתרת הכפתורים בזמן ההאזנה", "Hide the buttons while captions are running"), display.autoHideControls, { on -> settings.change { it.display = it.display.copy(autoHideControls = on) } }, icon = Icons.Rounded.VisibilityOff)
        }
        item {
            SettingSwitchRow(
                tr("סימן שאלה ליד שורות שהמנוע לא בטוח בהן, ונקודות מתחת למילים שבספק", "Question mark next to lines the engine isn’t sure about, and dots under the doubtful words"),
                display.markUncertainLines,
                { on -> settings.change { it.display = it.display.copy(markUncertainLines = on) } },
                icon = Icons.Rounded.HelpOutline,
            )
        }
        item {
            SettingSwitchRow(tr("TalkBack מקריא שורות חדשות", "TalkBack reads new lines aloud"), display.announceNewLines, { on -> settings.change { it.display = it.display.copy(announceNewLines = on) } }, icon = Icons.AutoMirrored.Rounded.VolumeUp)
        }
        item {
            SettingSwitchRow(tr("כתוביות גם במסך הנעילה", "Captions on the lock screen too"), display.lockScreenCaptions, { on -> settings.change { it.display = it.display.copy(lockScreenCaptions = on) } }, icon = Icons.Rounded.Lock)
        }
        if (display.lockScreenCaptions && lockScreenBlocked) item { LockScreenBlockedNotice(lockScreenBlockedText) }
    }
    if (display.markUncertainLines && engine == TranscriptionEngineKind.Cloud) {
        GroupFootnote(tr("התמלול בענן לא מדווח כמה הוא בטוח, ולכן כשמשתמשים בו, שום דבר לא מסומן.", "Cloud transcription doesn’t report how sure it is, so with it nothing is marked."))
    }
    // The iPhone's footer, less its sentence about VoiceOver.
    GroupFootnote(tr("״לא ברור״ ליד שורה אומר שייתכן שהיא לא נשמעה נכון. מספרים כמו שעה, כמות כדורים או מספר טלפון מודגשים, כדי שלא יתפספסו. הקשה על ״לא ברור״, או לחיצה ארוכה על כל שורה, מאפשרת לבקש שיחזרו עליה. אחרי רבע שעה בלי דיבור המסך ננעל כרגיל, והכתוביות וההתראות ממשיכות. כשהכתוביות פועלות לבד, הכפתורים שבתחתית נעלמים אחרי כמה שניות כדי לא להסתיר את השורה החדשה; נגיעה במסך מחזירה אותם. השורות האחרונות מופיעות גם במסך הנעילה, בלי לפתוח את הנעילה, ולכן כל מי שמסתכל בטלפון יכול לקרוא אותן.", "“Unclear” next to a line means it may not have been heard correctly. Numbers like the time, a pill count, or a phone number are highlighted in bold so they aren’t missed. Tap “Unclear”, or press and hold any line, to ask for it to be repeated. After a quarter hour without speech the screen locks as usual, and captions and alerts keep going. While captions are running on their own, the buttons at the bottom drop away after a few seconds so they don’t hide the new line; touching the screen brings them back. The last lines also appear on the lock screen without unlocking the phone; anyone looking at the phone can read them."))
}

/** The number the caption screen's "Text whoever set up the phone" writes to; see `HelperContact`. */
@Composable
private fun HelperPhoneSection(saved: String, onChange: (String) -> Unit) {
    GroupFootnote(tr("ההגדרות מכאן והלאה מיועדות למי שהגדיר את הטלפון", "The settings from here on are for whoever set up the phone"), Modifier.padding(top = OzenSpacing.Unit))
    OutlinedTextField(
        value = saved,
        onValueChange = onChange,
        label = { Text(tr("מספר טלפון לקבלת הודעות", "Your phone number")) },
        singleLine = true,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone, imeAction = ImeAction.Done),
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp).testTag("helper-phone"),
    )
    GroupFootnote(tr("כשיש בעיה בכתוביות שדורשת עזרה ממי שהגדיר את הטלפון, יופיע במסך הכתוביות כפתור להכנת הודעה עם תיאור הבעיה. המספר נשמר רק בטלפון הזה.", "When captions need something only you can fix, the caption screen shows a button that writes you a message with the problem. The number stays on this phone."))
}

@Composable
private fun EngineSection(engineSettings: EngineSettings, current: AppSettings, onCellularDownloads: (Boolean) -> Unit, modelsOnPhone: Boolean) {
    SectionHeader(tr("מנוע תמלול", "Transcription engine"))
    val chosen = if (current.engine == TranscriptionEngineKind.AppleSpeech) TranscriptionEngineKind.WhisperKit else current.engine
    SettingsGroup(modifier = Modifier.selectableGroup()) {
        for (kind in engineSettings.engines) {
            item { ChoiceRow(kind.displayName, engineSummary(kind, current.spokenLanguage), selected = chosen == kind) { engineSettings.chooseEngine(kind) } }
        }
    }
    GroupFootnote(tr("שינוי המנוע מפעיל מחדש את ההאזנה. הכתוביות שכבר על המסך נשארות.", "Changing the engine restarts listening. Captions already on screen stay."))
    if (modelsOnPhone || current.engine == TranscriptionEngineKind.WhisperKit || current.engine == TranscriptionEngineKind.AppleSpeech) {
        SettingsGroup(dividerInset = 56.dp) {
            item {
                SettingSwitchRow(
                    tr("להוריד מודלים גם בחבילת הגלישה", "Download models on cellular data too"),
                    current.allowCellularModelDownload,
                    onCellularDownloads,
                    icon = Icons.Rounded.Download,
                )
            }
        }
    }
}

@Composable
private fun PhoneModelSection(current: AppSettings, models: PhoneModels) {
    SectionHeader(tr("מודל הדיבור בטלפון", "Speech model on the phone"))
    LaunchedEffect(Unit) { models.lookAgain() }
    Column(modifier = Modifier.padding(horizontal = 16.dp)) { PhoneModelPicker(current, models, chooseBestAfterTest = false) }
    GroupFootnote(
        tr(
            "המודל הזה כותב את הכתוביות כשהטלפון עובד לבד, וגם משמש גיבוי כשאין חיבור למחשב או לענן. מודל חדש יורד ברקע, והכתוביות ממשיכות עם המודל הקודם עד שהחדש מוכן.",
            "This model writes the captions when the phone works on its own, and is also the backup when the computer or the cloud can’t be reached. A new model downloads in the background, and captions carry on with the old one until it is ready.",
        ),
    )
}

// The iPhone's summary of its own model offers a choice of model size,
// which Android doesn't have yet, so the phone's model goes without one.
// Hebrew is named only while it is the spoken language, as on the iPhone
// (7500e489): someone captioning Spanish was told about Hebrew.
internal fun engineSummary(kind: TranscriptionEngineKind, spokenLanguage: UILanguage): String? {
    val hebrew = spokenLanguage == UILanguage.Hebrew
    return when (kind) {
        TranscriptionEngineKind.Cloud -> if (hebrew) {
            tr(
                "רק לאחר אישור נשלח הקול לשירות הענן שתבחרו. בעברית ייתכנו יותר טעויות מאשר במודל שבטלפון. דרושים חיבור לאינטרנט ומפתח לשירות.",
                "With your permission, audio is sent to the cloud service you choose. Hebrew captions may be less accurate than on the phone. Requires internet access and a service key.",
            )
        } else {
            tr(
                "רק לאחר אישור נשלח הקול לשירות הענן שתבחרו. הדיוק תלוי בשפה ובשירות. דרושים חיבור לאינטרנט ומפתח לשירות.",
                "With your permission, audio is sent to the cloud service you choose. Accuracy varies by language and service. Requires internet access and a service key.",
            )
        }
        TranscriptionEngineKind.HomeServer -> if (hebrew) {
            tr(
                "מחשב של המשפחה עם כרטיס מסך כותב את הכתוביות: אותו מודל עברית, מהר בהרבה, והטלפון לא מתחמם. כשאין אליו חיבור, הטלפון ממשיך לבד אם יש בו גיבוי.",
                "A family computer with a graphics card writes the captions: the same Hebrew model, much faster, and the phone stays cool. When it can’t be reached, the phone carries on by itself if it has the backup.",
            )
        } else {
            tr(
                "מחשב של המשפחה עם כרטיס מסך כותב את הכתוביות: אותו מודל, מהר בהרבה, והטלפון לא מתחמם. כשאין אליו חיבור, הטלפון ממשיך לבד אם יש בו גיבוי.",
                "A family computer with a graphics card writes the captions: the same model, much faster, and the phone stays cool. When it can’t be reached, the phone carries on by itself if it has the backup.",
            )
        }
        TranscriptionEngineKind.WhisperKit, TranscriptionEngineKind.AppleSpeech -> null
    }
}

@Composable
private fun CloudConsentDialog(service: CloudProvider, onAllow: () -> Unit, onCancel: () -> Unit, onDismiss: () -> Unit = onCancel) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("לשלוח את הקול ל־%1?", "Send the audio to %1?", listOf(service.displayName))) },
        text = {
            DialogText(
                tr(
                    "כשהכתוביות מגיעות מ־%1, הקול מהמיקרופון נשלח לשירות דרך האינטרנט, יחד עם השמות, המילים המיוחדות והמילים החשובות. על מה שנשלח חלים תנאי השימוש ומדיניות הפרטיות של %1. בלי אישור שלכם, המפתח לא יישמר ושום דבר לא יישלח.",
                    "While captions come from %1, the audio from the microphone is sent to it over the internet, together with the names and special words and the important words. %1’s own terms and privacy policy apply to what it receives. Without your OK, the key isn’t saved and nothing is sent.",
                    listOf(service.displayName),
                ),
            )
        },
        confirmButton = { TextButton(onClick = onAllow) { Text(tr("לאשר ולשמור", "Allow and save")) } },
        dismissButton = { TextButton(onClick = onCancel) { Text(tr("ביטול", "Cancel")) } },
    )
}

internal class CredentialRowState(held: Boolean, deleteFailed: Boolean) {
    val showSaved = held && !deleteFailed
    val showDelete = held || deleteFailed
    val showWarning = deleteFailed
}

@Composable
private fun CloudSection(engineSettings: EngineSettings, current: AppSettings, keyDraft: MutableState<String>) {
    val service = current.cloudProvider
    val keysHeld by engineSettings.cloudKeysHeld.collectAsStateWithLifecycle()
    val keyCheck by engineSettings.cloudKeyCheck.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    var draft by keyDraft
    fun hasDraft() = CloudKeyCheck.cleanedKey(draft) != null
    var saveFailed by remember(service) { mutableStateOf(false) }
    val deleteFailedFor by engineSettings.cloudKeyDeleteFailed.collectAsStateWithLifecycle()
    val keyRow = CredentialRowState(service in keysHeld, service in deleteFailedFor)
    var confirmingDelete by rememberSaveable { mutableStateOf(false) }
    var askingConsent by rememberSaveable { mutableStateOf(false) }
    val refused = keyCheck?.refusesKey == true
    val openExternal = rememberOpenExternal()
    LaunchedEffect(service) { engineSettings.checkSavedKeyIfUnchecked() }
    val saveNow = {
        if (hasDraft()) {
            val typed = draft
            scope.launch {
                val saved = engineSettings.saveCloudKey(typed)
                saveFailed = !saved
                if (saved && draft == typed) draft = ""
            }
        }
    }
    val save = {
        if (hasDraft()) {
            if (current.cloudProvider in current.cloudSoundAcknowledged) saveNow() else askingConsent = true
        }
    }

    SectionHeader(tr("תמלול בענן", "Cloud transcription"))
    GroupLabel(tr("שירות", "Service"))
    SettingsGroup(modifier = Modifier.selectableGroup()) {
        for (provider in CloudProvider.entries) {
            item { ChoiceRow(provider.displayName, null, selected = provider == service) { engineSettings.chooseCloudService(provider) } }
        }
    }
    if (!service.covers(current.languageCode)) {
        Warning(tr("השירות הזה לא מתמלל את השפה שמדברים בה. בחרו שירות אחר.", "This service can’t caption the language being spoken. Choose another service."))
    }
    SettingsGroup {
        item {
            Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                // A refused key isn't shown as a green "saved" with the
                // refusal further down: the refusal takes the green line's place.
                if (keyRow.showSaved) {
                    keyCheck?.takeIf { refused }?.let { KeyCheckLine(it) } ?: Text(tr("מפתח שמור בטלפון", "Key saved on the phone"), color = savedGreen())
                } else {
                    Text(
                        tr("המפתח הוא קוד ארוך שמקבלים באתר של %1 אחרי שפותחים שם חשבון.", "A key is a long code you get from the %1 website after opening an account there.", listOf(service.displayName)),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                    TextButton(onClick = { openExternal(service.keyPage) }) {
                        Icon(Icons.AutoMirrored.Rounded.OpenInNew, contentDescription = null, modifier = Modifier.padding(end = OzenSpacing.Unit))
                        Text(tr("פתיחת האתר של %1", "Open the %1 website", listOf(service.displayName)))
                    }
                }
                OutlinedTextField(
                    value = draft,
                    onValueChange = {
                        draft = it
                        saveFailed = false
                    },
                    label = {
                        Text(
                            if (keyRow.showSaved) {
                                tr("מפתח חדש במקום השמור", "New key instead of the saved one")
                            } else {
                                tr("הדביקו כאן את המפתח של %1", "Paste your %1 key here", listOf(service.displayName))
                            },
                        )
                    },
                    singleLine = true,
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { save() }),
                    modifier = Modifier.fillMaxWidth(),
                )
                if (hasDraft()) PrimaryButton(tr("שמירת המפתח", "Save key"), onClick = save, modifier = Modifier.fillMaxWidth())
                if (saveFailed) Warning(tr("המפתח לא נשמר. נסו שוב.", "The key wasn’t saved. Try again."))
                keyCheck?.takeIf { keyRow.showSaved && !refused }?.let { KeyCheckLine(it) }
                if (keyRow.showDelete) {
                    if (keyRow.showWarning) Warning(tr("המפתח לא נמחק מהטלפון. נסו שוב.", "The key wasn’t deleted from the phone. Try again."))
                    TextButton(onClick = { confirmingDelete = true }) {
                        Text(tr("מחיקת המפתח", "Delete key"), color = MaterialTheme.colorScheme.error)
                    }
                }
            }
        }
    }
    if (askingConsent) {
        CloudConsentDialog(
            service,
            onAllow = {
                askingConsent = false
                engineSettings.acknowledgeCloud(service)
                saveNow()
            },
            onCancel = { askingConsent = false },
        )
    }
    if (confirmingDelete) {
        AlertDialog(
            onDismissRequest = { confirmingDelete = false },
            title = { Text(tr("למחוק את מפתח הענן?", "Delete the cloud key?")) },
            text = { DialogText(tr("בלי המפתח, הכתוביות לא יוכלו להגיע מהענן עד שיזינו אותו שוב.", "Without the key, captions can’t come from the cloud until it’s entered again.")) },
            confirmButton = {
                TextButton(
                    onClick = {
                        scope.launch { engineSettings.deleteCloudKey() }
                        confirmingDelete = false
                    },
                ) { Text(tr("למחוק", "Delete"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmingDelete = false }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
    if (service == CloudProvider.OpenRouter) {
        GroupLabel(tr("מודל", "Model"))
        SettingsGroup(modifier = Modifier.selectableGroup()) {
            for (model in CloudSpeech.models) {
                item { ChoiceRow(EngineSettings.cloudModelName(model), null, selected = model == current.chosenCloudModel) { engineSettings.chooseCloudModel(model) } }
            }
        }
    }
    Footnote(cloudServiceFooter(service))
}

// The iPhone's footer for this section tells her to point the iPhone's
// camera at the computer's code; Android has no words of its own for that
// in every language yet, so there is none here.
@Composable
private fun HomeComputerSection(
    engineSettings: EngineSettings,
    current: AppSettings,
    addressDraft: MutableState<String>,
    codeDraft: MutableState<String>,
    backup: PhoneBackup?,
    scrollToBackup: Boolean,
    onScrolledToBackup: () -> Unit,
    onGuide: () -> Unit,
) {
    val saved = current.homeServerAddress
    var address by addressDraft
    val hasCode by engineSettings.pairingCodeHeld.collectAsStateWithLifecycle()
    val codeUnopened by engineSettings.pairingCodeUnopened.collectAsStateWithLifecycle()
    // A saved code that would not open is not shown as saved, but it can still be tested: the answer says why.
    val codeToTest = hasCode || codeUnopened
    var code by codeDraft
    var codeSaveFailed by remember { mutableStateOf(false) }
    val codeDeleteFailed by engineSettings.pairingCodeDeleteFailed.collectAsStateWithLifecycle()
    val codeRow = CredentialRowState(hasCode, codeDeleteFailed)
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val addressFocus = remember { FocusRequester() }
    val codeFocus = remember { FocusRequester() }
    var checking by remember { mutableStateOf(false) }
    var check by remember { mutableStateOf<HomeServerCheck?>(null) }
    var checkGeneration by remember { mutableIntStateOf(0) }
    var addressNotKept by remember { mutableStateOf(false) }
    var confirmingCodeDelete by key(current.homeServerCodeId) { rememberSaveable { mutableStateOf(false) } }
    val forgetCheck = {
        check = null
        checkGeneration += 1
    }
    // The button vanishes the moment it is pressed, so the save is said
    // aloud and focus goes to the field instead of falling away.
    val keyboard = LocalSoftwareKeyboardController.current
    // TalkBack speaks the field that just took focus and drops an
    // announcement sent at the same moment, so this one waits for the focus
    // to settle. The field is only focused for the screen reader, so the
    // keyboard is put away again. Compose starts the text input session
    // after the focus change, so the keyboard is hidden once a frame has
    // passed and again just before speaking.
    val focusThenSay = { focus: FocusRequester, text: String ->
        scope.launch {
            try {
                focus.requestFocus()
            } catch (_: IllegalStateException) {
            }
            withFrameNanos {}
            keyboard?.hide()
            delay(FOCUS_SETTLE_MILLIS)
            keyboard?.hide()
            ScreenReader.said(context, text)
        }
        Unit
    }
    val saveAddressAndSay = {
        val typed = address
        val savedBefore = current.homeServerAddress
        val pinBefore = current.homeServerCertificatePin
        forgetCheck()
        addressNotKept = false
        scope.launch {
            val written = engineSettings.saveHomeComputerAddress(typed, current.homeServerCodeId)
            focusThenSay(addressFocus, HomeServer.addressSaveOutcome(typed, HomeServer.announcementPin(typed, savedBefore, pinBefore), writeFailed = !written))
        }
        Unit
    }
    val saveCode: suspend () -> Boolean = {
        var stored = false
        if (code.isNotBlank()) {
            val typed = code
            stored = engineSettings.savePairingCode(typed, current)
            codeSaveFailed = !stored
            if (stored) {
                if (code == typed) code = ""
                forgetCheck()
            }
        }
        stored
    }
    // As on the iPhone, what is on screen is what gets tested: a code or
    // address typed but not saved yet is saved first.
    val saveCodeNow = {
        scope.launch {
            if (saveCode()) focusThenSay(codeFocus, HomeServer.codeSavedText())
        }
        Unit
    }
    val testConnection = {
        checking = true
        val typed = address
        val typedCode = code
        scope.launch {
            forgetCheck()
            addressNotKept = false
            var generation = checkGeneration
            val result = engineSettings.testConnection(typed, typedCode, current) { stored ->
                if (!stored.addressKept) {
                    addressNotKept = true
                    ScreenReader.said(context, SavingTroubleNotice.title)
                }
                if (typedCode.isNotBlank()) codeSaveFailed = !stored.codeStored
                if (stored.codeStored) {
                    if (code == typedCode) code = ""
                    forgetCheck()
                    generation = checkGeneration
                }
            }
            checking = false
            if (generation == checkGeneration) check = result
        }
    }

    SectionHeader(tr("המחשב בבית", "Home computer"))
    // As on the iPhone, the steps for setting the computer up come first.
    SettingsGroup(dividerInset = 56.dp) {
        item {
            SettingRow(tr("איך מכינים את המחשב בבית", "How to set up the home computer"), icon = Icons.Rounded.Computer, onClick = onGuide, trailing = { Chevron() })
        }
    }
    val captions = CaptionState.screen.collectAsStateWithLifecycle()
    val homeUpdate by remember(captions) { derivedStateOf { captions.value.homeUpdate } }
    if (homeUpdate.isOutOfDate(saved)) HomeComputerOutOfDateNote()
    var backupStatus: BackupModelStatus? = null
    if (backup != null) {
        LaunchedEffect(current.spokenLanguage, current.allowCellularModelDownload) { backup.refreshBackup() }
        val status by backup.backupStatus.collectAsStateWithLifecycle()
        backupStatus = status
    }
    val backupShown = backupStatus != null && backupStatus != BackupModelStatus.NotNeeded
    // Opened from the status's offer of a backup: there, as on the iPhone.
    val shown = remember { BringIntoViewRequester() }
    if (backupShown && scrollToBackup) {
        LaunchedEffect(Unit) {
            withFrameNanos {}
            shown.bringIntoView()
            onScrolledToBackup()
        }
    }
    SettingsGroup {
        item {
            Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                OutlinedTextField(
                    value = address,
                    onValueChange = { address = it },
                    label = { Text(tr("כתובת המחשב", "Computer address")) },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { saveAddressAndSay() }),
                    modifier = Modifier.fillMaxWidth().focusRequester(addressFocus),
                )
                if (address.trim() != saved) TonalButton(tr("שמירת הכתובת", "Save address"), onClick = saveAddressAndSay, modifier = Modifier.fillMaxWidth())
                if (HomeServer.homeLinkIsPlain(address, if (address.trim() == saved) current.homeServerCertificatePin else null)) {
                    Caution(HomeServer.linkNotEncryptedText())
                }
                if (HomeServer.needsEncryptedAddress(address)) {
                    Caution(tr("מחוץ לרשת הביתית צריך להשתמש בכתובת שמתחילה ב־wss://", "Outside the home network, use the address that starts with wss://"))
                } else if (address.isNotBlank() && HomeServer.url(address) == null) {
                    Caution(tr("הכתובת לא נראית תקינה", "That address doesn’t look right"))
                }
            }
        }
        item {
            Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                if (codeRow.showSaved) Text(tr("קוד צימוד שמור בטלפון", "Pairing code saved on the phone"), color = savedGreen())
                OutlinedTextField(
                    value = code,
                    onValueChange = {
                        code = it
                        codeSaveFailed = false
                    },
                    label = {
                        Text(if (codeRow.showSaved) tr("קוד חדש במקום השמור", "New code instead of the saved one") else tr("קוד הצימוד מהמחשב", "The pairing code from the computer"))
                    },
                    singleLine = true,
                    visualTransformation = PasswordVisualTransformation(),
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { saveCodeNow() }),
                    modifier = Modifier.fillMaxWidth().focusRequester(codeFocus),
                )
                if (code.isNotBlank()) TonalButton(tr("שמירת הקוד", "Save code"), onClick = saveCodeNow, modifier = Modifier.fillMaxWidth())
                if (codeSaveFailed) Warning(tr("הקוד לא נשמר. נסו שוב.", "The code wasn’t saved. Try again."))
            }
        }
        if (engineSettings.canTestConnection(address, code, codeToTest) || check != null) {
            item {
                Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                    if (engineSettings.canTestConnection(address, code, codeToTest)) {
                        val checkingText = tr("בודקים…", "Checking…")
                        PrimaryButton(
                            tr("בדיקת חיבור", "Test connection"),
                            onClick = { testConnection() },
                            icon = Icons.Rounded.Wifi,
                            enabled = !checking,
                            modifier = Modifier.fillMaxWidth().semantics { if (checking) stateDescription = checkingText },
                        )
                        if (checking && !ReducedMotion.isOn()) LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
                    }
                    check?.let { HomeComputerCheckLabel(it, address, current.spokenLanguage) }
                    if (addressNotKept) Warning(SavingTroubleNotice.title + ". " + tr("הכתובת לא נשמרה בטלפון.", "The address wasn’t kept on the phone."))
                }
            }
        }
        if (backupShown) {
            item {
                Box(modifier = Modifier.padding(16.dp).bringIntoViewRequester(shown)) { PhoneBackupRow(backupStatus!!, onDownload = backup!!::downloadBackup, languageNote = PhoneModelLanguage.note(current.phoneModel.variant, current.spokenLanguage)) }
            }
        }
        item { HomeComputerBeam(engineSettings, current.homeServerBeam, onMoved = forgetCheck) }
        if (codeRow.showDelete) {
            if (codeRow.showWarning) item { Warning(tr("הקוד לא נמחק מהטלפון. נסו שוב.", "The code wasn’t deleted from the phone. Try again."), Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) }
            item {
                TextButton(onClick = { confirmingCodeDelete = true }, modifier = Modifier.padding(horizontal = 8.dp)) {
                    Text(tr("מחיקת הקוד", "Delete code"), color = MaterialTheme.colorScheme.error)
                }
            }
        }
    }
    // The iPhone's footer, less its QR code sentence, and the backup only
    // where there is one to download.
    GroupFootnote(
        (if (backupShown) tr("הקול נשלח למחשב שלכם, שכותב את הכתוביות ומחזיר אותן לטלפון, רק בזמן שהכתוביות פועלות. כשהטלפון והמחשב מחוברים לאותה רשת Wi‑Fi, כותבים את כתובת המחשב (למשל ‎192.168.1.20‎), ומכל מקום אחר, כתובת שמתחילה ב־wss://. הקוד נשמר רק בטלפון. כשאין חיבור למחשב, מודל ה־Whisper שבטלפון ממשיך לבד, בתנאי שהגיבוי שלמעלה כבר הורד. ״מהירות מול דיוק״: כשמשפט נגמר, המחשב שוקל כמה ניסוחים אפשריים ובוחר את הטוב ביותר. פחות ניסוחים מביאים את המשפט מהר יותר, אבל עם יותר טעויות.", "The audio goes to your own computer, which writes the captions and sends them back, only while captions are on. On the same Wi‑Fi, enter the computer’s address (for example 192.168.1.20); from anywhere else, an address starting with wss://. The code is saved only on the phone. When the computer can’t be reached, the Whisper model on the phone carries on by itself, once the backup above has been downloaded. “Speed or accuracy”: when a sentence ends, the computer weighs several possible wordings and picks the best. Fewer wordings bring the sentence sooner, with more mistakes.") else tr("הקול נשלח למחשב שלכם, שכותב את הכתוביות ומחזיר אותן לטלפון, רק בזמן שהכתוביות פועלות. כשהטלפון והמחשב מחוברים לאותה רשת Wi‑Fi, כותבים את כתובת המחשב (למשל ‎192.168.1.20‎), ומכל מקום אחר, כתובת שמתחילה ב־wss://. הקוד נשמר רק בטלפון. ״מהירות מול דיוק״: כשמשפט נגמר, המחשב שוקל כמה ניסוחים אפשריים ובוחר את הטוב ביותר. פחות ניסוחים מביאים את המשפט מהר יותר, אבל עם יותר טעויות.", "The audio goes to your own computer, which writes the captions and sends them back, only while captions are on. On the same Wi‑Fi, enter the computer’s address (for example 192.168.1.20); from anywhere else, an address starting with wss://. The code is saved only on the phone. “Speed or accuracy”: when a sentence ends, the computer weighs several possible wordings and picks the best. Fewer wordings bring the sentence sooner, with more mistakes.")) + " " + tr("בלי Wi‑Fi משתמשים בחבילת הגלישה, בערך 120 MB לשעה.", "Away from Wi‑Fi it uses about 120 MB of mobile data an hour."),
    )
    if (confirmingCodeDelete) {
        AlertDialog(
            onDismissRequest = { confirmingCodeDelete = false },
            title = { Text(tr("למחוק את קוד המחשב?", "Delete the computer’s code?")) },
            text = { DialogText(tr("עד שיסרקו שוב את קוד ה־QR של המחשב, הכתוביות יגיעו מהגיבוי שבטלפון אם הוא הורד. אם הוא לא הורד, הן ייעצרו.", "Until the computer’s QR code is scanned again, captions come from the backup on the phone if it’s downloaded, and stop if it isn’t.")) },
            confirmButton = {
                TextButton(
                    onClick = {
                        scope.launch { if (engineSettings.deletePairingCode(current.homeServerCodeId)) forgetCheck() }
                        confirmingCodeDelete = false
                    },
                ) { Text(tr("למחוק", "Delete"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmingCodeDelete = false }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
}

/** The phone's own model, kept for when the home computer can't be reached, as on the iPhone. */
interface PhoneBackup {
    val backupStatus: StateFlow<BackupModelStatus>

    /** Looks again: the model on the phone, the room left and the network change while Settings is closed. */
    fun refreshBackup()

    fun backupSizeMegabytes(): Int

    fun downloadBackup(): Boolean
}

/** The iPhone's backup row: whether the phone can carry on by itself, and how the download is going. */
@Composable
internal fun PhoneBackupRow(status: BackupModelStatus, onDownload: () -> Unit, languageNote: String? = null) {
    val context = LocalContext.current
    var previous by remember { mutableStateOf(status) }
    val latest by rememberUpdatedState(status)
    LaunchedEffect(status::class) {
        val announces = BackupModel.announces(status, previous)
        previous = status
        if (announces) AnnouncementHold.waitOut { backupMessage(latest)?.let { ScreenReader.saidText(context, it) } }
    }
    Column(verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
        PhoneBackupContent(status, onDownload)
        languageNote?.let { Text(it, style = MaterialTheme.typography.bodyMedium, modifier = Modifier.testTag("backup-language-note")) }
    }
}

internal fun backupMessage(status: BackupModelStatus): String? = when (status) {
    BackupModelStatus.NotNeeded, is BackupModelStatus.Missing -> null
    is BackupModelStatus.Downloading -> tr("מורידים את הגיבוי", "Downloading the backup")
    BackupModelStatus.Ready -> tr("הגיבוי בטלפון מוכן: כשאין חיבור למחשב, הטלפון ממשיך לבד.", "Backup on the phone is ready: when the computer can’t be reached, the phone carries on by itself.")
    BackupModelStatus.WaitingForWiFi -> tr("הגיבוי יורד רק ב־Wi‑Fi. התחברו ל־Wi‑Fi כדי להוריד אותו.", "The backup downloads only on Wi‑Fi. Connect to Wi‑Fi to download it.")
    BackupModelStatus.Offline -> tr("אין חיבור לאינטרנט, ולכן אי אפשר להוריד את הגיבוי עכשיו.", "There’s no internet, so the backup can’t be downloaded now.")
    is BackupModelStatus.NotEnoughRoom -> tr("אין מספיק מקום בטלפון לגיבוי. צריך לפנות עוד %1.", "Not enough room on the phone for the backup. %1 more needs to be freed up.", listOf(PhasePresentation.sizeText(status.megabytes)))
    BackupModelStatus.Failed -> tr("הורדת הגיבוי נעצרה. נסו שוב.", "The backup download stopped. Try again.")
    BackupModelStatus.HeldAfterCrash -> tr("אוזן נסגרה בזמן טעינת הגיבוי. הטלפון לא יעבור אליו אוטומטית.", "Ozen closed while loading the backup. The phone won’t switch to it automatically.")
    BackupModelStatus.TooLittleMemory -> CaptionProblemText.notEnoughMemory()
}

@Composable
private fun PhoneBackupContent(status: BackupModelStatus, onDownload: () -> Unit) {
    when (status) {
        BackupModelStatus.NotNeeded -> Unit
        BackupModelStatus.Ready -> Text(tr("הגיבוי בטלפון מוכן: כשאין חיבור למחשב, הטלפון ממשיך לבד.", "Backup on the phone is ready: when the computer can’t be reached, the phone carries on by itself."), color = savedGreen())
        is BackupModelStatus.Missing -> {
            BackupDownloadButton(status.megabytes, onDownload)
            BackupNote(tr("בלי הגיבוי, הכתוביות נעצרות כשאין חיבור למחשב.", "Without the backup, captions stop when the computer can’t be reached."))
        }
        is BackupModelStatus.Downloading -> {
            Text(tr("מורידים את הגיבוי · %1%", "Downloading the backup · %1%", listOf("${(status.fraction * 100).roundToInt()}")))
            LinearProgressIndicator(progress = { status.fraction.toFloat() }, modifier = Modifier.fillMaxWidth())
        }
        BackupModelStatus.WaitingForWiFi -> BackupNote(tr("הגיבוי יורד רק ב־Wi‑Fi. התחברו ל־Wi‑Fi כדי להוריד אותו.", "The backup downloads only on Wi‑Fi. Connect to Wi‑Fi to download it."))
        BackupModelStatus.Offline -> BackupNote(tr("אין חיבור לאינטרנט, ולכן אי אפשר להוריד את הגיבוי עכשיו.", "There’s no internet, so the backup can’t be downloaded now."))
        is BackupModelStatus.NotEnoughRoom -> Text(tr("אין מספיק מקום בטלפון לגיבוי. צריך לפנות עוד %1.", "Not enough room on the phone for the backup. %1 more needs to be freed up.", listOf(PhasePresentation.sizeText(status.megabytes))), color = MaterialTheme.colorScheme.error)
        BackupModelStatus.Failed -> {
            BackupDownloadButton(null, onDownload)
            Text(tr("הורדת הגיבוי נעצרה. נסו שוב.", "The backup download stopped. Try again."), color = cautionOrange())
        }
        BackupModelStatus.HeldAfterCrash -> BackupNote(requireNotNull(backupMessage(status)))
        BackupModelStatus.TooLittleMemory -> {
            Text(CaptionProblemText.notEnoughMemory(), color = cautionOrange())
            BackupNote(tr("בלי הגיבוי, הכתוביות נעצרות כשאין חיבור למחשב.", "Without the backup, captions stop when the computer can’t be reached."))
        }
    }
}

@Composable
private fun BackupDownloadButton(megabytes: Int?, onDownload: () -> Unit) {
    TonalButton(
        if (megabytes != null) tr("הורדת גיבוי לטלפון (%1)", "Download a backup to the phone (%1)", listOf(PhasePresentation.sizeText(megabytes))) else tr("הורדת גיבוי לטלפון", "Download a backup to the phone"),
        onClick = onDownload,
        icon = Icons.Rounded.Download,
        modifier = Modifier.fillMaxWidth(),
    )
}

@Composable
private fun BackupNote(text: String) {
    Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun HomeComputerBeam(engineSettings: EngineSettings, beam: Int, onMoved: () -> Unit) {
    val range = AppSettings.homeServerBeamRange
    val description = EngineSettings.beamDescription(beam)
    val label = tr("מהירות מול דיוק במחשב", "Speed or accuracy on the computer")
    Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
        LabelAndValue(
            label = { Text(tr("מהירות מול דיוק", "Speed or accuracy"), style = MaterialTheme.typography.bodyLarge) },
            value = { Text(description, color = MaterialTheme.colorScheme.onSurfaceVariant) },
            modifier = Modifier.fillMaxWidth().clearAndSetSemantics {},
        )
        OzenSlider(
            value = beam.toFloat(),
            onValueChange = {
                val step = it.roundToInt()
                if (step != beam) {
                    engineSettings.chooseBeam(step)
                    onMoved()
                }
            },
            valueRange = range.first.toFloat()..range.last.toFloat(),
            steps = range.last - range.first - 1,
            modifier = Modifier.semantics {
                contentDescription = label
                stateDescription = description
            },
        )
        SliderEndpoints(tr("מהיר יותר", "Faster"), tr("מדויק יותר", "More accurate"))
        Text(
            tr("ההבדל בזמן ההמתנה קטן מאוד, חלקיק שנייה. עדיף להשאיר על 5, אלא אם אתם יודעים מה אתם עושים.", "The difference in waiting time is very small, a fraction of a second. Leave it at 5 unless you know what you’re doing."),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
        )
        if (beam != AppSettings.default.homeServerBeam) {
            TextButton(
                onClick = {
                    engineSettings.chooseBeam(AppSettings.default.homeServerBeam)
                    onMoved()
                },
            ) { Text(tr("חזרה להגדרה הרגילה", "Back to the usual setting")) }
        }
    }
}

@Composable
internal fun HomeComputerCheckLabel(check: HomeServerCheck, address: String, language: UILanguage) {
    val (text, color) = when (check) {
        is HomeServerCheck.Connected -> tr("מחובר: המחשב ענה תוך %1 אלפיות שנייה", "Connected: the computer answered in %1 ms", listOf("${check.milliseconds}")) to savedGreen()
        HomeServerCheck.CodeRefused -> tr("המחשב ענה, אבל לא קיבל את הקוד. סרקו שוב את קוד ה־QR או הקלידו את הקוד מחדש.", "The computer answered but didn’t accept the code. Scan the QR code again or retype the code.") to MaterialTheme.colorScheme.error
        HomeServerCheck.PairingChanged -> HomeServer.pairingChangedText() to MaterialTheme.colorScheme.error
        HomeServerCheck.Unreachable -> HomeServer.unreachableText(address) to cautionOrange()
        HomeServerCheck.NotSetUp -> tr("הכתובת או הקוד חסרים", "The address or code is missing") to MaterialTheme.colorScheme.onSurfaceVariant
        HomeServerCheck.NeedsEncryptedAddress -> tr("מחוץ לרשת הביתית צריך להשתמש בכתובת שמתחילה ב־wss://", "Outside the home network, use the address that starts with wss://") to cautionOrange()
        HomeServerCheck.AnsweredWrongly -> HomeServer.answeredWronglyText() to cautionOrange()
        HomeServerCheck.Busy -> HomeServer.busyText() to cautionOrange()
        HomeServerCheck.CodeNotOpened -> HomeServer.codeNotOpenedText() to cautionOrange()
        HomeServerCheck.SecureMismatch -> HomeServer.secureMismatchText() to cautionOrange()
        HomeServerCheck.LanguageNotCovered -> HomeServer.languageNotCoveredTitle(language) to cautionOrange()
    }
    Text(text, color = color, modifier = Modifier.politeAfterAlerts(text))
}

private fun cloudServiceFooter(service: CloudProvider): String = when (service) {
    CloudProvider.Deepgram -> tr(
        "הקול נשלח דרך האינטרנט ל־Deepgram, שכותבת את הכתוביות. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. אוזן מבקשת מ־Deepgram לא להשתמש בקול כדי לשפר את המודלים שלה. הקול נשלח רק כשמישהו מדבר, וכל משפט נשלח שוב כל כמה שניות עד שהוא נגמר. שעת דיבור עולה בערך 65 סנט מהקרדיט של המפתח, ודיבור רצוף, כמו חדשות או הרצאה, עד פי אחד וחצי. חשבון Deepgram חדש מקבל 200 דולר של קרדיט חינם. בלי Wi‑Fi משתמשים בחבילת הגלישה: כמה מאות MB לשעת דיבור, ועד כ־500 MB. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.",
        "The audio is sent over the internet to Deepgram, which writes the captions, together with the names and special words and the important words, so it can spell them; Deepgram is asked not to use it to improve its models. Only while someone is speaking; each sentence is sent again every few seconds until it ends. An hour of speech costs about 65 cents from the key’s credit, and unbroken talk like the news or a lecture up to about one and a half times that; a new Deepgram account comes with \$200 of free credit. Away from Wi‑Fi it uses mobile data: a few hundred MB an hour of speech, up to about 500 MB. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.",
    )
    CloudProvider.Soniox -> tr(
        "הקול נשלח דרך האינטרנט ל־Soniox, שכותבת את הכתוביות תוך כדי הדיבור. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. החיבור נשאר פתוח כל זמן שהכתוביות פועלות, ו־Soniox גובה תשלום על כל הקול שנשלח, כולל רגעי שקט: בערך 12 סנט לשעת כתוביות מהקרדיט של המפתח. בלי Wi‑Fi משתמשים בחבילת הגלישה, בערך 120 MB לשעה. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.",
        "The audio is sent over the internet to Soniox, which writes the captions as the words are said, together with the names and special words and the important words, so it can spell them. The connection stays open while captions run, and Soniox charges for all the audio sent, quiet moments included: about 12 cents an hour of captions from the key’s credit. Away from Wi‑Fi it uses about 120 MB of mobile data an hour. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.",
    )
    CloudProvider.OpenAI -> tr(
        "הקול נשלח דרך האינטרנט ל־OpenAI, שכותבת את הכתוביות. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. הקול נשלח רק כשמישהו מדבר, וכל משפט נשלח שוב כל כמה שניות עד שהוא נגמר. שעת דיבור עולה בערך 90 סנט מהקרדיט של המפתח, ודיבור רצוף, כמו חדשות או הרצאה, עד פי אחד וחצי. בלי Wi‑Fi משתמשים בחבילת הגלישה: כמה מאות MB לשעת דיבור, ועד כ־500 MB. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.",
        "The audio is sent over the internet to OpenAI, which writes the captions, together with the names and special words and the important words, so it can spell them. Only while someone is speaking; each sentence is sent again every few seconds until it ends. An hour of speech costs about 90 cents from the key’s credit, and unbroken talk like the news or a lecture up to about one and a half times that. Away from Wi‑Fi it uses mobile data: a few hundred MB an hour of speech, up to about 500 MB. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.",
    )
    CloudProvider.Groq -> tr(
        "הקול נשלח דרך האינטרנט ל־Groq, שכותבת את הכתוביות בעזרת מודל ה־Whisper של OpenAI. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. כל משפט נשלח פעם אחת, בסופו, ולכן המילים מופיעות רק כשהמשפט נגמר. הסיבה: Groq מחייבת על כל בקשה כאילו נמשכה עשר שניות לפחות. שעת דיבור עולה עד כ־30 סנט מהקרדיט של המפתח. בתוכנית החינמית של Groq יש מגבלות שימוש, ואחרי שמגיעים אליהן, מודל ה־Whisper שבטלפון ממשיך לבד לזמן מה. בלי Wi‑Fi משתמשים בחבילת הגלישה, בערך 150 MB לשעת דיבור. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.",
        "The audio is sent over the internet to Groq, which writes the captions with OpenAI’s Whisper model, together with the names and special words and the important words, so it can spell them. Each sentence is sent once, when it ends, so its words appear when it is finished: Groq counts every request as at least ten seconds. An hour of speech costs up to about 30 cents from the key’s credit; Groq’s free plan has usage limits, and past them the Whisper model on the phone carries on for a while. Away from Wi‑Fi it uses about 150 MB of mobile data an hour of speech. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.",
    )
    CloudProvider.ElevenLabs -> tr(
        "הקול נשלח דרך האינטרנט ל־ElevenLabs, שכותבת את הכתוביות. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. הקול נשלח רק כשמישהו מדבר, וכל משפט נשלח שוב כל כמה שניות עד שהוא נגמר. שעת דיבור עולה בערך 70 סנט מהקרדיט של המפתח, ודיבור רצוף, כמו חדשות או הרצאה, עד פי אחד וחצי. בלי Wi‑Fi משתמשים בחבילת הגלישה: כמה מאות MB לשעת דיבור, ועד כ־500 MB. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.",
        "The audio is sent over the internet to ElevenLabs, which writes the captions, together with the names and special words and the important words, so it can spell them. Only while someone is speaking; each sentence is sent again every few seconds until it ends. An hour of speech costs about 70 cents from the key’s credit, and unbroken talk like the news or a lecture up to about one and a half times that. Away from Wi‑Fi it uses mobile data: a few hundred MB an hour of speech, up to about 500 MB. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.",
    )
    CloudProvider.Gemini -> tr(
        "הקול נשלח דרך האינטרנט ל־Google Gemini, שכותב את הכתוביות. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. בתוכנית החינמית של Google, החברה רשאית להשתמש במה שנשלח כדי לשפר את המוצרים שלה, ועובדים ב־Google עשויים לקרוא אותו. בתוכנית בתשלום זה לא קורה. הקול נשלח רק כשמישהו מדבר, וכל משפט נשלח שוב כל כמה שניות עד שהוא נגמר. שעת דיבור עולה בערך 75 סנט מהקרדיט של המפתח, ודיבור רצוף, כמו חדשות או הרצאה, עד פי אחד וחצי. בלי Wi‑Fi משתמשים בחבילת הגלישה: כמה מאות MB לשעת דיבור, ועד כ־500 MB. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.",
        "The audio is sent over the internet to Google Gemini, which writes the captions, together with the names and special words and the important words, so it can spell them. On Google’s free plan, Google may use what is sent to improve its products, and people at Google may read it; with billing turned on, it doesn’t. Only while someone is speaking; each sentence is sent again every few seconds until it ends. An hour of speech costs about 75 cents from the key’s credit, and unbroken talk like the news or a lecture up to about one and a half times that. Away from Wi‑Fi it uses mobile data: a few hundred MB an hour of speech, up to about 500 MB. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.",
    )
    CloudProvider.Speechmatics -> tr(
        "הקול נשלח דרך האינטרנט ל־Speechmatics, שכותבת את הכתוביות תוך כדי הדיבור. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. החיבור נשאר פתוח כל זמן שהכתוביות פועלות, ו־Speechmatics גובה תשלום על כל הקול שנשלח, כולל רגעי שקט: בערך 80 סנט לשעת כתוביות מהקרדיט של המפתח. חשבון Speechmatics חדש מקבל 100 דולר של קרדיט חינם. בלי Wi‑Fi משתמשים בחבילת הגלישה, בערך 120 MB לשעה. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.",
        "The audio is sent over the internet to Speechmatics, which writes the captions as the words are said, together with the names and special words and the important words, so it can spell them. The connection stays open while captions run, and Speechmatics charges for all the audio sent, quiet moments included: about 80 cents an hour of captions from the key’s credit; a new Speechmatics account comes with \$100 of free credit. Away from Wi‑Fi it uses about 120 MB of mobile data an hour. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.",
    )
    CloudProvider.AssemblyAI -> tr(
        "הקול נשלח דרך האינטרנט ל־AssemblyAI, שכותבת את הכתוביות תוך כדי הדיבור. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. החיבור נשאר פתוח כל זמן שהכתוביות פועלות, ו־AssemblyAI גובה תשלום על כל הקול שנשלח, כולל רגעי שקט: בערך 57 סנט לשעת כתוביות מהקרדיט של המפתח. חשבון AssemblyAI חדש מקבל 50 דולר של קרדיט חינם. בלי Wi‑Fi משתמשים בחבילת הגלישה, בערך 120 MB לשעה. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.",
        "The audio is sent over the internet to AssemblyAI, which writes the captions as the words are said, together with the names and special words and the important words, so it can spell them. The connection stays open while captions run, and AssemblyAI charges for all the audio sent, quiet moments included: about 57 cents an hour of captions from the key’s credit; a new AssemblyAI account comes with \$50 of free credit. Away from Wi‑Fi it uses about 120 MB of mobile data an hour. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.",
    )
    CloudProvider.OpenRouter -> tr(
        "הקול נשלח דרך האינטרנט ל־OpenRouter, ומשם למודל של Google שכותב את הכתוביות. יחד איתו נשלחים גם השמות, המילים המיוחדות והמילים החשובות, כדי שייכתבו נכון. הקול נשלח רק כשמישהו מדבר, וכל משפט נשלח שוב כל כמה שניות עד שהוא נגמר. שעת דיבור עולה בערך 30 סנט מהקרדיט של המפתח (במודל המהיר: כ־15 סנט), ודיבור רצוף, כמו חדשות או הרצאה, עד פי אחד וחצי. בלי Wi‑Fi משתמשים בחבילת הגלישה: כמה מאות MB לשעת דיבור, ועד כ־500 MB. המפתח נשמר רק בטלפון. כשאין אינטרנט, מודל ה־Whisper שכבר נמצא בטלפון ממשיך לבד.",
        "The audio is sent over the internet to OpenRouter, and from there to a Google model that writes the captions, together with the names and special words and the important words, so it can spell them. Only while someone is speaking; each sentence is sent again every few seconds until it ends. An hour of speech costs about 30 cents from the key’s credit (the fast one: about 15 cents), and unbroken talk like the news or a lecture up to about one and a half times that. Away from Wi‑Fi it uses mobile data: a few hundred MB an hour of speech, up to about 500 MB. The key is saved only on the phone. Without internet, a Whisper model already on the phone carries on by itself.",
    )
}

@Composable
internal fun ChoiceRow(title: String, summary: String?, selected: Boolean, enabled: Boolean = true, icon: ImageVector? = null, onSelect: () -> Unit) {
    SettingRow(
        title,
        modifier = Modifier.selectable(selected = selected, enabled = enabled, onClick = onSelect, role = Role.RadioButton),
        icon = icon,
        subtitle = summary,
        enabled = enabled,
        trailing = { RadioButton(selected = selected, onClick = null, enabled = enabled) },
    )
}

/**
 * Alerts as on the iPhone: the words that buzz when said, the sounds at home,
 * and alerts with the screen off, on by default. Android asks for
 * notifications when captions first start; switched on here without that, it
 * asks then, since otherwise every alert in a pocket is dropped. While on, it
 * offers a test notification, or, with Ozen's notifications turned off in the
 * phone, says so and leads there; that is checked again on coming back,
 * where she may just have turned them on.
 */
@Composable
private fun AlertsSection(
    enabled: Int,
    listed: Boolean,
    onOpen: () -> Unit,
    sounds: SoundAlertPreferences,
    onSounds: () -> Unit,
    onNight: () -> Unit,
    notifyInBackground: Boolean,
    onNotifyInBackground: (Boolean) -> Unit,
    quietHours: QuietHours,
    onQuietHours: (QuietHours) -> Unit,
) {
    val context = LocalContext.current
    var blocked by remember { mutableStateOf(!AlertNotifier.allowed(context)) }
    var sent by remember { mutableStateOf(false) }
    var toCheck by remember(sounds.isEnabled) { mutableIntStateOf(nightItemsToCheck(context, sounds.isEnabled)) }
    NightAlertChecks(watchRinger = notifyInBackground, soundsOn = sounds.isEnabled) {
        blocked = !AlertNotifier.allowed(context)
        toCheck = nightItemsToCheck(context, sounds.isEnabled)
    }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        blocked = !AlertNotifier.allowed(context)
        toCheck = nightItemsToCheck(context, sounds.isEnabled)
    }
    val blockedText = tr("ההתראות של אוזן כבויות בהגדרות הטלפון, ולכן כשהמסך כבוי לא תגיע שום התראה.", "Ozen’s notifications are turned off in the phone’s settings, so no alert will arrive when the screen is off.")
    AnnounceWhenShown(notifyInBackground && blocked, blockedText)
    // An equal start and end is the whole day, deliberately; two equal hours
    // on screen don't say that, so the note does, and it is read out only
    // when its words change while shown, never on appearing or scrolling in.
    val quietHoursNote = if (quietHours.startHour == quietHours.endHour) {
        tr("כששעות השקט מתחילות ומסתיימות באותה שעה, הן נמשכות כל היום. על צלילים דחופים, כמו אזעקה, עדיין תגיע התראה.", "Starting and ending at the same hour, quiet hours last all day. Urgent sounds like a siren still alert.")
    } else {
        tr("על צלילים דחופים, כמו אזעקה, עדיין תגיע התראה.", "Urgent sounds like a siren still alert.")
    }
    AnnounceWhenTextChanges(notifyInBackground && quietHours.isEnabled, quietHoursNote)
    SectionHeader(tr("התראות", "Alerts"))
    SettingsGroup(dividerInset = 56.dp) {
        item {
            SettingRow(
                tr("מילים חשובות", "Important words"),
                icon = Icons.Rounded.NotificationsActive,
                onClick = onOpen,
                trailing = { TrailingValue(if (listed) "$enabled" else tr("אין", "None")) },
            )
        }
        item {
            SettingRow(
                tr("צלילים בבית", "Sounds at home"),
                icon = Icons.Rounded.Hearing,
                onClick = onSounds,
                trailing = { TrailingValue(if (sounds.isEnabled) soundFloorName(sounds.minimumImportance) else tr("כבוי", "Off")) },
            )
        }
        item {
            SettingSwitchRow(
                tr("התראה בטלפון כשהמסך כבוי", "Alert on phone when the screen is off"),
                notifyInBackground,
                { switching ->
                    onNotifyInBackground(switching)
                    val granted = Build.VERSION.SDK_INT < 33 || context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED
                    if (switching && !granted) ask.launch(Manifest.permission.POST_NOTIFICATIONS)
                },
                icon = Icons.Rounded.PhoneAndroid,
            )
        }
        if (notifyInBackground) {
            item {
                Column(modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp)) {
                    if (blocked) {
                        Text(
                            blockedText,
                            color = MaterialTheme.colorScheme.error,
                            modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
                        )
                        TextButton(onClick = { openNotificationSettings(context) }) { Text(tr("פתיחת הגדרות הטלפון", "Open the phone’s settings")) }
                    } else {
                        TestAlertButton(sent) { sent = true }
                    }
                }
            }
            item {
                SettingRow(
                    tr("התראות במהלך הלילה", "Alerts through the night"),
                    icon = Icons.Rounded.NightsStay,
                    onClick = onNight,
                    trailing = { TrailingValue(NightAlerts.summary(toCheck)) },
                )
            }
            item {
                SettingSwitchRow(
                    tr("שעות שקט", "Quiet hours"),
                    quietHours.isEnabled,
                    { on -> onQuietHours(QuietHours(on, quietHours.startHour, quietHours.endHour)) },
                    icon = Icons.Rounded.Bedtime,
                )
            }
            if (quietHours.isEnabled) {
                item { HourStepper(tr("מתחילות", "Starts"), HourStepperText.start(), quietHours.startHour) { onQuietHours(QuietHours(true, it, quietHours.endHour)) } }
                item { HourStepper(tr("מסתיימות", "Ends"), HourStepperText.end(), quietHours.endHour) { onQuietHours(QuietHours(true, quietHours.startHour, it)) } }
                item {
                    Text(
                        quietHoursNote,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(16.dp),
                    )
                }
            }
        }
    }
    // The iPhone's Alerts footer, less the way to its camera flash.
    GroupFootnote(tr("רטט והדגשה כשנאמרת מילה חשובה, והודעה בראש המסך כשנשמעים צלצול בדלת, טלפון, אזעקה ועוד. כשהטלפון בכיס או נעול, אותן התראות מגיעות כהתראות רגילות של הטלפון, ויש גם התראה אם הכתוביות נעצרו ולא חזרו לבד.", "Vibration and highlighting when an important word is said; a banner when a doorbell, phone, alarm, or other sound is heard. When the phone is in a pocket or locked, the same alerts arrive as a phone notification, plus a notification if captions stopped and didn’t come back on their own."))
}

@Composable
internal fun TestAlertButton(sent: Boolean, content: AlertNotificationContent = BackgroundAlertPolicy.testNotification, onSent: () -> Unit) {
    val context = LocalContext.current
    val sentText = tr("נעלו את הטלפון עכשיו. בעוד כ־10 שניות בדקו אם הגיעה התראת הבדיקה.", "Lock the phone now. In about 10 seconds, check for the test alert.")
    TextButton(onClick = { AlertNotifier(context.applicationContext).postTest(content); onSent(); ScreenReader.said(context, sentText) }) {
        Text(
            if (sent) {
                sentText
            } else {
                tr("בדיקה שהתראה מגיעה כשהטלפון נעול", "Test that an alert arrives when the phone is locked")
            },
        )
    }
}

// Ozen's notifications turned off in the phone's settings stop every
// alert with the screen off: the night row said "All set" right under the
// warning that says so. As on the iPhone, that is one more to check.
private fun nightItemsToCheck(context: android.content.Context, soundsOn: Boolean): Int =
    NightAlerts.openItems(
        NightAlerts.batteryExempt(context),
        AlertNotifier.alarmsOverrideDoNotDisturb(context),
        soundsOn,
        AlertNotifier.allowed(context),
        AlertNotifier.emergencyWarning(context, true, false) != EmergencyChannelNotice.Warning.NoBuzz,
        NightAlerts.ringerMode(context),
    )

internal fun openNotificationSettings(context: android.content.Context) {
    context.startActivity(
        Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, context.packageName),
    )
}

/**
 * The lock screen's captions come in the listening notification, so with
 * Ozen's notifications turned off in the phone (or never allowed) there
 * are none. Said, and led there, as the iPhone does when its Live
 * Activities are off; checked again on coming back.
 */
@Composable
private fun lockScreenNotificationsBlocked(): Boolean {
    val context = LocalContext.current
    var blocked by remember { mutableStateOf(!ListeningService.shown(context)) }
    LifecycleResumeEffect(Unit) {
        blocked = !ListeningService.shown(context)
        onPauseOrDispose { }
    }
    return blocked
}

@Composable
private fun LockScreenBlockedNotice(text: String) {
    val context = LocalContext.current
    Column(modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp)) {
        Text(
            text,
            color = MaterialTheme.colorScheme.error,
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 4.dp),
        )
        TextButton(onClick = { openNotificationSettings(context) }) { Text(tr("פתיחת הגדרות הטלפון", "Open the phone’s settings")) }
    }
}

/**
 * The iPhone's stepper: from 00:00 to 23:00 without wrapping round, the
 * hour under its word so a large text size never breaks either, and a
 * screen reader moves it by swiping up or down on the row.
 */
@Composable
private fun HourStepper(title: String, row: String, hour: Int, onChange: (Int) -> Unit) {
    val shown = hour.toString().padStart(2, '0') + ":00"
    val earlier = HourStepperText.button(later = false, row = row)
    val later = HourStepperText.button(later = true, row = row)
    BesideOrUnder(
        modifier = Modifier.fillMaxWidth().padding(horizontal = OzenSpacing.Page, vertical = OzenSpacing.Unit),
        gap = OzenSpacing.Page,
        underAtEnd = true,
        start = {
            Column(
                modifier = Modifier.semantics(mergeDescendants = true) {
                    stateDescription = shown
                    progressBarRangeInfo = ProgressBarRangeInfo(hour.toFloat(), 0f..23f, steps = 22)
                    setProgress { target -> onChange(target.roundToInt().coerceIn(0, 23)); true }
                },
            ) {
                Text(title, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(shown, style = MaterialTheme.typography.titleMedium, modifier = Modifier.clearAndSetSemantics {})
            }
        },
        end = {
            Row(horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                FilledTonalIconButton(onClick = { onChange(hour - 1) }, enabled = hour > 0, modifier = Modifier.size(OzenSpacing.MinTouch)) {
                    Icon(Icons.Rounded.Remove, contentDescription = earlier)
                }
                FilledTonalIconButton(onClick = { onChange(hour + 1) }, enabled = hour < 23, modifier = Modifier.size(OzenSpacing.MinTouch)) {
                    Icon(Icons.Rounded.Add, contentDescription = later)
                }
            }
        },
    )
}

/** The names and words every engine is given as a hint, after the engine as on the iPhone. */
@Composable
private fun WordsSection(count: Int, onOpen: () -> Unit) {
    val title = tr("שמות ומילים מיוחדות", "Names and special words")
    SettingsGroup(modifier = Modifier.settingsAnchor(title).padding(top = OzenSpacing.Unit), dividerInset = 56.dp) {
        item {
            SettingRow(
                title,
                icon = Icons.Rounded.Spellcheck,
                onClick = onOpen,
                trailing = { TrailingValue(if (count == 0) tr("הרשימה ריקה", "Empty") else "$count") },
            )
        }
    }
    GroupFootnote(tr("הרשימה עוזרת לכל המנועים לכתוב נכון את המילים שבה, למשל את השמות של בני המשפחה.", "Every engine gets the list as a hint, so family members’ names are spelled correctly."))
}

/**
 * The voice that says her replies, after the alerts as on the iPhone: the
 * rate is kept when the slider is let go, and the sample is said at it.
 */
@Composable
private fun SpeechSection(rate: Float, onRate: (Float) -> Unit, canSay: (String) -> Boolean, onSpeak: (String) -> Unit, voiceNotice: String?) {
    SectionHeader(tr("הקראה בקול של מה שמקלידים", "Say something (type to speak)"))
    var shown by remember(rate) { mutableFloatStateOf(rate) }
    val label = tr("מהירות דיבור", "Speech rate")
    // Written in Ozen's language, as on the iPhone, whatever the phone's own number format.
    val value = NumberText.decimal(shown.toDouble(), 2)
    val sample = tr("שלום, זה קול הטלפון. ככה אני נשמע.", "Hello, this is the phone’s voice. This is how I sound.")
    SettingsGroup(dividerInset = 56.dp) {
        item {
            Column(modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                LabelAndValue(
                    label = { Text(label, style = MaterialTheme.typography.bodyLarge) },
                    value = { Text(value, color = MaterialTheme.colorScheme.onSurfaceVariant) },
                    modifier = Modifier.clearAndSetSemantics {},
                )
                OzenSlider(
                    value = shown,
                    onValueChange = { shown = it },
                    onValueChangeFinished = { onRate(SliderStops.speechRate.kept(shown)) },
                    valueRange = SliderStops.speechRate.range,
                    steps = SliderStops.speechRate.steps,
                    modifier = Modifier.semantics {
                        contentDescription = label
                        stateDescription = SliderSpeech.speechRate(shown.toDouble())
                    },
                )
                SliderEndpoints(tr("איטי", "Slow"), tr("מהיר", "Fast"))
            }
        }
        item { SettingRow(tr("השמעת דוגמה", "Play a sample"), icon = Icons.Rounded.PlayArrow, onClick = { onSpeak(sample) }, enabled = canSay(sample)) }
    }
    VoiceNotices(listOfNotNull(voiceNotice))
    GroupFootnote(tr("הכתוביות מושהות בזמן שהטלפון מדבר, וממשיכות לבד אחר כך.", "Captions pause while the phone is speaking, and resume on their own."))
}

@Composable
private fun SliderEndpoints(start: String, end: String) {
    Row(Modifier.fillMaxWidth().clearAndSetSemantics {}, horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
        val style = MaterialTheme.typography.bodySmall
        val color = MaterialTheme.colorScheme.onSurfaceVariant
        Text(start, style = style, color = color, modifier = Modifier.weight(1f))
        Text(end, style = style, color = color, textAlign = TextAlign.End, modifier = Modifier.weight(1f))
    }
}

/**
 * After the speaking rate, as on the iPhone: every language by its own
 * name, since a reader picks "العربية" by recognizing it, and a menu
 * rather than thirteen rows to scroll past.
 */
@Composable
private fun LanguageSection(chosen: AppLanguage, onChoose: (AppLanguage) -> Unit) {
    SectionHeader(tr("שפת האפליקציה", "App language"))
    var open by remember { mutableStateOf(false) }
    SettingsGroup(dividerInset = 56.dp) {
        item {
            Box {
                SettingRow(
                    languageName(chosen),
                    // The row shows only the choice; heard alone it doesn't say what it sets.
                    modifier = Modifier.semantics { contentDescription = "${tr("שפת האפליקציה", "App language")}, ${languageName(chosen)}" },
                    icon = Icons.Rounded.Translate,
                    onClick = { open = true },
                    trailing = { MenuArrow() },
                )
                DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                    for (language in AppLanguage.entries) {
                        SettingsMenuChoice(languageName(language), current = language == chosen) {
                            open = false
                            if (language != chosen) onChoose(language)
                        }
                    }
                }
            }
        }
    }
    GroupFootnote(tr("השפה של הכפתורים וההגדרות, לא של הכתוביות.", "The language of the buttons and settings, not of the captions."))
}

/**
 * The language people around her speak, which every engine is given, each named as it is spoken.
 * Amharic captions are mostly wrong for now, and the screen says so rather than let
 * a deaf user lean on captions she can't check, as on the iPhone.
 */
@Composable
private fun SpokenLanguageSection(chosen: UILanguage, onChoose: (UILanguage) -> Unit) {
    SectionHeader(tr("שפת הדיבור", "Spoken language"))
    var open by remember { mutableStateOf(false) }
    SettingsGroup(dividerInset = 56.dp) {
        item {
            Box {
                SettingRow(
                    chosen.spokenName,
                    modifier = Modifier.semantics { contentDescription = "${tr("שפת הדיבור", "Spoken language")}, ${chosen.spokenName}" },
                    icon = Icons.Rounded.RecordVoiceOver,
                    onClick = { open = true },
                    trailing = { MenuArrow() },
                )
                DropdownMenu(expanded = open, onDismissRequest = { open = false }) {
                    for (language in UILanguage.entries) {
                        SettingsMenuChoice(language.spokenName, current = language == chosen) {
                            open = false
                            onChoose(language)
                        }
                    }
                }
            }
        }
    }
    GroupFootnote(tr("השפה שמדברים בה סביבכם. הכתוביות נכתבות בשפה הזו.", "The language people around you speak. The captions are written in it."))
    SpokenLanguageNote.text(chosen)?.let { note ->
        GroupFootnote(note, Modifier.padding(top = 4.dp).politeAfterAlerts(note))
    }
}

@Composable
private fun MenuArrow() {
    Icon(Icons.Rounded.ArrowDropDown, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
}

private fun languageName(language: AppLanguage): String =
    if (language == AppLanguage.System) tr("כמו בטלפון", "Same as the phone") else language.resolved(emptyList()).nativeName

/** Last, as on the iPhone: who made Ozen, which version this is, giving to it, its privacy policy, and where its code is. */
@Composable
private fun AboutSection(onSupport: () -> Unit) {
    val context = LocalContext.current
    val openExternal = rememberOpenExternal()
    SectionHeader(tr("אודות", "About"))
    SettingsGroup(dividerInset = 56.dp) {
        item { AboutRow(tr("נוצר על ידי", "Made by"), "Arbel", Icons.Rounded.Person) }
        item { AboutRow(tr("גרסה", "Version"), context.packageManager.getPackageInfo(context.packageName, 0).versionName ?: "", Icons.Rounded.Info) }
        item { SettingRow(tr("תמיכה באוזן (רק אם תרצו)", "Support Ozen (only if you want to)"), icon = Icons.Rounded.Favorite, onClick = onSupport, trailing = { Chevron() }) }
        item {
            SettingRow(
                tr("מדיניות הפרטיות", "Privacy policy"),
                icon = Icons.Rounded.PrivacyTip,
                onClick = { openExternal(privacyPolicyUrl(Localization.language)) },
                trailing = { OpensOutside() },
            )
        }
        item {
            SettingRow(
                tr("קוד המקור ב־GitHub", "Source code on GitHub"),
                icon = Icons.Rounded.Code,
                onClick = { openExternal(SOURCE_CODE) },
                trailing = { OpensOutside() },
            )
        }
        item {
            SettingRow(
                tr("whisper.cpp (MIT) — מנוע Whisper", "whisper.cpp (MIT) — Whisper engine"),
                icon = Icons.Rounded.Memory,
                onClick = { openExternal(WHISPER_ENGINE) },
                trailing = { OpensOutside() },
            )
        }
    }
    GroupFootnote(
        tr(
            "אוזן היא תוכנה חופשית בקוד פתוח (AGPL-3.0): כל עותק שלה חייב להישאר חופשי ופתוח. אלא אם בחרתם אחרת למעלה, כל העיבוד נעשה בטלפון ושום דבר לא נשלח החוצה.",
            "Ozen is free, open-source software (AGPL-3.0): every copy of it has to stay free and open. Unless you chose otherwise above, all processing happens on the phone and nothing is sent out.",
        ),
    )
}

@Composable
private fun OpensOutside() {
    Icon(Icons.AutoMirrored.Rounded.OpenInNew, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun AboutRow(label: String, value: String, icon: ImageVector) {
    SettingRow(
        label,
        modifier = Modifier.semantics(mergeDescendants = true) {},
        icon = icon,
        trailing = { Text(value, style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant) },
    )
}

private const val SOURCE_CODE = "https://github.com/arbelonson-source/ozen"

// The website's policy covers both phones; the iPhone links the same pages.
internal fun privacyPolicyUrl(language: UILanguage): String =
    if (language == UILanguage.Hebrew) "https://ozen.live/he/privacy.html" else "https://ozen.live/privacy.html"

// The phone's own engine, as the iPhone credits WhisperKit.
private const val WHISPER_ENGINE = "https://github.com/ggml-org/whisper.cpp"

@Composable
private fun MaintenanceSection(onDiagnostics: () -> Unit, onWalkthrough: () -> Unit, saving: Boolean, saveFailing: () -> Boolean, onClear: ClearAgain.(keepingHistory: Boolean) -> Boolean) {
    SectionHeader(tr("תחזוקה", "Maintenance"))
    SettingsGroup(dividerInset = 56.dp) {
        item { SettingRow(tr("אבחון", "Diagnostics"), icon = Icons.Rounded.BugReport, onClick = onDiagnostics, trailing = { Chevron() }) }
        item { WalkthroughAgainRow(onWalkthrough) }
        item { ClearCaptionsRow(saving, saveFailing, onClear) }
    }
}

@Composable
private fun WalkthroughAgainRow(onShow: () -> Unit) {
    var asking by rememberSaveable { mutableStateOf(false) }
    SettingRow(tr("להציג שוב את ההסבר הראשוני", "Show the initial walkthrough again"), icon = Icons.Rounded.Replay, onClick = { asking = true })
    if (asking) {
        AlertDialog(
            onDismissRequest = { asking = false },
            title = { Text(tr("להציג שוב את ההסבר הראשוני?", "Show the initial walkthrough again?")) },
            text = { DialogText(tr("הכתוביות ייעצרו עד סוף ההסבר.", "Captions stop until the walkthrough ends.")) },
            confirmButton = {
                TextButton(
                    onClick = {
                        asking = false
                        onShow()
                    },
                ) { Text(tr("להציג", "Show it")) }
            },
            dismissButton = { TextButton(onClick = { asking = false }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
}

@Composable
internal fun ClearCaptionsRow(saving: Boolean, saveFailing: () -> Boolean, onClear: ClearAgain.(keepingHistory: Boolean) -> Boolean) {
    var asking by rememberSaveable { mutableStateOf(false) }
    var tries by remember { mutableIntStateOf(0) }
    val error = MaterialTheme.colorScheme.error
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 56.dp)
            .clickable(role = Role.Button) { asking = true }
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        Icon(Icons.Rounded.DeleteSweep, contentDescription = null, tint = error)
        Text(tr("ניקוי הכתוביות מהמסך", "Clear captions from the screen"), style = MaterialTheme.typography.bodyLarge, color = error, modifier = Modifier.weight(1f))
    }
    if (asking) {
        val question = remember(tries) { HistoryTexts.clearQuestion(saving, saveFailing()) }
        AlertDialog(
            onDismissRequest = { asking = false },
            title = { Text(tr("למחוק את כל הכתוביות מהמסך?", "Delete all captions from the screen?")) },
            text = { Text(question.text) },
            confirmButton = {
                TextButton(
                    onClick = {
                        // A save that fails asks again, saying the lines won't be kept:
                        // at once, or once the phone has refused it.
                        val again = ClearAgain {
                            asking = true
                            tries += 1
                        }
                        asking = !onClear(again, question.keepsHistory)
                        if (asking) tries += 1
                    },
                ) { Text(tr("מחיקה", "Delete"), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { asking = false }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
}

@Composable
internal fun SectionHeader(text: String) {
    if (LocalSettingsSections.current == null) {
        com.arbelonson.ozen.ui.SectionHeader(text)
    } else {
        Text(
            text,
            modifier = Modifier.settingsAnchor(text)
                .padding(horizontal = OzenSpacing.Page)
                .padding(top = OzenSpacing.Section - OzenSpacing.Unit)
                .semantics { heading() },
            style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurface,
        )
    }
}

@Composable
internal fun Footnote(text: String) {
    GroupFootnote(text)
}

/** A small grey label over a group that has no header of its own, for example "Service". */
@Composable
private fun GroupLabel(text: String) {
    Text(text, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(start = 16.dp, top = OzenSpacing.Unit).semantics { heading() })
}

/**
 * A scrolling settings page: the top bar scrolls with the content, so a
 * page of any length ends in the same place, and its controls are found by scrolling to them. The body has 16 dp margins and 8 dp between its
 * children.
 */
@Composable
internal fun SettingsPageFrame(
    title: String,
    scroll: ScrollState = rememberScrollState(),
    onClose: (() -> Unit)? = null,
    closeLabel: String = tr("סיום", "Done"),
    actions: @Composable RowScope.() -> Unit = com.arbelonson.ozen.ui.NoActions,
    content: @Composable ColumnScope.() -> Unit,
) {
    Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.surface) {
        Column(modifier = Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).verticalScroll(scroll)) {
            OzenTopBar(title, onClose = onClose, closeLabel = closeLabel, actions = actions, insets = false)
            Column(
                modifier = Modifier
                    .padding(horizontal = OzenSpacing.Page)
                    .padding(bottom = OzenSpacing.Section),
                verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
                content = content,
            )
        }
    }
}

/**
 * A screen's title with its buttons beside it, or, where even the title's
 * longest word wouldn't fit beside them, the title on a line of its own
 * and the buttons under it at the end. Squeezed by its buttons at the
 * phone's largest text, History broke before its last Hebrew letter and
 * German's into three pieces.
 */
@Composable
internal fun ScreenTitle(title: String, actions: @Composable RowScope.() -> Unit) {
    BesideOrUnder(
        start = { Text(title, style = MaterialTheme.typography.headlineMedium, modifier = Modifier.semantics { heading() }) },
        end = { Row(verticalAlignment = Alignment.CenterVertically, content = actions) },
        underAtEnd = true,
    )
}

/**
 * A label with its value at the end of the row, or, where even the label's
 * longest word wouldn't fit beside the value, the value under it: in German
 * at the phone's largest text, "Haushaltsgeräusche und mehr" left "Geräusche
 * zu Hause" one letter to a line.
 */
@Composable
internal fun LabelAndValue(label: @Composable () -> Unit, value: @Composable () -> Unit, modifier: Modifier = Modifier, gap: Dp = 16.dp) {
    BesideOrUnder(start = label, end = value, underAtEnd = false, modifier = modifier, gap = gap)
}

@Composable
private fun KeyCheckLine(check: CloudKeyCheck) {
    val (icon, color) = when (check) {
        CloudKeyCheck.Accepted -> Icons.Rounded.Check to savedGreen()
        CloudKeyCheck.Rejected -> Icons.Rounded.Error to MaterialTheme.colorScheme.error
        CloudKeyCheck.NoCredit, CloudKeyCheck.Unreachable -> Icons.Rounded.Warning to cautionOrange()
    }
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(OzenSpacing.Unit),
        modifier = Modifier.politeAfterAlerts(check.message, mergeDescendants = true),
    ) {
        Icon(icon, contentDescription = null, tint = color)
        Text(check.message, color = color)
    }
}

@Composable
internal fun Warning(text: String, modifier: Modifier = Modifier) {
    Text(text, color = MaterialTheme.colorScheme.error, modifier = modifier.politeAfterAlerts(text))
}

@Composable
internal fun HomeComputerOutOfDateNote() {
    val openExternal = rememberOpenExternal()
    SettingsGroup {
        item {
            Column(modifier = Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                Row(
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                    modifier = Modifier.politeAfterAlerts(noticeSpeech(HomeServerUpdateNotice.title(), HomeServerUpdateNotice.detail()), mergeDescendants = true),
                ) {
                    Icon(Icons.Rounded.Update, contentDescription = null, tint = cautionOrange())
                    Column(verticalArrangement = Arrangement.spacedBy(OzenSpacing.Unit)) {
                        Text(HomeServerUpdateNotice.title(), color = cautionOrange())
                        Text(HomeServerUpdateNotice.detail(), style = MaterialTheme.typography.bodyMedium)
                    }
                }
                TonalButton(HomeServerUpdateNotice.helpButton(), onClick = { openExternal(HomeServerUpdateNotice.HELP_URL) }, modifier = Modifier.fillMaxWidth())
            }
        }
    }
}

@Composable
internal fun Caution(text: String) {
    Text(text, color = cautionOrange())
}

// Use a deeper green on light screens to keep the saved status legible.
@Composable
internal fun savedGreen() = if (onLightScreen()) Color(red = 0f, green = 0.45f, blue = 0.15f) else Color(0xFF81C784)

@Composable
internal fun cautionOrange(): Color {
    val dark = !onLightScreen()
    return if (LocalOzenHighContrast.current) OzenColors.onWarningContainer(dark) else OzenColors.statusWarn(dark)
}

@Composable
internal fun onLightScreen() = MaterialTheme.colorScheme.background.luminance() > 0.5f

private const val FOCUS_SETTLE_MILLIS = 600L
