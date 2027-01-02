package com.arbelonson.ozen

import com.arbelonson.ozen.ui.wordFrame

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.media.projection.MediaProjectionManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.accessibility.AccessibilityManager
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.SystemBarStyle
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.EnterExitState
import androidx.compose.animation.SizeTransform
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.slideInHorizontally
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutHorizontally
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.ScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.absolutePadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DividerDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.neverEqualPolicy
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.layout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.InputMode
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalInputModeManager
import androidx.compose.ui.platform.LocalWindowInfo
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.IntentCompat
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.lifecycle.compose.LifecycleResumeEffect
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.lifecycleScope
import com.arbelonson.ozen.core.AlertVibration
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.DrawnCaptionSize
import com.arbelonson.ozen.core.AwayAlertsNotice
import com.arbelonson.ozen.core.BackgroundAlertPolicy
import com.arbelonson.ozen.core.BackupModel
import com.arbelonson.ozen.core.BackupModelStatus
import com.arbelonson.ozen.core.ByteSize
import com.arbelonson.ozen.core.DamagedModelNotice
import com.arbelonson.ozen.core.DisplayPreferences
import com.arbelonson.ozen.core.FileTranscription
import com.arbelonson.ozen.core.HomeServerPairing
import com.arbelonson.ozen.core.HomeServerUpdateNotice
import com.arbelonson.ozen.core.KeywordPill
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.MicrophoneAsk
import com.arbelonson.ozen.core.OnboardingMicrophoneAdvice
import com.arbelonson.ozen.core.OnboardingNotificationAdvice
import com.arbelonson.ozen.core.MicrophoneDropNotice
import com.arbelonson.ozen.core.PhoneModel
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.PhoneSound
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.RecordingIntent
import com.arbelonson.ozen.core.SavedSpeaker
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.core.SpeakerProfile
import com.arbelonson.ozen.core.SpokenLanguageNote
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.WordFixResult
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.DialogText
import com.arbelonson.ozen.ui.OzenSpacing
import com.arbelonson.ozen.ui.OzenTheme
import java.util.UUID
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.dropWhile
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Told each time one of the facts read off the main thread reaches the screen, and for which settings; for device tests. */
internal var onModelFactPublished: ((String, AppSettings) -> Unit)? = null

/**
 * [read] off the main thread, with the caller never carried onto the reading thread: the older device-test
 * rule applies the screen's changes wherever a screen coroutine resumes, and composed there at random.
 */
private suspend fun <T> readAside(read: () -> T): T = withContext(Dispatchers.Main.immediate) { withContext(Dispatchers.IO) { read() } }

internal class MicrophoneRequests : ViewModel() {
    val pending = mutableMapOf<Boolean, Int>()
}

class MainActivity : ComponentActivity() {
    private val microphoneRequests by viewModels<MicrophoneRequests>()
    private val showingSettings = mutableStateOf(false)
    private val settingsAtBackup = mutableStateOf(false)
    private val confirmingCellular = mutableStateOf(false)
    // Set by the tile's and the shortcut's start requests until the screens
    // held inside the composition have closed, so the captions are in front;
    // saved, so a rebuild in between doesn't drop it.
    private val captionsAsked = mutableStateOf(false)
    // Every answer counts, even a second "no" after the first: the walkthrough
    // then looks again at whether the system would still ask.
    internal val microphoneAnswer = mutableStateOf<Boolean?>(null, neverEqualPolicy())
    internal val notificationsAnswer = mutableStateOf<Boolean?>(null)

    /** Whether the system would still show its microphone question after a refusal; replaced by device tests. */
    internal var canAskMicrophoneAgain: () -> Boolean = { shouldShowRequestPermissionRationale(Manifest.permission.RECORD_AUDIO) }

    private val approveMicrophone = registerForActivityResult(ActivityResultContracts.RequestPermission()) { microphoneAnswer.value = it }
    private val approveNotifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) { notificationsAnswer.value = OnboardingNotificationAdvice.afterAsking(it, AlertNotifier.allowed(this)) }

    // Two requests rather than one with a remembered flag: the system hands a
    // result back to the request that asked, even to an activity rebuilt while
    // its dialog was open, and a flag would have been lost with the old one.
    private val askForMicrophone = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { granted ->
        microphoneAnswered(granted, soundsOnly = false)
    }
    private val askForMicrophoneForSoundsOnly = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { granted ->
        microphoneAnswered(granted, soundsOnly = true)
    }

    private fun requestMicrophone(soundsOnly: Boolean) {
        if (soundsOnly in microphoneRequests.pending) return
        microphoneRequests.pending[soundsOnly] = (application as OzenApplication).captions.choices
        val launcher = if (soundsOnly) askForMicrophoneForSoundsOnly else askForMicrophone
        launcher.launch(ListeningPermissions.wanted(Build.VERSION.SDK_INT).toTypedArray())
    }

    private fun microphoneAnswered(granted: Map<String, Boolean>, soundsOnly: Boolean) {
        val request = microphoneRequests.pending.remove(soundsOnly)
        val captions = (application as OzenApplication).captions
        captions.microphoneAnswered(request, granted[Manifest.permission.RECORD_AUDIO] == true, soundsOnly) { sounds ->
            if (sounds) ListeningService.startSoundsOnly(this) else ListeningService.start(this)
        }?.let { Toast.makeText(this, it, Toast.LENGTH_LONG).show() }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Turning the phone or a new theme rebuilds the activity; the
        // screens below Settings are kept by rememberSaveable already.
        showingSettings.value = savedInstanceState?.getBoolean(SHOWING_SETTINGS) == true
        captionsAsked.value = savedInstanceState?.getBoolean(CAPTIONS_ASKED) == true
        settingsAtBackup.value = savedInstanceState?.getBoolean(SETTINGS_AT_BACKUP) == true
        confirmingCellular.value = savedInstanceState?.getBoolean(CONFIRMING_CELLULAR) == true
        // A refusal is kept through a rebuild, or a rotation after a permanent
        // "no" would bring back an Approve button that raises no dialog.
        microphoneAnswer.value = savedInstanceState?.takeIf { it.containsKey(MICROPHONE_REFUSED) }?.let { false }
        notificationsAnswer.value = savedInstanceState?.takeIf { it.containsKey(NOTIFICATIONS_REFUSED) }?.let { false }
        val app = application as OzenApplication
        val reconciled = PerAppLanguage.reconciled(app.settings.current.value.appLanguage, PerAppLanguage.phoneTags(this))
        if (reconciled != app.settings.current.value.appLanguage) app.settings.change { it.appLanguage = reconciled }
        StartCaptionsRequest.applyAppLanguage(app.settings)
        lifecycleScope.launch { app.settings.takenUp.collect { before -> if (before.appLanguage != app.settings.current.value.appLanguage) showAppLanguage() } }
        StartCaptionsRequest.publishShortcut(this)
        enableEdgeToEdge()
        setContent { OzenApp(app, showingSettings, settingsAtBackup, confirmingCellular, captionsAsked, onboarding(), onStatusTap = ::statusTapped, onLaunch = ::startListening, onSoundsOnly = ::startSoundsOnly, onAppLanguage = ::chooseAppLanguage, onLightScreen = ::systemBarsFor) }
        // Once per link: a rebuilt screen (a turn, a new language, the app
        // back after Android ended it) and an opening from recent apps carry
        // the link the app was first opened with, and asking about it again
        // offered to replace the address and code set since.
        if (savedInstanceState == null && intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            openLink(intent)
            if (takeSharedRecording(intent)) app.captions.takeFirstAppearance()
        }
        startFromRequest(intent, newIntent = false, recreated = savedInstanceState != null)
    }

    private fun startFromRequest(intent: Intent?, newIntent: Boolean, recreated: Boolean) {
        val app = application as OzenApplication
        val fromHistory = (intent?.flags ?: 0) and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        val start = StartCaptionsRequest.shouldStart(
            action = intent?.action,
            target = intent?.component?.className,
            newIntent = newIntent,
            recreated = recreated,
            fromHistory = fromHistory,
            walkthroughShowing = !app.settings.current.value.hasCompletedOnboarding,
            crashGuardAllows = app.captions.mayStartCaptions(),
            firstAppearancePending = app.captions.firstAppearancePending(),
        )
        if (!start) {
            // A start request that came from another app, or an old shortcut,
            // opens Ozen with captions stopped, also on a fresh start.
            if (StartCaptionsRequest.refusedFreshRequest(intent?.action, intent?.component?.className, newIntent, recreated, fromHistory)) {
                app.captions.takeFirstAppearance()
            } else if (StartCaptionsRequest.deferredFreshRequest(intent?.action, intent?.component?.className, newIntent, recreated, fromHistory)) {
                app.captions.captionsAskedFor()
            }
            return
        }
        app.captions.takeFirstAppearance()
        showingSettings.value = false
        settingsAtBackup.value = false
        captionsAsked.value = true
        startListening()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean(SHOWING_SETTINGS, showingSettings.value)
        outState.putBoolean(CAPTIONS_ASKED, captionsAsked.value)
        outState.putBoolean(SETTINGS_AT_BACKUP, settingsAtBackup.value)
        outState.putBoolean(CONFIRMING_CELLULAR, confirmingCellular.value)
        if (microphoneAnswer.value == false) outState.putBoolean(MICROPHONE_REFUSED, true)
        if (notificationsAnswer.value == false) outState.putBoolean(NOTIFICATIONS_REFUSED, true)
    }

    override fun onResume() {
        super.onResume()
        // Back from the phone's Settings: an answer changed there is picked up.
        if (microphoneAnswer.value == false && hasMicrophone()) microphoneAnswer.value = true
        val allowed = AlertNotifier.allowed(this)
        if (notificationsAnswer.value == false && allowed) notificationsAnswer.value = true
        val notes = closedNotes(this)
        if (allowed) clearChannelNote(this, "away")
        if (notes.contains("important") && AlertNotifier.importantChannelImportance(this) != android.app.NotificationManager.IMPORTANCE_NONE) {
            clearChannelNote(this, "important")
        }
        if (notes.contains("emergency")) {
            val warning = AlertNotifier.emergencyWarning(this, true, false)
            val saved = notes.all["emergency"] as? String
            if (!EmergencyChannelNotice.keepClosed(saved, warning)) clearChannelNote(this, "emergency")
            else if (saved != warning.name) notes.edit().putString("emergency", warning.name).apply()
        }
    }

    override fun onStart() {
        super.onStart()
        // Back from the phone's settings, where the walkthrough sent her.
        if (microphoneAnswer.value == false && hasMicrophone()) microphoneAnswer.value = true
        if (notificationsAnswer.value != true && AlertNotifier.allowed(this)) notificationsAnswer.value = true
        val captions = (application as OzenApplication).captions
        if (captions.screenStarted() && captions.retriesOnReturn && hasMicrophone()) ListeningService.start(this)
        captions.refreshVoice()
        CaptionState.screenReturned()
    }

    override fun onStop() {
        if ((application as OzenApplication).captions.screenStopped(rebuilding = isChangingConfigurations)) CaptionState.screenLeft()
        super.onStop()
    }

    // Pulled down over the app, the shade takes the focus without stopping
    // it, and shows the listening notification: its lines catch up then.
    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        (application as OzenApplication).captions.screenFocused(hasFocus)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        openLink(intent)
        // As at launch: the recording is what the person came for, so the
        // caption screen's first appearance must not start captions after it.
        val app = application as OzenApplication
        if (takeSharedRecording(intent)) app.captions.takeFirstAppearance()
        startFromRequest(intent, newIntent = true, recreated = false)
    }

    /** A voice note, recording or video shared to Ozen, or opened with Ozen from a Files app, is offered for transcribing. */
    private fun takeSharedRecording(intent: Intent?): Boolean {
        if (intent == null) return false
        val stream = if (intent.action == Intent.ACTION_SEND) IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java) else null
        val resolved = if (intent.action == Intent.ACTION_VIEW && intent.type == null) intent.data?.let { runCatching { contentResolver.getType(it) }.getOrNull() } else null
        val link = RecordingIntent.source(intent.action, intent.type, intent.dataString, stream?.toString(), packageName, resolved) ?: return false
        return (application as OzenApplication).transcriber.open(Uri.parse(link))
    }

    private fun systemBarsFor(lightScreen: Boolean) {
        if (lightScreen) {
            enableEdgeToEdge(SystemBarStyle.light(TRANSPARENT, TRANSPARENT), SystemBarStyle.light(LIGHT_SCRIM, DARK_SCRIM))
        } else {
            enableEdgeToEdge(SystemBarStyle.dark(TRANSPARENT), SystemBarStyle.dark(DARK_SCRIM))
        }
    }

    private fun openLink(intent: Intent?) {
        if (intent?.action != Intent.ACTION_VIEW || intent.data?.scheme == "content") return
        intent.dataString?.let { (application as OzenApplication).pairing.open(it) }
    }

    private fun statusTapped() {
        when (CaptionState.screen.value.status.action) {
            PhasePresentation.Action.Pause -> ListeningService.pause(this)
            PhasePresentation.Action.OpenSystemSettings -> when (MicrophoneAsk.next(hasMicrophone(), canAskMicrophoneAgain())) {
                MicrophoneAsk.Granted, MicrophoneAsk.AskAgain -> startListening()
                MicrophoneAsk.OpenSettings -> openAppSettings()
            }
            PhasePresentation.Action.Start, PhasePresentation.Action.Resume, PhasePresentation.Action.Retry -> startListening()
            PhasePresentation.Action.OpenEngineSettings -> {
                settingsAtBackup.value = false
                showingSettings.value = true
            }
            PhasePresentation.Action.OpenBackupSettings -> {
                settingsAtBackup.value = true
                showingSettings.value = true
            }
            PhasePresentation.Action.ConfirmCellularDownload, PhasePresentation.Action.CaptionsWhileWaiting -> confirmingCellular.value = true
            PhasePresentation.Action.StopSpeaking -> (application as OzenApplication).captions.stopSpeaking()
            else -> Unit
        }
    }

    private fun onboarding() = OnboardingHooks(
        microphone = microphoneAnswer,
        notifications = notificationsAnswer,
        canAskMicrophoneAgain = { canAskMicrophoneAgain() },
        shown = {
            microphoneAnswer.value = OnboardingMicrophoneAdvice.keptAcrossRebuild(hasMicrophone(), microphoneAnswer.value)
            notificationsAnswer.value = OnboardingNotificationAdvice.keptAcrossRebuild(AlertNotifier.allowed(this), notificationsAnswer.value)
        },
        approveMicrophone = { approveMicrophone.launch(Manifest.permission.RECORD_AUDIO) },
        approveNotifications = ::askForNotifications,
        openPhoneSettings = ::openAppSettings,
        openNotificationSettings = ::openNotificationSettings,
        finish = {
            val app = application as OzenApplication
            // After a refusal, Done must not immediately ask for the microphone again.
            // Skipping the question leaves the first start available.
            if (microphoneAnswer.value == false) app.captions.takeFirstAppearance()
            app.settings.change { it.hasCompletedOnboarding = true }
        },
    )

    private fun chooseAppLanguage(language: AppLanguage) {
        (application as OzenApplication).settings.change { it.appLanguage = language }
        if (PerAppLanguage.publish(this, language)) applyAppLanguage() else showAppLanguage()
    }

    /**
     * The language setting changed, chosen or with saved settings that came back once their file could be read:
     * rebuilt so every screen is drawn again in it; Settings stays open through it (see onSaveInstanceState).
     */
    private fun showAppLanguage() {
        applyAppLanguage()
        recreate()
    }

    private fun applyAppLanguage() {
        StartCaptionsRequest.applyAppLanguage((application as OzenApplication).settings)
        NotificationChannelNames.refresh(this)
    }

    private fun askForNotifications() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            approveNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            openNotificationSettings()
        }
    }

    private fun openNotificationSettings() {
        startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
    }

    private fun startSoundsOnly() {
        if (hasMicrophone()) {
            ListeningService.startSoundsOnly(this)
            askForNotificationsIfNeverAnswered()
            return
        }
        requestMicrophone(soundsOnly = true)
    }

    private fun startListening() {
        if (hasMicrophone()) {
            ListeningService.start(this)
            askForNotificationsIfNeverAnswered()
            return
        }
        requestMicrophone(soundsOnly = false)
    }

    /**
     * As on the iPhone: asked the first time captions run if nobody answered
     * in the walkthrough, or alerts while she is away from the app never
     * arrive and nothing on the caption screen says so. Android keeps no
     * "never asked" (NotificationAsking.answered): a refusal it would ask
     * about again shows as a rationale, and for one it won't ask about
     * again it shows no dialog.
     */
    private fun askForNotificationsIfNeverAnswered() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        val alertsAway = (application as OzenApplication).settings.current.value.notifyWhenInBackground
        if (BackgroundAlertPolicy.shouldAskPermission(alertsWhenScreenOff = alertsAway, allowed = NotificationAsking.answered(this))) {
            NotificationAsking.ask(approveNotifications)
        }
    }

    private fun hasMicrophone() = checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED

    private fun openAppSettings() {
        startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)))
    }

    private companion object {
        const val SHOWING_SETTINGS = "showingSettings"
        const val CAPTIONS_ASKED = "captionsAsked"
        const val SETTINGS_AT_BACKUP = "settingsAtBackup"
        const val MICROPHONE_REFUSED = "microphoneRefused"
        const val NOTIFICATIONS_REFUSED = "notificationsRefused"
        const val CONFIRMING_CELLULAR = "confirmingCellular"
        const val TRANSPARENT = android.graphics.Color.TRANSPARENT
        // The scrims enableEdgeToEdge draws behind three-button navigation by default.
        val LIGHT_SCRIM = android.graphics.Color.argb(0xe6, 0xff, 0xff, 0xff)
        val DARK_SCRIM = android.graphics.Color.argb(0x80, 0x1b, 0x1b, 0x1b)
    }
}

/** What the walkthrough needs from the activity: the two permissions it asks for, their answers, and finishing. */
private class OnboardingHooks(
    val microphone: State<Boolean?>,
    val notifications: State<Boolean?>,
    val canAskMicrophoneAgain: () -> Boolean,
    val shown: () -> Unit,
    val approveMicrophone: () -> Unit,
    val approveNotifications: () -> Unit,
    val openPhoneSettings: () -> Unit,
    val openNotificationSettings: () -> Unit,
    val finish: () -> Unit,
)

@Composable
private fun OzenApp(
    app: OzenApplication,
    showingSettings: MutableState<Boolean>,
    settingsAtBackup: MutableState<Boolean>,
    confirmingCellular: MutableState<Boolean>,
    captionsAsked: MutableState<Boolean>,
    onboarding: OnboardingHooks,
    onStatusTap: () -> Unit,
    onLaunch: () -> Unit,
    onSoundsOnly: () -> Unit,
    onAppLanguage: (AppLanguage) -> Unit,
    onLightScreen: (Boolean) -> Unit,
) {
    onScreenPartComposed?.invoke("app")
    val direction = if (Localization.language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr
    val screenState = CaptionState.screen.collectAsStateWithLifecycle()
    val state by remember(screenState) { derivedStateOf { screenState.value.aroundTheLines } }
    val current by app.settings.current.collectAsStateWithLifecycle()
    val voices by app.captions.voice.installed.collectAsStateWithLifecycle()
    val replyNotSpoken by app.captions.replyNotSpoken.collectAsStateWithLifecycle()
    val recording by app.transcriber.state.collectAsStateWithLifecycle()
    var showingHistory by rememberSaveable { mutableStateOf(false) }
    var reading by rememberSaveable { mutableStateOf<Pair<UUID, UUID?>?>(null) }
    var saying by rememberSaveable { mutableStateOf(false) }
    var choosingMicrophone by rememberSaveable { mutableStateOf(false) }
    val context = LocalContext.current
    // Cancelled changes nothing: the microphone stays.
    val sharingAnswer = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { answer ->
        val consent = answer.data
        if (answer.resultCode == Activity.RESULT_OK && consent != null) ListeningService.startPhoneSound(context, answer.resultCode, consent)
    }
    val askToShare = phoneSoundChoice(current.soundAlerts.isEnabled) { sharingAnswer.launch(context.getSystemService(MediaProjectionManager::class.java).createScreenCaptureIntent()) }
    var namingAlert by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(captionsAsked.value) {
        if (!captionsAsked.value) return@LaunchedEffect
        showingHistory = false
        reading = null
        saying = false
        choosingMicrophone = false
        namingAlert = false
        captionsAsked.value = false
    }
    val modelSwitch by app.captions.phoneModels.switching.collectAsStateWithLifecycle()
    var comebacks by remember { mutableIntStateOf(0) }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { comebacks++ }
    // Model files and free space are read off the main thread; both are asked again on every return to the app.
    val fitOffer by produceState<PhoneModel?>(null, current, comebacks) {
        value = readAside { app.captions.modelFitOffer() }
        onModelFactPublished?.invoke("offer", current)
    }
    val phoneModels = app.captions.phoneModels
    val inUseModelBytes by produceState<Long?>(null, current, comebacks) {
        value = readAside { phoneModels.inUseBytes() }
        onModelFactPublished?.invoke("inUse", current)
    }
    val remoteEngine = BackupModel.appliesTo(current.engine)
    val loadCrash by app.captions.loadCrash.showing.collectAsStateWithLifecycle()
    val listeningCut by app.captions.listeningCut.collectAsStateWithLifecycle()
    var repeatSilentNotice by rememberSaveable { mutableStateOf<String?>(null) }
    val damagedModel by app.captions.damagedModelRemoved.collectAsStateWithLifecycle()
    LaunchedEffect(loadCrash != null) { if (loadCrash != null) app.captions.removeDamagedAfterCrash() }
    // Once only: the notice stays up until dismissed, and a recreated screen must not start the captions again.
    var damagedModelRestarted by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(damagedModel) {
        if (damagedModel && !damagedModelRestarted) {
            damagedModelRestarted = true
            if (!remoteEngine) onLaunch()
        }
    }
    // Starting a remote engine leaves its crashed backup blocked if the connection fails.
    val captionsStarted = !remoteEngine && state.phase != PipelinePhase.Idle
    LaunchedEffect(captionsStarted) { if (captionsStarted) app.captions.dismissLoadCrash() }
    // The lighter model offered after a crash is in use, whether it was on
    // the phone already or has just finished downloading: the captions the
    // crash held back start on it.
    val crashSwitchDone = loadCrash?.lighter?.file?.takeIf { it == current.phoneModel.file }
    LaunchedEffect(crashSwitchDone) {
        if (crashSwitchDone != null) {
            app.captions.dismissLoadCrash()
            if (!remoteEngine || state.phase is PipelinePhase.Failed) onLaunch()
        }
    }
    var sayDraft by rememberSaveable { mutableStateOf("") }
    var awakeClock by remember { mutableDoubleStateOf(System.currentTimeMillis() / 1_000.0) }
    val clockLifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(state.phase.isListening) {
        if (state.phase.isListening) clockLifecycle.tickWhileStarted(30_000) { awakeClock = System.currentTimeMillis() / 1_000.0 }
    }
    // The walkthrough is long enough for the phone's own lock timeout to
    // end it partway, as the iPhone found. The home computer's backup
    // downloads outside the captions, often while they are stopped, with
    // nothing else keeping the app going once the phone locks; the iPhone
    // keeps the screen on for it too. A new speaker's half minute of voice
    // as well: the captions are stopped for it, and once the screen locks
    // Android hands an app out of sight only silence from the microphone
    // (the iPhone records on behind its lock screen).
    val backup by app.captions.backupStatus.collectAsStateWithLifecycle()
    val recordingVoice by SpeakerRecordings.progress.collectAsStateWithLifecycle()
    val keepAwake = current.display.keepScreenAwake
    val captionsKeepScreenOn by remember(screenState, keepAwake) { derivedStateOf { screenState.value.keepsScreenOn(keepAwake, awakeClock) } }
    KeepScreenOn(
        !current.hasCompletedOnboarding ||
            backup is BackupModelStatus.Downloading ||
            recordingVoice != null ||
            recording is FileTranscription.Working ||
            captionsKeepScreenOn,
    )
    val moreContrast = phoneAsksForMoreContrast()
    val look = CaptionTheme.of(current.display.theme, isSystemInDarkTheme(), moreContrast)
    LaunchedEffect(look.isLight) { onLightScreen(look.isLight) }
    OzenTheme(dark = !look.isLight, strongButtons = current.display.usesHighContrastButtons(moreContrast), highContrast = moreContrast || current.display.theme == DisplayPreferences.Theme.HighContrast) {
        CompositionLocalProvider(LocalSpeakerColors provides current.display.colorEachSpeaker, LocalLayoutDirection provides direction, LocalDecimalComma provides usesDecimalComma(current.spokenLanguage), LocalSpokenLanguage provides current.spokenLanguage.languageCode) {
            val front = when {
                !current.hasCompletedOnboarding -> FrontScreen(Front.Walkthrough)
                choosingMicrophone -> FrontScreen(Front.Microphones)
                showingSettings.value -> FrontScreen(Front.Settings)
                recording !is FileTranscription.Idle -> FrontScreen(Front.Transcribe)
                reading != null -> FrontScreen(Front.Conversation, reading)
                namingAlert -> FrontScreen(Front.NameAlert)
                saying -> FrontScreen(Front.Say)
                showingHistory -> FrontScreen(Front.History)
                else -> FrontScreen(Front.Captions)
            }
            // A screen opened from another slides in from where the reading
            // goes on (from the left in Hebrew and Arabic) and back out the
            // same way, Material's shared axis: the one leaving fades before
            // the one arriving shows, so their words never cross.
            val shift = with(LocalDensity.current) { 30.dp.roundToPx() } * if (direction == LayoutDirection.Rtl) -1 else 1
            AnimatedContent(
                targetState = front,
                transitionSpec = {
                    val way = targetState.kind.depth.compareTo(initialState.kind.depth)
                    (fadeIn(tween(210, delayMillis = 90)) + slideInHorizontally(tween(300)) { way * shift }) togetherWith
                        (fadeOut(tween(90)) + slideOutHorizontally(tween(300)) { -way * shift })
                },
                label = "screen",
                contentKey = FrontScreen::savedUnder,
            ) { screen ->
                val opened = screen.reading
                OnTabletWidth(screen.kind != Front.Captions && screen.kind != Front.Say) {
                    when (screen.kind) {
                        Front.Walkthrough -> {
                            LaunchedEffect(Unit) { onboarding.shown() }
                            OnboardingScreen(
                                settings = current,
                                microphone = onboarding.microphone.value,
                                notifications = onboarding.notifications.value,
                                microphoneCanAskAgain = onboarding.canAskMicrophoneAgain(),
                                onApproveMicrophone = onboarding.approveMicrophone,
                                onApproveNotifications = onboarding.approveNotifications,
                                onOpenPhoneSettings = onboarding.openPhoneSettings,
                                onOpenNotificationSettings = onboarding.openNotificationSettings,
                                onSpokenLanguage = app.engineSettings::chooseSpokenLanguage,
                                phoneModels = app.captions.phoneModels,
                                onAddName = app.captions::addNameAlert,
                                onAddAlert = app.captions::addAlert,
                                onFinish = onboarding.finish,
                                onFontSize = { size -> app.settings.change { it.display = it.display.copy(fontSize = size) } },
                            )
                        }
                        Front.Settings -> {
                            HoldPhoneVoice(app.captions.voice)
                            SettingsScreen(app.engineSettings, app.settings, microphone = state.inputInUse?.takeIf { state.phase.isListening } ?: state.selectedInput, onMicrophone = { choosingMicrophone = true }, onClose = { showingSettings.value = false; settingsAtBackup.value = false }, onWords = { app.captions.changeWords(it) }, onWordFixes = { app.captions.changeWordFixes(it) }, onImportantWords = { app.captions.changeImportantWords(it) }, canSay = app.captions::canSay, onSpeak = { app.captions.speak(it) }, diagnostics = app.captions, heard = state.recentlyHeard, heardBy = { state.recentlyHeardBy[it.id]?.takeIf { current.display.showSpeakerNames } }, onAppLanguage = onAppLanguage, onShowWalkthrough = {
                                app.captions.showWalkthroughAgain()
                                showingSettings.value = false
                                settingsAtBackup.value = false
                            }, onClearCaptions = { keepingHistory -> app.captions.clearCaptions(keepingHistory, this::askAgain); true }, historySaveFailing = { app.captions.savedConversations.lastSaveFailure != null }, voiceNotice = VoiceNotice.forSettings(Localization.language, voices), onSoundAlerts = app.captions::setSoundAlerts, onSoundsOnly = { showingSettings.value = false; settingsAtBackup.value = false; onSoundsOnly() }, soundNearMiss = app.captions::soundNearMiss, onFeel = app.captions::buzz, onTryLight = app.captions::tryCameraLight, speakers = app.captions, onCellularDownloads = app.captions::allowCellularModelDownload, backup = app.captions, scrollToBackup = settingsAtBackup.value, onScrolledToBackup = { settingsAtBackup.value = false }, phoneModels = app.captions.phoneModels)
                        }
                        Front.Transcribe -> TranscribeScreen(app.transcriber, recording, onClose = app.transcriber::close)
                        Front.Conversation -> ConversationScreen(
                            app.captions.savedConversations,
                            opened!!.first,
                            query = "",
                            marksUncertain = current.display.markUncertainLines,
                            emphasizeNumbers = current.display.emphasizeNumbers,
                            captionSize = current.display.fontSize,
                            // Renamed or deleted inside: the empty screen's offer follows.
                            onClose = {
                                reading = null
                                app.captions.loadRecentConversation()
                            },
                            line = opened.second,
                            languageCode = current.languageCode,
                        )
                        Front.NameAlert -> NameAlertScreen(current, onAddName = app.captions::addNameAlert, onAddAlert = app.captions::addAlert, onClose = { namingAlert = false })
                        Front.Microphones -> MicPickerScreen(
                            inputs = state.inputs,
                            selected = if (state.needsCaptionSource) null else state.inputInUse?.takeIf { state.phase.isListening } ?: state.selectedInput,
                            listening = state.phase.isListening,
                            phoneSoundStopped = state.phoneSoundStopped && !state.needsCaptionSource,
                            level = { app.captions.pipeline.inputLevel },
                            onChoose = {
                                if (!PhoneSound.isPhoneSound(it.uid)) {
                                    val resume = state.needsCaptionSource
                                    app.captions.selectInput(it.uid).also { if (it && resume) onLaunch() }
                                } else {
                                    if (state.selectedInput?.uid != it.uid) askToShare()
                                    true
                                }
                            },
                            onRefresh = app.captions::refreshInputs,
                            onClose = { choosingMicrophone = false },
                            routedElsewhere = state.routedElsewhere?.takeIf { state.captionsRunning },
                        )
                        Front.Say -> {
                            HoldPhoneVoice(app.captions.voice)
                            SayScreen(
                                draft = sayDraft,
                                onDraft = {
                                    sayDraft = it
                                    app.captions.dismissReplyNotSpoken()
                                },
                                speaking = state.speaking,
                                phrases = QuickPhrases.shown(current.quickPhrases, Localization.language),
                                canSay = app.captions::canSay,
                                onSpeak = app.captions::speak,
                                onStop = app.captions::stopSpeaking,
                                onAddPhrase = app.captions::addQuickPhrase,
                                onRemovePhrase = app.captions::removeQuickPhrase,
                                onRestorePhrase = app.captions::restoreQuickPhrase,
                                onMovePhrase = app.captions::moveQuickPhrase,
                                onRestorePhrases = app.captions::restoreQuickPhrases,
                                phrasesAreDefault = QuickPhrases.isDefault(current.quickPhrases, Localization.language),
                                look = look,
                                captionSize = current.display.fontSize,
                                onClose = { saying = false },
                                voiceNotices = VoiceNotice.forSay(Localization.language, voices),
                                notSpoken = replyNotSpoken,
                                onTryAgain = { app.captions.speakReplyAgain() },
                            )
                        }
                        Front.History -> HistoryScreen(
                            app.captions.savedConversations,
                            saving = current.saveHistory,
                            retention = current.historyRetention,
                            marksUncertain = current.display.markUncertainLines,
                            emphasizeNumbers = current.display.emphasizeNumbers,
                            captionSize = current.display.fontSize,
                            onClose = { showingHistory = false },
                            languageCode = current.languageCode,
                            onTranscribe = { app.transcriber.open(it) },
                        )
                        Front.Captions -> {
                            LaunchedEffect(Unit) {
                                when (app.captions.takeFirstAppearanceStart()) {
                                    FirstAppearanceStart.Captions -> onLaunch()
                                    FirstAppearanceStart.SoundsOnly -> onSoundsOnly()
                                    FirstAppearanceStart.StayStopped -> Unit
                                }
                            }
                            CaptionScreen(
                                screenState,
                                current.display,
                                look,
                                onStatusTap,
                                onSettings = {
                                    settingsAtBackup.value = false
                                    showingSettings.value = true
                                },
                                onHistory = { showingHistory = true },
                                languageCode = current.languageCode,
                                spokenLanguageNote = SpokenLanguageNote.text(current.spokenLanguage),
                                onStar = { app.captions.toggleStar(it) },
                                onOpen = { conversation, line ->
                                    app.captions.saveBeforeReading()
                                    reading = conversation to line
                                },
                                onFixWord = { line, fix, everyTime ->
                                    app.captions.fixLine(line, fix).also { fixed ->
                                        if (fixed) app.captions.saveWordFix(fix.heard, fix.written, everyTime)
                                    }
                                },
                                wordFixes = current.wordFixes,
                                onNameSpeaker = app.captions::nameSpeaker,
                                savedPersonRenamed = app.captions::savedPersonRenamed,
                                speakerProfiles = current.speakerProfiles,
                                speakerNameOf = app.captions::speakerNameOf,
                                onAskToRepeat = {
                                    repeatSilentNotice = if (app.captions.askToRepeat()) context.getSystemService(AudioManager::class.java)?.let(VoiceNotice::silentMedia) else null
                                }.takeIf { app.captions.canAskToRepeat() },
                                repeatSilentNotice = repeatSilentNotice,
                                onDismissRepeatSilent = { repeatSilentNotice = null },
                                onSay = { if (state.speaking) app.captions.stopSpeaking() else {
                                    app.captions.dismissReplyNotSpoken()
                                    saying = true
                                } },
                                onDismissSavingTrouble = app.captions::dismissSavingTrouble,
                                onDismissMicrophoneDrop = app.captions::dismissMicrophoneDrop,
                                onDismissRoutedElsewhere = app.captions::dismissRoutedElsewhere,
                                onDismissPhoneSoundStopped = app.captions::dismissPhoneSoundStopped,
                                onMarkProblem = app.captions::markProblem,
                                onSendReport = { markedAt ->
                                    val journal = withContext(Dispatchers.IO) { app.captions.readHelperJournal() }
                                    helperReport(ProblemNotes.reportLine(markedAt), app.captions.diagnostics(journal))
                                },
                                savesConversations = current.saveHistory,
                                onMicrophone = { choosingMicrophone = true },
                                offersNameAlert = current.offersNameAlert,
                                onNameAlert = { namingAlert = true },
                                onDismissNameAlert = app.captions::dismissNameAlertOffer,
                                modelOffer = fitOffer?.takeIf { it.file != modelSwitch.downloadingFile },
                                modelOfferWaiting = modelSwitch.let { it is PhoneModelSwitch.WaitingForWiFi && it.file == fitOffer?.file },
                                inUseModelBytes = inUseModelBytes,
                                onSwitchModel = { app.captions.phoneModels.replaceWith(it.file) },
                                onDismissModelOffer = app.captions::dismissModelFitOffer,
                                loadCrashCard = loadCrash?.forSelection(current)?.takeIf { !remoteEngine || state.phase is PipelinePhase.Failed }?.let { crash ->
                                    {
                                        ModelLoadCrashCard(
                                            crash.crashed,
                                            crash.lighter,
                                            inUseModelBytes,
                                            switching = modelSwitch.takeIf { crash.lighter != null && it.fileOrNull == crash.lighter.file },
                                            onSwitch = {
                                                crash.forSelection(app.settings.current.value)?.lighter?.let { app.captions.phoneModels.replaceWith(it.file) }
                                            },
                                            onRetry = {
                                                if (crash.forSelection(app.settings.current.value) != null) {
                                                    app.captions.dismissLoadCrash()
                                                    onLaunch()
                                                }
                                            },
                                        )
                                    }
                                },
                                listeningCutCard = if (damagedModel) {
                                    { ListeningCutCard(DamagedModelNotice.text(), app.captions::dismissDamagedModel) }
                                } else {
                                    listeningCut?.let { cut -> { ListeningCutCard(cut.text(), app.captions::dismissListeningCut) } }
                                },
                                // Not while it slides away under another screen: talk
                                // that resumes then is heard there, not buzzed here.
                                buzzWhenTalkResumes = current.hapticOnSpeechResume && transition.targetState == EnterExitState.Visible,
                                onBuzz = app.captions::buzz,
                                soundSecondsLeft = app.captions::soundBannerSecondsLeft,
                                onDismissSound = app.captions::dismissSoundAlert,
                                onDismissMissedSound = app.captions::dismissMissedSound,
                                onFontSize = { size -> app.settings.change { it.display = it.display.copy(fontSize = size) } },
                                onOpenConversation = { reading = it to null },
                                onDismissRecent = app.captions::dismissRecentConversation,
                                onDismissBattery = app.captions::dismissBatteryWarning,
                                onClear = { keepingHistory -> app.captions.clearCaptions(keepingHistory, this::askAgain); true },
                                clearQuestion = { HistoryTexts.clearQuestion(current.saveHistory, app.captions.savedConversations.lastSaveFailure != null) },
                                awayAlertsOn = current.notifyWhenInBackground,
                                soundAlertsOn = current.soundAlerts.isEnabled,
                                homeComputer = current.homeServerAddress.takeIf { current.engine == TranscriptionEngineKind.HomeServer },
                                helperPhone = current.helperPhone,
                            )
                        }
                    }
                }
            }
            val asksForCellular = state.status.action == PhasePresentation.Action.ConfirmCellularDownload ||
                state.status.action == PhasePresentation.Action.CaptionsWhileWaiting
            LaunchedEffect(asksForCellular) { if (!asksForCellular) confirmingCellular.value = false }
            if (confirmingCellular.value && asksForCellular) {
                CellularDownloadDialog(
                    state.phase.failure?.engineUnavailability?.downloadMegabytes,
                    builtInOffered = state.builtInOffered,
                    onBuiltIn = {
                        confirmingCellular.value = false
                        app.captions.captionWithBuiltInWhileWaiting()
                    },
                    onDownload = {
                        confirmingCellular.value = false
                        app.captions.approveCellularDownload()
                    },
                    onWait = { confirmingCellular.value = false },
                )
            }
            HomeConnectionDialog(app.captions, current, showingSettings.value)
            PairingDialogs(app.pairing, app.captions, current.spokenLanguage, current.phoneModel.variant)
        }
    }
}

/** The screens in front of each other, by how far in from the captions each is. */
internal enum class Front(val depth: Int) { Walkthrough(0), Captions(0), History(1), Say(1), Microphones(1), NameAlert(1), Settings(1), Transcribe(2), Conversation(2) }

/** The screen in front, with the conversation open on it, so one sliding away still shows what it showed. */
internal data class FrontScreen(val kind: Front, val reading: Pair<UUID, UUID?>? = null) {
    /**
     * What this screen's own saved state (a search, a half-typed word) is
     * kept under. By name: this class's own hash holds an enum's, which is
     * another number in every process, so after Android ended the app
     * nothing was found again.
     */
    val savedUnder: Any get() = kind.name to reading
}

/**
 * What the question before a download over mobile data says, kept apart so
 * a test can read it. It opens with what waiting costs: no captions at all
 * until the model is on the phone. Any metered network counts as mobile
 * data, a phone's hotspot or a Wi-Fi marked as limited too, so the promise
 * to start on its own names the Wi-Fi that keeps it.
 */
internal object CellularDownloadTexts {
    val title: String get() = tr("להוריד את מודל הדיבור בחבילת הגלישה?", "Download the language model over mobile data?")

    /** With the phone's built-in recognition on offer the question is no longer only about mobile data. */
    val titleWithBuiltIn: String get() = tr("ממתינים ל־Wi‑Fi כדי להוריד את מודל הדיבור", "Waiting for Wi‑Fi to download the language model")

    val builtInButton: String get() = tr("כתוביות עכשיו, בזיהוי הדיבור המובנה בטלפון", "Captions now, with the phone’s built-in recognition")

    val downloadButtonWithBuiltIn: String get() = tr("להוריד עכשיו בחבילת הגלישה", "Download now over mobile data")

    /**
     * Without "Captions need the language model" first: with the built-in
     * recognition on offer, captions come before the model.
     */
    fun bodyWithBuiltIn(megabytes: Int?): String = tr(
        "צריך להוריד את מודל הדיבור פעם אחת בלבד, והגודל שלו בערך %1. הורדה בחבילת הגלישה עלולה לעלות כסף או לנצל את נפח הגלישה. ב־Wi‑Fi בלי הגבלת נפח (לא נקודה חמה של טלפון) ההורדה תתחיל מעצמה.",
        "The language model downloads once and is about %1. Over mobile data this can cost money or use up your data plan. On Wi‑Fi without a data limit (not a phone hotspot) the download will start on its own.",
        listOf(size(megabytes)),
    ) + "\n\n" + tr("עד אז, זיהוי הדיבור המובנה בטלפון יכול לכתוב כתוביות. בדרך כלל הוא פחות מדויק, והכול נשאר בטלפון. כשהמודל יסיים לרדת, הכתוביות יעברו אליו מעצמן.", "Until then, the phone’s built-in recognition can write captions. It’s usually less accurate, and everything stays on the phone. Once the model has downloaded, captions switch to it on their own.")

    private fun size(megabytes: Int?): String = megabytes?.takeIf { it > 0 }?.let { ByteSize.megabytes(it) } ?: tr("כמה מאות MB", "A few hundred MB")

    fun body(megabytes: Int?): String {
        val size = size(megabytes)
        return tr(
            "בלי מודל הדיבור אין כתוביות. צריך להוריד אותו פעם אחת בלבד, והגודל שלו בערך %1. הורדה בחבילת הגלישה עלולה לעלות כסף או לנצל את נפח הגלישה. ב־Wi‑Fi בלי הגבלת נפח (לא נקודה חמה של טלפון) ההורדה תתחיל מעצמה.",
            "Captions need the language model. It downloads once and is about %1. Over mobile data this can cost money or use up your data plan. On Wi‑Fi without a data limit (not a phone hotspot) the download will start on its own.",
            listOf(size),
        )
    }
}

/**
 * As on the iPhone: "Tap to download now" on the waiting-for-Wi-Fi status
 * asks first, saying what cellular data may cost. Where the phone's
 * built-in recognition can caption meanwhile, it is offered first.
 */
@Composable
internal fun CellularDownloadDialog(megabytes: Int?, builtInOffered: Boolean, onBuiltIn: () -> Unit, onDownload: () -> Unit, onWait: () -> Unit) {
    if (builtInOffered) {
        // At the phone's largest text the three stacked choices took the
        // room and left the question a window of three lines: the choices
        // now scroll along with it.
        AlertDialog(
            onDismissRequest = onWait,
            title = { Text(CellularDownloadTexts.titleWithBuiltIn) },
            text = {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    Text(CellularDownloadTexts.bodyWithBuiltIn(megabytes))
                    Column(Modifier.fillMaxWidth().padding(top = 16.dp), horizontalAlignment = Alignment.End) {
                        Text(com.arbelonson.ozen.core.phoneVoiceDestination())
                        TextButton(onClick = onBuiltIn) { Text(CellularDownloadTexts.builtInButton) }
                        TextButton(onClick = onDownload) { Text(CellularDownloadTexts.downloadButtonWithBuiltIn) }
                        TextButton(onClick = onWait) { Text(tr("לחכות ל־Wi‑Fi", "Wait for Wi‑Fi")) }
                    }
                }
            },
            confirmButton = {},
        )
        return
    }
    AlertDialog(
        onDismissRequest = onWait,
        title = { Text(CellularDownloadTexts.title) },
        text = { DialogText(CellularDownloadTexts.body(megabytes)) },
        confirmButton = { TextButton(onClick = onDownload) { Text(tr("להוריד עכשיו", "Download now")) } },
        dismissButton = { TextButton(onClick = onWait) { Text(tr("לחכות ל־Wi‑Fi", "Wait for Wi‑Fi")) } },
    )
}

@Composable
private fun KeepScreenOn(keep: Boolean) {
    val view = LocalView.current
    DisposableEffect(view, keep) {
        view.keepScreenOn = keep
        onDispose { view.keepScreenOn = false }
    }
}

@Composable
internal fun PairingDialogs(pairing: PairingRequests, backup: PhoneBackup, spoken: UILanguage, phoneVariant: String) {
    val pending by pairing.pending.collectAsStateWithLifecycle()
    val saveFailed by pairing.saveFailed.collectAsStateWithLifecycle()
    val linkBroken by pairing.linkBroken.collectAsStateWithLifecycle()
    val paired by pairing.paired.collectAsStateWithLifecycle()
    val linkRefused by pairing.linkRefused.collectAsStateWithLifecycle()
    val scope = rememberCoroutineScope()
    pending?.let { shown ->
        AlertDialog(
            onDismissRequest = { pairing.pending.value = null },
            title = { Text(tr("להתחבר למחשב בבית?", "Connect to the home computer?")) },
            text = {
                DialogText(shown.confirmationText())
            },
            confirmButton = { TextButton(onClick = { scope.launch { pairing.accept(shown) } }) { Text(tr("להתחבר", "Connect")) } },
            dismissButton = { TextButton(onClick = { pairing.pending.value = null }) { Text(tr("ביטול", "Cancel")) } },
        )
    }
    if (saveFailed) {
        AlertDialog(
            onDismissRequest = { pairing.saveFailed.value = false },
            title = { Text(tr("החיבור למחשב בבית לא נשמר", "The connection to the home computer wasn’t saved")) },
            text = {
                DialogText(
                    tr(
                        "הכתוביות ממשיכות כמו קודם. סרקו שוב את הקוד, או בקשו עזרה ממי שהגדיר את הטלפון.",
                        "Captions carry on as before. Scan the code again, or ask whoever set up the phone for help.",
                    ),
                )
            },
            confirmButton = { TextButton(onClick = { pairing.saveFailed.value = false }) { Text(tr("סגירה", "Close")) } },
        )
    }
    if (linkBroken) {
        AlertDialog(
            onDismissRequest = { pairing.linkBroken.value = false },
            title = { Text(tr("הקישור למחשב בבית לא תקין", "The home computer link didn’t come through")) },
            text = {
                DialogText(
                    tr(
                        "חלק מהקישור חסר או משובש. סרקו שוב מקרוב את הריבוע שעל מסך המחשב, במצלמה של הטלפון.",
                        "Part of the link is missing or garbled. Scan the square on the computer again with the phone’s camera, up close.",
                    ) + "\n\n" + tr(
                        "אפשר גם להקליד את הכתובת ואת הקוד שמופיעים מתחת לריבוע: בהגדרות, בוחרים ״המחשב בבית״ תחת ״מנוע תמלול״ וממלאים את שתי התיבות.",
                        "You can also type in the address and code shown under the square: in Settings, choose “Home computer” under “Transcription engine” and fill in both boxes.",
                    ),
                )
            },
            confirmButton = { TextButton(onClick = { pairing.linkBroken.value = false }) { Text(tr("סגירה", "Close")) } },
        )
    }
    if (linkRefused) {
        AlertDialog(
            onDismissRequest = { pairing.linkRefused.value = false },
            title = { Text(HomeServerPairing.refusedLinkTitle()) },
            text = {
                DialogText(HomeServerPairing.refusedLinkText())
            },
            confirmButton = { TextButton(onClick = { pairing.linkRefused.value = false }) { Text(tr("סגירה", "Close")) } },
        )
    }
    // Connect only closes its question: without a word here, a pairing
    // that worked looks like nothing happened, to TalkBack too. A newer
    // link's question goes first, so this can't cover it.
    if (paired && pending == null) {
        var refused by remember { mutableStateOf(false) }
        val status by backup.backupStatus.collectAsStateWithLifecycle()
        val refusal = if (refused) backupMessage(status) else null
        val context = LocalContext.current
        LaunchedEffect(refusal) { if (refusal != null) ScreenReader.said(context, refusal) }
        LaunchedEffect(Unit) { backup.refreshBackup() }
        // Follows the status: the answer from before the look at the phone's files may no longer hold.
        val offered = status.takeIf { BackupModel.shouldOfferAfterPairing(it, spoken, phoneVariant) }
        AlertDialog(
            onDismissRequest = { pairing.paired.value = false },
            text = {
                DialogText(
                    tr("התחברתם בעזרת הקוד שסרקתם. הכתוביות מגיעות מהמחשב בבית.", "Connected with the code you scanned. Captions come from the computer at home.") +
                        if (refusal != null) "\n\n" + refusal else if (offered == null) "" else "\n\n" + tr(
                            "אם המחשב יהיה מחוץ להישג יד, גיבוי בטלפון ימשיך לכתוב כתוביות. ההורדה היא בערך %1, ואפשר גם להוריד אותה אחר כך מההגדרות.",
                            "If the computer can’t be reached, a backup on the phone keeps captions going. The download is about %1, and you can also get it later in Settings.",
                            listOf(PhasePresentation.sizeText(BackupModel.sizeToOffer(offered, backup.backupSizeMegabytes()) ?: 0)),
                        ),
                )
            },
            confirmButton = {
                if (offered == null || refused) {
                    TextButton(onClick = { pairing.paired.value = false }) { Text(tr("סגירה", "Close")) }
                } else {
                    // Side by side, the two overlapped at the largest text.
                    Column(horizontalAlignment = Alignment.End) {
                        TextButton(onClick = { if (backup.downloadBackup()) pairing.paired.value = false else refused = true }) { Text(tr("להוריד גיבוי", "Download the backup")) }
                        TextButton(onClick = { pairing.paired.value = false }) { Text(tr("לא עכשיו", "Not now")) }
                    }
                }
            },
        )
    }
}

@Composable
private fun CaptionScreen(
    screen: State<CaptionScreenState>,
    display: DisplayPreferences,
    look: CaptionTheme,
    onStatusTap: () -> Unit,
    onSettings: () -> Unit,
    onHistory: () -> Unit,
    languageCode: String,
    spokenLanguageNote: String?,
    onStar: (UUID) -> Unit,
    onOpen: (conversation: UUID, line: UUID) -> Unit,
    onFixWord: (UUID, WordFix, Boolean) -> Boolean,
    wordFixes: List<WordFix>,
    onNameSpeaker: (line: UUID, name: String, onlyThisLine: Boolean) -> Boolean,
    savedPersonRenamed: (line: UUID, name: String) -> String?,
    speakerProfiles: List<SpeakerProfile>,
    speakerNameOf: (line: UUID) -> String?,
    onAskToRepeat: (() -> Unit)?,
    onSay: () -> Unit,
    onDismissSavingTrouble: () -> Unit,
    onDismissMicrophoneDrop: () -> Unit,
    onDismissRoutedElsewhere: () -> Unit = {},
    repeatSilentNotice: String? = null,
    onDismissRepeatSilent: () -> Unit = {},
    onDismissPhoneSoundStopped: () -> Unit,
    onMarkProblem: suspend (heldLine: UUID?) -> Boolean,
    onSendReport: suspend (markedAt: Double) -> String,
    savesConversations: Boolean,
    onMicrophone: () -> Unit,
    offersNameAlert: Boolean,
    onNameAlert: () -> Unit,
    onDismissNameAlert: () -> Unit,
    modelOffer: PhoneModel?,
    modelOfferWaiting: Boolean,
    inUseModelBytes: Long?,
    onSwitchModel: (PhoneModel) -> Unit,
    onDismissModelOffer: (PhoneModel) -> Unit,
    loadCrashCard: (@Composable () -> Unit)?,
    listeningCutCard: (@Composable () -> Unit)?,
    buzzWhenTalkResumes: Boolean,
    onBuzz: (AlertVibration) -> Unit,
    soundSecondsLeft: (SoundAlert) -> Double,
    onDismissSound: (UUID) -> Unit,
    onDismissMissedSound: (UUID) -> Unit = {},
    onFontSize: (Double) -> Unit,
    onOpenConversation: (UUID) -> Unit,
    onDismissRecent: () -> Unit,
    onDismissBattery: () -> Unit,
    onClear: ClearAgain.(keepingHistory: Boolean) -> Boolean,
    clearQuestion: () -> ClearQuestion,
    awayAlertsOn: Boolean,
    soundAlertsOn: Boolean,
    homeComputer: String? = null,
    helperPhone: String = "",
) {
    onScreenPartComposed?.invoke("screen")
    // A new word composes the lines, not the screen around them: that reads
    // the state without its words, the same from one word to the next.
    val state by remember(screen) { derivedStateOf { screen.value.aroundTheLines } }
    val hasLines by remember(screen) { derivedStateOf { screen.value.lines.isNotEmpty() } }
    val context = LocalContext.current
    var notificationsAllowed by remember { mutableStateOf(AlertNotifier.allowed(context)) }
    var emergencyWarning by remember { mutableStateOf(EmergencyChannelNotice.Warning.None) }
    val awayAlertsBlocked = AwayAlertsNotice.blocked(awayAlertsOn, notificationsAllowed)
    // Looked at again on coming back from the phone's settings.
    LifecycleResumeEffect(soundAlertsOn, awayAlertsOn) {
        notificationsAllowed = AlertNotifier.allowed(context)
        val closed = closedNotes(context).getBoolean("away", false)
        if (!awayAlertsOn || (closed && !AwayAlertsNotice.keepDismissed(closed, awayAlertsOn, notificationsAllowed))) clearChannelNote(context, "away")
        val next = AlertNotifier.emergencyWarning(context, soundAlertsOn, AwayAlertsNotice.blocked(awayAlertsOn, notificationsAllowed))
        if (emergencyWarning != EmergencyChannelNotice.Warning.None && next.severity > emergencyWarning.severity) ScreenReader.forgetSaid("channel-emergency")
        emergencyWarning = next
        if (emergencyWarning == EmergencyChannelNotice.Warning.None && notificationsAllowed) clearChannelNote(context, "emergency")
        onPauseOrDispose { }
    }
    val list = rememberLazyListState()
    // As on the iPhone: the text grows under the fingers and only the
    // final size is saved.
    var pinchScale by remember { mutableDoubleStateOf(1.0) }
    val pinchedSize = DisplayPreferences.fontSize(display.fontSize, pinchScale)
    val density = LocalDensity.current
    val drawnSize = DrawnCaptionSize.label(pinchedSize) { with(density) { it.sp.toDp().value.toDouble() } }
    // One object until the settings or the pinch change: the settings come
    // from the shared module, which Compose can't see into, so it compares
    // them by identity, and a fresh copy at every word or clock tick drew
    // every line on screen again instead of only the one that changed.
    val linesDisplay = remember(display, pinchedSize) { display.copy(fontSize = pinchedSize) }
    val savedSize by rememberUpdatedState(display.fontSize)
    var problemMarked by rememberSaveable { mutableStateOf<Boolean?>(null) }
    var markedWithCaptions by rememberSaveable { mutableStateOf(true) }
    var problemMarkedAt by rememberSaveable { mutableDoubleStateOf(0.0) }
    var shownWord by remember { mutableStateOf<HeardWord?>(null) }
    // Closed by a tap: a text size change, which rebuilds the screen, or
    // TalkBack going on, which start its timer again, must not bring it back.
    var closedWord by rememberSaveable { mutableStateOf<UUID?>(null) }
    // Counted from when this screen appeared, and again each time the app
    // comes to the front (from the source: the screen's own state is still
    // the one it left with): talk that resumed while the person was in
    // Settings or away is long over by the time they are back.
    var resumedBefore by remember { mutableIntStateOf(state.speechResumed) }
    LifecycleStartEffect(Unit) {
        resumedBefore = CaptionState.screen.value.speechResumed
        onStopOrDispose { }
    }
    LaunchedEffect(state.speechResumed) {
        if (state.speechResumed > resumedBefore && buzzWhenTalkResumes) onBuzz(AlertVibration.speechResumed)
    }
    // With TalkBack on, the pill and the banner stay until closed or
    // replaced: hidden on their timer, they left someone who missed the
    // spoken alert, or reads by braille, no way to find which word or
    // sound it was. As on the iPhone.
    val talkBack = screenReaderOn()
    // The session buzzes and tells TalkBack, whichever screen is open; the
    // pill is for a word said just now, or one the session tells her of as
    // she comes back. Back from Settings, an old one does not show again.
    // At the largest text sizes a long pill takes longer to read: it stays
    // longer, up to 20 s, counted from when it first showed, as on the
    // iPhone (KeywordPill), and a text size change only adds what is left,
    // as does the speaker's name arriving after the pill showed.
    val accessibilitySize = LocalDensity.current.fontScale > LARGEST_ORDINARY_FONT_SCALE
    val showNames = display.showSpeakerNames
    val pillSpeaker = remember(screen, showNames) { { word: HeardWord -> screen.value.lines.firstOrNull { it.id == word.line }?.speaker?.takeIf { showNames } } }
    val heardSpeaker by remember(pillSpeaker) { derivedStateOf { state.heard?.let(pillSpeaker) } }
    val pillSeconds = state.heard?.let { KeywordPill.visibleSeconds(KeywordPill.text(it.said, heardSpeaker), accessibilitySize) }
    LaunchedEffect(state.heard?.id, state.heard?.at, talkBack, pillSeconds) {
        val word = state.heard ?: return@LaunchedEffect
        if (word.id == closedWord) return@LaunchedEffect
        val total = pillSeconds ?: return@LaunchedEffect
        val kept = shownWord?.id == word.id
        if (secondsNow() - word.at > total) {
            if (kept && !talkBack) shownWord = null
            if (!kept) return@LaunchedEffect
        } else {
            shownWord = word
        }
        if (talkBack) return@LaunchedEffect
        delay((KeywordPill.secondsLeft(total, secondsNow() - word.at) * 1_000).toLong())
        if (shownWord?.id == word.id) shownWord = null
    }
    // The banner keeps what is left of its time: back from Settings within
    // it, the banner is there again, and one whose time is up is not.
    var shownSound by remember { mutableStateOf<SoundAlert?>(null) }
    LaunchedEffect(state.sound, talkBack) {
        val alert = state.sound?.takeIf { soundSecondsLeft(it) > 0 || (talkBack && shownSound?.id == it.id) }
        shownSound = alert
        if (alert == null || talkBack) return@LaunchedEffect
        delay((soundSecondsLeft(alert) * 1_000).toLong())
        shownSound = null
    }
    // Kept with the line's text, as the iPhone's sheet keeps its line:
    // turning the phone leaves the dialog open, and so does the line
    // leaving the newest 200 the screen holds while she types.
    var fixing by rememberSaveable { mutableStateOf<String?>(null) }
    var fixingLine by rememberSaveable { mutableStateOf<UUID?>(null) }
    var fixingLanguage by rememberSaveable { mutableStateOf<String?>(null) }
    var fixRefused by rememberSaveable { mutableStateOf(false) }
    fixing?.let { text ->
        FixWordDialog(
            text,
            languageCode = fixingLanguage ?: languageCode,
            fixes = wordFixes,
            refusal = WordFixResult.LineChanged.takeIf { fixRefused },
            onSave = { fix, everyTime ->
                if (fixingLine?.let { onFixWord(it, fix, everyTime) } == true) {
                    fixing = null
                    fixRefused = false
                    // As on the iPhone, said on a fix that went through, as
                    // the dialog closes; a refused one keeps it open with
                    // the reason instead.
                    ScreenReader.said(context, tr("השורה תוקנה", "Line fixed"))
                } else {
                    fixRefused = true
                }
            },
            onDismiss = {
                fixing = null
                fixRefused = false
            },
        )
    }
    var naming by rememberSaveable { mutableStateOf<UUID?>(null) }
    var namingText by rememberSaveable { mutableStateOf("") }
    var namingHasVoice by rememberSaveable { mutableStateOf(false) }
    var namingLanguage by rememberSaveable { mutableStateOf<String?>(null) }
    val nameSpeakerOf = { line: CaptionLine ->
        namingText = line.text
        namingLanguage = line.languageCode
        namingHasVoice = line.speakerCluster != null
        naming = line.id
    }
    naming?.let { id ->
        val (savedNames, hiddenNames) = remember(speakerProfiles) {
            val people = SavedSpeaker.grouping(speakerProfiles)
            people.map { it.name } to people.filter { it.isHidden }.mapTo(mutableSetOf()) { it.name }
        }
        NameSpeakerDialog(
            namingText,
            hasVoice = namingHasVoice,
            savedNames = savedNames,
            hiddenNames = hiddenNames,
            renames = { name -> savedPersonRenamed(id, name) },
            currentName = { speakerNameOf(id) },
            languageCode = namingLanguage ?: languageCode,
            onSave = { name, onlyThisLine -> onNameSpeaker(id, name, onlyThisLine).also { saved -> if (saved) naming = null } },
            onDismiss = { naming = null },
        )
    }
    problemMarked?.let { keptSound ->
        ProblemMarkedDialog(keptSound, markedWithCaptions, report = { onSendReport(problemMarkedAt) }, onDismiss = { problemMarked = null })
    }
    var following by rememberSaveable { mutableStateOf(true) }
    var countWhenLeft by rememberSaveable { mutableIntStateOf(0) }
    val lineCount by remember(screen) { derivedStateOf { screen.value.lineCount } }
    // Only her own scrolling passes through here, not the screen following
    // the newest line, so a line growing past the bottom for a moment
    // doesn't stop the following, as it once did on the iPhone.
    val rereading = remember(list) {
        object : NestedScrollConnection {
            override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
                val atEnd = !list.canScrollForward
                if (following && !atEnd) countWhenLeft = lineCount
                following = atEnd
                return Offset.Zero
            }
        }
    }
    // TalkBack, a braille display or a keyboard move the list through its
    // accessibility actions, which never pass through the connection above:
    // reading back an earlier line that way was undone by the next word. Any
    // move the screen's own following didn't make counts as hers.
    val marks = remember(list) { FollowMarks { following } }
    LaunchedEffect(list, hasLines) {
        if (!hasLines) return@LaunchedEffect
        // Placing the first line, even one taller than the screen, is not a scroll.
        snapshotFlow { list.place() }
            .dropWhile { it.first == null }
            .drop(1)
            .collect { at ->
                // A reader can scroll back to the exact place we last followed.
                if (marks.scrolling > 0 || (following && at == marks.at)) return@collect
                val atEnd = !list.canScrollForward
                if (following && !atEnd) countWhenLeft = lineCount
                following = atEnd
            }
    }
    LaunchedEffect(hasLines) { if (!hasLines) following = true }
    LaunchedEffect(following, countWhenLeft) { CaptionState.readingBack(countWhenLeft.takeIf { !following }) }
    val scope = rememberCoroutineScope()
    var latestMark by remember { mutableIntStateOf(0) }
    val markHeldLine: (UUID) -> Unit = { line ->
        val mark = ++latestMark
        val at = secondsNow()
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            val keptSound = onMarkProblem(line)
            if (mark == latestMark) {
                markedWithCaptions = savesConversations
                problemMarkedAt = at
                problemMarked = keptSound
            }
        }
    }
    val awayLine by rememberUpdatedState(state.away?.line)
    // Seen once it has stayed on screen a moment: coming back, the list can
    // show it for a frame before it follows the newest line down.
    val awayMarkShowing by remember(list) {
        derivedStateOf {
            val info = list.layoutInfo
            info.visibleItemsInfo.any { it.key == awayLine && it.offset >= info.viewportStartOffset && it.offset < info.viewportEndOffset }
        }
    }
    LaunchedEffect(awayMarkShowing, state.away?.offersJump) {
        if (awayMarkShowing && state.away?.offersJump == true) {
            delay(AWAY_MARK_SEEN_MILLIS)
            CaptionState.acknowledgeAwayLines()
        }
    }
    var lastTouchAt by remember { mutableDoubleStateOf(secondsNow()) }
    var clock by remember { mutableDoubleStateOf(secondsNow()) }
    val listening = state.phase.isListening
    val clockLifecycle = LocalLifecycleOwner.current.lifecycle
    LaunchedEffect(listening) {
        if (listening) clockLifecycle.tickWhileStarted(1_000) { clock = secondsNow() }
    }
    // Asked again at every word and every second, the screen composed
    // again only when the answer changes.
    val autoHide = display.autoHideControls && LocalInputModeManager.current.inputMode != InputMode.Keyboard
    val pointerAccess = pointerAccessOn()
    val hidden by remember(screen, autoHide, talkBack, pointerAccess) {
        derivedStateOf {
            screen.value.hidesButtons(
                autoHide = autoHide,
                followingLatest = following,
                screenReaderOn = talkBack,
                pointerAccessOn = pointerAccess,
                lastTouchAt = lastTouchAt,
                now = clock,
            )
        }
    }
    val (flashColour, flashStrength) = alertFlash(state.heardSound)
    val offer = modelOffer?.takeIf { state.allowsModelOffer }
    val windowHeight = with(density) { LocalWindowInfo.current.containerSize.height.toDp() }
    // System bars can leave Continue below the fold after a call even
    // when the full window is just taller than the compact threshold.
    val insets = WindowInsets.safeDrawing
    val bars = with(density) { (insets.getTop(this) + insets.getBottom(this)).toDp() }
    val sideways = LocalWindowInfo.current.containerSize.let { it.width > it.height && it.width / density.density >= 600 }
    val shortWindow = windowHeight - bars <= SHORT_WINDOW_DP.dp
    val edge = if (shortWindow) OzenSpacing.Unit else OzenSpacing.Page
    val placement = foldPlacement(rememberFoldSplit(), edge, OzenSpacing.Page)
    val resume = state.status.action == PhasePresentation.Action.Resume
    val pastAlarm = state.missedSounds.any { it.alert.event.importance == SoundEvent.Importance.Critical }
    val liveAlarm = shownSound?.event?.importance == SoundEvent.Importance.Critical
    val criticalAlarm = liveAlarm || pastAlarm
    val lineRoom = if (hasLines && placement == null && (shortWindow || criticalAlarm || resume)) {
        // With nonlinear font scaling the glyphs can exceed the requested line height.
        with(density) { (linesDisplay.fontSize * 1.25).sp.toDp() } + OzenSpacing.Unit
    } else null
    val alarmLine = lineRoom?.takeIf { criticalAlarm }
    // Measure before scrolling so the reason and tools give way before the alarm detail.
    var bannerHeight by remember { mutableIntStateOf(0) }
    val reserve = when {
        resume && (criticalAlarm || state.battery != null) -> (lineRoom ?: 0.dp) + with(density) { bannerHeight.toDp() }
        alarmLine != null -> alarmLine / (1f - BANNER_SHARE)
        else -> lineRoom
    }
    CaptionColumn(
        edge = edge,
        // Let the toolbar scroll before a tall alarm crops the newest line.
        lineHeight = reserve,
        resume = resume,
        modifier = Modifier
            .fillMaxSize()
            .drawWithContent {
                drawContent()
                if (flashStrength > 0f) {
                    drawRect(flashColour, alpha = 0.2f * flashStrength)
                    drawRect(flashColour, alpha = flashStrength, style = Stroke(width = 44.dp.toPx()))
                }
            }
            .background(look.background)
            .pointerInput(Unit) {
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    lastTouchAt = secondsNow()
                }
            }
            .windowInsetsPadding(WindowInsets.safeDrawing),
    ) { controlsRoom ->
        BoxWithConstraints(modifier = Modifier.weight(1f).fillMaxWidth().captionContentPadding(placement)) {
            // A few banners at once, at large text on a small phone, took
            // all the room and left no line of the captions: past about
            // two thirds of the room they scroll. Half cut the "Attention!"
            // line of a carbon monoxide alarm at the largest text.
            // Once Pause has its minimum height, let the alarm scroll above the newest line.
            val reserved = if (resume) lineRoom else alarmLine
            val minimum = if (resume && liveAlarm) OzenSpacing.MinTouch * 2 else OzenSpacing.MinTouch
            val limit = if (reserved == null) Dp.Infinity else maxOf(minimum, maxHeight - reserved)
            // A past alarm needs the time and the name together. Let its
            // explanation wrap right down to the reserved caption line.
            val bannerRoom = if (resume || (pastAlarm && alarmLine != null)) limit else minOf(maxHeight * BANNER_SHARE, limit)
            val bannerFade = if (criticalAlarm && shortWindow) OzenSpacing.Unit else DefaultScrollFade
            val compactWelcome = maxHeight < 256.dp * LocalDensity.current.fontScale
            val bannerScroll = rememberScrollState()
            LaunchedEffect(shownSound?.id) {
                if (shownSound != null) bannerScroll.scrollTo(0)
            }
            Column(modifier = Modifier.fillMaxSize()) {
                // Above the captions, pushing them down, not drawn over them: over
                // the lines, their words showed through a banner and around the
                // yellow pill, letters on letters.
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .layout { child, limits ->
                            val margin = if (placement == null && (shownSound != null || state.missedSounds.isNotEmpty())) {
                                (OzenSpacing.Page + OzenSpacing.Unit).roundToPx()
                            } else 0
                            val width = limits.maxWidth + 2 * margin
                            val banner = child.measure(limits.copy(minWidth = width, maxWidth = width))
                            layout(limits.maxWidth, banner.height) { banner.place(-margin, 0) }
                        }
                        .heightIn(max = bannerRoom)
                        .scrollWhenNeeded(bannerScroll, bannerFade)
                        .onSizeChanged { bannerHeight = it.height },
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    onScreenPartComposed?.invoke("banners")
                    // The same sound once: as heard while away, with its
                    // time. An older banner, kept up by TalkBack, stays
                    // beside it instead of hiding it, as on the iPhone.
                    ArrivingBanner(shownSound?.takeIf { shown -> state.missedSounds.none { it.alert.id == shown.id } }) { alert ->
                        SoundAlertBanner(alert, bannerRoom) {
                            shownSound = null
                            onDismissSound(alert.id)
                        }
                    }
                    // The one warning that a smoke alarm may go unheard: first
                    // after the sound heard just now (which lasts seconds), and
                    // before what was heard while away (which stays until closed),
                    // so at the largest text it is never below the scrolled-off part.
                    ArrivingBanner(Unit.takeIf { state.soundAlertsNotWorking }) { SoundAlertsNotWorkingBanner(state.soundAlertsMicrophoneSilent) }
                    ArrivingBanner(Unit.takeIf { state.needsCaptionSource }) { CaptionSourceBanner(onMicrophone) }
                    // Each different sound heard while away has its own
                    // banner, the most important first, so a baby crying
                    // isn't lost behind the doorbell that came after it.
                    ArrivingMissedSounds(state.missedSounds) { missed ->
                        MissedSoundBanner(missed, bannerRoom) {
                            // Closing it closes that sound: its plain banner,
                            // kept behind it, came back without the time.
                            if (shownSound?.id == missed.alert.id) {
                                shownSound = null
                                onDismissSound(missed.alert.id)
                            }
                            onDismissMissedSound(missed.alert.id)
                        }
                    }
                    ArrivingBanner(Unit.takeIf { state.startRefused }) { StartRefusedBanner() }
                    ArrivingBanner(emergencyWarning.takeIf { it != EmergencyChannelNotice.Warning.None }) { EmergencyChannelBanner(it) { AlertNotifier.openAlarmSettings(context) } }
                    ImportantChannelBanner(awayAlertsOn && notificationsAllowed && soundAlertsOn)
                    ArrivingBanner(Unit.takeIf { awayAlertsBlocked }) { AwayAlertsBlockedBanner { openNotificationSettings(context) } }
                    NightStartCard(NightStartCheck.isNightStart(state.soundsOnly, state.pausedForRecording))
                    ArrivingBanner(shownWord) { word ->
                        val speaker by remember(word, pillSpeaker) { derivedStateOf { pillSpeaker(word) } }
                        // A tap closes it, as on the iPhone, not only with TalkBack on.
                        HeardPill(
                            KeywordPill.text(word.said, speaker),
                            Modifier.clickable(onClickLabel = tr("סגירה", "Close"), role = Role.Button) {
                                closedWord = word.id
                                shownWord = null
                            },
                        )
                    }
                    ArrivingBanner(state.away?.takeIf { it.offersJump && !awayMarkShowing && hasLines }) { mark ->
                        AwayJump(mark.count, look) {
                            CaptionState.acknowledgeAwayLines()
                            countWhenLeft = lineCount
                            following = false
                            val index = screen.value.lines.indexOfFirst { it.id == mark.line }
                            if (index >= 0) scope.launch { list.scrollToItem(index) }
                        }
                    }
                    ArrivingBanner(state.helperMessage(helperPhone)) { HelperMessageButton(it) }
                    ArrivingBanner(Unit.takeIf { state.savingTrouble }) { SavingTroubleBanner(state.savingTroubleUnreadable, state.savingTroubleOnlyUnreadable, onDismissSavingTrouble, state.savingTroubleReset) }
                    ArrivingBanner(homeComputer?.takeIf { state.homeUpdate.showsBanner(TranscriptionEngineKind.HomeServer, it) }) { address ->
                        val openExternal = rememberOpenExternal()
                        HomeComputerOutOfDateBanner(
                            address,
                            onHelp = { openExternal(HomeServerUpdateNotice.HELP_URL) },
                            onDismiss = { CaptionState.dismissHomeComputerUpdate(address) },
                        )
                    }
                    ArrivingBanner(state.dropped) { lost ->
                        MicrophoneDropBanner(
                            title = MicrophoneDropNotice.titleFor(lost),
                            detail = MicrophoneDropNotice.detail(state.captionsRunning),
                            onChooseMicrophone = {
                                onDismissMicrophoneDrop()
                                onMicrophone()
                            },
                            onDismiss = onDismissMicrophoneDrop,
                        )
                    }
                    ArrivingBanner(state.routedElsewhere?.takeIf { state.captionsRunning }) { routed ->
                        MicrophoneDropBanner(
                            title = routed.title,
                            detail = routed.detail,
                            onChooseMicrophone = {
                                onDismissRoutedElsewhere()
                                onMicrophone()
                            },
                            onDismiss = onDismissRoutedElsewhere,
                        )
                    }
                    ArrivingBanner(repeatSilentNotice) { SilentRepeatBanner(it, onDismissRepeatSilent) }
                    ArrivingBanner(Unit.takeIf { state.phoneSoundStopped && !state.needsCaptionSource }) { PhoneSoundStoppedBanner(onDismissPhoneSoundStopped) }
                    ArrivingBanner(state.battery) { warning ->
                        val id = state.batteryAnnouncement
                        key(id) {
                            // Keep the first live region through acknowledgement. Later percentages
                            // are quiet while an already queued announcement reads the latest text.
                            val announce = remember(warning) { state.announceBattery }
                            if (id != null && state.announceBattery) SideEffect { CaptionState.batteryBannerShown(id) }
                            BatteryBanner(warning, onDismissBattery, announce, visible = state.battery != null)
                        }
                    }
                }
                Box(
                    modifier = Modifier.weight(1f).fillMaxWidth().pinchToResize(
                        onScale = { pinchScale *= it },
                        onEnd = {
                            val size = DisplayPreferences.fontSize(savedSize, pinchScale)
                            pinchScale = 1.0
                            if (size != savedSize) onFontSize(size)
                        },
                    ),
                    contentAlignment = Alignment.Center,
                ) {
                    if (!hasLines) {
                        // Scrolls when it can't all fit, at the phone's largest text
                        // or turned sideways. Centred in the free room when it fits.
                        val emptyScroll = rememberScrollState()
                        Column(
                            modifier = Modifier.fillMaxSize().fadeWhenMoreBelow(emptyScroll).verticalScroll(emptyScroll),
                            verticalArrangement = Arrangement.spacedBy(OzenSpacing.Page, Alignment.CenterVertically),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            CaptionWelcomeHeader(state, look, compact = compactWelcome)
                            // Set up weeks ago, or by a helper, Amharic is otherwise never warned about.
                            spokenLanguageNote?.let {
                                Text(
                                    text = it,
                                    color = look.pendingText,
                                    style = MaterialTheme.typography.bodyLarge,
                                    textAlign = TextAlign.Center,
                                    modifier = Modifier.widthIn(max = 360.dp),
                                )
                            }
                            val recent = state.recentConversation
                            loadCrashCard?.invoke()
                            listeningCutCard?.invoke()
                            if (offer != null) LighterModelOffer(offer, modelOfferWaiting, inUseModelBytes, { onSwitchModel(offer) }, { onDismissModelOffer(offer) })
                            if (recent != null) {
                                RecentConversationCard(recent, look, languageCode, onOpen = { onOpenConversation(recent.id) }, onDismiss = onDismissRecent)
                            } else if (offer == null && loadCrashCard == null && listeningCutCard == null && state.welcome.allowsNameOffer && offersNameAlert) {
                                NameAlertOffer(look, onNameAlert, onDismissNameAlert)
                            }
                        }
                    } else {
                        // Captions start by themselves at launch, so after the
                        // system ended the app mid-conversation the card went
                        // with the empty screen at the first new line, before
                        // it was read. Above the first line it stays until its
                        // X, until it is opened or the captions are cleared, as
                        // on the iPhone.
                        val recent = state.recentConversation
                        val leading: (@Composable () -> Unit)? = recent?.let {
                            { RecentConversationCard(recent, look, languageCode, onOpen = { onOpenConversation(recent.id) }, onDismiss = onDismissRecent) }
                        }
                        val trailing: (@Composable () -> Unit)? = if (offer == null && loadCrashCard == null && listeningCutCard == null) null else {
                            {
                                loadCrashCard?.invoke()
                                listeningCutCard?.invoke()
                                if (offer != null) LighterModelOffer(offer, modelOfferWaiting, inUseModelBytes, { onSwitchModel(offer) }, { onDismissModelOffer(offer) })
                            }
                        }
                        CaptionViewport(linesDisplay.fontSize) {
                            CaptionLines({ screen.value.lines }, state.away, state.earlier, linesDisplay, look, list, following, marks, Modifier.nestedScroll(rereading), trailing, onStar, onOpen, onFix = { fixing = it.text; fixingLine = it.id; fixingLanguage = it.languageCode; fixRefused = false }, onName = nameSpeakerOf, onAskToRepeat = onAskToRepeat, onMarkProblem = markHeldLine, leading = leading)
                            if (!following) {
                                JumpToLatest(jumpToLatestTitle(linesSince(lineCount, countWhenLeft)), look, Modifier) {
                                    following = true
                                }
                            }
                        }
                    }
                    if (pinchScale != 1.0) {
                        Text(
                            tr("גודל טקסט %1", "Text size %1", listOf("$drawnSize")),
                            color = look.chrome,
                            fontSize = 18.sp,
                            fontWeight = FontWeight.SemiBold,
                            modifier = Modifier
                                .background(look.background.copy(alpha = 0.9f), RoundedCornerShape(50))
                                .padding(horizontal = 16.dp, vertical = 10.dp)
                                .clearAndSetSemantics {},
                        )
                    }
                }
            }
        }
        var askingToClear by rememberSaveable { mutableStateOf(false) }
        var clearTries by remember { mutableIntStateOf(0) }
        val toolbar: @Composable () -> Unit = {
            val controls: @Composable () -> Unit = {
                onScreenPartComposed?.invoke("toolbar")
                val density = LocalDensity.current
                val limit = when {
                    resume -> windowHeight - bars
                    pastAlarm && !shortWindow && density.fontScale > 1.3f -> windowHeight * 0.4f
                    criticalAlarm -> windowHeight * 0.5f
                    sideways && (state.status.tint == PhaseTint.Problem || state.status.tint == PhaseTint.Attention || state.status.isBusy) -> windowHeight - bars
                    else -> maxOf(windowHeight * 0.5f, windowHeight - bars - 104.dp)
                }
                val barRoom = minOf(limit, placement?.slot ?: controlsRoom)
                val barScroll = rememberScrollState()
                LaunchedEffect(resume) { if (resume) barScroll.scrollTo(0) }
                Surface(
                    Modifier
                        .fillMaxWidth()
                        .heightIn(max = barRoom),
                    color = MaterialTheme.colorScheme.surface,
                ) {
                    Column(Modifier.scrollWhenNeeded(barScroll, fadeHeight = 8.dp)) {
                        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant)
                        val tools = @Composable {
                            CaptionToolbar(
                                speaking = state.speaking,
                                hasLines = hasLines,
                                onHistory = onHistory,
                                onSay = onSay,
                                onClear = { askingToClear = true },
                                onSettings = onSettings,
                            )
                        }
                        StatusLine(
                            state.status, look, live = state.captionsRunning,
                            input = state.inputInUse?.takeIf { state.phase.isListening } ?: state.selectedInput,
                            destination = state.voiceDestination,
                            visibleHeight = barRoom - DividerDefaults.Thickness,
                            sideways = sideways, tools = tools, onTap = {
                                when (state.status.action) {
                                    PhasePresentation.Action.Start, PhasePresentation.Action.Resume, PhasePresentation.Action.Retry ->
                                        if (state.needsCaptionSource) onMicrophone() else onStatusTap()
                                    else -> onStatusTap()
                                }
                            },
                        )
                    }
                }
            }
            CaptionControlTheme(display.theme, look) {
                CaptionControlsVisibility(hidden, onReveal = { lastTouchAt = secondsNow() }, controls = controls)
            }
        }
        val foldSlot = placement?.slot
        if (placement == null) {
            toolbar()
        } else {
            Box(
                Modifier.fillMaxWidth().absolutePadding(left = placement.controlsLeft, right = placement.controlsRight).then(if (foldSlot != null) Modifier.height(foldSlot) else Modifier),
                contentAlignment = Alignment.BottomCenter,
            ) {
                toolbar()
            }
        }
        if (askingToClear) {
            val question = remember(clearTries) { clearQuestion() }
            AlertDialog(
                onDismissRequest = { askingToClear = false },
                title = { Text(tr("למחוק את כל הכתוביות מהמסך?", "Delete all captions from the screen?")) },
                text = { Text(question.text) },
                confirmButton = {
                    // A save that fails asks again, saying the lines won't be kept:
                    // at once, or once the phone has refused it.
                    TextButton(
                        onClick = {
                            val again = ClearAgain {
                                askingToClear = true
                                clearTries += 1
                            }
                            askingToClear = !onClear(again, question.keepsHistory)
                            if (askingToClear) clearTries += 1
                        },
                    ) { Text(tr("מחיקה", "Delete"), color = MaterialTheme.colorScheme.error) }
                },
                dismissButton = { TextButton(onClick = { askingToClear = false }) { Text(tr("ביטול", "Cancel")) } },
            )
        }
    }
}

// Measure the full content from the first frame. Changing the measuring
// constraints when a notice reaches the limit makes it jump as it opens.
// Only offer scroll actions to a screen reader when there is more to read.
@Composable
private fun Modifier.scrollWhenNeeded(scroll: ScrollState, fadeHeight: Dp): Modifier {
    val overflows by remember(scroll) { derivedStateOf { scroll.maxValue > 0 } }
    return fadeWhenMoreBelow(scroll, fadeHeight).verticalScroll(scroll, enabled = overflows)
}

// Measure after the system bars. In a short window, give up margin before
// cutting into the newest caption or the Pause button and its padding.
@Composable
private fun CaptionColumn(
    modifier: Modifier,
    edge: Dp,
    lineHeight: Dp?,
    resume: Boolean,
    content: @Composable ColumnScope.(Dp) -> Unit,
) {
    BoxWithConstraints(modifier) {
        val gap = if (lineHeight == null) edge else with(LocalDensity.current) {
            val button = STATUS_BUTTON_HEIGHT + OzenSpacing.Unit * 2
            val spare = constraints.maxHeight - lineHeight.roundToPx() - button.roundToPx()
            minOf(edge, (spare.coerceAtLeast(0) / 3).toDp())
        }
        val minimum = if (resume) STATUS_BUTTON_HEIGHT + DividerDefaults.Thickness + 2.dp else STATUS_BUTTON_HEIGHT
        val controlsRoom = lineHeight?.let { maxOf(minimum, maxHeight - it - gap * 3) } ?: Dp.Infinity
        Column(
            Modifier.fillMaxSize().padding(horizontal = OzenSpacing.Page, vertical = minOf(gap, 6.dp)),
            verticalArrangement = Arrangement.spacedBy(gap),
        ) { content(controlsRoom) }
    }
}

// FoldPlacement already subtracts the outer page padding. At a vertical
// hinge, reserve the full 16 dp for the speaker dot and unfinished-line mark.
internal fun Modifier.captionContentPadding(placement: FoldPlacement?): Modifier {
    fun margin(hinge: Dp?): Dp = if (hinge != null && hinge > 0.dp) hinge + OzenSpacing.Page else OzenSpacing.Unit
    return absolutePadding(
        left = margin(placement?.captionsLeft),
        right = margin(placement?.captionsRight),
        bottom = placement?.captionsBottom ?: 0.dp,
    )
}

// Give both states one place at the bottom. Adding the reveal button
// below an exiting toolbar pushed the newest line up first.
@Composable
internal fun CaptionControlsVisibility(hidden: Boolean, onReveal: () -> Unit, controls: @Composable () -> Unit) {
    if (ReducedMotion.isOn()) {
        if (hidden) ShowButtonsButton(onReveal) else controls()
        return
    }
    val travel = with(LocalDensity.current) { OzenSpacing.Page.roundToPx() }
    AnimatedContent(
        targetState = hidden,
        contentAlignment = Alignment.BottomCenter,
        transitionSpec = {
            val enter = if (targetState) {
                scaleIn(tween(160, delayMillis = 80), initialScale = 0.82f)
            } else {
                slideInVertically(tween(160, delayMillis = 80)) { travel }
            }
            val exit = if (targetState) {
                slideOutVertically(tween(80)) { travel }
            } else {
                scaleOut(tween(80), targetScale = 0.82f)
            }
            ((enter + fadeIn(tween(160, delayMillis = 80))) togetherWith (exit + fadeOut(tween(80))))
                .using(SizeTransform { _, _ -> tween(240) })
        },
        label = "caption controls",
    ) { collapsed ->
        if (collapsed) ShowButtonsButton(onReveal) else controls()
    }
}

/**
 * Two fingers spreading or closing anywhere over the captions; one finger
 * still scrolls and holds lines. Seen before the lines see it, so a pinch
 * neither scrolls the list nor opens a line's menu.
 */
private fun Modifier.pinchToResize(onScale: (Double) -> Unit, onEnd: () -> Unit): Modifier = pointerInput(Unit) {
    awaitEachGesture {
        awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
        var pinching = false
        do {
            val event = awaitPointerEvent(PointerEventPass.Initial)
            if (event.changes.count { it.pressed } >= 2) {
                val zoom = event.calculateZoom()
                if (zoom != 1f) {
                    pinching = true
                    onScale(zoom.toDouble())
                }
                event.changes.forEach { it.consume() }
            }
        } while (event.changes.any { it.pressed })
        if (pinching) onEnd()
    }
}

internal fun secondsNow() = System.currentTimeMillis() / 1_000.0

private const val AWAY_MARK_SEEN_MILLIS = 1_000L

internal const val LARGEST_ORDINARY_FONT_SCALE = 1.5f


private const val SHORT_WINDOW_DP = 480
private const val BANNER_SHARE = 0.65f

@Composable
internal fun screenReaderOn(): Boolean {
    val context = LocalContext.current
    val manager = context.getSystemService(AccessibilityManager::class.java)
    var on by remember(manager) { mutableStateOf(ScreenReader.isOn(context)) }
    DisposableEffect(manager) {
        val listener = AccessibilityManager.TouchExplorationStateChangeListener { on = ScreenReader.isOn(context) }
        manager.addTouchExplorationStateChangeListener(listener)
        onDispose { manager.removeTouchExplorationStateChangeListener(listener) }
    }
    return on
}

/**
 * Switch Access, Voice Access and Samsung's Universal Switch press buttons
 * through accessibility actions, which never reach the touch that keeps the
 * buttons up, so they keep the buttons on screen as TalkBack does (and as
 * Switch Control does on the iPhone). Read again on each return to the app,
 * where such a service is switched on.
 */
@Composable
private fun pointerAccessOn(): Boolean {
    val context = LocalContext.current
    val manager = context.getSystemService(AccessibilityManager::class.java)
    var on by remember(manager) { mutableStateOf(ScreenReader.pointsWithoutTouch(ScreenReader.enabledServiceIds(context))) }
    LifecycleEventEffect(Lifecycle.Event.ON_RESUME) { on = ScreenReader.pointsWithoutTouch(ScreenReader.enabledServiceIds(context)) }
    DisposableEffect(manager) {
        val listener = AccessibilityManager.AccessibilityStateChangeListener { on = ScreenReader.pointsWithoutTouch(ScreenReader.enabledServiceIds(context)) }
        manager.addAccessibilityStateChangeListener(listener)
        onDispose { manager.removeAccessibilityStateChangeListener(listener) }
    }
    return on
}

/**
 * A touch anywhere brings the buttons back. Keep a full touch target for
 * people who prefer an explicit control.
 */
@Composable
private fun ShowButtonsButton(onTap: () -> Unit) {
    val label = tr("הצגת הכפתורים", "Show the buttons")
    Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Surface(
            onClick = onTap,
            modifier = Modifier.heightIn(min = OzenSpacing.MinTouch).wordFrame().semantics { contentDescription = label },
            shape = MaterialTheme.shapes.medium,
            color = MaterialTheme.colorScheme.surfaceContainerHigh,
        ) {
            Box(contentAlignment = Alignment.Center) {
                Text(label, Modifier.padding(horizontal = 16.dp, vertical = 4.dp), fontWeight = com.arbelonson.ozen.ui.wordWeight())
            }
        }
    }
}

/**
 * On a tablet, reading screens keep a phone's line length in the middle
 * instead of running each row from one edge of the glass to the other.
 */
@Composable
private fun OnTabletWidth(capped: Boolean, content: @Composable () -> Unit) {
    if (capped) {
        Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.background), contentAlignment = Alignment.TopCenter) {
            Box(Modifier.widthIn(max = com.arbelonson.ozen.core.CaptionLayout.TABLET_MAX_WIDTH.dp).fillMaxSize()) { content() }
        }
    } else {
        content()
    }
}
