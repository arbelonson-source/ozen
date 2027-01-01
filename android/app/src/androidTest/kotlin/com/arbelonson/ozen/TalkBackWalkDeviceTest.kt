package com.arbelonson.ozen

import android.net.Uri
import androidx.activity.compose.setContent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.hasContentDescription
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.LayoutDirection
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AppLanguage
import com.arbelonson.ozen.core.AwayAlertsNotice
import com.arbelonson.ozen.core.CaptionsStopAnnouncer
import com.arbelonson.ozen.core.BatteryWarning
import com.arbelonson.ozen.core.FileModelChoice
import com.arbelonson.ozen.core.FileTranscription
import com.arbelonson.ozen.core.EngineUnavailability
import com.arbelonson.ozen.core.HistoryRetention
import com.arbelonson.ozen.core.HistorySave
import com.arbelonson.ozen.core.HomeServer
import com.arbelonson.ozen.core.HomeServerRelease
import com.arbelonson.ozen.core.HomeServerUpdateNotice
import com.arbelonson.ozen.core.KeywordAlert
import com.arbelonson.ozen.core.KeywordPill
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.PhoneModelSwitch
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.RecordingImport
import com.arbelonson.ozen.core.SavedSegment
import com.arbelonson.ozen.core.SoundAlert
import com.arbelonson.ozen.core.SoundAlertPreferences
import com.arbelonson.ozen.core.SoundEventCatalog
import com.arbelonson.ozen.core.SavedSpeaker
import com.arbelonson.ozen.core.SpeakerProfile
import com.arbelonson.ozen.core.TranscribedLine
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.TranscriptSessionRecord
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.WordFix
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import android.app.Notification
import java.io.File
import java.util.concurrent.CopyOnWriteArrayList
import java.util.UUID
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

@RunWith(Parameterized::class)
class TalkBackWalkDeviceTest(private val language: UILanguage) {
    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun languages() = listOf(UILanguage.English, UILanguage.Hebrew)

        private const val HOME = "192.168.1.20"
    }

    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private val languageBefore = Localization.language
    private val appLanguageBefore = app.settings.current.value.appLanguage
    private val spokenBefore = app.settings.current.value.spokenLanguage
    private val engineBefore = app.settings.current.value.engine
    private val homeBefore = app.settings.current.value.homeServerAddress
    private val store = TranscriptHistoryStore(File(app.filesDir, CaptionSession.HISTORY_FOLDER))
    private val seeded = mutableListOf<UUID>()
    private val rightToLeft get() = language.isRightToLeft

    @After
    fun restore() {
        seeded.forEach(store::delete)
        compose.runOnUiThread {
            app.pairing.paired.value = false
            CaptionState.homeComputerAnswered(HOME, HomeServerRelease.OLDEST_CURRENT)
            CaptionState.clear()
            app.settings.change {
                it.appLanguage = appLanguageBefore
                it.spokenLanguage = spokenBefore
                it.engine = engineBefore
                it.homeServerAddress = homeBefore
            }
        }
        app.settings.waitForWrites()
        Localization.language = languageBefore
    }

    private fun show(content: @Composable () -> Unit) {
        Localization.language = language
        val direction = if (rightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalLayoutDirection provides direction) {
                    OzenTheme(dark = true) { Surface(Modifier.fillMaxSize()) { content() } }
                }
            }
        }
        compose.waitForIdle()
    }

    private fun page(content: @Composable () -> Unit) = show {
        Column(Modifier.safeDrawingPadding().verticalScroll(rememberScrollState())) { content() }
    }

    private fun openApp() {
        app.settings.change { it.appLanguage = if (rightToLeft) AppLanguage.Hebrew else AppLanguage.English }
        app.settings.waitForWrites()
        compose.activityRule.scenario.recreate()
        compose.waitForIdle()
        Localization.language = language
    }

    private fun waitFor(text: String) = compose.waitUntil(15_000) {
        compose.onAllNodes(hasText(text, substring = true) or hasContentDescription(text, substring = true)).fetchSemanticsNodes().isNotEmpty()
    }

    private fun walk(screen: String): List<TalkBackStop> {
        compose.waitForIdle()
        val seen = LinkedHashMap<String, TalkBackStop>()
        val problems = LinkedHashSet<String>()
        var last = ""
        for (turn in 0 until 12) {
            val stops = TalkBackWalk.stops()
            val now = stops.joinToString { "${it.label}@${it.bounds.top}" }
            if (now == last) break
            last = now
            problems += TalkBackWalk.problems(stops, rightToLeft)
            stops.forEach { seen.putIfAbsent(it.label, it) }
            if (!TalkBackWalk.scrollForward()) break
            compose.waitForIdle()
        }
        assertTrue("$screen in $language:\n${problems.joinToString("\n")}\n--\n${TalkBackWalk.describe(seen.values.toList())}", problems.isEmpty())
        assertTrue("$screen in $language has nothing to read", seen.isNotEmpty())
        return seen.values.toList()
    }

    private fun List<TalkBackStop>.named(text: String): TalkBackStop =
        firstOrNull { text in it.label } ?: throw AssertionError("nothing says \"$text\" in:\n${TalkBackWalk.describe(this)}")

    private fun List<TalkBackStop>.assertHeadings(vararg titles: String) {
        for (title in titles) assertTrue("\"$title\" is not a heading:\n${TalkBackWalk.describe(this)}", named(title).heading)
    }

    @Test
    fun theBannersAboveTheCaptions() {
        show {
            Column(Modifier.safeDrawingPadding().verticalScroll(rememberScrollState())) {
                HomeComputerOutOfDateBanner(HOME, onHelp = {}, onDismiss = {}, talkBack = false)
                SavingTroubleBanner(settingsUnreadable = false, onlyUnreadable = false, onDismiss = {})
                BatteryBanner(BatteryWarning.Low(19), onDismiss = {})
                MicrophoneDropBanner("Microphone unplugged", "The phone is listening", onChooseMicrophone = {}, onDismiss = {})
                EmergencyChannelBanner(EmergencyChannelNotice.Warning.Off) {}
                AwayAlertsBlockedBanner {}
                SoundAlertsNotWorkingBanner()
                StartRefusedBanner()
                HeardPill(KeywordPill.text("grandma", "Dana"), Modifier.clickable(onClickLabel = tr("סגירה", "Close"), role = Role.Button) {})
            }
        }
        val stops = walk("the banners")
        stops.named(HomeServerUpdateNotice.title())
        for (title in listOf(EmergencyChannelNotice.title(EmergencyChannelNotice.Warning.Off), AwayAlertsNotice.title(), "19%")) {
            assertTrue("$title is not announced as it arrives", stops.named(title).live)
        }
        stops.named(tr("סגירה", "Close"))
        assertTrue(stops.named("grandma").actionable)
    }

    @Test
    fun theHomeComputerNoticeOnTheCaptionScreenAndInSettings() {
        app.settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = HOME
        }
        openApp()
        compose.runOnUiThread { CaptionState.homeComputerAnswered(HOME, "v0.4.0") }
        waitFor(HomeServerUpdateNotice.title())
        val captions = walk("the caption screen with the home computer notice")
        assertTrue(captions.named(HomeServerUpdateNotice.title()).actionable)
        captions.named(tr("היסטוריה", "History"))
        compose.onNodeWithText(tr("הגדרות", "Settings")).performClick()
        waitFor(HomeServerUpdateNotice.helpButton())
        compose.onNodeWithText(HomeServerUpdateNotice.helpButton()).performScrollTo()
        val settings = walk("Settings with the home computer note")
        assertTrue(settings.named(HomeServerUpdateNotice.helpButton()).actionable)
    }

    @Test
    fun theCaptionLinesAndTheButtonsUnderThem() {
        openApp()
        val lines = listOf("Come at 10:30 with 3 kids", "שלום לכולם").mapIndexed { at, text ->
            TranscriptSegment(id = UUID.randomUUID(), text = text, isCommitted = true, startTimestamp = at.toDouble(), lastUpdateTimestamp = at.toDouble())
        }
        compose.runOnUiThread {
            CaptionState.show(PipelinePhase.Paused, engine = null, interruptedBySystem = false, scheduledRetry = null, segments = lines)
        }
        waitFor("10:30")
        val stops = walk("the caption screen")
        for (button in listOf(tr("היסטוריה", "History"), tr("להגיד משהו בקול", "Say something out loud"), tr("ניקוי", "Clear"), tr("הגדרות", "Settings"))) {
            val stop = stops.named(button)
            assertTrue(stop.actionable)
            assertTrue("a plain button is announced as a choice: $stop", !stop.checkable && !stop.selected)
        }
        val first = stops.indexOfFirst { "10:30" in it.label }
        val second = stops.indexOfFirst { "שלום לכולם" in it.label }
        assertTrue(first in 0 until second)
        compose.onNodeWithText(tr("הגדרות", "Settings")).performClick()
        val choose = tr("בחירת מיקרופון", "Choose microphone")
        waitFor(choose)
        val mic = walk("microphone in settings").named(choose)
        assertTrue(mic.actionable && !mic.checkable && !mic.selected)
    }

    private fun modelPicker(spoken: UILanguage) {
        app.settings.change { it.spokenLanguage = spoken }
        val settings = app.settings.current.value
        page { PhoneModelPicker(settings, FakePhoneModels(app.settings), chooseBestAfterTest = false) }
        val stops = walk("the model list for $spoken")
        val models = stops.filter { it.checkable }
        assertTrue("no model says whether it is chosen:\n${TalkBackWalk.describe(stops)}", models.isNotEmpty())
        assertTrue(models.count { it.checked || it.selected } <= 1)
    }

    @Test
    fun theModelListForAmharic() = modelPicker(UILanguage.Amharic)

    @Test
    fun theModelListForHindi() = modelPicker(UILanguage.Hindi)

    @Test
    fun theSetupModelPage() {
        app.settings.change { it.spokenLanguage = UILanguage.Amharic }
        val settings = app.settings.current.value
        show {
            OnboardingScreen(settings, true, true, true, {}, {}, {}, {}, {}, FakePhoneModels(app.settings), {}, {}, {}, onFontSize = {})
        }
        val title = tr("מודל הדיבור", "The speech model")
        for (turn in 0 until 8) {
            if (TalkBackWalk.stops().any { it.label == title }) break
            compose.onNodeWithText(tr("הבא", "Next")).performClick()
            compose.waitForIdle()
        }
        walk("the setup model page").assertHeadings(title)
    }

    private fun seedConversation(): UUID {
        val startedAt = System.currentTimeMillis() / 1_000.0 - 600
        val said = listOf(
            Triple("Come back at 10:30 on Sunday", "Dana", 0),
            Triple("The pharmacy is at 25 Herzl street", "Noa", 1),
            Triple("נגיע בשש עם 3 ילדים", "Dana", 0),
        )
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 90,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            title = "Doctor visit",
            segments = said.mapIndexed { at, (text, name, cluster) ->
                SavedSegment(UUID.randomUUID(), text, name, cluster, startedAt + at * 20, true, isStarred = at == 1)
            },
        )
        store.save(record)
        seeded += record.id
        return record.id
    }

    @Test
    fun aSavedConversation() {
        val id = seedConversation()
        show { ConversationScreen(app.captions.savedConversations, id, query = "", marksUncertain = true, emphasizeNumbers = true, captionSize = 24.0, onClose = {}, languageCode = "en") }
        waitFor(tr("מספרים שנאמרו", "Numbers mentioned"))
        val stops = walk("a saved conversation")
        stops.assertHeadings("Doctor visit", tr("סיכום", "Summary"), tr("מספרים שנאמרו", "Numbers mentioned"))
    }

    @Test
    fun aHistorySearchAndTheConversationItOpens() {
        seedConversation()
        show { HistoryScreen(app.captions.savedConversations, saving = true, retention = HistoryRetention.Forever, marksUncertain = true, emphasizeNumbers = true, captionSize = 24.0, onClose = {}, languageCode = "en") }
        waitFor("Doctor visit")
        walk("History")
        show { ConversationScreen(app.captions.savedConversations, seeded.single(), query = "pharmacy", marksUncertain = true, emphasizeNumbers = true, captionSize = 24.0, onClose = {}, languageCode = "en") }
        waitFor("pharmacy")
        val found = walk("a conversation opened from a search")
        assertTrue("the match is not said to be one", found.named("pharmacy").state.isNotEmpty())
    }

    @Test
    fun theStarredLines() {
        seedConversation()
        show { StarredLinesScreen(app.captions.savedConversations, marksUncertain = true, emphasizeNumbers = true, captionSize = 24.0, onClose = {}, languageCode = "en") }
        waitFor("pharmacy")
        walk("the starred lines").named("pharmacy")
    }

    @Test
    fun theSpeakerChips() {
        show {
            NameSpeakerDialog("Good evening", hasVoice = true, savedNames = listOf("Dana", "Shira"), onSave = { _, _ -> true }, onDismiss = {}, languageCode = "en")
        }
        compose.onNodeWithText("Dana").performClick()
        val stops = walk("naming a speaker")
        val chosen = stops.first { it.actionable && it.label == "Dana" && it.checkable }
        assertTrue("the chosen name is not said to be chosen", chosen.checked || chosen.selected)
        val other = stops.named("Shira")
        assertTrue(!other.checked && !other.selected)
    }

    @Test
    fun theSavedSpeakers() {
        val speakers = object : SpeakerBook {
            override val inputLevel = 0f
            override fun needsNewRecording(speaker: SavedSpeaker) = false
            override fun renameSpeaker(name: String, to: String) {}
            override fun removeSpeaker(name: String) {}
            override fun setSpeakerSeparation(threshold: Float) {}
            override suspend fun recordSpeaker(name: String, seconds: Double, onProgress: (Double) -> Unit) = false
            override suspend fun addRecordings(recordings: List<Uri>): RecordingImport.Result = throw UnsupportedOperationException()
        }
        page { SavedSpeakersSection(listOf(SpeakerProfile(name = "Dana", embedding = FloatArray(512) { 0.1f })), speakers, onAdd = {}) }
        val stops = walk("the saved speakers")
        assertTrue(stops.named("Dana").actionable)
        stops.assertHeadings(tr("דוברים שמורים", "Saved speakers"))
    }

    @Test
    fun theWordsAndTheirFixes() {
        show { WordsScreen(listOf("Herzl", "Dana"), listOf("Noa"), {}, listOf(WordFix("dina", "Dana")), {}, {}) }
        walk("names and words").assertHeadings(tr("תיקוני מילים", "Word fixes"))
    }

    @Test
    fun theImportantWords() {
        show { ImportantWordsScreen(listOf(KeywordAlert(phrase = "grandma")), listOf("Herzl"), "en", UILanguage.English, emptyList(), onChange = {}, onClose = {}) }
        val word = walk("the words that alert").first { it.checkable && "grandma" in it.label }
        assertTrue(word.checked)
    }

    @Test
    fun theFixWordDialog() {
        val first = if (rightToLeft) "דינה" else "Dina"
        val line = if (rightToLeft) "דינה כבר כאן" else "Dina is here"
        show { FixWordDialog(line, language.languageCode, emptyList(), onSave = { _, _, _ -> }, onDismiss = {}) }
        compose.onNode(hasText(first) or hasContentDescription(first)).performClick()
        val stops = walk("fixing a word")
        assertTrue(stops.first { it.label.startsWith(first) && it.checkable }.checked)
    }

    @Test
    fun diagnostics() {
        show { DiagnosticsScreen(app.captions, onClose = {}) }
        walk("Diagnostics").assertHeadings(tr("אבחון", "Diagnostics"), tr("מצב", "Status"))
    }

    @Test
    fun aRecordingBeforeAndAfterItIsTurnedIntoText() {
        val model = FileModelChoice.toDownload(UILanguage.Amharic)
        val ready = FileTranscription.Ready("Interview.m4a", UILanguage.Amharic, model, listOf(model), model, 60.0, captionsRunning = false)
        val done = FileTranscription.Done("Interview.m4a", UILanguage.English, model, listOf(TranscribedLine(0.0, 2.0, "Good morning"), TranscribedLine(65.0, 67.0, "See you at 6")), HistorySave.Off)
        val state = mutableStateOf<FileTranscription>(ready)
        show { TranscribeScreen(app.transcriber, state.value, onClose = {}) }
        walk("a recording about to be turned into text")
        compose.runOnUiThread { state.value = done }
        waitFor("Good morning")
        val stops = walk("the text of a recording")
        assertTrue(stops.indexOfFirst { "Good morning" in it.label } < stops.indexOfFirst { "See you at 6" in it.label })
    }

    @Test
    fun theQuestionAfterPairing() {
        openApp()
        compose.runOnUiThread { app.pairing.paired.value = true }
        waitFor(tr("סגירה", "Close"))
        val stops = walk("the message after pairing")
        assertEquals(true, stops.any { it.actionable })
    }

    private fun roleOf(text: String): Role? =
        compose.onAllNodes(hasText(text, substring = true) or hasContentDescription(text, substring = true)).fetchSemanticsNodes()
            .firstNotNullOfOrNull { it.config.getOrNull(SemanticsProperties.Role) }

    private fun List<TalkBackStop>.assertButton(text: String): TalkBackStop {
        val stop = named(text)
        assertTrue("\"$text\" is not a button (role ${roleOf(text)}):\n${TalkBackWalk.describe(this)}", stop.actionable && roleOf(text) == Role.Button)
        return stop
    }

    @Test
    fun theCarbonMonoxideAlertIsShownAndSaidAsAnEmergency() {
        openApp()
        val monoxide = SoundEventCatalog.event("carbon_monoxide_alarm")!!
        val said = CopyOnWriteArrayList<String>()
        val readerBefore = ScreenReader.isOn
        val announceBefore = ScreenReader.announce
        try {
            ScreenReader.isOn = { true }
            ScreenReader.announce = { _, text -> said += text }
            compose.waitUntil(5_000) { app.captions.appIsActive }
            val heardAt = System.currentTimeMillis() / 1_000.0
            val alert = SoundAlert(event = monoxide, confidence = 0.9, timestamp = heardAt)
            compose.runOnUiThread { app.captions.pipeline.onSoundAlert?.invoke(alert) }
            compose.waitUntil(10_000) { said.isNotEmpty() }
            val name = if (rightToLeft) "גלאי פחמן חד-חמצני" else "Carbon monoxide alarm"
            assertEquals(listOf((if (rightToLeft) "שימו לב! " else "Attention! ") + name), said.toList())
            compose.runOnUiThread { CaptionState.sound(alert) }
            waitFor(name)
            walk("the carbon monoxide alert").assertButton(tr("התראה: %1", "Alert: %1", listOf(name)))
        } finally {
            ScreenReader.isOn = readerBefore
            ScreenReader.announce = announceBefore
            compose.runOnUiThread { CaptionState.clear() }
        }
    }

    private fun soundAlertsPage(flashLight: Boolean, tried: (refused: () -> Unit) -> Unit = {}) = show {
        SoundAlertsScreen(
            preferences = SoundAlertPreferences(),
            onChange = {},
            nearMiss = { null },
            onFeel = { _, _ -> },
            onSoundsOnly = {},
            onClose = {},
            flashLight = flashLight,
            onFlashLight = {},
            onTryLight = tried,
        )
    }

    @Test
    fun aPhoneWithoutACameraLightSaysSo() {
        val availableBefore = CameraLight.isAvailable
        try {
            CameraLight.isAvailable = { false }
            soundAlertsPage(flashLight = false)
            walk("a phone without a camera light").named(tr("בטלפון הזה אין פנס מצלמה", "This phone has no camera light"))
        } finally {
            CameraLight.isAvailable = availableBefore
        }
    }

    @Test
    fun theCameraLightSettingAndItsTryButton() {
        val availableBefore = CameraLight.isAvailable
        val readerBefore = ScreenReader.isOn
        val announceBefore = ScreenReader.announce
        val said = CopyOnWriteArrayList<String>()
        try {
            ScreenReader.isOn = { true }
            ScreenReader.announce = { _, text -> said += text }
            CameraLight.isAvailable = { true }
            soundAlertsPage(flashLight = true) { refused -> refused() }
            val light = tr("הבהוב בפנס המצלמה", "Flash the camera light")
            compose.onNodeWithText(light).performScrollTo()
            val stops = walk("the camera light setting")
            val toggle = stops.first { it.checkable && light in it.label }
            assertTrue("the camera light setting is not a switch that is on:\n${TalkBackWalk.describe(stops)}", roleOf(light) == Role.Switch && toggle.checked)
            val tryLabel = tr("לנסות", "Try it")
            val tryIt = stops.assertButton("$tryLabel, $light")
            compose.onNode(hasContentDescription("$tryLabel, $light")).performScrollTo().performClick()
            assertEquals(listOf(tr("פנס המצלמה מהבהב", "Flashing the camera light")), said.toList())
            val inUse = tr("פנס המצלמה בשימוש כרגע. אפשר לנסות שוב אחרי סגירת המצלמה.", "The camera light is in use right now. Try again after closing the camera.")
            waitFor(inUse)
            assertTrue("the \"in use\" note is not announced as it arrives", walk("the camera light in use").named(inUse).live)
        } finally {
            CameraLight.isAvailable = availableBefore
            ScreenReader.isOn = readerBefore
            ScreenReader.announce = announceBefore
        }
    }

    @Test
    fun tryAgainAfterAFailedModelSwitch() {
        app.settings.change { it.spokenLanguage = UILanguage.Hebrew }
        val models = FakePhoneModels(app.settings)
        val settings = app.settings.current.value
        page { PhoneModelPicker(settings, models, chooseBestAfterTest = false) }
        val file = PhoneModelCatalog.offered(UILanguage.Hebrew)[1].file
        compose.runOnUiThread { models.switching.value = PhoneModelSwitch.Failed(file) }
        waitFor(tr("נסו שוב", "Try again"))
        walk("the model list after a failed switch").assertButton(tr("נסו שוב", "Try again"))
        val model = PhoneModelCatalog.all.first()
        val lighter = PhoneModelCatalog.all.last()
        show { ModelLoadCrashCard(model, lighter, inUseBytes = null, switching = PhoneModelSwitch.Failed(lighter.file), onSwitch = {}, onRetry = {}) }
        val card = walk("the crash card after a failed switch")
        card.assertButton(tr("הורדת ״\u2068%1\u2069״ שוב", "Download %1 again", listOf(lighter.displayName)))
        card.assertButton(tr("נסו שוב", "Try again"))
    }

    @Test
    fun theDownloadNotificationButtonsAreNamedInTheAppLanguage() {
        Localization.language = language
        val file = PhoneModelCatalog.all.first().file
        val progress = ModelDownloadService.notification(app, PhoneModelSwitch.Downloading(file, 0.3))
        val failed = ModelDownloadService.endedNotice(app, PhoneModelSwitch.Failed(file))!!
        assertEquals(listOf(if (rightToLeft) "ביטול" else "Cancel"), progress.actions.map { it.title.toString() })
        assertEquals(listOf(if (rightToLeft) "נסו שוב" else "Try again"), failed.actions.map { it.title.toString() })
        for (notification in listOf(progress, failed)) {
            val said = listOf(Notification.EXTRA_TITLE, Notification.EXTRA_TEXT).mapNotNull { notification.extras.getCharSequence(it)?.toString() }.joinToString(" ")
            assertEquals("\"$said\" is not in $language", rightToLeft, said.any { it in 'א'..'ת' })
        }
    }

    @Test
    fun shareAsSubtitlesIsAButton() {
        val id = seedConversation()
        show { ConversationScreen(app.captions.savedConversations, id, query = "", marksUncertain = true, emphasizeNumbers = true, captionSize = 24.0, onClose = {}, languageCode = language.languageCode) }
        waitFor(tr("שיתוף ככתוביות (SRT)", "Share as subtitles (.srt)"))
        walk("a saved conversation with the subtitles share").assertButton(tr("שיתוף ככתוביות (SRT)", "Share as subtitles (.srt)"))
    }

    @Test
    fun theHomeComputerBusyNoticeIsReadAndAnnounced() {
        val address = "ws://192.168.1.20:8765"
        app.settings.change {
            it.engine = TranscriptionEngineKind.HomeServer
            it.homeServerAddress = address
        }
        openApp()
        val busy = PipelineFailure(PipelineFailure.Kind.EngineUnavailable, "test", EngineUnavailability(EngineUnavailability.Kind.HomeServerUnreachable, HomeServer.BUSY_PREFIX))
        compose.runOnUiThread {
            CaptionState.clear()
            CaptionState.show(PipelinePhase.Failed(busy), engine = TranscriptionEngineKind.HomeServer, interruptedBySystem = false, scheduledRetry = null, segments = emptyList())
        }
        val title = if (rightToLeft) "המחשב בבית עסוק עם טלפונים אחרים. אוזן תנסה שוב בעוד רגע." else "The home computer is busy with other phones. Ozen tries again in a moment."
        waitFor(title)
        val stop = walk("the home computer busy notice").named(title)
        walk("the home computer busy notice").assertButton(tr("נסו שוב", "Try again"))
        val status = PhasePresentation(PipelinePhase.Failed(busy), TranscriptionEngineKind.HomeServer, false, null, spokenLanguage = UILanguage.Hebrew)
        val said = CaptionsStopAnnouncer.stoppedText(status.title, status.detail)
        assertEquals(tr("הכתוביות נעצרו: %1. %2", "Captions stopped: %1. %2", listOf(title, tr("הקישו כדי לנסות שוב", "Tap to try again"))), said)
    }
}
