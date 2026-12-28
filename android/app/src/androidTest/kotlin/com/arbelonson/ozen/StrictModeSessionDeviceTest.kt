package com.arbelonson.ozen

import android.app.Activity
import android.app.UiAutomation
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.os.StrictMode
import android.os.SystemClock
import android.util.Log
import android.view.accessibility.AccessibilityNodeInfo
import androidx.activity.compose.setContent
import androidx.core.content.FileProvider
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AudioCapturing
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPermission
import com.arbelonson.ozen.core.AudioPortType
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.FileTranscription
import com.arbelonson.ozen.core.ProblemAudioStore
import com.arbelonson.ozen.core.ProblemSnapshot
import com.arbelonson.ozen.core.SavedSegment
import com.arbelonson.ozen.core.SessionJournal
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptSessionRecord
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.ui.OzenTheme
import java.io.File
import java.time.Instant
import java.util.Random
import java.util.UUID
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.flow
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Ozen in use under StrictMode: live captions from a looped recording, a word
 * alert, History, a long saved conversation and a search of it, a turn of the
 * phone, Settings, and leaving the app and coming back; a home computer out of
 * reach with its backup due; the walkthrough and a transcribed recording. A
 * disk or network call on the main thread, or something left open, fails it
 * unless it is listed in [allowed] with the reason it is fine.
 */
@SdkSuppress(minSdkVersion = 28)
@RunWith(AndroidJUnit4::class)
class StrictModeSessionDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val automation = instrumentation.uiAutomation
    private val app = instrumentation.targetContext.applicationContext as OzenApplication

    // Each of these is one small file check or write, once at start or at a
    // single tap, never once a line of captions.
    private val allowed = buildSet {
        // Android finding or making the app's own folders as the process starts.
        read("OzenApplication.cloudKeys_delegate", "OzenApplication.homeServerCode_delegate", "CaptionSession.<init>", "DeviceStorage.<init>")
        // A preferences file opened at start; Android reads it on its own thread.
        read("PreferencesListeningStore.<init>")
        write("PreferencesListeningStore.<init>")
        // Written when sounds-only is switched on or off, and kept at once so
        // that a phone that ends the app starts again the way it was chosen.
        read("PreferencesSoundsOnlyStore.setChosen")
        write("PreferencesSoundsOnlyStore.setChosen")
        // Which speech models are on the phone: once, as the first screen is built.
        read("PhoneModelChooser.onDisk", "core.PhoneModelStorage.list")
        // Whether the model's file is there, once each time captions start, and
        // once each time the home computer or the cloud fails.
        read("whisper.ModelFileLoader.load", "whisper.ModelFileLoader.pendingDownloadMegabytes", "whisper.ModelFileLoader.hasModelOnPhone")
        // The sound heard while away is forgotten, and kept so, as the person comes back to it.
        read("PreferencesAwaySoundStore.setRecord")
        write("PreferencesAwaySoundStore.setRecord")
        // A socket without a traffic-statistics tag only counts under no label.
        add("UntaggedSocketViolation @ core.WebSocketConnector.connectToAny")
    }

    private fun MutableSet<String>.read(vararg places: String) = places.forEach { add("DiskReadViolation @ $it") }

    private fun MutableSet<String>.write(vararg places: String) = places.forEach { add("DiskWriteViolation @ $it") }

    @Test
    fun aShortUseOfTheAppBreaksNoNewStrictModeRule() = useTheApp(seconds = 150)

    // A screen held on to after it is gone is reported without an Ozen frame; it must still be Ozen's.
    @Test
    fun aScreenThatIsLeakedIsReportedAsOzens() {
        val held = mutableListOf<Activity>()
        // What the app did as it started is already in there when this runs first; a later session reports it.
        val earlier = StrictModeWatch.Seen("DiskReadViolation", "OzenApplication.startingBeforeThisTest", "")
        StrictModeWatch.seen += earlier
        val before = StrictModeWatch.seen.size
        try {
            onMain { StrictModeWatch.install() }
            ActivityScenario.launch(MainActivity::class.java).use { scenario ->
                // Android counts the screens it expects only while a watch is on, so screens closed
                // between sessions are never taken off: after other tests it takes more than a few.
                fun reported() = StrictModeWatch.seen.drop(before).any { it.kind == "InstanceCountViolation" && it.where?.startsWith("MainActivity") == true }
                while (!reported() && held.size < 60) {
                    scenario.onActivity { held += it }
                    scenario.recreate()
                    collectLeaks(times = 1)
                }
                assertTrue("no report of the leaked screen, holding ${held.size}", reported())
            }
        } finally {
            onMain { StrictModeWatch.stop() }
            held.clear()
            StrictModeWatch.seen.subList(before, StrictModeWatch.seen.size).clear()
        }
        assertTrue("the leak test threw away what was seen before it", StrictModeWatch.seen.remove(earlier))
    }

    @Test
    fun tenMinutesOfUseBreaksNoNewStrictModeRule() {
        assumeTrue("name this method to run it", InstrumentationRegistry.getArguments().getString("class").orEmpty().contains("#tenMinutes"))
        useTheApp(seconds = 600)
    }

    @Test
    fun aHomeComputerOutOfReachWithItsBackupDueBreaksNoNewStrictModeRule() {
        val noModel = File(app.cacheDir, "strict-mode-no-model").apply { deleteRecursively(); mkdirs() }
        val before = app.settings.current.value
        val codeBefore = app.homeServerCode.read()
        watched(
            restore = {
                replaceCaptions(null)
                app.homeServerCode.save(codeBefore.orEmpty())
                app.settings.change {
                    it.engine = before.engine
                    it.homeServerAddress = before.homeServerAddress
                }
                noModel.deleteRecursively()
            },
        ) {
            app.settings.change {
                it.engine = TranscriptionEngineKind.HomeServer
                it.homeServerAddress = "127.0.0.1:9"
            }
            app.homeServerCode.save("code-for-the-test")
            replaceCaptions(LoopedAudio(FloatArray(16_000)), modelFolder = noModel)
            ActivityScenario.launch(MainActivity::class.java).use {
                onMain { ListeningService.start(app) }
                waitFor(120, "an offer of the backup") { CaptionState.screen.value.status.action == PhasePresentation.Action.OpenBackupSettings }
                leaveAndComeBack()
                tap("Settings")
                scroll(forward = 12, back = 12)
                back()
                leaveAndComeBack()
                stopCaptions()
            }
        }
    }

    @Test
    fun theWalkthroughAndATranscribedRecordingBreakNoNewStrictModeRule() {
        val clip = File(app.filesDir, "device-test/clip.wav")
        assumeTrue("put clip.wav in ${clip.parent} and the model in ${app.filesDir}", clip.exists() && File(app.filesDir, CaptionSession.MODEL_FILE).exists())
        // Shared through the app's own provider, as another app's voice note arrives.
        val recording = File(app.cacheDir, "shared/strict-mode-recording.wav").apply { parentFile?.mkdirs() }
        DeviceClips.writeWav(recording, DeviceClips.readWav(clip).copyOf(16_000 * 8))
        val history = TranscriptHistoryStore(File(app.filesDir, CaptionSession.HISTORY_FOLDER))
        val kept = history.listSummaries().map { it.id }.toSet()
        watched(
            restore = {
                // Still working if its wait ran out: stopped and waited for before the file goes.
                onMain { app.transcriber.cancel() }
                val gives = SystemClock.elapsedRealtime() + 60_000
                while (app.transcriber.state.value is FileTranscription.Working && SystemClock.elapsedRealtime() < gives) SystemClock.sleep(100)
                onMain { app.transcriber.close() }
                app.settings.change { it.hasCompletedOnboarding = true }
                history.listSummaries().filter { it.id !in kept }.forEach { history.delete(it.id) }
                recording.delete()
            },
        ) {
            replaceCaptions(null)
            app.settings.change { it.hasCompletedOnboarding = false }
            ActivityScenario.launch(MainActivity::class.java).use {
                finishTheWalkthrough()
                stopCaptions()
                onMain { app.transcriber.open(FileProvider.getUriForFile(app, "${app.packageName}.share", recording)) }
                waitFor(60, "the recording's page") { app.transcriber.state.value is FileTranscription.Ready }
                onMain { app.transcriber.start() }
                waitFor(600, "the recording's text") { app.transcriber.state.value.let { it is FileTranscription.Done || it is FileTranscription.Failed } }
                assertTrue("${app.transcriber.state.value}", app.transcriber.state.value is FileTranscription.Done)
                SystemClock.sleep(3_000)
                scroll(forward = 3, back = 3)
            }
        }
    }

    @Test
    fun aStartWithoutTheModelOrTheRoomForItBreaksNoNewStrictModeRule() {
        val noModel = File(app.cacheDir, "strict-mode-no-room").apply { deleteRecursively(); mkdirs() }
        val engineBefore = app.settings.current.value.engine
        val cellularBefore = app.settings.current.value.allowCellularModelDownload
        File(noModel, "${app.settings.current.value.phoneModel.file}.part").writeBytes(ByteArray(1_000))
        watched(
            restore = {
                replaceCaptions(null)
                app.settings.change {
                    it.engine = engineBefore
                    it.allowCellularModelDownload = cellularBefore
                }
                noModel.deleteRecursively()
            },
        ) {
            app.settings.change {
                it.engine = TranscriptionEngineKind.WhisperKit
                it.allowCellularModelDownload = true
            }
            replaceCaptions(LoopedAudio(FloatArray(16_000)), modelFolder = noModel)
            // The phone is asked for its free space as always, and then answers that there is none.
            onMain {
                val asked = app.captions.freeSpace
                app.captions.freeSpace = { asked(); 0L }
            }
            ActivityScenario.launch(MainActivity::class.java).use {
                onMain { ListeningService.start(app) }
                waitFor(120, "the refusal for lack of room") { CaptionState.screen.value.phase.failure?.engineUnavailability?.kind == EngineUnavailability.Kind.NotEnoughStorage }
                leaveAndComeBack()
                stopCaptions()
            }
        }
    }

    @Test
    fun theDiagnosticsScreenBreaksNoNewStrictModeRule() {
        assumeTrue("put the model in ${app.filesDir}", File(app.filesDir, CaptionSession.MODEL_FILE).exists())
        val folder = File(app.cacheDir, "strict-mode-diagnostics").apply { deleteRecursively(); mkdirs() }
        val journalFile = File(folder, "journal.log")
        // The app shares clips from this folder only; the phone's own wait beside it meanwhile.
        val clips = File(app.filesDir, CaptionSession.PROBLEM_AUDIO_FOLDER)
        val aside = File(app.filesDir, "${CaptionSession.PROBLEM_AUDIO_FOLDER}-strict-mode-aside")
        if (!aside.exists()) clips.renameTo(aside)
        val savingBefore = app.settings.current.value.saveHistory
        val addressBefore = app.settings.current.value.homeServerAddress
        val engineBefore = app.settings.current.value.engine
        val codeBefore = app.homeServerCode.read()
        val earlier = System.currentTimeMillis() / 1_000.0 - 60
        SessionJournal(journalFile).apply {
            append("${ProblemSnapshot.HEADER_PREFIX} engine test", earlier)
            append("  line (final): an earlier line kept with a problem", earlier)
            entries()
        }
        val seeded = ProblemAudioStore(clips).save(FloatArray(1_600), 16_000, Instant.ofEpochSecond(earlier.toLong()))!!
        watched(
            restore = {
                replaceCaptions(null)
                app.homeServerCode.save(codeBefore.orEmpty())
                app.settings.change {
                    it.saveHistory = savingBefore
                    it.homeServerAddress = addressBefore
                    it.engine = engineBefore
                }
                folder.deleteRecursively()
                clips.deleteRecursively()
                aside.renameTo(clips)
            },
        ) {
            app.settings.change {
                it.saveHistory = true
                it.engine = TranscriptionEngineKind.WhisperKit
                it.homeServerAddress = "127.0.0.1:9"
            }
            app.homeServerCode.save("code-for-the-test")
            replaceCaptions(LoopedAudio(FloatArray(16_000)), journalFile = journalFile)
            onMain { app.captions.reportSender = { true } }
            ActivityScenario.launch(MainActivity::class.java).use { scenario ->
                onMain { ListeningService.start(app) }
                // A marked problem keeps sound only once captions have heard some.
                waitFor(300, "sound to keep") { app.captions.pipeline.recentAudioSamples.isNotEmpty() }
                scenario.onActivity { activity -> activity.setContent { OzenTheme(dark = false) { DiagnosticsScreen(app.captions, onClose = {}) } } }
                SystemClock.sleep(5_000)
                press("Copy report")
                press("Send the report to the home computer")
                press("Send report")
                backFromTheShareSheet()
                press("Mark a problem now")
                node("what was kept") { it == ProblemNotes.marked(keptSound = true, keptCaptions = true) }
                tap("OK")
                press("Delete the caption lines kept here")
                val title = DiagnosticsReport.clipLabel(seeded.name)
                press(title)
                backFromTheShareSheet()
                deleteByAction(title)
                SystemClock.sleep(5_000)
                stopCaptions()
            }
        }
    }

    private fun reach(label: String): AccessibilityNodeInfo {
        for (action in listOf(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD, AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)) {
            repeat(30) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) automation.clearCache()
                find(automation.rootInActiveWindow) { node -> node.isVisibleToUser && words(node).any { it == label } }?.let { return it }
                find(automation.rootInActiveWindow) { it.isScrollable }?.performAction(action)
                SystemClock.sleep(600)
            }
        }
        return node(label) { it == label }
    }

    private fun press(label: String) {
        var target: AccessibilityNodeInfo? = reach(label)
        while (target != null && !target.isClickable) target = target.parent
        assertTrue("$label could not be tapped", target?.performAction(AccessibilityNodeInfo.ACTION_CLICK) == true)
        SystemClock.sleep(3_000)
    }

    private fun deleteByAction(label: String) {
        var target: AccessibilityNodeInfo? = reach(label)
        while (target != null && target.actionList.none { it.label == "Delete" }) target = target.parent
        val delete = target?.actionList?.first { it.label == "Delete" }
        assertTrue("$label could not be deleted", delete != null && target.performAction(delete.id))
        SystemClock.sleep(3_000)
    }

    private fun finishTheWalkthrough() {
        waitNode("the walkthrough") { node -> words(node).any { it == "Next" } }
        val gives = SystemClock.elapsedRealtime() + 120_000
        while (!app.settings.current.value.hasCompletedOnboarding) {
            assertTrue("the walkthrough did not end", SystemClock.elapsedRealtime() < gives)
            // A page slides in slowly on an emulator, and the tree read a moment ago can be the page before.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) automation.clearCache()
            val root = automation.rootInActiveWindow
            var target = find(root) { node -> words(node).any { it == "Start" } } ?: find(root) { node -> words(node).any { it == "Next" } }
            while (target != null && !target.isClickable) target = target.parent
            target?.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            SystemClock.sleep(2_000)
        }
    }

    private fun watched(restore: () -> Unit, use: () -> Unit) {
        var finished = false
        try {
            onMain { StrictModeWatch.install() }
            checkTheWatchSees()
            use()
            collectLeaks()
            checkTheWatchSees()
            finished = true
        } finally {
            StrictModeWatch.paused = true
            automation.setRotation(UiAutomation.ROTATION_UNFREEZE)
            restore()
            app.settings.waitForWrites()
            // Off between tests: whatever runs next is not this test's to answer for.
            onMain { StrictModeWatch.stop() }
            if (!finished) StrictModeWatch.seen.clear()
            StrictModeWatch.paused = false
        }
        report()
    }

    private fun useTheApp(seconds: Int) {
        val clip = File(app.filesDir, "device-test/clip.wav")
        assumeTrue("put clip.wav in ${clip.parent} and the model in ${app.filesDir}", clip.exists() && File(app.filesDir, CaptionSession.MODEL_FILE).exists())
        val samples = DeviceClips.readWav(clip)
        val history = TranscriptHistoryStore(File(app.filesDir, CaptionSession.HISTORY_FOLDER))
        val saved = savedConversations()
        val before = app.settings.current.value.copy()
        val alertsBefore = app.settings.current.value.keywordAlerts
        val hideBefore = app.settings.current.value.display.autoHideControls
        watched(
            restore = {
                replaceCaptions(null)
                saved.forEach { history.delete(it.id) }
                app.settings.change {
                    it.keywordAlerts = alertsBefore
                    it.display = it.display.copy(autoHideControls = hideBefore)
                    it.takeMeasuredSpeedFrom(before)
                }
            },
        ) {
            saved.forEach(history::save)
            app.settings.change { it.display = it.display.copy(autoHideControls = false) }
            aStartOnTheRealMicrophone()
            replaceCaptions(LoopedAudio(samples))
            onMain { for (word in WORDS) app.captions.addAlert(word) }
            ActivityScenario.launch(MainActivity::class.java).use { drive(seconds) }
        }
    }

    private fun drive(seconds: Int) {
        val ends = SystemClock.elapsedRealtime() + seconds * 1_000L
        onMain { ListeningService.start(app) }
        waitFor(300, "a finished caption") { CaptionState.screen.value.lines.any { it.isFinal } }
        waitFor(300, "a word alert") { CaptionState.screen.value.heard != null }
        SystemClock.sleep(seconds * 200L)

        tap("History")
        type(SEARCHED)
        tap(LONG_TITLE)
        node("the open conversation") { it.contains("pomegranate", ignoreCase = true) || it.contains(LONG_TITLE) }
        scroll(forward = 15, back = 5)
        automation.setRotation(UiAutomation.ROTATION_FREEZE_90)
        SystemClock.sleep(5_000)
        scroll(forward = 3, back = 3)
        automation.setRotation(UiAutomation.ROTATION_FREEZE_0)
        SystemClock.sleep(3_000)
        back()
        type("")
        scroll(forward = 6, back = 6)
        back()

        tap("Settings")
        scroll(forward = 12, back = 12)
        back()

        leaveAndComeBack()

        val before = CaptionState.screen.value.lines.lastOrNull()?.id
        waitFor(300, "captions still arriving") { CaptionState.screen.value.lines.lastOrNull()?.id != before }
        SystemClock.sleep(maxOf(0L, ends - SystemClock.elapsedRealtime()))
        stopCaptions()
    }

    private fun leaveAndComeBack() {
        automation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_HOME)
        SystemClock.sleep(8_000)
        shell("am start -W -n ${app.packageName}/${MainActivity::class.java.name} -a android.intent.action.MAIN -c android.intent.category.LAUNCHER")
        SystemClock.sleep(3_000)
    }

    private fun stopCaptions() {
        onMain { app.captions.stopFromNotification() }
        app.stopService(Intent(app, ListeningService::class.java))
        SystemClock.sleep(3_000)
    }

    private fun aStartOnTheRealMicrophone() {
        ActivityScenario.launch(MainActivity::class.java).use {
            // Sounds only: a model load left half done here reads to the next
            // session as a crash, and the runner's fetcher then calls the file damaged.
            onMain { ListeningService.startSoundsOnly(app) }
            SystemClock.sleep(20_000)
            stopCaptions()
        }
    }

    private fun replaceCaptions(
        audio: AudioCapturing?,
        modelFolder: File = app.filesDir,
        journalFile: File = File(app.filesDir, CaptionSession.JOURNAL_FILE),
    ) {
        val was = StrictModeWatch.paused
        StrictModeWatch.paused = true
        onMain {
            app.captions.close()
            CaptionState.clear()
        }
        StrictModeWatch.paused = was
        onMain {
            val next = if (audio == null) {
                CaptionSession(app, app.settings, app.homeServerCode, app.cloudKeys)
            } else {
                CaptionSession(app, app.settings, app.homeServerCode, app.cloudKeys, audio, modelFolder = modelFolder, journalFile = journalFile)
            }
            next.launchHandled = true
            app.replaceCaptions(next)
        }
    }

    private fun savedConversations(): List<TranscriptSessionRecord> {
        val now = System.currentTimeMillis() / 1_000.0
        fun conversation(title: String?, startedAt: Double, lines: Int, text: (Int) -> String) = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + lines * 3,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = null,
            inputName = null,
            segments = List(lines) { SavedSegment(UUID.randomUUID(), text(it), null, null, startedAt + it * 3, true) },
            title = title,
        )
        val long = conversation(LONG_TITLE, now - 86_400, 3_000) { "Line $it of the talk about the $SEARCHED harvest and the morning bus" }
        return listOf(long) + List(60) { day -> conversation(null, now - (day + 2) * 86_400.0, 80) { "An ordinary line $it from an earlier day" } }
    }

    private fun checkTheWatchSees() {
        val before = StrictModeWatch.seen.size
        onMain { File(app.filesDir, "strict-mode-control").exists() }
        instrumentation.waitForIdleSync()
        assertTrue("StrictMode no longer reports the main thread: ${StrictMode.getThreadPolicy()}", StrictModeWatch.seen.size > before)
    }

    private fun collectLeaks(times: Int = 6) {
        repeat(times) {
            Runtime.getRuntime().gc()
            System.runFinalization()
            SystemClock.sleep(500)
        }
    }

    private fun report() {
        val ours = StrictModeWatch.seen.filter { it.where != null }.groupBy { it.key }.toSortedMap()
        for ((key, all) in ours) {
            Log.w(TAG, "${all.size}x $key")
            all.first().stack.lines().chunked(30).forEach { Log.w(TAG, it.joinToString("\n")) }
        }
        val new = ours.keys - allowed
        StrictModeWatch.seen.clear()
        assertTrue("new StrictMode violations from Ozen code:\n" + new.joinToString("\n") { "${ours.getValue(it).size}x $it" }, new.isEmpty())
    }

    private fun onMain(step: () -> Unit) = instrumentation.runOnMainSync(step)

    private fun waitFor(seconds: Int, what: String, done: () -> Boolean) {
        val gives = SystemClock.elapsedRealtime() + seconds * 1_000L
        while (!done()) {
            assertTrue("no $what within $seconds s: ${CaptionState.screen.value.phase}", SystemClock.elapsedRealtime() < gives)
            SystemClock.sleep(500)
        }
    }

    private fun find(from: AccessibilityNodeInfo?, matches: (AccessibilityNodeInfo) -> Boolean): AccessibilityNodeInfo? {
        if (from == null) return null
        if (matches(from)) return from
        for (index in 0 until from.childCount) find(from.getChild(index), matches)?.let { return it }
        return null
    }

    private fun words(node: AccessibilityNodeInfo) = listOfNotNull(node.text, node.contentDescription).map { it.toString() }

    private fun waitNode(what: String, matches: (AccessibilityNodeInfo) -> Boolean): AccessibilityNodeInfo {
        repeat(40) {
            find(automation.rootInActiveWindow, matches)?.let { return it }
            SystemClock.sleep(500)
        }
        val shown = mutableListOf<String>()
        find(automation.rootInActiveWindow) { shown += words(it); false }
        throw AssertionError("no $what on the screen, which shows $shown")
    }

    private fun node(what: String, matches: (String) -> Boolean) = waitNode(what) { node -> words(node).any(matches) }

    private fun tap(label: String) {
        var target: AccessibilityNodeInfo? = node(label) { it == label || label == LONG_TITLE && it.contains(label) }
        while (target != null && !target.isClickable) target = target.parent
        assertTrue("$label could not be tapped", target?.performAction(AccessibilityNodeInfo.ACTION_CLICK) == true)
        SystemClock.sleep(2_000)
    }

    private fun type(text: String) {
        val field = waitNode("search field") { it.isEditable }
        val value = Bundle().apply { putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, text) }
        assertTrue("the search could not be typed", field.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, value))
        SystemClock.sleep(4_000)
    }

    private fun scroll(forward: Int, back: Int) {
        for ((times, action) in listOf(forward to AccessibilityNodeInfo.ACTION_SCROLL_FORWARD, back to AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD)) {
            repeat(times) {
                find(automation.rootInActiveWindow) { it.isScrollable }?.performAction(action)
                SystemClock.sleep(400)
            }
        }
    }

    private fun back() {
        automation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK)
        SystemClock.sleep(2_000)
    }

    // Back pressed before the slow sheet has a window makes Android call it frozen, and that box then covers every later screen.
    private fun backFromTheShareSheet() {
        waitFor(60, "share sheet with input focus") {
            val owner = automation.rootInActiveWindow?.packageName?.toString()
            !owner.isNullOrEmpty() && owner != app.packageName && owner in automation.inputWindow()
        }
        back()
        waitFor(30, "Ozen after the share sheet") { app.packageName in automation.inputWindow() }
    }

    private fun shell(command: String) {
        ParcelFileDescriptor.AutoCloseInputStream(automation.executeShellCommand(command)).use { it.readBytes() }
    }

    private companion object {
        const val TAG = "OzenStrict"
        const val SEARCHED = "pomegranate"
        const val LONG_TITLE = "The long strict mode talk"
        val WORDS = listOf("עיר", "רחובות", "בית", "ומה", "שמה", "מחוז")
    }
}

class LoopedAudio(private val samples: FloatArray) : AudioCapturing {
    @Volatile
    private var stopped = false

    override val availableInputs = listOf(AudioInputDescriptor("builtInMic:clip", "Clip", AudioPortType.BuiltInMic))
    override val selectedInputUID: String = availableInputs.first().uid
    override val inputLevel = 0f
    override var onInputsChanged: (() -> Unit)? = null
    override var onCaptureLost: (() -> Unit)? = null

    override suspend fun requestPermission() = AudioPermission.Granted

    override suspend fun prepareSession(preferredInputUID: String?) {}

    override fun startCapture(): Flow<FloatArray> = flow {
        stopped = false
        val room = Random(ClipAudio.ROOM_SEED)
        while (!stopped) {
            for (start in samples.indices step ClipAudio.CHUNK) {
                if (stopped) return@flow
                emit(samples.copyOfRange(start, minOf(start + ClipAudio.CHUNK, samples.size)))
                delay(100)
            }
            repeat(PAUSE_CHUNKS) {
                if (stopped) return@flow
                emit(ClipAudio.roomNoise(room))
                delay(100)
            }
        }
    }

    override fun stopCapture() {
        stopped = true
    }

    override fun selectInput(uid: String) {}

    override fun refreshInputs() {}

    private companion object {
        const val PAUSE_CHUNKS = 25
    }
}
