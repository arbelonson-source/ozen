package com.arbelonson.ozen

import android.Manifest
import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.media.AudioManager
import android.net.Uri
import android.media.projection.MediaProjection
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import android.provider.OpenableColumns
import androidx.annotation.RequiresApi
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.buildAnnotatedString
import androidx.core.content.pm.PackageInfoCompat
import com.arbelonson.ozen.core.HomeServerRelease
import com.arbelonson.ozen.core.MemorySeverity
import com.arbelonson.ozen.core.AlertBuzzGuard
import com.arbelonson.ozen.core.AlertSuggestions
import com.arbelonson.ozen.core.AppSettings
import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.AwaySounds
import com.arbelonson.ozen.core.CallAudioSwitch
import com.arbelonson.ozen.core.CallCaptions
import com.arbelonson.ozen.core.CallComputer
import com.arbelonson.ozen.core.CallSettings
import com.arbelonson.ozen.core.HomeCallLine
import com.arbelonson.ozen.core.IncomingCall
import com.arbelonson.ozen.core.CallLine
import com.arbelonson.ozen.core.CallPhase
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.core.CaptionAnnouncer
import com.arbelonson.ozen.core.CaptionConfidence
import com.arbelonson.ozen.core.CaptionPipeline
import com.arbelonson.ozen.core.CaptionsHandover
import com.arbelonson.ozen.core.DamagedModelCleanup
import com.arbelonson.ozen.core.DeviceHeat
import com.arbelonson.ozen.core.BuiltInWhileWaiting
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.HTTPFileFetcher
import com.arbelonson.ozen.core.HistoryRetention
import com.arbelonson.ozen.core.HistorySave
import com.arbelonson.ozen.core.HomeServer
import com.arbelonson.ozen.core.HomeServerCheck
import com.arbelonson.ozen.core.AlertVibration
import com.arbelonson.ozen.core.BackgroundModelRelease
import com.arbelonson.ozen.core.BackupModel
import com.arbelonson.ozen.core.BackupModelStatus
import com.arbelonson.ozen.core.BatteryAdvisor
import com.arbelonson.ozen.core.BatteryWarning
import com.arbelonson.ozen.core.CaptionsStopAnnouncer
import com.arbelonson.ozen.core.HomeServerEngine
import com.arbelonson.ozen.core.StoppedCaptionsNotice
import com.arbelonson.ozen.core.StorageSpaceGate
import com.arbelonson.ozen.core.AlertNotificationContent
import com.arbelonson.ozen.core.TorchFlash
import com.arbelonson.ozen.core.TorchRunner
import com.arbelonson.ozen.core.errorGuardedScope
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundAlertPreferences
import com.arbelonson.ozen.core.SoundAlertSpeech
import com.arbelonson.ozen.core.SoundEvent
import com.arbelonson.ozen.core.KeywordAlert
import com.arbelonson.ozen.core.KeywordHit
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.OnDeviceWhisperEngine
import com.arbelonson.ozen.core.ModelDownloadGate
import com.arbelonson.ozen.core.ModelFitWatch
import com.arbelonson.ozen.core.NetworkConditions
import com.arbelonson.ozen.core.ProcessExit
import com.arbelonson.ozen.core.ProcessExitReport
import com.arbelonson.ozen.core.PhoneModel
import com.arbelonson.ozen.core.PhoneModelDownloader
import com.arbelonson.ozen.core.PhoneSound
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.PreviewDemand
import com.arbelonson.ozen.core.ProblemAudioStore
import com.arbelonson.ozen.core.ProblemSnapshot
import com.arbelonson.ozen.core.RecentConversation
import com.arbelonson.ozen.core.ReplySettle
import com.arbelonson.ozen.core.RecordingImport
import com.arbelonson.ozen.core.ReleaseFileFetching
import com.arbelonson.ozen.core.RetryWait
import com.arbelonson.ozen.core.SavedSpeaker
import com.arbelonson.ozen.core.SavingTroubleNotice
import com.arbelonson.ozen.core.SessionJournal
import com.arbelonson.ozen.core.SpeakerProfile
import com.arbelonson.ozen.core.SpeakingOutput
import com.arbelonson.ozen.core.StarredLine
import com.arbelonson.ozen.core.StarterModel
import com.arbelonson.ozen.core.FileTranscriptKeeper
import com.arbelonson.ozen.core.NamedLine
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptHistoryWriter
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.TranscriptSessionRecord
import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.TranscriptionEngine
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.WordFixResult
import com.arbelonson.ozen.core.WebSocketConnector
import com.arbelonson.ozen.core.PrivatePath
import com.arbelonson.ozen.core.PrivateRoute
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import com.arbelonson.ozen.core.WhisperModelCatalog
import com.arbelonson.ozen.whisper.ModelFileLoader
import com.arbelonson.ozen.whisper.ModelLoadMarker
import com.arbelonson.ozen.whisper.PhoneSpeedMeter
import com.arbelonson.ozen.whisper.PreferencesMarkerStore
import com.arbelonson.ozen.whisper.SileroVoiceScorer
import java.io.File
import java.io.IOException
import java.time.Instant
import java.util.TimeZone
import java.util.UUID
import kotlin.time.DurationUnit
import kotlin.time.TimeSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext

class CaptionSession(
    private val context: Context,
    private val settings: SettingsHolder,
    private val homeServerCode: HomeServerCodeStore,
    private val cloudKeys: CloudKeyStore,
    val audio: AudioCapturing = AndroidAudioCapture(context),
    private val modelFolder: File = context.filesDir,
    historyFolder: File = File(context.filesDir, HISTORY_FOLDER),
    journalFile: File = File(context.filesDir, JOURNAL_FILE),
    problemAudioFolder: File = File(context.filesDir, PROBLEM_AUDIO_FOLDER),
    listeningRecords: ListeningRecordStore = PreferencesListeningStore(context),
    private val soundsOnlyChoice: SoundsOnlyStore = PreferencesSoundsOnlyStore(context),
    private val awaySoundStore: AwaySoundStore = PreferencesAwaySoundStore(context),
    handPauseStore: HandPauseStore = PreferencesHandPauseStore(context),
    callLine: CallLine? = null,
) : DiagnosticsSource, SpeakerBook, PhoneBackup {
    private val handPause = HandPause(handPauseStore) { note(it) }
    private val memoryReading = MemoryReading().also { it.refresh() }
    private val scope: CoroutineScope = errorGuardedScope { pipeline.unexpectedError(it) }

    /** Asked again before it ran (settings that came back with a new engine chosen), captions start again once. */
    private val settingsRestart = QueuedOnce(scope) {
        when (pipeline.phase) {
            PipelinePhase.Idle -> Unit
            PipelinePhase.Paused -> pipeline.settingsChangedWhilePaused()
            else -> pipeline.restart(chosenSettings())
        }
    }

    private val lightScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val light = TorchRunner(CameraLight(context.applicationContext), lightScope)
    private val connector = WebSocketConnector(privateRoute = { host -> homeNetwork(host)?.let { network -> PrivatePath(network.socketFactory) { network.getAllByName(it).toList() } } })
    private fun homeNetwork(host: String): Network? {
        if (!HomeServer.isPrivate(host)) return null
        val manager = context.getSystemService(ConnectivityManager::class.java) ?: return null
        return try {
            fun transports(network: Network): Set<PrivateRoute.Transport> {
                val caps = manager.getNetworkCapabilities(network) ?: return emptySet()
                return buildSet {
                    if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) add(PrivateRoute.Transport.Wifi)
                    if (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) add(PrivateRoute.Transport.Ethernet)
                    if (caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) add(PrivateRoute.Transport.Cellular)
                    if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) add(PrivateRoute.Transport.Vpn)
                }
            }
            val default = manager.activeNetwork?.let(::transports).orEmpty()
            PrivateRoute.choose(host, default, manager.allNetworks.map { it to transports(it) })
        } catch (_: RuntimeException) {
            null
        }
    }

    private val lists = SettingsLists(settings)
    private val wordsPush = WordsPush(scope, settings, { pipeline.setVocabulary(it) }, { pipeline.setWordFixes(it) }, { pipeline.setKeywordAlerts(it, reprime = false) })
    private val voiceScorer by lazy { SileroVoiceScorer.fromAssets(context) }
    private var interruptedBySystem = false

    // Captions from the home computer or the cloud that stopped when the
    // internet went come back as soon as it does, as on the iPhone, not
    // only while their half-minute of retries lasts. A home computer on
    // the same Wi-Fi needs no internet, so any network counts as connected.
    private val network = AndroidNetworkMonitor(context)

    /** The connection as the model downloads see it piece by piece; a seam for tests. */
    internal var networkNow: () -> NetworkConditions? = { network.current }

    private val storage = DeviceStorage(context)

    /** The phone's free space, as the model downloads see it: what is free plus the cache the system would clear. */
    var freeSpace: () -> Long = { storage.freeBytes() }

    /** Asks the system to clear cache for a download about to write that many bytes; blocks, so not for the main thread. */
    var makeRoom: (Long) -> Unit = { storage.makeRoom(it) }

    // With the screen off and the microphone off, nothing kept the
    // processor up while captions waited to try again, and a retry due in
    // seconds came minutes late (see `RetryWait`). A model downloading for
    // captions crawled the same way.
    private val retryAwake = KeptAwake.of(context, "ozen:captions-retry")
    private val downloadAwake = KeptAwake.of(context, "ozen:captions-download")

    /** A partial wake lock is held for a retry that is due; for device tests. */
    internal val retryKeptAwake: Boolean get() = retryAwake.held

    // In a call the captions hear the caller, the sound alerts go on hearing
    // the room, and the caller's voice also plays for a person who hears some.
    private val callAudio = CallAudioSwitch(audio)
    internal val callVoice = CallVoicePlayer(context, cancelEcho = { (audio as? AndroidAudioCapture)?.cancelsEcho = it }, onNoLongerAloud = { calls.noLongerAloud() })

    val pipeline = CaptionPipeline(
        scope = scope,
        audio = CallerVoiceTap(callAudio, callVoice::play),
        engineFactory = ::engine,
        embedder = CamPlusPlusEmbedder(context, note = { note(it) }),
        soundDetector = YamnetSoundDetector(context),
        availableStorageBytes = { withContext(Dispatchers.IO) { freeSpace() } },
        network = network,
        retryWait = RetryWait(SystemClock::elapsedRealtime, retryAwake::keepAwake),
    )
    init {
        pipeline.builtInCoversFirstDownload = Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU
        pipeline.starterCoversFirstDownload = true
        pipeline.settingsAfterVoiceSample = ::chosenSettings
    }

    // Made on the main thread as the app starts: the leftovers of a save cut
    // short are looked for and removed on a disk thread instead, or by the
    // store's first save, edit, delete or listing if that comes sooner.
    private val historyStore = TranscriptHistoryStore(historyFolder, sweepsOnOpen = false)
    init {
        scope.launch(Dispatchers.IO) { historyStore.sweepStrayTemporaries() }
    }
    internal val fileKeeper = FileTranscriptKeeper(
        historyStore,
        File(historyFolder.absoluteFile.parentFile, "file-transcription-in-progress.txt"),
        historyOn = { settings.current.value.saveHistory },
    )
    private val attention = KeywordAttention()
    private val announcer = CaptionAnnouncer()
    private val awayAlerts = AwayAlerts()
    private val notifier = AlertNotifier(context)
    private val stoppedCaptions = StoppedCaptionsNotice()
    private val savingTrouble = SavingTroubleNotice()

    private val stopAnnouncer = CaptionsStopAnnouncer()
    // Readings count from asking for captions until they are stopped or
    // paused, failures and retries included (see `BatteryAdvisor.watches`).
    // Plugging in, captions stopping and coming back to the app (see
    // [screenStarted]) also take "Battery at 10%" off the lock screen,
    // where it stayed after the banner went, as on the iPhone (a61a37fb).
    private val batteryWatch = BatteryWatch(
        show = CaptionState::battery,
        warned = ::batteryWarningRaised,
        withdraw = { notifier.withdraw(BatteryWarning.NOTIFICATION_IDENTIFIER) },
    )
    private val batteryReadings = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = readBattery(intent)
    }

    // Heat and battery saver both slow the captions with nothing on screen
    // saying so: the journal notes each change, as on the iPhone.
    private val power = context.getSystemService(PowerManager::class.java)
    @Volatile private var screenOn = power.isInteractive

    // The lock-screen line cannot be read with the screen dark, so the phone
    // model skips its live previews then (see `LivePreviews`); alert words
    // still keep them.
    private val screenWatch = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            screenOn = intent.action != Intent.ACTION_SCREEN_OFF
            tellWatched()
        }
    }

    /**
     * Captions waiting for the computer or the cloud keep their quick pace
     * only while someone can see them: the caption screen in front with
     * the screen on. Out of sight the checks slow down and the phone may
     * sleep between them (see `CaptionPipeline.watched`).
     */
    private fun tellWatched() {
        pipeline.watched = appIsActive && screenOn
    }
    private val batterySaving = object : BroadcastReceiver() {
        // Only a change is noted, as the iPhone's notice: a session just
        // started on the emulator heard "battery saver off" while it was
        // already off, a word sent before the session began.
        override fun onReceive(context: Context, intent: Intent) {
            val now = power.isPowerSaveMode
            if (now == savingPower) return
            savingPower = now
            note("power: ${deviceState()}")
        }
    }
    private var heat: Any? = null

    // What the phone's model paces its live passes by, read between passes
    // many times a second: kept from the heat listener and the battery saver
    // broadcast rather than asked of the system each time.
    @Volatile private var heatNow = DeviceHeat.Nominal

    @Volatile private var savingPower = power.isPowerSaveMode

    /** The phone's own voice, and which languages it has one for. */
    val voice = PhoneVoice(context)

    /**
     * The phone saying something for her, as on the iPhone: captions pause
     * while it talks, so the microphone doesn't caption the phone's own
     * voice, and come back by themselves once it is done, unless she paused
     * or resumed them by hand meanwhile.
     */
    private val replies = SpokenReplies(
        voice,
        scope,
        route = { replyRoute() },
        latencyMillis = { bufferLatencyMillis() },
        captions = object : SpokenReplies.Captions {
            override val isListening get() = pipeline.phase.isListening
            override val isPaused get() = pipeline.phase == PipelinePhase.Paused
            override val duringCall get() = interruptedBySystem

            override fun pause() = pipeline.pause(forSpeech = true)

            override fun resume() {
                scope.launch { pipeline.resume(chosenSettings()) }
            }
        },
    )

    /**
     * What happened to the captions, kept on the phone past the app's
     * end, for the diagnostics report: the pipeline's events, the app
     * starting and leaving the screen, and the problems she marks.
     */
    private val journal = SessionJournal(journalFile)

    /** The last 30 seconds of sound kept with each marked problem; the app has no backups for it to leak into. */
    private val problemAudio = ProblemAudioStore(problemAudioFolder)
    private val problemWrites = Dispatchers.IO.limitedParallelism(1)

    /**
     * Whether this run of the app has started the captions on its own yet.
     * As on the iPhone, the caption screen's first appearance starts them,
     * once: coming back to it, or the screen being rebuilt, does not.
     */
    internal var launchHandled = false

    fun firstAppearancePending(): Boolean = !launchHandled

    fun mayStartCaptions(): Boolean = loadCrash.mayStartCaptions(settings.current.value.engine)

    fun takeFirstAppearance(): Boolean {
        val first = !launchHandled
        launchHandled = true
        return first && mayStartCaptions()
    }

    /** A start request (the shortcut, the Quick Settings tile) is waiting for the caption screen's first appearance. */
    private var askedForCaptions = false

    fun captionsAskedFor() {
        askedForCaptions = true
    }

    /**
     * What the caption screen's first appearance in this run starts. After
     * Android ended the app in the background, captions paused by hand stay
     * paused (for up to [FirstAppearanceStart.PAUSE_HOLDS_MILLIS]), and a
     * night of sounds only comes back as sounds only, not as captions.
     */
    fun takeFirstAppearanceStart(): FirstAppearanceStart {
        val asked = askedForCaptions
        askedForCaptions = false
        if (!takeFirstAppearance()) return FirstAppearanceStart.StayStopped
        val now = System.currentTimeMillis()
        val start = FirstAppearanceStart.decide(
            askedForCaptions = asked,
            pausedAt = handPause.pausedAt(now),
            now = now,
            soundsOnlyChosen = soundsOnlyChoice.chosen,
            soundsOnlyListening = pipeline.soundsOnlyChosen,
        )
        soundsOnlyComingBack = start == FirstAppearanceStart.SoundsOnly
        return start
    }

    /**
     * The sounds-only start that follows is the saved night choice coming
     * back at the first appearance, not a new tap: a microphone that will
     * not open then is tried again and does not end the choice.
     */
    private var soundsOnlyComingBack = false
    private var soundsDeniedAfterChoice: Int? = null

    /**
     * Kept on the phone, so captions paused for a private talk are not
     * started again when Ozen is opened after Android ended it. A pause the
     * phone could not save still holds while Ozen stays open, and is written
     * again each time the app comes to the front or leaves it.
     */
    fun pauseByHand() {
        soundsOnlyComingBack = false
        handPause.pause(System.currentTimeMillis())
        stopFromNotification()
        // An explicit Stop cancels even a queued or failed automatic restore.
        if (soundsOnlyChoice.chosen) soundsOnlyChoice.chosen = false
    }

    private fun forgetHandPause() = handPause.forget()

    private val loadMarker = ModelLoadMarker(PreferencesMarkerStore(context))

    /**
     * Whether the last run was ended while it set up the chosen model. Read
     * once as the app starts; if it was, the first appearance waits for the
     * file to be checked, then for the choice between a lighter model (where
     * there is one: Base has none) and trying the same one again.
     */
    internal var loadCrash = LoadCrashLaunch(null)
        private set

    init {
        checkLoadMarker()
    }

    private val listeningRecord = ListeningRecorder(listeningRecords, versionCode())
    private val listeningCutNotice = MutableStateFlow<ListeningCut.Notice?>(null)

    /** Listening that the phone ended with the app, found as Ozen came back and not yet seen. */
    val listeningCut: StateFlow<ListeningCut.Notice?> get() = listeningCutNotice

    init {
        checkListeningRecord()
    }

    internal fun checkListeningRecord() {
        val cut = listeningRecord.take()
        listeningCutNotice.value = cut
        if (cut != null) note("Listening was cut off: last alive ${Instant.ofEpochSecond(cut.stoppedAt.toLong())}, off for ${cut.offSeconds.toLong()} s; ${lastExit()}")
    }

    fun dismissListeningCut() {
        listeningCutNotice.value = null
        notifier.withdraw(LISTENING_CUT_IDENTIFIER)
        notifier.withdraw(ListeningRestart.IDENTIFIER)
    }

    fun keepListeningRecordAlive() = listeningRecord.keepAlive()

    private fun tellListeningCut() {
        val cut = listeningCutNotice.value ?: return
        if (!settings.current.value.notifyWhenInBackground) return
        val content = AlertNotificationContent(LISTENING_CUT_IDENTIFIER, cut.title(), cut.text(), "status", isUrgent = false)
        notifier.post(content)
    }

    private fun versionCode(): Long = runCatching {
        PackageInfoCompat.getLongVersionCode(context.packageManager.getPackageInfo(context.packageName, 0))
    }.getOrDefault(0L)

    private fun lastExit(): String {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return "exit reason not available before Android 11"
        return runCatching {
            val last = context.getSystemService(ActivityManager::class.java).getHistoricalProcessExitReasons(null, 0, 1).firstOrNull()
            if (last == null) "no exit reason recorded" else "last exit: ${exitReasonName(last.reason)}"
        }.getOrDefault("exit reason could not be read")
    }

    private fun recentExits(): List<String> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return emptyList()
        return runCatching {
            val exits = context.getSystemService(ActivityManager::class.java).getHistoricalProcessExitReasons(null, 0, ProcessExitReport.limit).map {
                ProcessExit(exitReasonName(it.reason), ProcessExitReport.importance(it.importance), it.timestamp, it.pss, it.rss, it.description.orEmpty())
            }
            ProcessExitReport.lines(exits) { TimeZone.getDefault().getOffset(it) / 1_000 }
        }.getOrDefault(emptyList())
    }

    internal fun checkLoadMarker() {
        val current = settings.current.value
        loadCrash = LoadCrashLaunch.from(
            loadMarker, current.phoneModel, current.spokenLanguage, totalMemory(),
            starter = StarterModel.settingsFor(current)?.phoneModel,
            engine = current.engine,
        )
        loadCrash.showing.value?.let { note("The app was ended while it set up ${it.crashed.file}; offered ${it.lighter?.file ?: "nothing lighter"}") }
    }

    fun dismissLoadCrash() {
        if (loadCrash.showing.value == null) return
        loadCrash.dismiss()
        if (BackupModel.appliesTo(settings.current.value.engine)) refreshBackup()
    }

    private val damagedModelNotice = MutableStateFlow(false)

    /** The model that set up when the app was last ended did not match the published file, so it was removed. */
    val damagedModelRemoved: StateFlow<Boolean> get() = damagedModelNotice

    fun dismissDamagedModel() {
        damagedModelNotice.value = false
    }

    /**
     * After the app was ended while it set up a model (the chosen one, or the
     * small starter model that captions while that one downloads), a damaged file
     * is the likelier cause than too little memory: the file is checked (its
     * size first, then its checksum, off the main thread) and, if it is not
     * the published one, removed, so the captions that follow fetch it again
     * instead of ending the app the same way. Only done after such a crash,
     * never on an ordinary start.
     */
    suspend fun removeDamagedAfterCrash() = crashedModelCheck.withLock {
        val crashed = loadCrash.showing.value?.crashed ?: return@withLock
        DamagedModelCleanup(PhoneModelDownloader(File(modelFolder, crashed.file), crashed.source, modelFetcher)).run {
            note("${crashed.file} did not match the published file after the app was ended while it set up; removed")
            loadCrash.dismiss()
            phoneModels.refreshInstalled()
            damagedModelNotice.value = true
            scope.launch { if (BackupModel.appliesTo(settings.current.value.engine)) lookAtBackupFiles() }
        }
    }

    private val crashedModelCheck = Mutex()

    private var screensInFront = 0
    private var soundReturn = 0L
    private var screenHasFocus = false
    private val listeningNoticeCoveredNow = MutableStateFlow(false)

    /**
     * The caption screen is in front with nothing over it, so the listening
     * notification can't be seen: not on the lock screen, and not in the
     * shade, which takes the screen's focus as it comes down. Its lines are
     * drawn again once it can be seen, not at every word for nobody.
     */
    val listeningNoticeCovered: StateFlow<Boolean> get() = listeningNoticeCoveredNow

    /** The caption screen's window gained or lost the focus: the shade pulled down, a dialog, or another app beside it takes it. */
    fun screenFocused(focused: Boolean) {
        screenHasFocus = focused
        listeningNoticeCoveredNow.value = appIsActive && focused
    }

    /** A caption screen came to the front; true if the app was away until now. */
    fun screenStarted(): Boolean {
        screensInFront += 1
        cancelBackgroundRelease()
        val cameBack = !appIsActive
        appIsActive = true
        if (cameBack) {
            awayAlerts.takePostedIdentifiers().forEach(notifier::withdraw)
            notifier.withdrawAwayAlerts()
            notifier.withdraw(BatteryWarning.NOTIFICATION_IDENTIFIER)
            val returning = ++soundReturn
            updateAwaySounds { sounds ->
                if (!appIsActive || returning != soundReturn) return@updateAwaySounds
                val live = pipeline.currentBannerSoundAlert
                val missed = sounds.returned { it.id == live?.id }
                awaySoundStore.record = sounds.record
                if (missed.isNotEmpty() || live != null) showMissedSounds(missed, live)
            }
            stopAnnouncer.comingBack(pipeline.phase)?.let { announceStopOrReturn(it, pipeline.phase) }
            untold?.let { word ->
                untold = null
                tell(word)
                CaptionState.heard(word.copy(at = System.currentTimeMillis() / 1_000.0))
            }
        }
        return cameBack
    }

    /**
     * A caption screen went away; true once none is left in front. A link
     * opened from another app's task can start a second one, and Android
     * starts it before it stops the first. One [rebuilding] for a turn of
     * the phone comes straight back, and the iPhone never counts that as
     * leaving.
     */
    fun screenStopped(rebuilding: Boolean = false): Boolean {
        screensInFront = maxOf(0, screensInFront - 1)
        if (rebuilding) return false
        appIsActive = screensInFront > 0
        if (!appIsActive) startBackgroundRelease()
        return !appIsActive
    }

    /** How long the app stays out of sight before an idle speech model is given back; a seam for tests. */
    internal var backgroundReleaseDelaySeconds: () -> Long = { BackgroundModelRelease.delaySeconds(totalMemory()) }

    /** The clock that delay is measured on; a seam for tests. */
    internal var backgroundClock: () -> Long = SystemClock::elapsedRealtime
    private var backgroundRelease: BackgroundCleanup? = null

    private fun cancelBackgroundRelease() {
        backgroundRelease?.cancel()
        backgroundRelease = null
    }

    /**
     * Pausing or stopping keeps the model loaded for a quick start, and a
     * plain background process holding it is the first thing a small phone
     * ends. Out of sight and with nothing running, the model goes back after
     * a while; it is looked at again every half minute after that, since
     * captions can run in the background and be paused from the notification.
     * The wait is measured on a clock that keeps counting while the phone
     * sleeps: a coroutine's delay stops with the processor, so a phone left
     * asleep for an hour still held the model for the full wait once woken,
     * just as the person's other apps started again. The phone's speech
     * engine is let go of at each look once nothing is being said, captions
     * running or not; coming back connects it again. Once no model is held
     * and the speech engine is let go of, the looking stops, so a phone left
     * out of sight all night is not woken every half minute for nothing. It
     * starts again, counting from when the app left, when the captions'
     * step changes (a model loads only as part of one) or the speech engine
     * is connected again.
     */
    private fun startBackgroundRelease() {
        cancelBackgroundRelease()
        backgroundRelease = BackgroundCleanup(
            scope = scope,
            seconds = backgroundReleaseDelaySeconds(),
            clock = backgroundClock,
            restVoice = voice::rest,
            voiceResting = { voice.isResting },
            loadedModels = { pipeline.loadedModelCount },
            loadingModels = { pipeline.loadingModelCount },
            mayRelease = {
                val phase = pipeline.phase
                BackgroundModelRelease.shouldRelease(
                    listening = phase.isListening,
                    transitioning = phase.isTransitioning,
                    mayLoadModels = pipeline.mayLoadModels,
                    serviceRunning = ListeningService.running,
                )
            },
            release = { away ->
                pipeline.releaseModels()
                note("model released after $away s in the background")
            },
        ).also { it.start() }
    }

    private fun backgroundStateChanged() {
        scope.launch { backgroundRelease?.start() }
    }

    /**
     * Captions that stopped are tried again as she comes back, as on the
     * iPhone: back from the phone's settings with the microphone allowed,
     * she should not have to tap. A full phone waits for room instead.
     */
    val retriesOnReturn: Boolean
        get() {
            val failure = pipeline.phase.failure ?: return false
            if (failure.kind == PipelineFailure.Kind.MicrophonePermissionDenied && soundsDeniedAfterChoice == choices) return false
            return failure.engineUnavailability?.kind != EngineUnavailability.Kind.NotEnoughStorage
        }

    /** Whether the caption screen is in front: set as MainActivity starts and stops. */
    @Volatile var appIsActive = false
        set(active) {
            if (active != field) note(if (active) "app back on screen" else "app left the screen (phase ${if (pipeline.phase.isListening) "listening" else "not listening"})")
            val changed = active != field
            if (active && !microphoneGoneAtRestart) restartRefused = false
            field = active
            tellWatched()
            // Back in front, the screen is covered once its window says it has the focus again.
            if (!active) screenHasFocus = false
            listeningNoticeCoveredNow.value = active && screenHasFocus
            if (active && microphoneGoneAtRestart) showMicrophoneGone()
            checkCaptionsStillRunning()
            if (changed) {
                calls.frontChanged()
                callsMayHaveChanged()
            }
            if (changed) handPause.saveAgain()
            if (changed && active) {
                light.stop()
                cameBack()
            }
            // Android may end an app that is out of sight before the next
            // autosave, or before a settings change still being written lands.
            if (changed && !active) {
                settings.waitForWrites()
                conversations.save(ended = false)
            }
        }

    /**
     * Back on screen, as on the iPhone: conversations past their keeping
     * time go even with saving off, which no save would sweep; a phone
     * that was too full downloads its model by itself once there is room,
     * and the backup's row stops asking for room she made meanwhile.
     */
    private fun cameBack() {
        conversations.deleteExpiredIfDue()
        refreshBackup()
        if (pipeline.phase.failure?.engineUnavailability?.kind == EngineUnavailability.Kind.NotEnoughStorage) {
            scope.launch { pipeline.appDidBecomeActive() }
        }
    }

    private val historyWriter = TranscriptHistoryWriter(historyStore, log = ::note)

    private val conversations = ConversationSaver(
        writer = historyWriter,
        lines = { pipeline.segments },
        pendingLineIDs = pipeline::pendingLineIDs,
        isListening = { pipeline.phase.isListening },
        settings = { settings.current.value },
        transcribing = { pipeline.activeSettings.takeIf { pipeline.isCoveringForCloud } ?: chosenSettings() },
        speakerName = pipeline::displayName,
        inputName = { audio.availableInputs.firstOrNull { it.uid == audio.selectedInputUID }?.portName },
        startNewConversation = pipeline::startNewConversation,
        inCall = { calls.screen.value.inCall },
        saveHistoryInTurn = { on ->
            if (on) pipeline.historySavingResumed()
            settings.changeInTurn { it.saveHistory = on }.let { write -> { write() } }
        },
        scope = scope,
        problemAudio = problemAudio,
        spokenLanguage = { (pipeline.activeSettings ?: chosenSettings()).languageCode },
        onMainThread = ::onMainThread,
        speakerNames = pipeline::speakerNames,
        saveDone = ::refreshSavingTrouble,
        journal = journal,
        journalChanged = { lastRead = null },
        sharedCopies = File(context.cacheDir, SHARED_FOLDER),
    )

    /** Runs a step on the main thread and waits for it: History asks from a thread of its own. */
    private fun onMainThread(step: () -> Unit) = runBlocking { withContext(Dispatchers.Main.immediate) { step() } }

    val savedConversations = object : SavedConversations {
        // The caption screen hands a conversation that captions stopped,
        // cleared or closed to the writer without waiting for it: History,
        // reading off the main thread, reads after it is written, or a
        // conversation stopped just before was missing from the list.
        override fun list(): List<TranscriptSessionSummary> {
            historyWriter.waitUntilIdle()
            return historyStore.listSummaries()
        }

        override suspend fun historyForDisplay(query: String): TranscriptHistoryStore.Listing {
            val protectedIDs = conversations.protectedHistoryIDs()
            return withContext(Dispatchers.IO) {
                historyWriter.waitUntilIdle()
                historyStore.historyForDisplay(query, protectedIDs)
            }
        }

        override fun listForExport(): List<TranscriptSessionSummary?> {
            historyWriter.waitUntilIdle()
            return historyStore.listForExport()
        }

        override fun search(query: String): List<TranscriptSessionSummary> {
            historyWriter.waitUntilIdle()
            return historyStore.search(query)
        }

        override fun load(id: UUID) = conversations.load(id)

        override fun starredLines(): List<StarredLine> {
            historyWriter.waitUntilIdle()
            return historyStore.starredLines()
        }

        override fun sizeOnDisk() = historyStore.totalSizeOnDisk()

        override fun hasPendingDeletion() = problemAudio.hasPendingDeletion()

        override val lastSaveFailure: String? get() = conversations.lastSaveFailure

        // A conversation deleted is gone from the phone, so the copy last
        // shared as a file goes with it, whichever conversation that was.
        override fun noteDeleteFailure(detail: String) = note("delete failed: $detail")

        override fun delete(id: UUID) {
            conversations.delete(id)
            forgetSharedCopy()
            // The caption screen is drawn on the main thread, at every word.
            onMainThread {
                if (CaptionState.screen.value.recentConversation?.id == id) dismissRecentConversation()
                publish()
            }
        }

        // Her words and the room's sound kept with a marked problem are part
        // of what she asked to delete: the caption lines leave the journal
        // (the rest of it stays) and the clips go.
        override fun deleteAll() {
            // Keep History available for a retry if the journal cannot be cleared.
            deleteMarkedCaptionLines()
            conversations.deleteAll()
            forgetSharedCopy()
            try {
                problemAudio.deleteAll()
            } finally {
                lastRead = null
                onMainThread {
                    dismissRecentConversation()
                    publish()
                }
            }
        }

        // History names from its own thread; the warning is on the caption
        // screen, which the main thread changes at every word.
        override fun rename(id: UUID, title: String) = conversations.rename(id, title).also { onMainThread { refreshSavingTrouble() } }

        // A line still on the caption screen shows the change at once, as on
        // the iPhone, not only once the next caption redraws the screen.
        // History stars from its own thread; the caption screen and its
        // warning are the main thread's, which changes them at every word.
        // The line shows its star as it is now: a star given on the caption
        // screen while History's was written is newer than History's answer.
        override fun toggleStar(sessionID: UUID, segmentID: UUID, to: Boolean?) = conversations.toggleStar(sessionID, segmentID, to).also {
            onMainThread {
                CaptionState.markStarred(segmentID, conversations.isStarred(segmentID))
                refreshSavingTrouble()
            }
        }

        override fun saveWordFix(heard: String, written: String, everyTime: Boolean) = this@CaptionSession.saveWordFix(heard, written, everyTime)

        override fun wordFixes() = settings.current.value.wordFixes

        // Whether the line on screen changed, decided in the one main-thread
        // step that reads and fixes it: History asks from its own thread,
        // and the engine can rewrite the line before the fix gets there.
        override fun fixLine(sessionID: UUID, segmentID: UUID, heard: String, written: String): WordFixResult =
            conversations.fixLineEverywhere(sessionID, segmentID, WordFix(heard, written)) { line, change -> pipeline.correctWord(line, change) != null }

        // History asks on the main thread, and a phone can be slow to write:
        // the switch and the keeping time show at once, and the conversation
        // closed, the settings file and the shared copies are written and
        // deleted off it. Done on it, a slow write froze the screen, and one
        // that stuck could close the app as not responding. Both are the
        // captions' own work, not History's: History leaving meanwhile left
        // the keeping time chosen but the old conversations it said it would
        // delete, and the shared copies, on the phone.
        override fun switchSaving(on: Boolean) {
            val written = conversations.switchSaving(on)
            publish()
            scope.launch(Dispatchers.IO, start = CoroutineStart.ATOMIC) { written() }
        }

        override suspend fun keepFor(retention: HistoryRetention) {
            scope.launch(start = CoroutineStart.UNDISPATCHED) {
                try {
                    val stored = settings.changeInTurn { it.historyRetention = retention }
                    withContext(Dispatchers.IO) { stored() }
                    conversations.deleteExpired()
                    withContext(Dispatchers.IO) { forgetSharedCopy() }
                } catch (cancelled: CancellationException) {
                    throw cancelled
                } catch (error: Exception) {
                    // The session's scope stops the captions on an error;
                    // the keeping time's clean-up is not the captions'.
                    noteUnrelatedError(error)
                }
            }.join()
        }

        override fun opened(id: UUID) = conversations.opened(id)

        override fun doneWith(id: UUID) = conversations.doneWith(id)

        override fun isCurrent(id: UUID) = conversations.isCurrent(id)
    }

    /** Calls through the home computer: by the link the person hands out, or forwarded to it. */
    val callLine: CallLine = callLine ?: HomeCallLine(scope, connector, client = "Ozen ${context.packageManager.getPackageInfo(context.packageName, 0).versionName}, Android ${Build.VERSION.RELEASE}") { callComputer() }

    /**
     * The room's next words begin a moment after a call is over, and the
     * screen that says so still shows the call's last ones. Null until then:
     * the caller's last sentence may still be on its way.
     */
    internal val lastCallWords = MutableStateFlow<List<CaptionLine>?>(null)

    private val callCaptions = CallCaptions(
        scope,
        this.callLine,
        callAudio,
        pipeline,
        settings = ::callSettings,
        speaker = CallTexts::speaker,
        newConversation = { call ->
            lastCallWords.value = if (call == null) callLines(CaptionState.screen.value.lines, calls.lineBefore) else null
            // The end was a moment ago: the caller's last words were waited for.
            val at = if (call == null) (calls.screen.value as? CallScreen.Over)?.at else (this.callLine.phase.value as? CallPhase.Connected)?.since
            conversations.startNew(call?.let(CallTexts::history), at ?: secondsNow())
        },
    )

    /** What the caller hears of this phone's microphone right now. */
    val callMicrophoneOn: StateFlow<Boolean> get() = callCaptions.microphoneIsOn

    /** During a call the microphone sends only silence, so an alarm in the room would go unnoticed. */
    internal val roomIsSilent: StateFlow<Boolean> get() = callCaptions.roomIsSilent

    /** Why [roomIsSilent]: nobody allowed Ozen the microphone, which can be put right during the call. */
    internal val microphoneIsNotAllowed: StateFlow<Boolean> get() = callCaptions.microphoneIsNotAllowed

    internal val linkChange = LinkChange(this.callLine, scope)

    /** When each line's first and latest words came: what follows without a pause is one paragraph on the simple call screen. */
    fun wordTimes(): Map<UUID, Pair<Double, Double>> = pipeline.segments.associate { it.id to (it.startTimestamp to it.lastUpdateTimestamp) }

    /** Allowed in the middle of a call: the service that went without the microphone takes it on. */
    fun microphoneCameInCall() {
        if (calls.screen.value.inCall && microphoneGranted()) ListeningService.startForCall(context)
    }

    internal var otherCallHere: () -> Boolean = { context.getSystemService(AudioManager::class.java).mode != AudioManager.MODE_NORMAL }

    internal val calls: PhoneCalls = PhoneCalls(
        this.callLine,
        scope,
        object : PhoneCalls.Host {
            override val inFront get() = appIsActive
            override val quietHours: Boolean
                get() {
                    val now = System.currentTimeMillis()
                    return settings.current.value.quietHours.isQuiet(now / 1_000.0, utcOffsetAt(now / 1_000.0))
                }
            override val phoneCallHere get() = interruptedBySystem || otherCallHere()

            // Played as an alarm's: the phone on silent in a deaf person's hand still has to buzz.
            override fun buzz(vibration: AlertVibration, rank: SoundEvent.Importance) =
                alertBuzzGuard.play(rank, vibration) { this@CaptionSession.buzz(it, SoundEvent.Importance.Critical) }

            override fun announce(text: String) {
                if (appIsActive && ScreenReader.isOn(context)) this@CaptionSession.announce(text)
            }

            override fun postRing(call: IncomingCall) {
                ringsAway = callNotifications.ring(call)
            }

            override fun postMissed(call: IncomingCall, at: Double) = callNotifications.missed(call, at)

            override fun withdraw() {
                ringsAway = false
                callNotifications.withdraw()
            }

            override fun blinkLight() {
                if (!settings.current.value.flashCameraLight) return
                TorchFlash.pattern(SoundEvent.Importance.Critical, ReducedMotion.isOn())?.let { lightIsForCall = light.run(it, SoundEvent.Importance.High) }
            }

            override fun stopLight() {
                if (lightIsForCall) light.stop()
                lightIsForCall = false
            }

            override fun keepAlive() = ListeningService.startForCall(context).also { if (!it) note("The phone refused the service a call needs") }

            override fun playVoice(on: Boolean): Boolean {
                if (on) callVoice.start(settings.current.value.calls.callerVoice) else callVoice.stop()
                return on && callVoice.aloud
            }

            override fun playAloud(on: Boolean) {
                callVoice.aloud = on
            }

            override fun lineWanted() = callCaptions.settingsChanged()

            override fun callerHears() = callMicrophoneOn.value

            // Words still coming are someone speaking, however faintly.
            override fun nobodySpoke(seconds: Double, since: Double) = pipeline.nobodySpoke(seconds, since) &&
                secondsNow() - (pipeline.segments.lastOrNull()?.lastUpdateTimestamp ?: 0.0) >= seconds

            override val simple get() = settings.current.value.calls.usesSimpleScreen

            override fun newestLine() = CaptionState.screen.value.lines.lastOrNull()?.id
        },
    )

    private val callNotifications by lazy { CallNotifications(context) }

    /** The camera light blinks for a call, and not for a sound that has taken it over since. */
    private var lightIsForCall = false

    /** The phone itself is ringing for a call, as loud as any telephone. */
    private var ringsAway = false

    private fun callSettings(): AppSettings = settings.current.value.let { saved ->
        if (!saved.calls.takesCalls || calls.wanted) saved else saved.copy().apply { calls = calls.copy(takesCalls = false) }
    }

    private suspend fun callComputer(): CallComputer? {
        val current = settings.current.value
        if (current.homeServerAddress.isBlank()) return null
        val code = withContext(Dispatchers.IO) { homeServerCode.readFor(current) } ?: return null
        return CallComputer(current.homeServerAddress, current.homeServerCertificatePin, code, current.calls.nameShownToCallers)
    }

    /** Calls follow the settings, the screen and the listening service: with them off this does nothing at all. */
    internal fun callsMayHaveChanged() {
        val takes = settings.current.value.calls.takesCalls
        if (!takes && !calls.wanted) return
        calls.update(takes, canRing = appIsActive || ListeningService.running)
    }

    fun changeCalls(edit: (CallSettings) -> CallSettings) = settings.change { it.calls = edit(it.calls) }

    private fun forgetSharedCopy() {
        File(context.cacheDir, SHARED_FOLDER).deleteRecursively()
    }

    /** Whether Ozen may use the microphone now; replaced by device tests, since revoking it for real ends the test's own process. */
    internal var microphoneGranted: () -> Boolean = { context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED }

    init {
        (audio as? AndroidAudioCapture)?.onPhoneSoundStopped = { CaptionState.phoneSoundStopped(true) }
        (audio as? AndroidAudioCapture)?.onInterruption = { active ->
            interruptedBySystem = active
            if (active) replies.callChanged(began = true)
            pipeline.systemInterruptionChanged(active)
            if (!active) replies.callChanged(began = false)
            publish()
        }
        // The announcer gets each phase as it comes, and before a phrase
        // still being spoken pauses the captions. That pause lands here at
        // once as Paused; reading the pipeline's phase afterwards meant
        // "Captions are ready" (or "are back") was never said. Progress
        // goes to it too: a download that waited for Wi-Fi begins as a
        // step of the preparation, which the pipeline reports only there.
        val phaseChanges = CaptionPhaseChanges(
            replies,
            stopAnnouncer,
            appIsActive = { appIsActive },
            seconds = { SystemClock.elapsedRealtime() / 1000.0 },
            changed = {
                if (it.isListening || pipeline.isListeningForSoundsOnly) notifier.withdraw(ListeningRestart.IDENTIFIER)
                captionsBusy.value = it.isListening || it.isTransitioning
                saveSoundsOnlyChoice()
                conversations.listeningChanged()
            },
            publish = ::publish,
            say = ::announceStopOrReturn,
        )
        voice.onReconnect = ::backgroundStateChanged
        pipeline.onWaitingModelLoading = ::backgroundStateChanged
        pipeline.onPhaseChange = {
            phaseChanges.phaseChanged(it)
            backgroundStateChanged()
            if ((it as? PipelinePhase.Failed)?.reason?.engineUnavailability?.kind == EngineUnavailability.Kind.HomeServerUnreachable) refreshBackup()
        }
        pipeline.onSoundAlertsAvailabilityChange = {
            val stopped = stoppedCause()
            CaptionState.soundAlertsNotWorking(
                pipeline.soundAlertsNotWorking, pipeline.soundAlertsMicrophoneSilent,
                stopped = (stopped as? StoppedCaptionsNotice.Cause.Failed)?.soundAlertsStopped == true,
            )
            checkCaptionsStillRunning(stopped)
        }
        pipeline.onPreparationProgress = phaseChanges::preparationProgressed
        pipeline.onCaptionsChanged = ::publish
        pipeline.onLineSplit = conversations::lineSplit
        pipeline.onPrivateLine = conversations::excludeFromHistory
        pipeline.onInputsChanged = ::publishInputs
        pipeline.onNetworkChanged = {
            publish()
            callsMayHaveChanged()
        }
        pipeline.onKeywordHits = ::wordsHeard
        pipeline.onSoundAlert = ::soundHeard
        replies.onSpeaking = CaptionState::speaking
        replies.onSound = { callVoice.phoneSpeaks = it }
        pipeline.onEvent = { journal.append(it.description, it.at) }
        val started = settings.current.value
        started.speakerProfiles.forEach(pipeline::enroll)
        pipeline.setSpeakerProfiles(started.speakerProfiles)
        note("APP STARTED: ${appVersion()} Android ${Build.VERSION.RELEASE} engine ${started.engine.rawValue} model ${started.modelDescription(started.engine) ?: "-"} ${deviceState()}")
        scope.launch { combine(settings.current, settings.saveFailed, settings.settingsUnreadable, settings.savesThatWorked, settings.settingsWereReset) { _, _, _, _, _ -> }.collect { refreshSavingTrouble() } }
        scope.launch { settings.takenUp.collect(::settingsTakenUp) }
        scope.launch {
            settings.current.map { listOf(it.calls, it.homeServerAddress, it.homeServerCertificatePin, it.homeServerCodeId) }.distinctUntilChanged().collect { callsMayHaveChanged() }
        }
        scope.launch {
            settings.current.map { it.flashCameraLight }.distinctUntilChanged().collect { on ->
                CameraLight.watch(context.applicationContext, on) { light.stop() }
                if (!on) light.stop()
            }
        }
        context.registerReceiver(batteryReadings, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        context.registerReceiver(batterySaving, IntentFilter(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED))
        context.registerReceiver(screenWatch, IntentFilter(Intent.ACTION_SCREEN_ON).apply { addAction(Intent.ACTION_SCREEN_OFF) })
        screenOn = power.isInteractive
        tellWatched()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) watchHeat()
        loadRecentConversation()
    }

    /** Android tells a new listener the heat as it is; only a change is noted. */
    @RequiresApi(Build.VERSION_CODES.Q)
    private fun watchHeat() {
        val now = power.currentThermalStatus
        heatNow = deviceHeat(now)
        val listener = HeatListener(now) { status ->
            heatNow = deviceHeat(status)
            note("heat: ${deviceState()}")
        }
        power.addThermalStatusListener(context.mainExecutor, listener)
        heat = listener
    }

    /**
     * Looks for a conversation cut off moments ago, as the iPhone does as
     * it opens: Android can close the app mid-conversation too. Found
     * after she took the offer away or another was put up meanwhile, it
     * is dropped.
     */
    fun loadRecentConversation(now: Double = System.currentTimeMillis() / 1_000.0) {
        val before = CaptionState.screen.value.recentConversation
        scope.launch {
            val summaries = withContext(Dispatchers.IO) { historyStore.summariesModifiedSince(RecentConversation.oldestQualifyingSave(now)) }
            val found = RecentConversation.resumable(summaries.filterNot { conversations.isCurrent(it.id) }, now)
            if (CaptionState.screen.value.recentConversation == before) CaptionState.recentConversation(found)
        }
    }

    fun dismissRecentConversation() = CaptionState.recentConversation(null)

    internal val modelDirectory: File get() = modelFolder

    internal fun captionsActive(): Boolean = pipeline.mayLoadModels

    private val recordingHandover = CaptionsHandover()

    /**
     * Running captions are paused, and a start still loading or waiting for a retry is stopped; both come back by [giveCaptionsBack].
     * The recording is read from a file, so sound alerts that were on keep listening meanwhile with the speech model let go.
     * A night of sounds only is left running as it is.
     */
    internal fun stopCaptionsForRecording() {
        val handedOver = recordingHandover.begin(pipeline.phase, pipeline.isRecoveringByItself)
        replies.userTookControl()
        if (!pipeline.soundsOnlyChosen) pipeline.stopFromNotification()
        pipeline.releaseModels()
        if (handedOver && chosenSettings().soundAlerts.isEnabled) {
            scope.launch(start = CoroutineStart.UNDISPATCHED) { pipeline.listenForSoundsOnly(chosenSettings()) }
        }
    }

    /** The user took the captions over (stopped, paused or started them): they are no longer ours to give back. */
    private fun dropRecordingHandover() {
        if (recordingHandover.cancel()) {
            saveSoundsOnlyChoice()
            publish()
        }
    }

    /** Sounds kept only while a recording is transcribed are not her night choice: after the app is ended, captions are what she wants back. */
    private fun saveSoundsOnlyChoice() {
        val chosen = SoundsOnlyChoice.toSave(
            chosen = pipeline.soundsOnlyChosen,
            handedOver = recordingHandover.pausedHere,
            stoppedByItself = pipeline.soundsOnlyStoppedByItself,
            waitingForCall = pipeline.soundsOnlyWaitsForCall,
        ) ?: return
        if (soundsOnlyChoice.chosen != chosen) soundsOnlyChoice.chosen = chosen
    }

    /** The recording is over or its screen was left: captions paused for it carry on, others are not started. */
    internal fun giveCaptionsBack() {
        if (recordingHandover.end(pipeline.phase)) listen()
    }

    internal suspend fun holdCaptionsForRecording() = withContext(Dispatchers.Main.immediate) { pipeline.beginRecordingTranscription() }

    internal suspend fun waitOutCaptionsLoad() = withContext(Dispatchers.Main.immediate) { pipeline.waitOutAbandonedLoad() }

    internal suspend fun recordingTranscriptionDone() =
        withContext(NonCancellable + Dispatchers.Main.immediate) {
            pipeline.endRecordingTranscription()
            giveCaptionsBack()
        }

    /** A transcribed recording goes into History like a conversation, unless the reader has turned saving off. */
    internal fun saveRecording(record: TranscriptSessionRecord): HistorySave = conversations.saveRecording(record)

    internal fun microphoneAnswered(request: Int?, granted: Boolean, soundsOnly: Boolean, start: (Boolean) -> Unit): String? {
        if (request != choices) return null
        if (!granted) return microphoneDenied(soundsOnly)
        start(soundsOnly)
        return null
    }

    internal fun microphoneDenied(soundsOnly: Boolean): String? {
        if (!soundsOnly) {
            listen()
            return null
        }
        soundsOnlyComingBack = false
        soundsDeniedAfterChoice = choices
        return tr("התראות על צלילים", "Sound alerts") + " · " + tr("אין גישה למיקרופון", "No microphone access")
    }

    /** For the night: captions stop and the speech model is let go, while sound alerts keep listening. */
    fun listenForSoundsOnly() {
        val comingBack = soundsOnlyComingBack
        soundsOnlyComingBack = false
        forgetHandPause()
        restartRefused = false
        refusalCard.captionsStarted()
        CaptionState.startRefused(false)
        replies.userTookControl()
        dropRecordingHandover()
        choices += 1
        postSoundsOnly(broughtBack = comingBack)
    }

    private fun postSoundsOnly(broughtBack: Boolean) {
        val asked = choices
        scope.launch {
            if (asked != choices || (broughtBack && !soundsOnlyChoice.chosen)) return@launch
            pipeline.listenForSoundsOnly(chosenSettings(), broughtBack = broughtBack)
        }
    }

    /** [afterRestart]: the phone started the service again after ending the app; a night of sounds only comes back as that. */
    fun listen(afterRestart: Boolean = false) {
        // A start while a recording is being transcribed would load a second model; captions paused for it come back when it ends.
        if (recordingHandover.pausedHere && pipeline.isTranscribingRecording) return
        soundsOnlyComingBack = false
        forgetHandPause()
        dropRecordingHandover()
        restartRefused = false
        refusalCard.captionsStarted()
        CaptionState.startRefused(false)
        replies.userTookControl()
        if (ServiceRestart.soundsOnlyAfterRestart(afterRestart, soundsOnlyChoice.chosen)) {
            postSoundsOnly(broughtBack = true)
            return
        }
        choices += 1
        if (pipeline.isTranscribingRecording && recordingHandover.holdStart(pipeline.phase)) {
            publish()
            return
        }
        val asked = choices
        scope.launch {
            // "Try again" takes the card away while its model may still be
            // checked: a damaged file opened then ends the app once more.
            removeDamagedAfterCrash()
            if (asked != choices) return@launch
            val current = chosenSettings()
            when (pipeline.phase) {
                PipelinePhase.Idle -> pipeline.start(current)
                PipelinePhase.Paused -> pipeline.resume(current)
                is PipelinePhase.Failed -> pipeline.retryAfterTap(current)
                else -> Unit
            }
        }
    }

    /** Counts what she chose: a start that waited for the model check gives way to a pause, a stop or another start since. */
    internal var choices = 0
        private set

    fun pause() {
        choices += 1
        dropRecordingHandover()
        light.stop()
        replies.userTookControl()
        pipeline.pause()
    }

    fun stopFromNotification() {
        choices += 1
        light.stop()
        replies.userTookControl()
        // Stopped first: letting go of the hand-over before would save the temporary sounds-only as her night choice.
        pipeline.stopFromNotification()
        dropRecordingHandover()
    }

    /**
     * Settings' "Try it" for the camera light: a few seconds of the door's
     * rhythm, whether or not captions are running. [refused] runs on the
     * main thread when the light could not be turned on.
     */
    fun tryCameraLight(refused: () -> Unit) {
        light.run(TorchFlash.sample(ReducedMotion.isOn()), SoundEvent.Importance.High) { scope.launch { refused() } }
    }

    /** The listening service ended: a blinking light goes dark with it. */
    fun stopCameraLight() = light.stop()

    /**
     * Settings' and the caption screen's "Clear captions from the screen":
     * the conversation so far is saved first. When the question before this
     * promised the lines stay in History ([keepingHistory]), they go once
     * that save is in; if it fails they stay on screen and [askAgain] asks
     * the question again, as on the iPhone, now saying saving isn't working.
     * What the question said counts, not how saving stands now: an autosave
     * failing while it was open otherwise let the lines go unsaved under the
     * promise. The main thread draws the captions and does not wait for the
     * save: on a phone slow to write they froze until it was in.
     */
    fun clearCaptions(keepingHistory: Boolean = false, askAgain: () -> Unit = {}) {
        val clearedNow = conversations.clear(
            keepingHistory,
            answered = { cleared ->
                if (cleared) {
                    captionsCleared()
                } else {
                    publish()
                    askAgain()
                }
            },
            clearLines = pipeline::clearTranscript,
        )
        if (clearedNow) captionsCleared()
    }

    private fun captionsCleared() {
        dismissRecentConversation()
        publish()
    }

    /**
     * Settings' "Show the initial walkthrough again", as on the iPhone:
     * captions stop (the conversation so far is kept) rather than keep the
     * microphone open behind a screen that isn't showing them, and the
     * walkthrough's end starts them again, as on the first run.
     */
    fun showWalkthroughAgain() {
        if (!pipeline.isOff) {
            replies.userTookControl()
            pipeline.stop()
        }
        settings.change { it.hasCompletedOnboarding = false }
        forgetHandPause()
        launchHandled = false
    }

    val isSpeaking: Boolean get() = replies.isSpeaking

    fun canAskToRepeat() = calls.typedGoesToCaller || replies.canSay(SpokenReplies.REPEAT_REQUEST)

    fun askToRepeat(): Boolean = if (calls.typedGoesToCaller) calls.say(SpokenReplies.REPEAT_REQUEST, calls.screen.value.callId) else replies.askToRepeat(settings.current.value.speechRate)

    fun canSay(text: String) = if (calls.typedGoesToCaller) text.trim().length in 1..CallTexts.LONGEST_MESSAGE else replies.canSay(text)

    /** Back from the phone's settings a voice may have been added or removed, as the iPhone looks again. */
    fun refreshVoice() = voice.refreshVoice()

    /**
     * [toCall] is the call by link whose caller the tapped button was for,
     * null for one that speaks here. A call that began or ended since the
     * button was drawn makes it do nothing: what was meant for the caller is
     * not said in the room, nor the other way round.
     */
    fun speak(text: String, toCall: String? = null): Boolean = when {
        toCall != null -> calls.say(text, toCall)
        calls.typedGoesToCaller -> false
        else -> replies.speak(text, settings.current.value.speechRate)
    }

    fun stopSpeaking() = replies.stop()

    val replyNotSpoken get() = replies.notSpoken

    fun speakReplyAgain() = replies.speakAgain()

    fun dismissReplyNotSpoken() = replies.dismissNotSpoken()

    fun addQuickPhrase(phrase: String) {
        settings.change { it.quickPhrases = QuickPhrases.adding(phrase, it.quickPhrases, Localization.language) }
    }

    fun removeQuickPhrase(phrase: String) {
        settings.change { it.quickPhrases = QuickPhrases.removing(phrase, it.quickPhrases, Localization.language) }
    }

    fun restoreQuickPhrase(phrase: String, at: Int) {
        settings.change { it.quickPhrases = QuickPhrases.restoring(phrase, at, it.quickPhrases, Localization.language) }
    }

    fun moveQuickPhrase(phrase: String, by: Int) {
        settings.change { it.quickPhrases = QuickPhrases.moving(phrase, by, it.quickPhrases, Localization.language) }
    }

    fun restoreQuickPhrases() {
        settings.change { it.quickPhrases = AppSettings.defaultQuickPhrases(Localization.language) }
    }

    /** Android says memory is short; [outOfSight] when no screen of the app is showing, and the app is next in line to be ended. */
    fun memoryShort(footprintBytes: Long, outOfSight: Boolean = false, severity: MemorySeverity = MemorySeverity.Low) {
        pipeline.handleMemoryWarning(footprintBytes, pausedForSpeech = replies.holdsCaptionsForAPhrase, severity = severity)
        if (outOfSight) settings.waitForWrites()
        conversations.memoryShort(outOfSight)
    }

    fun close() {
        runCatching { context.unregisterReceiver(batteryReadings) }
        runCatching { context.unregisterReceiver(batterySaving) }
        runCatching { context.unregisterReceiver(screenWatch) }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            (heat as? HeatListener)?.let {
                it.changed = null
                power.removeThermalStatusListener(it)
            }
        }
        callLine.close()
        callVoice.stop()
        pipeline.close()
        // Captions stopping hand their conversation to the writer without
        // waiting: a session closed has it written.
        historyWriter.waitUntilIdle()
        network.close()
        voice.shutdown()
        scope.cancel()
        CameraLight.watch(context.applicationContext, false) {}
        lightScope.cancel()
        otherAppNotice.cancel()
        retryAwake.keepAwake(null)
        downloadAwake.keepAwake(null)
    }

    fun settingsChanged() = settingsRestart.request()

    /**
     * The saved settings came back once their file could be read, with this
     * session's changes ([SettingsHolder.takenUp]); [before] are the ones in
     * use until then. As at launch, the saved voices are listened for and
     * the sound alerts apply, paused or not, and running captions start again
     * on the person's own language and engine, once also when the change
     * being saved restarts them.
     */
    private fun settingsTakenUp(before: AppSettings) {
        pipeline.settingsTakenUp(settings.current.value, before)
        settingsChanged()
    }

    fun phoneModelChosen() {
        scope.launch {
            if (BackupModel.appliesTo(settings.current.value.engine)) refreshBackup()
            when (pipeline.phase) {
                PipelinePhase.Idle -> Unit
                PipelinePhase.Paused -> pipeline.settingsChangedWhilePaused()
                else -> settings.current.value.let { pipeline.phoneModelChanged(it.whisperModelVariant, it.phoneModelFile) { chosenSettings() } }
            }
        }
    }

    /**
     * Posts or takes away the "captions stopped" notice, as the iPhone does:
     * with the phone put away, a stop nothing will undo also stops the
     * alerts, and a dark screen says nothing of it. Android has no word of
     * a call that ended without giving the microphone back.
     */
    private fun checkCaptionsStillRunning(cause: StoppedCaptionsNotice.Cause? = stoppedCause()) {
        // Asked only when the answer counts: at every word it was a call into
        // the system on Android 8 to 10, for a refused restart that is rare.
        val microphone = restartRefused && appIsActive && microphoneGranted()
        stoppedCaptions.update(cause, ServiceRestart.screenSaysCaptionsAreOff(appIsActive, restartRefused, microphone), settings.current.value.notifyWhenInBackground, pipeline.soundAlertsMeantToRun)?.let(::applyNoticeUpdate)
    }

    private fun applyNoticeUpdate(update: StoppedCaptionsNotice.Update) {
        when (update) {
            is StoppedCaptionsNotice.Update.Post -> {
                otherAppNotice.cancel()
                if (!postGuarded(update.content)) stoppedCaptions.postFailed()
            }
            is StoppedCaptionsNotice.Update.Withdraw -> {
                otherAppNotice.cancel()
                notifier.withdraw(update.identifier)
            }
            is StoppedCaptionsNotice.Update.Schedule -> {
                otherAppNotice.cancel()
                otherAppNotice.schedule(update.afterSeconds) {
                    if (!postGuarded(update.content)) stoppedCaptions.postFailed()
                }
            }
            is StoppedCaptionsNotice.Update.Cancel -> {
                otherAppNotice.cancel()
                notifier.withdraw(update.identifier)
            }
            is StoppedCaptionsNotice.Update.Revise -> {
                if (!notifier.revise(update.content)) stoppedCaptions.postFailed()
            }
            is StoppedCaptionsNotice.Update.Realert -> {
                val delivery = notifier.realert(update.content)
                delivery.buzz?.let { pipeline.ignoreSounds(it) }
                if (!delivery.posted) stoppedCaptions.postFailed()
            }
            is StoppedCaptionsNotice.Update.Replace -> {
                applyNoticeUpdate(update.old)
                applyNoticeUpdate(update.new)
            }
        }
    }

    private fun postGuarded(content: AlertNotificationContent): Boolean =
        notifier.deliver(content).ignoringBuzz(pipeline::ignoreSounds)

    /** Waits out the minute before telling her another app has the microphone. */
    private val otherAppNotice = DelayedPost(scope, KeptAwake.of(context, "ozen:away-notice"))

    private fun stoppedCause(): StoppedCaptionsNotice.Cause? =
        if (restartRefused) {
            if (microphoneGranted()) StoppedCaptionsNotice.Cause.EndedByPhone else StoppedCaptionsNotice.Cause.Failed(microphoneTakenAway())
        } else {
            val interrupted = interruptedBySystem || pipeline.isWaitingOnOtherApp
            StoppedCaptionsNotice.cause(
                pipeline.phase,
                pipeline.isRecoveringByItself,
                interrupted,
                callEndedDuringInterruption = false,
                soundsOnlyStopped = pipeline.soundsOnlyStoppedByItself,
                // Only an interruption asks whether it is a call: the phone's
                // audio mode is a call into the system, twice at every word.
                interruptedByCall = interrupted && (audio as? AndroidAudioCapture)?.callInProgress == true,
                soundsOnlyChosen = pipeline.soundsOnlyChosen,
                soundAlertsNotWorking = pipeline.soundAlertsNotWorking,
                soundAlertsMicrophoneSilent = pipeline.soundAlertsMicrophoneSilent,
                soundAlertsEnabled = settings.current.value.soundAlerts.isEnabled,
                listeningForSoundsOnly = pipeline.isListeningForSoundsOnly,
                engine = pipeline.activeEngineKind,
                spokenLanguage = (pipeline.activeSettings ?: chosenSettings()).spokenLanguage,
                homeServerAddress = (pipeline.activeSettings ?: chosenSettings()).homeServerAddress,
            )
        }

    /**
     * Captions that Android ended with the app could not be started again;
     * she is told, the journal says why. Opening the app shows her what
     * happened, so the notice has done its job.
     */
    private var restartRefused = false

    private fun microphoneTakenAway() = PipelineFailure(PipelineFailure.Kind.MicrophonePermissionDenied, "the microphone permission was turned off while the app was ended")

    /** The refused restart was because the microphone permission is gone: the screen says so when she comes back. */
    private var microphoneGoneAtRestart = false

    /**
     * Starting once with the permission gone puts the red screen up. The
     * refusal stays the reported stop until that start has failed, so the
     * notice that already told her is not told again when she leaves.
     */
    private fun showMicrophoneGone() {
        microphoneGoneAtRestart = false
        scope.launch {
            if (pipeline.phase == PipelinePhase.Idle && !microphoneGranted()) pipeline.start(chosenSettings())
            restartRefused = false
            checkCaptionsStillRunning()
        }
    }

    /**
     * The phone started the listening service again after ending the app.
     * Whether captions may start is [ServiceRestart]'s call; when they may
     * not, the stopped-captions notice says so. Captions paused by hand
     * stay stopped without a notice, and the pause is kept: only the
     * person starts them again.
     */
    fun resumeAfterRestart(): Boolean {
        // No screen has opened in this process to set the app's language, and
        // everything said from here on, notices included, would come out in
        // the default one.
        StartCaptionsRequest.applyAppLanguage(settings)
        note("Captions restarted by the phone after the app was ended")
        val paused = handPause.holds(System.currentTimeMillis())
        if (!paused) tellListeningCut()
        if (ServiceRestart.shouldListen(systemRestart = true, mayStartCaptions = mayStartCaptions(), soundsOnly = soundsOnlyChoice.chosen, pausedByHand = paused)) return true
        if (paused) {
            note("Captions not started again: they were paused by hand")
            return false
        }
        note("Captions not started again: the app was ended while it set up the model")
        // Starting up took the marker. Android may end this process again
        // before she opens Ozen, and the next start must still know the
        // model didn't load, or it would load it again in front of her.
        loadMarker.begin((loadCrash.showing.value?.crashed ?: settings.current.value.phoneModel).file)
        tellRestartRefused()
        return false
    }

    /** The system refused the listening service its foreground status; captions are not started. */
    fun foregroundRefused(error: Exception) {
        note("The phone refused the listening service a foreground start: ${error.javaClass.simpleName}")
        tellRestartRefused()
    }

    private val refusalCard = RefusalCard()

    private fun tellRestartRefused() {
        restartRefused = true
        refusalCard.refused(appIsActive, microphoneGranted())
        CaptionState.startRefused(refusalCard.shown)
        microphoneGoneAtRestart = !microphoneGranted()
        // With the microphone gone the red screen says it. Otherwise nothing on
        // screen does: the refusal stays, and the notice comes at once.
        if (appIsActive && microphoneGoneAtRestart) showMicrophoneGone()
        checkCaptionsStillRunning()
    }

    private fun publish() {
        // Worked out once for the record and the notice: during an
        // interruption it asks the system for the phone's audio mode, and
        // this runs at every word.
        val stopped = stoppedCause()
        // Kept through whatever comes back by itself (a retry, waiting for
        // Wi-Fi), ended by what the stopped-captions notice reports.
        listeningRecord.phaseChanged(pipeline.phase, stopped = stopped, soundsOnly = pipeline.soundsOnlyShown)
        checkCaptionsStillRunning(stopped)
        NightStartCheck.latch.nightStart(NightStartCheck.isNightStart(pipeline.soundsOnlyShown, recordingHandover.pausedHere))
        val transcribing = pipeline.activeSettings.takeIf { pipeline.isCoveringForCloud } ?: chosenSettings()
        askBuiltInLanguagesWhenWaiting()
        val handOvers = pipeline.builtInHandOvers
        if (handOvers > handOversSeen) {
            handOversSeen = handOvers
            modelReadyShownUntil = SystemClock.elapsedRealtime() + MODEL_READY_SHOWN_MILLIS
            modelReadyLine?.cancel()
            modelReadyLine = scope.launch {
                delay(MODEL_READY_SHOWN_MILLIS)
                publish()
            }
            if (appIsActive && ScreenReader.isOn(context)) announce(tr("המודל מוכן, הכתוביות ממשיכות איתו", "The model is ready, captions continue with it"))
        }
        CaptionState.show(
            phase = pipeline.phase,
            engine = pipeline.activeEngineKind,
            interruptedBySystem = interruptedBySystem,
            scheduledRetry = pipeline.scheduledRetry,
            segments = pipeline.segments,
            listeningStartedAt = pipeline.listeningStartedAt,
            scoringEngine = transcribing.engine,
            scoringModel = transcribing.whisperModelVariant,
            starred = conversations::isStarred,
            conversation = conversations::savedConversation,
            keywordHits = pipeline.keywordHitSegmentIDs,
            recentlyHeard = pipeline.keywordHits,
            languageCode = transcribing.languageCode,
            speakerName = pipeline::displayName,
            downloadSecondsRemaining = pipeline.downloadSecondsRemaining,
            pausedForSpeech = replies.holdsCaptions && pipeline.phase == PipelinePhase.Paused,
            pausedForRecording = recordingHandover.pausedHere && (pipeline.phase == PipelinePhase.Paused || pipeline.phase == PipelinePhase.Idle),
            startsAgainAfterRecording = recordingHandover.pausedHere && pipeline.phase == PipelinePhase.Idle,
            soundAlertsPaused = PhasePresentation.soundAlertsPausedForRecording(settings.current.value.soundAlerts.isEnabled, pipeline.isListeningForSoundsOnly),
            coveringForCloud = pipeline.isCoveringForCloud,
            coveredEngine = chosenSettings().engine,
            coverReason = pipeline.coverReason,
            coverDetail = pipeline.coverDetail,
            offerBackup = offersBackup(),
            network = pipeline.networkConditions,
            soundsOnly = pipeline.soundsOnlyShown,
            soundsOnlyStartingAgain = pipeline.soundsOnlyStartingAgain,
            soundAlertsStopped = (stopped as? StoppedCaptionsNotice.Cause.Failed)?.soundAlertsStopped == true,
            builtInOffered = builtInWhileWaitingOffer == BuiltInWhileWaiting.Offer.BuiltInOrCellularDownload,
            modelGettingReady = pipeline.waitingModelGettingReady,
            modelJustReady = SystemClock.elapsedRealtime() < modelReadyShownUntil,
            coveredByStarterModel = pipeline.coversWithStarter,
            spokenLanguage = transcribing.spokenLanguage,
        )
        refreshSavingTrouble()
        announceNewLines(transcribing)
        if (batteryWatch.listeningChanged(microphoneOn)) context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))?.let(::readBattery)
    }

    /**
     * Captions that stopped by themselves, their return, and the end of a
     * long preparation, said to TalkBack as on the iPhone: a reader who
     * can't see the status line would keep waiting for words that never
     * come. Said only with a caption screen in front; a stop or a "ready"
     * that happened away is said on the way back (see [screenStarted]).
     */
    private fun announceStopOrReturn(event: CaptionsStopAnnouncer.Event, phase: PipelinePhase) {
        val text = when (event) {
            CaptionsStopAnnouncer.Event.Stopped -> stoppedText(phase)
            CaptionsStopAnnouncer.Event.Back -> tr("הכתוביות חזרו", "Captions are back")
            CaptionsStopAnnouncer.Event.Ready -> tr("הכתוביות מוכנות", "Captions are ready")
            CaptionsStopAnnouncer.Event.DownloadStarted -> tr("מורידים את מודל הדיבור", "Downloading the language model")
        }
        if (appIsActive && ScreenReader.isOn(context)) announce(text)
    }

    private fun stoppedText(phase: PipelinePhase): String {
        val status = PhasePresentation(phase, pipeline.activeEngineKind, interruptedBySystem, pipeline.scheduledRetry, spokenLanguage = chosenSettings().spokenLanguage)
        val warning = (stoppedCause() as? StoppedCaptionsNotice.Cause.Failed)?.soundAlertsStopped == true
        return CaptionsStopAnnouncer.stoppedText(status.title, status.withSoundWarning(warning).detail)
    }

    private val microphoneOn: Boolean get() = BatteryAdvisor.watches(pipeline.phase, pipeline.soundsOnlyChosen) && (pipeline.phase.isListening || microphoneGranted())

    private fun readBattery(intent: Intent) {
        val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
        val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, 100)
        val pluggedIn = intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) != 0
        CaptionState.onCharger(pluggedIn)
        batteryWatch.reading(
            level = level.takeIf { it >= 0 && scale > 0 }?.let { it.toFloat() / scale },
            pluggedIn = pluggedIn,
            listening = microphoneOn,
        )
    }

    /** On screen the banner says so with a buzz; with the app away it becomes a notification, as on the iPhone. */
    fun batteryWarningRaised(warning: BatteryWarning) {
        if (appIsActive) {
            guardedBuzz(SoundEvent.Importance.Low, BATTERY_BUZZ)
        } else if (settings.current.value.notifyWhenInBackground) {
            postGuarded(warning.notificationContent)
        }
    }

    fun dismissBatteryWarning() = batteryWatch.dismiss()

    /**
     * Finished lines reach TalkBack (speech or a braille display) by
     * themselves while the captions are in front, as VoiceOver gets them
     * on the iPhone. Lines that finish while it is off, or the setting is,
     * are skipped for good, so turning either on later doesn't read out
     * the backlog.
     */
    private fun announceNewLines(transcribing: AppSettings) {
        val segments = pipeline.segments
        val display = settings.current.value.display
        if (!appIsActive || !display.announceNewLines || !ScreenReader.isOn(context)) {
            announcer.skipLinesSoFar(segments)
            return
        }
        val pieces = announcer.announcementPieces(
            segments,
            speakerName = { if (display.showSpeakerNames && it.speakerClusterID != null) pipeline.displayName(it) else null },
            isUncertain = { display.markUncertainLines && CaptionConfidence.isUncertain(it, transcribing.engine, transcribing.whisperModelVariant) },
        ) ?: return
        announce(CaptionSpeechText.announcement(pieces, transcribing.languageCode))
    }

    /**
     * Her choice in the picker, kept for next time even when the phone
     * refuses to switch now; false when it refused.
     */
    fun selectInput(uid: String): Boolean {
        val switched = pipeline.selectInput(uid)
        if (!PhoneSound.isPhoneSound(uid)) settings.change { it.preferredInputUID = uid }
        if (switched) CaptionState.phoneSoundStopped(false)
        return switched
    }

    /** True while the phone's own sound is what the captions hear. */
    val phoneSoundOn: Boolean get() = pipeline.selectedInputUID == PhoneSound.UID

    /** The system's sharing was agreed to: [projection] lets the captions hear the phone's own sound. */
    fun usePhoneSound(projection: MediaProjection) {
        val capture = audio as? AndroidAudioCapture ?: return projection.stop()
        CaptionState.phoneSoundStopped(false)
        capture.startPhoneSound(projection)
    }

    /** Android would not hand the sharing over: the microphone stays, and the screen says so as a stop does. */
    fun phoneSoundRefused() = CaptionState.phoneSoundStopped(true)

    /** The captions stopped or the app is closing: back to the microphone, nothing said. */
    fun endPhoneSound() {
        (audio as? AndroidAudioCapture)?.endPhoneSound()
    }

    fun dismissPhoneSoundStopped() = CaptionState.phoneSoundStopped(false)

    /** Asks the phone again which microphones there are: "I just plugged it in". */
    fun refreshInputs() = pipeline.refreshInputs()

    fun dismissMicrophoneDrop() = pipeline.dismissMicrophoneDrop()

    fun dismissRoutedElsewhere() = pipeline.dismissRoutedElsewhere()

    /** The Settings switch: models may download over cellular data, and one waiting for Wi-Fi starts now. */
    fun allowCellularModelDownload(allowed: Boolean) {
        settings.change { it.allowCellularModelDownload = allowed }
        if (allowed) phoneModels.cellularDownloadsEnabled()
        scope.launch { pipeline.setAllowCellularModelDownload(allowed) }
    }

    /** "Download now" while the model waits for Wi-Fi: this session's model may use cellular data. */
    fun approveCellularDownload() {
        scope.launch { pipeline.approveCellularDownload() }
    }

    /**
     * What captions run with. A saved "appleSpeech" (an iPhone's settings)
     * is the phone's model on Android, as Settings shows it: the phone's
     * built-in recognizer only ever stands in while that model waits for
     * Wi-Fi, never as the chosen engine.
     */
    private fun replyRoute(): SpeakingOutput.Kind {
        val audio = context.getSystemService(AudioManager::class.java) ?: return SpeakingOutput.Kind.PhoneSpeaker
        return ReplySettle.routeKind(
            playing = SpeakerChoice.playing(audio)?.map { it.kind },
            connected = SpeakerChoice.outputs(audio).map { it.kind },
        )
    }

    private fun bufferLatencyMillis(): Int? {
        val audio = context.getSystemService(AudioManager::class.java) ?: return null
        val frames = audio.getProperty(AudioManager.PROPERTY_OUTPUT_FRAMES_PER_BUFFER)?.toIntOrNull() ?: return null
        val rate = audio.getProperty(AudioManager.PROPERTY_OUTPUT_SAMPLE_RATE)?.toIntOrNull() ?: return null
        return if (frames > 0 && rate > 0) (frames * 1_000L / rate).toInt() else null
    }

    private fun chosenSettings(): AppSettings = settings.current.value.let { saved ->
        if (saved.engine == TranscriptionEngineKind.AppleSpeech) saved.copy().apply { engine = TranscriptionEngineKind.WhisperKit } else saved
    }

    /**
     * The phone's own recognizer, on the phone alone (see `BuiltInSpeechEngine`):
     * the languages it has installed, and the engine over it, null below
     * Android 13.
     */
    private suspend fun builtInLanguages(): List<String>? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) BuiltInSpeechEngine.installedLanguages(context) else null

    /** Device tests put an engine in place of the phone's recognizer, which an emulator lacks. */
    internal var builtInEngineOverride: (() -> TranscriptionEngine)? = null

    private fun builtInEngine(): TranscriptionEngine? =
        builtInEngineOverride?.invoke()
            ?: if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) BuiltInSpeechEngine(context, builtInRefusal) else null

    private val builtInRefusal = BuiltInRefusal()
    private var builtInInstalled: List<String>? = null
    private var builtInAsking: Job? = null
    private var builtInAskedForWait = false
    private var handOversSeen = 0
    private var modelReadyShownUntil = 0L
    private var modelReadyLine: Job? = null

    // Asked afresh at each wait for Wi-Fi: a language installed on the
    // phone meanwhile is offered the next time.
    private fun askBuiltInLanguagesWhenWaiting() {
        val waiting = pipeline.phase.failure?.engineUnavailability?.kind == EngineUnavailability.Kind.WaitingForWiFi
        if (!waiting) {
            builtInAskedForWait = false
            return
        }
        if (builtInAskedForWait || builtInAsking != null) return
        builtInAskedForWait = true
        builtInAsking = scope.launch {
            val installed = runCatching { builtInLanguages() }.getOrNull()
            builtInAsking = null
            if (installed != builtInInstalled) {
                builtInInstalled = installed
                publish()
            }
        }
    }

    private fun builtInWorksOnDevice(languageCode: String): Boolean =
        builtInRefusal.reason == null && builtInInstalled.orEmpty().any { BuiltInRecognition.matches(it, languageCode) }

    /** What the wait for Wi-Fi offers besides a download over mobile data. */
    val builtInWhileWaitingOffer: BuiltInWhileWaiting.Offer
        get() = BuiltInWhileWaiting.offer(pipeline.phase, chosenSettings(), pipeline.networkConditions, ::builtInWorksOnDevice)

    /** "Captions now, with the phone's built-in recognition" while the model waits for Wi-Fi; the chosen model stays chosen. */
    fun captionWithBuiltInWhileWaiting() {
        scope.launch { pipeline.captionWithBuiltInWhileWaiting(chosenSettings()) }
    }

    private fun publishInputs() = CaptionState.inputs(pipeline.availableInputs, pipeline.selectedInputUID, pipeline.microphoneDrop.lost, pipeline.inputInUse, pipeline.routedElsewhere)

    /** What the diagnostics screen shows and its report says, as things stand now. */
    // Free space is the figure downloads go by, cache other apps can give
    // back counted, so the report agrees with a download that says the
    // phone is full or that it fits. That is a slow call to the system, so
    // only the read away from the main thread makes it; facts built
    // without that read (the screen's first draw) show the last figure.
    @Volatile
    private var lastFreeBytes: Long? = null

    @Volatile
    private var lastExits: List<String> = emptyList()

    private fun journalNow(freeBytes: Long?, forHelper: Boolean = false) = DiagnosticsJournal(
        if (forHelper) journal.helperReportLines(::utcOffsetAt) else journal.reportLines(::utcOffsetAt),
        journal.entries().any { ProblemSnapshot.isCaptionLine(it.text) },
        freeBytes,
        lastExits,
        modelFile(settings.current.value).exists(),
        problemAudio.clips(),
    )

    @Volatile
    private var lastRead: DiagnosticsJournal? = null

    override fun lastJournal() = lastRead ?: DiagnosticsJournal(emptyList(), false, lastFreeBytes, lastExits)

    private fun readExits() {
        lastExits = recentExits()
    }

    override fun readJournal() = journalNow(freeSpace().also { lastFreeBytes = it }.also { readExits() }).also { lastRead = it }

    override fun readHelperJournal() = journalNow(freeSpace().also { lastFreeBytes = it }.also { readExits() }, forHelper = true)

    override fun diagnostics(journal: DiagnosticsJournal?): DiagnosticsFacts {
        val read = journal ?: journalNow(lastFreeBytes)
        val power = context.getSystemService(PowerManager::class.java)
        // The sticky broadcast, not BatteryManager's properties: it is what
        // Android itself shows, test overrides included.
        val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val memory = ActivityManager.MemoryInfo().also { context.getSystemService(ActivityManager::class.java).getMemoryInfo(it) }
        return DiagnosticsFacts(
            phase = pipeline.phase,
            activeEngine = pipeline.activeEngineKind,
            settings = settings.current.value.copy().apply { helperPhone = "" },
            showing = Localization.language,
            homeServerCodeSaved = homeServerCode.read() != null,
            selectedInput = pipeline.availableInputs.firstOrNull { it.uid == pipeline.selectedInputUID },
            availableInputs = pipeline.availableInputs,
            stats = pipeline.stats,
            linesOnScreen = pipeline.segments.size,
            scheduledRetry = pipeline.scheduledRetry,
            interruptedBySystem = interruptedBySystem,
            settingsSaveFailed = settings.saveFailed.value,
            historySaveFailure = conversations.lastSaveFailure,
            events = pipeline.eventLog.reportLines(::utcOffsetAt),
            device = "${Build.MANUFACTURER} ${Build.MODEL}, Android ${Build.VERSION.RELEASE}, ${chip()}",
            appVersion = appVersion(),
            journal = read.lines,
            hasMarkedCaptionLines = read.hasMarkedCaptionLines,
            notificationsAllowed = AlertNotifier.allowed(context),
            canVibrate = phoneVibrator(context)?.hasVibrator() == true,
            network = pipeline.networkConditions,
            modelInstalled = read.modelInstalled,
            thermalStatus = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) power.currentThermalStatus else null,
            batterySaver = power.isPowerSaveMode,
            batteryPercent = battery?.let { it.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) * 100 / it.getIntExtra(BatteryManager.EXTRA_SCALE, 100) }?.takeIf { it >= 0 },
            charging = (battery?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0,
            freeBytes = read.freeBytes,
            memoryInUseBytes = (memoryReading.kilobytes() ?: 0L) * 1_024,
            memoryAvailableBytes = memory.availMem,
            memoryTotalBytes = memory.totalMem,
            builtInRecognition = BuiltInRecognition.answer,
            problemClips = read.problemClips,
            inputLevel = pipeline.inputLevel,
            speakersIdentified = pipeline.speakerClusters.size,
            soundNearMisses = pipeline.soundNearMisses.copy(),
            soundAlertConfidence = pipeline.soundAlertConfidence,
            coveringForCloud = pipeline.isCoveringForCloud,
            lockScreenAllowed = ListeningService.shown(context),
            lockScreenShowing = ListeningService.showingOnLockScreen,
            recentExits = read.exits,
        )
    }

    override suspend fun markProblem(): Boolean = markProblem(heldLine = null)

    override fun callLinesLeftOut(held: UUID?) = CallLinesLeftOut.of(pipeline.segments, held, pipeline::isOfCall)

    override fun checkBuiltInRecognition() = BuiltInRecognition.check(context, listOf("he", settings.current.value.languageCode))

    /** The phone's chip and core count, which decide which model keeps up on a cheap phone. */
    private fun chip(): String {
        val cores = "${Runtime.getRuntime().availableProcessors()} cores"
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return cores
        return "chip ${Build.SOC_MANUFACTURER} ${Build.SOC_MODEL} $cores"
    }

    /** From a line's hold menu: that line goes in the report too, marked as the one held. */
    suspend fun markProblem(heldLine: UUID?): Boolean {
        val note = noteProblem(heldLine)
        if (note.sound.isEmpty()) return note.keep()
        return withContext(NonCancellable + problemWrites) { note.keep() }
    }

    private class ProblemNote(val sound: FloatArray, val keep: () -> Boolean)

    private fun noteProblem(heldLine: UUID?): ProblemNote {
        checkBuiltInRecognition()
        val now = System.currentTimeMillis() / 1_000.0
        val lines = ProblemSnapshot.lines(
            settings = settings.current.value.copy().apply { helperPhone = "" },
            activeEngine = pipeline.activeEngineKind,
            input = pipeline.availableInputs.firstOrNull { it.uid == pipeline.selectedInputUID },
            stats = pipeline.stats,
            // A caller's words and voice are never kept beside the conversation.
            segments = pipeline.segmentsOutsideCalls,
            device = deviceState(),
            utcOffsetSeconds = utcOffsetAt(now),
            includeCaptions = settings.current.value.saveHistory,
            held = heldLine?.let { id -> pipeline.segmentsOutsideCalls.firstOrNull { it.id == id } },
            conversationId = conversations.currentId,
            conversationOf = { segment ->
                pipeline.segments.indexOfFirst { it.id == segment.id }.takeIf { it >= 0 }?.let { conversations.conversationOfLine(it) }
            },
        )
        lines.forEach { journal.append(it, now) }
        // With saving conversations off, the room's sound isn't kept either.
        val sound = if (settings.current.value.saveHistory) pipeline.recentAudioSamples else FloatArray(0)
        val saveAudio = problemAudio.pendingSave(sound, SAMPLE_RATE, Instant.ofEpochMilli((now * 1_000).toLong()))
        return ProblemNote(sound) {
            val clip = saveAudio()
            clip?.let { journal.append("  sound saved: ${it.name}", now) }
            scope.launch { pipeline.engineDiagnostics()?.let { journal.append("  engine: $it", now) } }
            clip != null
        }
    }

    override fun deleteMarkedCaptionLines() {
        val removed = journal.removeEntries(ProblemSnapshot::isCaptionLine)
        lastRead = null
        if (!removed) throw IOException("Could not remove marked caption lines")
    }

    override fun deleteProblemClip(clip: File) {
        problemAudio.remove(clip)
        lastRead = null
    }

    override suspend fun sendReportHome(text: String) = reportSender(text)

    /** Where a report sent home goes; device tests put in one that says it was saved. */
    var reportSender: suspend (String) -> Boolean = { text ->
        settings.current.value.let { homeComputerEngine(it).sendReport(text, it.languageCode) }
    }

    /** An error that nothing caught in a coroutine of the app: captions stop with the usual notice and retry. */
    fun unexpectedError(error: Throwable) = pipeline.unexpectedError(error)

    /** An error in settings work: only written to the journal, as captions are not part of it. */
    fun noteUnrelatedError(error: Throwable) = pipeline.noteUnrelatedError(error)

    /** The lock screen watcher failed again and again and was left stopped. */
    fun noteWatcherGaveUp() = note("lock screen watcher stopped after repeated errors")

    private fun note(text: String) = journal.append(text, System.currentTimeMillis() / 1_000.0)

    private fun appVersion(): String {
        val app = context.packageManager.getPackageInfo(context.packageName, 0)
        return "${app.versionName} (${PackageInfoCompat.getLongVersionCode(app)})"
    }

    /** Heat, Battery Saver and the memory the app holds: all slow captions down with nothing on screen saying so. */
    private fun deviceState(): String {
        val thermal = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) "${power.currentThermalStatus}" else "-"
        // On the main thread the value is the last background reading, which
        // can be older than the event (marked "earlier").
        val (kilobytes, fresh) = memoryReading.kilobytesWithFreshness()
        val memory = kilobytes?.let { "${it / 1_024}MB" + if (fresh) "" else " (earlier reading)" } ?: "-"
        return "thermal $thermal low power ${power.isPowerSaveMode} memory $memory"
    }

    private fun utcOffsetAt(at: Double): Int = TimeZone.getDefault().getOffset((at * 1_000).toLong()) / 1_000

    /** Hides the saving-failed banner until saving works and then fails again. */
    fun dismissSavingTrouble() {
        savingTrouble.dismiss()
        refreshSavingTrouble()
    }

    private fun refreshSavingTrouble() {
        savingTrouble.update(
            settingsFailed = settings.saveFailed.value,
            historyFailed = settings.current.value.saveHistory && conversations.lastSaveFailure != null,
            settingsUnreadable = settings.settingsUnreadable.value,
            settingsSavesThatWorked = settings.savesThatWorked.value,
            settingsWereReset = settings.settingsWereReset.value,
        )
        CaptionState.savingTrouble(savingTrouble.shouldShow, savingTrouble.settingsUnreadable, savingTrouble.onlyUnreadable, savingTrouble.showsReset)
    }

    /** What was said since the last autosave is written first, so a conversation opened from the captions has every line. */
    fun saveBeforeReading() {
        conversations.save(ended = false)
    }

    /** Her name, typed: it buzzes when said, and goes first on the names list so every engine expects it, as on the iPhone. */
    fun addNameAlert(name: String) {
        if (!AlertSuggestions.canBeFound(name)) return
        addAlert(name)
        addWord(name)
    }

    fun addAlert(phrase: String) {
        lists.addAlert(phrase)
        wordsPush.alerts()
    }

    fun dismissNameAlertOffer() = settings.change { it.nameAlertOfferDismissed = true }

    /** The lighter model to offer because the running one fell behind in use; see `ModelFitWatch`. */
    fun modelFitOffer(): PhoneModel? = settings.current.value.modelFitOffer(totalMemory(), Build.MODEL.orEmpty(), ::modelFitOfferFits)

    private fun modelFitOfferFits(model: PhoneModel): Boolean {
        val file = File(modelFolder, model.file)
        val shortfall = PhoneModelDownloader(file, model.source, modelFetcher).shortfallMegabytes(freeSpace())
        return ModelFitWatch.fitsOnPhone(installed = file.isFile, shortfallMegabytes = shortfall)
    }

    fun dismissModelFitOffer(model: PhoneModel) = settings.change { it.dismissModelFitOffer(model.variant, Build.MODEL.orEmpty()) }

    /** A word the captions got wrong goes first in the word list. */
    fun addWord(word: String) {
        lists.addWord(word)
        wordsPush.words()
    }

    /** The words that buzz when said; a running engine listens for them from the next line. */
    fun setImportantWords(alerts: List<KeywordAlert>) {
        lists.setAlerts(alerts)
        wordsPush.alerts()
    }

    fun changeImportantWords(edit: (List<KeywordAlert>) -> List<KeywordAlert>) {
        lists.changeAlerts(edit)
        wordsPush.alerts()
    }

    /** Which sounds alert, and from how faint; a running pipeline judges the next sound by them. */
    fun setSoundAlerts(preferences: SoundAlertPreferences) {
        settings.change { it.soundAlerts = preferences }
        pipeline.setSoundAlertPreferences(preferences)
    }

    fun soundNearMiss(event: SoundEvent) = pipeline.soundNearMisses.entry(event)

    /** The saved people, each once however many voice prints they have, for the naming dialog's one-tap list. */
    val savedSpeakerNames: List<String> get() = SavedSpeaker.grouping(settings.current.value.speakerProfiles).map { it.name }

    /**
     * "Who is speaking?" on a line, as on the iPhone: its voice shows
     * [name] from now on, and the lines on screen and their saved
     * conversations follow. A name that only fixes the spelling of the
     * saved person's name (see CaptionPipeline.isRespelling) renames them
     * everywhere; any other name means the phone took this line for the
     * wrong person, so only the line moves and the new name gets a print
     * of the line's own voice, as on the iPhone. [onlyThisLine] moves the
     * line even for a name one letter away (Noa and Noam).
     *
     * False when nothing could be saved: the line, or the voice it was
     * heard in, is from too long ago for the phone to still have. The
     * sheet then says so instead of closing as if it had worked.
     */
    fun nameSpeaker(lineID: UUID, name: String, onlyThisLine: Boolean = false): Boolean {
        val trimmed = name.trim()
        val line = pipeline.segments.firstOrNull { it.id == lineID } ?: return false
        if (trimmed.isEmpty() || !pipeline.hasVoice(line)) return false
        val oldName = line.speakerClusterID?.let { voice -> pipeline.speakerClusters.firstOrNull { it.id == voice }?.name }
        // Only a spelling fix renames the saved person everywhere; any other
        // name moves this line alone, as on the iPhone.
        // Another saved person's name moves only the line even when the
        // phone can't listen for them (a print from an older voice model):
        // the voice it was taken for keeps its name on its other lines.
        val savedNames = settings.current.value.speakerProfiles.map { it.name }.toSet()
        // Another saved person typed in another case, or saved with spaces
        // around the name, is that person under the name as saved, as a
        // rename in Settings is.
        val named = SavedPersonMerge.destination(oldName, SavedPersonMerge.submitted(name, savedNames), savedNames)
        val lineOnly = SpeakerNaming.movesOnlyTheLine(oldName, trimmed, savedNames, asked = onlyThisLine)
        val isRespelling = !lineOnly && pipeline.isRespelling(trimmed, line)
        val print = when (val done = pipeline.nameLine(line, named, lineOnly)) {
            is NamedLine.Voice -> done.print
            NamedLine.MovedWithoutVoice -> {
                speakerLabelsChanged()
                return true
            }
            NamedLine.NotNamed -> return false
        }
        when (val naming = SpeakerNaming.of(oldName, trimmed, savedNames, isRespelling)) {
            is SpeakerNaming.Rename -> renamePerson(naming.from, named)
            SpeakerNaming.Unchanged -> Unit
            SpeakerNaming.NewPrint -> {
                settings.change { it.speakerProfiles = it.speakerProfiles + SpeakerProfile.another(named, print, it.speakerProfiles) }
                speakerLabelsChanged()
            }
        }
        return true
    }

    /**
     * The saved person a Save of [name] on this line would rename
     * everywhere, saved conversations included: the line's voice carries
     * their name and [name] looks like a spelling fix of it. One letter
     * apart is also Noa and Noam, Dana and Dani, so the dialog asks which
     * was meant, as on the iPhone. Null when Save only names this voice.
     */
    fun speakerNameOf(lineID: UUID): String? {
        val line = pipeline.segments.firstOrNull { it.id == lineID } ?: return null
        return line.speakerClusterID?.let { voice -> pipeline.speakerClusters.firstOrNull { it.id == voice }?.name }
    }

    fun savedPersonRenamed(lineID: UUID, name: String): String? {
        val trimmed = name.trim()
        val line = pipeline.segments.firstOrNull { it.id == lineID }?.takeIf { pipeline.hasVoice(it) } ?: return null
        val oldName = line.speakerClusterID?.let { voice -> pipeline.speakerClusters.firstOrNull { it.id == voice }?.name }
        val savedNames = settings.current.value.speakerProfiles.map { it.name }.toSet()
        return SpeakerNaming.renamedEverywhere(oldName, trimmed, savedNames, pipeline.isRespelling(trimmed, line))
    }

    private fun renamePerson(from: String, to: String) {
        lists.renamePerson(from, to)
        wordsPush.words()
        pipeline.renameSpeakers(from, to)
        speakerLabelsChanged()
        conversations.renameSpeaker(from, to)
    }

    private fun speakerLabelsChanged() {
        pipeline.setSpeakerProfiles(settings.current.value.speakerProfiles)
        conversations.speakerLabelsChanged()
        publish()
    }

    override val inputLevel: Float get() = pipeline.inputLevel

    override fun inputLevelNow(): Float = pipeline.inputLevel

    override fun needsNewRecording(speaker: SavedSpeaker): Boolean {
        val prints = settings.current.value.speakerProfiles.filter { it.id in speaker.profileIDs }
        return prints.isNotEmpty() && prints.none(pipeline::canRecognize)
    }

    override fun renameSpeaker(name: String, to: String) {
        val profiles = settings.current.value.speakerProfiles
        val destination = SavedPersonMerge.destination(name, to, profiles.map { it.name })
        if (destination.isEmpty() || destination == name || profiles.none { it.name == name }) return
        renamePerson(name, destination)
    }

    override suspend fun hasDamagedSettingsCopy(): Boolean = withContext(Dispatchers.IO) { settings.hasDamagedCopy() }

    override suspend fun deleteDamagedSettingsCopy(): Boolean = withContext(Dispatchers.IO) { settings.deleteDamagedCopy() }

    override fun removeSpeaker(name: String) {
        if (settings.current.value.speakerProfiles.none { it.name == name }) return
        settings.change { current -> current.speakerProfiles = current.speakerProfiles.filter { it.name != name } }
        pipeline.forgetSpeakerName(name)
        speakerLabelsChanged()
    }

    override fun setSpeakerHidden(name: String, hidden: Boolean) {
        if (settings.current.value.speakerProfiles.none { it.name == name && it.hidden != hidden }) return
        settings.change { current ->
            current.speakerProfiles = current.speakerProfiles.map { if (it.name == name) it.copy(hidden = hidden) else it }
        }
        pipeline.setSpeakerProfiles(settings.current.value.speakerProfiles)
    }

    /** Running captions judge the next voice by it; every later start reads it from the settings. */
    override fun setSpeakerSeparation(threshold: Float) {
        settings.change { it.speakerSimilarityThreshold = threshold }
        pipeline.setSpeakerSimilarityThreshold(threshold)
    }

    /**
     * As on the iPhone, through the captions' own microphone and format,
     * which the voice prints of live speech are compared in. A recording
     * stopped midway is not kept as the person's voice.
     */
    override suspend fun recordSpeaker(name: String, seconds: Double, onProgress: (Double) -> Unit): Boolean {
        val targets = recordingTargets()
        val samples = pipeline.captureEnrollmentSamples(seconds, onProgress)
        if (!currentCoroutineContext().isActive) return false
        val print = pipeline.embeddingInBackground(samples) ?: return false
        return save(name, print, targets) != null
    }

    /**
     * Separate prints per recording, not one average, as on the iPhone: a
     * voice recorded in two places gives two different prints, and their
     * average matches neither as well as its own.
     */
    override suspend fun addRecordings(recordings: List<Uri>): RecordingImport.Result {
        val targets = recordingTargets()
        val imported = mutableSetOf<UUID>()
        val added = LinkedHashMap<String, Int>()
        val unusable = mutableListOf<String>()
        for (recording in recordings) {
            val fileName = fileName(recording)
            val name = RecordingImport.personName(fileName)
            val samples = name?.let { withContext(Dispatchers.IO) { AudioFileSamples.load(context, recording) } }
            val print = samples?.let { pipeline.embeddingInBackground(it, keepModel = true) }
            val savedName = if (name != null && print != null) save(name, print, targets, imported) else null
            if (savedName == null) {
                unusable += fileName
                continue
            }
            added[savedName] = (added[savedName] ?: 0) + 1
        }
        // Kept between the recordings, which would each load it again.
        pipeline.releaseVoiceModel()
        return RecordingImport.Result(added, unusable)
    }

    private fun fileName(recording: Uri): String =
        runCatching {
            context.contentResolver.query(recording, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
        }.getOrNull() ?: recording.lastPathSegment?.substringAfterLast('/') ?: recording.toString()

    private fun recordingTargets() = SavedSpeaker.grouping(settings.current.value.speakerProfiles).toMutableList()

    private fun recordingSpeaker(name: String, people: List<SavedSpeaker>): SavedSpeaker? =
        people.firstOrNull { it.name == name }
            ?: people.singleOrNull { SavedPersonMerge.isSamePerson(it.name, name) }

    private fun save(
        name: String, print: FloatArray, targets: MutableList<SavedSpeaker>, imported: MutableSet<UUID> = mutableSetOf(),
    ): String? {
        val profiles = settings.current.value.speakerProfiles
        val people = SavedSpeaker.grouping(profiles)
        val match = recordingSpeaker(name, people)
        val alreadySaved = match?.profileIDs?.any { it !in imported } == true
        // Keep distinct visible spellings first introduced together in this import.
        var savedName = match?.takeIf { it.isHidden || alreadySaved }?.name ?: name
        // A reader can be hidden and renamed while recordings load. Follow
        // their original prints even when hiding was off at the start.
        val original = recordingSpeaker(name, targets)
        // An unassigned recording must not join someone who took the name while it loaded.
        if (original == null && alreadySaved) return null
        if (original != null) {
            // A pending file must not bring back a deleted person or
            // attach the voice to someone who now has the same name.
            val current = profiles.firstOrNull { it.id in original.profileIDs }?.name ?: return null
            // A different spelling saved earlier in this batch isn't another person taking the name.
            val taken = profiles.any {
                it.name == savedName || (it.name != current && it.id !in imported && SavedPersonMerge.isSamePerson(it.name, savedName))
            }
            if (original.isHidden || people.any { it.name == current && it.isHidden } || taken) {
                savedName = current
            }
        }
        val profile = SpeakerProfile.another(savedName, print, profiles)
        imported += profile.id
        pipeline.enroll(profile)
        settings.change { it.speakerProfiles = it.speakerProfiles + profile }
        pipeline.setSpeakerProfiles(settings.current.value.speakerProfiles)
        // A rename can free the file's name while it loads. Later
        // files should follow the group that received this recording.
        if (savedName == name) {
            targets.removeAll { it.name == name }
            targets += recordingTargets().filter { it.name == name }
        }
        return savedName
    }

    /** The names and words the engines are given, in order; a running engine has them from the next sentence. */
    fun setWords(words: List<String>) {
        lists.setWords(words)
        wordsPush.words()
    }

    fun changeWords(edit: (List<String>) -> List<String>) {
        lists.changeWords(edit)
        wordsPush.words()
    }

    fun setWordFixes(fixes: List<WordFix>) {
        lists.setWordFixes(fixes)
        wordsPush.fixes()
    }

    fun changeWordFixes(edit: (List<WordFix>) -> List<WordFix>) {
        lists.changeWordFixes(edit)
        wordsPush.fixes()
    }

    /**
     * Important words just heard. As on the iPhone, they buzz and TalkBack
     * says them whichever screen is open, not only the captions; with the
     * app away they become a phone notification. One that went out that way
     * stays quiet as she comes back, and one that never did (alerts while
     * away off, quiet hours, the phone's notifications for Ozen off) buzzes
     * then, however long ago it was said.
     */
    fun wordsHeard(hits: List<KeywordHit>, line: TranscriptSegment) {
        val now = System.currentTimeMillis() / 1_000.0
        val utcOffsetSeconds = TimeZone.getDefault().getOffset((now * 1_000).toLong()) / 1_000
        val told = hits.filter { hit ->
            awayAlerts.forWords(listOf(hit), line.text, appIsActive, settings.current.value, now, utcOffsetSeconds).map { content ->
                val delivery = notifier.deliver(content)
                delivery.buzz?.let { pipeline.ignoreSounds(it) }
                delivery.posted
            }.any { it }
        }
        attention.claim(hits - told.toSet())?.let { word ->
            CaptionState.heard(word)
            if (appIsActive) tell(word) else untold = untold ?: word
        }
        publish()
    }

    /** A word heard while she was away that nothing has told her of yet. */
    private var untold: HeardWord? = null

    private fun tell(word: HeardWord) {
        guardedBuzz(SoundEvent.Importance.Low, AlertVibration.keyword)
        if (ScreenReader.isOn(context)) announce(HeardWordAnnouncement.spoken(word, pipeline.segments, settings.current.value.display.showSpeakerNames, pipeline::displayName, settings.current.value.languageCode))
    }

    private val held = mutableListOf<AnnotatedString>()
    private var holding: Job? = null

    /**
     * TalkBack has no priority for an announcement, and the next one cuts
     * off the one being spoken: a caption line or "Said: ..." a moment after
     * "Attention! Smoke alarm" left the alarm unheard. For a few seconds
     * after a safety sound everything else waits, then the lines are said together;
     * the iPhone gives the alarm a high priority instead.
     */
    private fun announce(text: String, critical: Boolean = false) = announce(AnnotatedString(text), critical)

    private fun announce(text: AnnotatedString, critical: Boolean = false) {
        if (critical) AnnouncementHold.holdFor(CRITICAL_ANNOUNCEMENT_MILLIS)
        if (critical || (AnnouncementHold.remaining() == 0L && held.isEmpty())) {
            ScreenReader.speak(context, text)
            return
        }
        held += text
        if (holding == null) holding = scope.launch { AnnouncementHold.waitOut(::sayHeld) }
    }

    private fun sayHeld(): CharSequence? {
        val waiting = buildAnnotatedString {
            held.forEachIndexed { index, said ->
                if (index > 0) append(". ")
                append(said)
            }
        }
        held.clear()
        holding = null
        // Left the app meanwhile: what waited was about the screen she left.
        if (!appIsActive || !ScreenReader.isOn(context)) return null
        ScreenReader.speak(context, waiting)
        return waiting
    }

    /**
     * A sound heard: with the app in front the phone buzzes and TalkBack
     * says it, as on the iPhone, whichever screen is open, and the caption
     * screen shows its banner; with the app away it is a notification.
     */
    /**
     * The different sounds heard while the app was away (see AwaySounds), as
     * on the iPhone: a doorbell after a baby crying must not hide the baby,
     * and a dog barking after the smoke alarm must not hide the alarm.
     * Coming back takes their notifications away (old alerts must not pass
     * for new ones), and their banner time is over by then, so without this
     * someone who unlocked the phone to see what buzzed found nothing at all.
     */
    private var heardWhileAway: AwaySounds? = null
    private val awaySoundUpdates = Mutex()

    // A sound and a return to the screen can both arrive while the first read is pending.
    private fun updateAwaySounds(change: (AwaySounds) -> Unit) {
        scope.launch(start = CoroutineStart.UNDISPATCHED) {
            awaySoundUpdates.withLock {
                val sounds = heardWhileAway ?: AwaySounds(awaySoundStore.loadRecord(), System.currentTimeMillis() / 1_000.0)
                    .also { heardWhileAway = it }
                change(sounds)
            }
        }
    }

    /** Shown and read out once, each with the clock time it was heard, and never buzzed or flashed: they aren't new. */
    private fun showMissedSounds(alerts: List<SoundAlert>, live: SoundAlert?) {
        val missed = alerts.map { MissedSound(it, clockTime(it.timestamp)) }
        CaptionState.addMissedSounds(missed, live)
        if (missed.isNotEmpty() && ScreenReader.isOn(context)) {
            announce(missed.joinToString(". ") { "${it.alert.event.name}. ${missedSoundNote(it.at)}" }, alerts.any { SoundAlertSpeech.isUrgent(it.event) })
        }
    }

    fun dismissMissedSound() = CaptionState.missedSounds(emptyList())

    fun dismissMissedSound(id: UUID) = CaptionState.dismissMissedSound(id)

    private val alertBuzzGuard = AlertBuzzGuard { SystemClock.elapsedRealtime() / 1_000.0 }

    private fun guardedBuzz(rank: SoundEvent.Importance, vibration: AlertVibration, importance: SoundEvent.Importance? = null) {
        alertBuzzGuard.play(rank, vibration) { buzz(it, importance) }
    }

    private fun soundHeard(alert: SoundAlert) {
        // This phone's own ringing is not a phone ringing in the house.
        if (ringsAway && alert.event.identifier in SoundEventCatalog.vibrationLookalikes) return
        if (!appIsActive) {
            updateAwaySounds { sounds ->
                sounds.heard(alert)
                awaySoundStore.record = sounds.record
            }
        }
        CaptionState.soundHeard(pipeline.currentBannerSoundAlert, alert, appIsActive)
        if (appIsActive) {
            guardedBuzz(alert.event.importance, AlertVibration.pattern(alert.event.importance), alert.event.importance)
            if (ScreenReader.isOn(context)) announce(SoundAlertSpeech.spoken(alert.event), SoundAlertSpeech.isUrgent(alert.event))
        }
        val now = System.currentTimeMillis() / 1_000.0
        val utcOffsetSeconds = TimeZone.getDefault().getOffset((now * 1_000).toLong()) / 1_000
        awayAlerts.forSound(alert, appIsActive, settings.current.value, now, utcOffsetSeconds)?.let { content ->
            val delivery = notifier.deliver(content)
            if (delivery.posted && alert.event.importance == SoundEvent.Importance.Critical && Buzz.emergencyIsStill(context)) {
                guardedBuzz(SoundEvent.Importance.Critical, AlertVibration.pattern(SoundEvent.Importance.Critical), SoundEvent.Importance.Critical)
            } else {
                delivery.buzz?.let { pipeline.ignoreSounds(it) }
            }
        }
        // The camera light follows Ozen's own choices, not the phone's
        // notification switches: turning notifications off must not
        // silently turn the light off too.
        val current = settings.current.value
        val importance = alert.event.importance
        if (TorchFlash.shouldFlash(current.flashCameraLight, importance, appIsActive, current.quietHours, now, utcOffsetSeconds)) {
            TorchFlash.pattern(importance, ReducedMotion.isOn())?.let { if (light.run(it, importance)) lightIsForCall = false }
        }
    }

    fun dismissSoundAlert(id: UUID) {
        pipeline.dismissSoundAlert(id)
        CaptionState.sound(pipeline.currentBannerSoundAlert)
    }

    fun soundBannerSecondsLeft(alert: SoundAlert) = pipeline.bannerSecondsLeft(alert)

    /** Buzzes with sounds that could be the buzz ignored meanwhile, so the phone on a table isn't heard ringing. */
    fun buzz(vibration: AlertVibration, importance: SoundEvent.Importance? = null) {
        pipeline.ignoreSounds(vibration)
        Buzz.play(context, vibration, importance)
    }

    fun saveWordFix(heard: String, written: String, everyTime: Boolean) {
        val saved = lists.saveWordFix(WordFix(heard, written), everyTime)
        if (saved.words != null) wordsPush.words()
        if (saved.fixes != null) wordsPush.fixes()
    }

    /**
     * True when the line took the fix. False when it is gone from the
     * captions or was rewritten so the words aren't in it any more: the
     * dialog then stays open and says so, and nothing is kept for next time.
     */
    fun fixLine(line: UUID, heard: String, written: String): Boolean {
        val text = pipeline.correctWord(line, WordFix(heard, written)) ?: return false
        conversations.fixLiveLine(line, text)
        return true
    }

    /** Stars a caption line or takes its star away, in its conversation and on screen. */
    fun toggleStar(line: UUID) {
        CaptionState.markStarred(line, conversations.toggleLiveStar(line))
    }

    suspend fun checkHomeComputer(): HomeServerCheck {
        val current = settings.current.value
        val started = TimeSource.Monotonic.markNow()
        val availability = homeComputerEngine(current).checkAvailability(current.languageCode)
        return HomeServerCheck.of(availability, started.elapsedNow().toDouble(DurationUnit.SECONDS))
    }

    private fun homeComputerEngine(settings: AppSettings) = HomeServerEngine(
        address = settings.homeServerAddress,
        token = { homeServerCode.readFor(settings) },
        connector = connector,
        client = "Ozen ${context.packageManager.getPackageInfo(context.packageName, 0).versionName}, Android ${Build.VERSION.RELEASE}",
        beam = settings.homeServerBeam,
        certificatePin = settings.homeServerCertificatePin,
        onRelease = { address, release ->
            if (!HomeServerRelease.isOutOfDate(release)) ScreenReader.forgetSaid(homeUpdateSaidKey(address))
            CaptionState.homeComputerAnswered(address, release)
        },
        codeKept = { homeServerCode.keptFor(settings) },
    )

    internal fun engine(settings: AppSettings): TranscriptionEngine = when (settings.engine) {
        TranscriptionEngineKind.HomeServer -> homeComputerEngine(settings)
        TranscriptionEngineKind.Cloud -> settings.cloudProvider.let { provider ->
            provider.engine(
                model = settings.chosenCloudModel,
                connector = connector,
                apiKey = { cloudKeys.read(provider) },
            )
        }
        TranscriptionEngineKind.AppleSpeech -> builtInEngine() ?: phoneModelEngine(settings)
        TranscriptionEngineKind.WhisperKit -> phoneModelEngine(settings)
    }

    private fun phoneModelEngine(settings: AppSettings): TranscriptionEngine = modelFile(settings).let { model ->
        val ran = settings.phoneModel
        OnDeviceWhisperEngine(
            modelName = model.name,
            loader = ModelFileLoader(
                model,
                context.applicationInfo.nativeLibraryDir,
                download = PhoneModelDownloader(model, settings.phoneModel.source, modelFetcher),
                network = { networkNow() },
                freeBytes = { freeSpace() },
                makeRoom = { makeRoom(it) },
                variant = settings.phoneModel.variant,
                marker = loadMarker,
                backupAllowed = { loadCrash.backupAllowed(it) },
                keepAwake = downloadAwake::keepAwake,
                leastMemoryBytes = settings.phoneModel.leastRamBytes,
                totalMemory = { totalMemory() },
            ),
            voiceScorerFactory = ::voiceScore,
            previewDemand = ::previewDemand,
            heat = { heatNow },
            lowPowerMode = { savingPower },
            onFitMeasurement = { passes, seconds, lowPower ->
                ModelFitWatch.measurement(ran, passes, seconds, now = System.currentTimeMillis() / 1000.0, device = Build.MODEL.orEmpty(), lowPower = lowPower)
                    ?.let { measured -> this.settings.change { if (ModelFitWatch.keeps(it.phoneLiveMeasurement, measured)) it.phoneLiveMeasurement = measured } }
            },
        )
    }

    /** Who can see or hear the live line now, read by the phone model before every preview (see `LivePreviews`). */
    internal fun previewDemand(): PreviewDemand {
        val current = settings.current.value
        return PreviewDemand(
            appInFront = appIsActive,
            lockScreenCaptions = current.display.lockScreenCaptions,
            alertWordsSet = current.keywordAlerts.any { it.isEnabled },
            screenOn = screenOn,
        )
    }

    /** Where a missing model is fetched from; device tests put one in that never downloads. */
    var modelFetcher: ReleaseFileFetching = newModelFetcher()

    private val backupState = MutableStateFlow<BackupModelStatus>(BackupModelStatus.NotNeeded)
    override val backupStatus: StateFlow<BackupModelStatus> = backupState

    // As on the iPhone: the language whose model the download fetches, so
    // another language picked meanwhile shows neither its progress nor its
    // failure.
    private var backupProgress: Double? = null
    private var backupLanguage: UILanguage? = null
    private var backupFailedLanguage: UILanguage? = null

    private class BackupFiles(val model: File, val installed: Boolean, val shortfallMegabytes: Int?)

    private var backupFiles: BackupFiles? = null
    private val backupLooks = Latest()

    override fun refreshBackup() {
        showBackup()
        if (BackupModel.appliesTo(settings.current.value.engine)) scope.launch { lookAtBackupFiles() }
    }

    /** The model's file and the room for it are read off the main thread: this runs on every return to the app. */
    private suspend fun lookAtBackupFiles(current: AppSettings = settings.current.value): BackupFiles {
        val model = modelFile(current)
        val download = PhoneModelDownloader(model, current.phoneModel.source, modelFetcher)
        val room = freeSpace
        val newest = backupLooks.ask()
        val found = withContext(Dispatchers.IO) {
            BackupFiles(model, model.isFile, download.pendingMegabytes()?.let { StorageSpaceGate.shortfallMegabytes(it, room()) })
        }
        // A newer look publishes its own answer.
        if (!newest()) return found
        backupFiles = found
        val before = backupState.value
        showBackup()
        if (backupState.value != before) publish()
        return found
    }

    private fun showBackup() {
        val current = settings.current.value
        // Until this model's file has been looked at, the row stays as it was.
        if (BackupModel.appliesTo(current.engine) && backupFiles?.model != modelFile(current)) return
        backupState.value = backupFor(current)
    }

    private fun backupFor(current: AppSettings): BackupModelStatus {
        val language = current.spokenLanguage
        val files = backupFiles?.takeIf { it.model == modelFile(current) }
        return BackupModel.status(
            engine = current.engine,
            installed = files?.installed == true,
            backupAllowed = loadCrash.backupAllowed(current.phoneModel.file),
            sizeMegabytes = ((current.phoneModel.source.bytes + 999_999) / 1_000_000).toInt(),
            downloading = backupProgress.takeIf { backupLanguage == language },
            failed = backupFailedLanguage == language,
            shortfallMegabytes = files?.shortfallMegabytes,
            network = pipeline.networkConditions,
            allowCellular = current.allowCellularModelDownload,
            // As the loader checks it: a model this phone cannot run is
            // neither downloaded nor counted on.
            runsHere = current.phoneModel.runsIn(totalMemory()),
        )
    }

    /** As on the iPhone: with the computer out of reach and nothing on the phone to carry on, the status points to the backup. */
    private fun offersBackup(): Boolean {
        val unreachable = (pipeline.phase as? PipelinePhase.Failed)?.reason?.engineUnavailability?.kind
        if (unreachable != EngineUnavailability.Kind.HomeServerUnreachable) return false
        showBackup()
        val current = settings.current.value
        return BackupModel.shouldOffer(unreachable, backupState.value, current.spokenLanguage, current.phoneModel.variant)
    }

    override fun backupSizeMegabytes(): Int = ((settings.current.value.phoneModel.source.bytes + 999_999) / 1_000_000).toInt()

    override fun downloadBackup(): Boolean {
        val current = settings.current.value
        if (!BackupModel.canStart(backupFor(current))) return false
        // Not looked at yet: the row still says at once that it is downloading.
        val model = modelFile(current)
        if (backupFiles?.model != model) backupFiles = BackupFiles(model, installed = false, shortfallMegabytes = null)
        val language = current.spokenLanguage
        val download = PhoneModelDownloader(modelFile(current), current.phoneModel.source, modelFetcher)
        backupFailedLanguage = null
        backupProgress = 0.0
        backupLanguage = language
        showBackup()
        var stoppedForWiFi = false
        scope.launch {
            // A tap can come before the row's own look at the room has answered.
            // It is the newest look, so an older one still under way cannot take its answer back.
            if (lookAtBackupFiles(current).shortfallMegabytes != null) {
                if (backupLanguage == language) {
                    backupProgress = null
                    backupLanguage = null
                }
                showBackup()
                return@launch
            }
            val done = withContext(Dispatchers.IO) {
                runCatching {
                    download.download { fraction ->
                        // As the captions' own download: started on Wi-Fi, it
                        // stops when only the phone plan is left and cellular
                        // downloads are off, keeping what came. Not a failure:
                        // the row waits for Wi-Fi and offers it again after.
                        if (ModelDownloadGate.decide(networkNow(), settings.current.value.allowCellularModelDownload) == ModelDownloadGate.Decision.WaitForWiFi) {
                            stoppedForWiFi = true
                            throw IOException("Wi-Fi went, and downloads on cellular data are off")
                        }
                        // Whole percents, all the row shows: every chunk
                        // off the network would redraw Settings otherwise.
                        val shown = (fraction * 100).toInt() / 100.0
                        scope.launch {
                            if (backupLanguage == language && backupProgress != null && shown != backupProgress) {
                                backupProgress = shown
                                showBackup()
                            }
                        }
                    }
                }.isSuccess
            }
            lookAtBackupFiles()
            if (backupLanguage == language) {
                backupProgress = null
                backupLanguage = null
            }
            if (!done && !stoppedForWiFi) backupFailedLanguage = language
            showBackup()
        }
        return true
    }

    /** The phone's own model: the chosen one, or the spoken language's recommended one; see `PhoneModelCatalog`. */
    private fun modelFile(settings: AppSettings) = File(modelFolder, settings.phoneModel.file)

    /** The speech model list's chooser; a model it was waiting to fetch for Wi-Fi or a connection starts when the network allows it. */
    val phoneModels: PhoneModels by lazy {
        PhoneModelChooser(
            settings = settings,
            modelFolder = modelFolder,
            fetcher = { modelFetcher },
            network = { networkNow() },
            freeSpace = { freeSpace() },
            makeRoom = { makeRoom(it) },
            scope = scope,
            measure = { progress -> PhoneSpeedMeter(context.applicationInfo.nativeLibraryDir).run(progress) },
            applied = ::phoneModelChosen,
            captionsBusy = captionsBusy,
            device = Build.MODEL.orEmpty(),
            totalMemory = ::totalMemory,
            downloadStarted = ::keepModelDownloadGoing,
            waitFolder = { context.noBackupFilesDir },
        ).also { chooser -> network.alsoOnChange = { chooser.resumeWaiting() } }
    }

    /** A download chosen in Settings gets a notification, so the phone keeps the app going while it is out of sight; if it cannot, the download goes on without. */
    private fun keepModelDownloadGoing() {
        if (ModelDownloadService.running || ModelDownloadService.start(context)) return
        note("The model download could not start its notification; it goes on without")
    }

    private val captionsBusy = MutableStateFlow(false)

    private fun totalMemory(): Long? = ActivityManager.MemoryInfo().also { context.getSystemService(ActivityManager::class.java)?.getMemoryInfo(it) }.totalMem.takeIf { it > 0 }

    private fun voiceScore(): ((FloatArray) -> Float?)? {
        val scorer = voiceScorer ?: return null
        scorer.reset()
        return scorer.framed()
    }

    companion object {
        /**
         * What each new session fetches models with. The device tests' runner
         * swaps in one that never downloads: once the Hebrew model could be
         * downloaded, every test session started in an empty folder pulled
         * the real 574 MB file.
         */
        var newModelFetcher: () -> ReleaseFileFetching = { HTTPFileFetcher() }
        val MODEL_FILE = WhisperModelCatalog.phoneModelFile(UILanguage.Hebrew)
        const val HISTORY_FOLDER = "ozen-history"
        const val JOURNAL_FILE = "ozen-journal.log"
        private const val CRITICAL_ANNOUNCEMENT_MILLIS = 4_000L
        private const val MODEL_READY_SHOWN_MILLIS = 8_000L
        const val PROBLEM_AUDIO_FOLDER = "problem-audio"
        const val LISTENING_CUT_IDENTIFIER = "listening-gap"
        private const val SAMPLE_RATE = 16_000

        /** The iPhone's warning buzz: two taps, the second stronger. */
        val BATTERY_BUZZ = AlertVibration(listOf(AlertVibration.Pulse(0.0, 0.1, 0.6f, 0.5f), AlertVibration.Pulse(0.2, 0.15, 1f, 0.5f)))

        /** In the cache: the conversation last shared as a file, kept for the app it went to. */
        const val SHARED_FOLDER = "shared"
    }
}

/**
 * Android's thermal service keeps hold of a listener until its own memory
 * is collected, long after it was removed: only this goes with it, not the
 * session it reported to.
 */
@RequiresApi(Build.VERSION_CODES.Q)
private class HeatListener(private var last: Int, var changed: ((Int) -> Unit)?) : PowerManager.OnThermalStatusChangedListener {
    override fun onThermalStatusChanged(status: Int) {
        if (status != last) changed?.invoke(status)
        last = status
    }
}

private fun exitReasonName(reason: Int): String =
    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) "unknown" else when (reason) {
        ApplicationExitInfo.REASON_LOW_MEMORY -> "low memory"
        ApplicationExitInfo.REASON_CRASH, ApplicationExitInfo.REASON_CRASH_NATIVE -> "crash"
        ApplicationExitInfo.REASON_ANR -> "not responding"
        ApplicationExitInfo.REASON_SIGNALED -> "killed by a signal"
        ApplicationExitInfo.REASON_USER_REQUESTED -> "stopped by the person"
        ApplicationExitInfo.REASON_USER_STOPPED -> "force-stopped by the person"
        ApplicationExitInfo.REASON_PERMISSION_CHANGE -> "permission change"
        ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE -> "too many resources"
        ApplicationExitInfo.REASON_DEPENDENCY_DIED -> "a dependency died"
        ApplicationExitInfo.REASON_EXIT_SELF -> "exited by itself"
        ApplicationExitInfo.REASON_INITIALIZATION_FAILURE -> "failed to start"
        ApplicationExitInfo.REASON_OTHER -> "other"
        else -> "reason $reason"
    }

/**
 * Android's seven heat levels in the iPhone's four (`ProcessInfo.ThermalState`):
 * light and moderate are the phone held back a little, which the passes'
 * own slowing already follows; severe on is held back hard, where the
 * iPhone spaces its live passes out. A level unknown here counts as hot,
 * as the iPhone's does.
 */
internal fun deviceHeat(thermalStatus: Int): DeviceHeat = when (thermalStatus) {
    PowerManager.THERMAL_STATUS_NONE -> DeviceHeat.Nominal
    PowerManager.THERMAL_STATUS_LIGHT, PowerManager.THERMAL_STATUS_MODERATE -> DeviceHeat.Fair
    PowerManager.THERMAL_STATUS_SEVERE -> DeviceHeat.Serious
    else -> if (thermalStatus > PowerManager.THERMAL_STATUS_SEVERE) DeviceHeat.Critical else DeviceHeat.Serious
}
