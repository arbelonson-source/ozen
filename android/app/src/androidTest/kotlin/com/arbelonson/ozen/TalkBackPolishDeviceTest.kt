package com.arbelonson.ozen

import android.net.Uri
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Surface
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.LayoutDirection
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.AwayAlertsNotice
import com.arbelonson.ozen.core.BatteryWarning
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import com.arbelonson.ozen.core.HomeServerUpdateNotice
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PhoneModelCatalog
import com.arbelonson.ozen.core.RecordingImport
import com.arbelonson.ozen.core.SavedSpeaker
import com.arbelonson.ozen.core.SavingTroubleNotice
import com.arbelonson.ozen.core.SpeakerProfile
import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import java.util.UUID
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized

@RunWith(Parameterized::class)
class TalkBackPolishDeviceTest(private val language: UILanguage) {
    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun languages() = listOf(UILanguage.English, UILanguage.Hebrew)
    }

    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private val languageBefore = Localization.language
    private val rightToLeft get() = language.isRightToLeft

    @After
    fun restore() {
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

    private fun walk(screens: MutableList<List<TalkBackStop>> = mutableListOf()): List<TalkBackStop> {
        compose.waitForIdle()
        val seen = LinkedHashMap<String, TalkBackStop>()
        var last = ""
        for (turn in 0 until 12) {
            val stops = TalkBackWalk.stops()
            val now = stops.joinToString { "${it.label}@${it.bounds.top}" }
            if (now == last) break
            last = now
            screens += stops
            stops.forEach { seen.putIfAbsent(it.label, it) }
            if (!TalkBackWalk.scrollForward()) break
            compose.waitForIdle()
        }
        return seen.values.toList()
    }

    private fun assertDeleteReadOnce(label: String) {
        val screens = mutableListOf<List<TalkBackStop>>()
        val stops = walk(screens)
        val words = listOf("Delete", "מחיקה", "מחיקת")
        val seen = screens.map { screen -> screen.map { it.label }.filter { said -> words.any { it in said } } }
        val once = seen.any { it.isNotEmpty() } && seen.all { it.isEmpty() || it == listOf(label) }
        assertTrue("Delete is not one stop saying \"$label\" in $language: $seen\n${TalkBackWalk.describe(stops)}", once)
    }

    private fun List<TalkBackStop>.assertSays(label: String) =
        assertTrue("nothing says exactly \"$label\" in $language:\n${TalkBackWalk.describe(this)}", any { it.label == label })

    private fun List<TalkBackStop>.assertHeading(title: String) {
        val stop = firstOrNull { title in it.label } ?: throw AssertionError("nothing says \"$title\" in:\n${TalkBackWalk.describe(this)}")
        assertTrue("\"$title\" is not a heading in $language:\n${TalkBackWalk.describe(this)}", stop.heading)
    }

    @Test
    fun deleteBesideASavedSpeakerSaysWhoOnce() {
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
        assertDeleteReadOnce(tr("מחיקת %1", "Delete %1", listOf("Dana")))
    }

    @Test
    fun deleteBesideADownloadedModelSaysWhichOnce() {
        val base = PhoneModelCatalog.byFile("ggml-base-q5_1.bin")!!
        val models = FakePhoneModels(app.settings).also { it.installed.value = setOf(base.file) }
        // The model in use has no Delete, and on a phone measured as slow that is Base.
        val settings = app.settings.current.value.copy().also {
            it.languageCode = "he"
            it.phoneModelFile = null
            it.forgetMeasuredSpeed()
        }
        page { PhoneModelPicker(settings, models, chooseBestAfterTest = false) }
        assertDeleteReadOnce(tr("מחיקת המודל ״⁨%1⁩״", "Delete model “%1”", listOf(base.displayName)))
    }

    @Test
    fun diagnosticsNamesTheModelAndTheLanguageAndTheReportKeepsTheirCodes() {
        val variant = "large-v3-v20240930_626MB"
        fun chosen(facts: DiagnosticsFacts) = facts.copy(
            settings = facts.settings.copy().also {
                it.whisperModelVariant = variant
                it.languageCode = "he"
            },
        )
        val source = object : DiagnosticsSource by app.captions {
            override fun diagnostics(journal: DiagnosticsJournal?) = chosen(app.captions.diagnostics(journal))
        }
        show { DiagnosticsScreen(source, onClose = {}) }
        val stops = walk()
        val model = PhoneModelCatalog.all.first { it.variant == variant }.displayName
        stops.assertSays(tr("מודל Whisper", "Whisper model") + ", " + model)
        stops.assertSays(tr("שפה", "Language") + ", " + tr("עברית", "Hebrew"))
        val report = DiagnosticsReport.text(source.diagnostics())
        assertTrue(report, "model: $variant lang: he" in report)
    }

    @Test
    fun theTitleOfNamingASpeakerIsAHeading() {
        show { NameSpeakerDialog("Good evening", hasVoice = true, savedNames = listOf("Dana"), onSave = { _, _ -> true }, onDismiss = {}, languageCode = "en") }
        walk().assertHeading(tr("שם לדובר", "Name the speaker"))
    }

    @Test
    fun theQuestionBeforeRenamingEverywhereIsAHeading() {
        show { NameSpeakerDialog("Good evening", hasVoice = true, savedNames = listOf("Dana"), onSave = { _, _ -> true }, onDismiss = {}, renames = { "Dana" }, languageCode = "en") }
        compose.onNode(hasSetTextAction()).performTextInput("Noa")
        compose.onNode(hasSetTextAction()).performImeAction()
        walk().assertHeading(tr("לשנות את ״%1״ ל־״%2״ בכל מקום, גם בשיחות השמורות?", "Change “%1” to “%2” everywhere, also in saved conversations?", listOf("Dana", "Noa")))
    }

    @Test
    fun theTitleOfFixingAWordIsAHeading() {
        show { FixWordDialog("Dina is here", "en", emptyList(), onSave = { _, _, _ -> }, onDismiss = {}) }
        walk().assertHeading(tr("תיקון מילה", "Fix a word"))
    }

    @Test
    fun theNoticeTitlesAboveTheCaptionsAreHeadings() {
        val dropped = tr("המיקרופון נותק", "Microphone unplugged")
        val end = System.currentTimeMillis() / 1_000.0 - 1_830.0
        val recent = TranscriptSessionSummary(
            id = UUID.randomUUID(), startedAt = end - 60.0, endedAt = end, segmentCount = 3,
            preview = "See you on Tuesday", engine = TranscriptionEngineKind.WhisperKit,
        )
        var titles = emptyList<String>()
        page {
            titles = listOf(
                SavingTroubleNotice.titleFor(false),
                dropped,
                EmergencyChannelNotice.title(EmergencyChannelNotice.Warning.Off),
                AwayAlertsNotice.title(),
                HomeServerUpdateNotice.title(),
                "19%",
            )
            SavingTroubleBanner(settingsUnreadable = false, onlyUnreadable = false, onDismiss = {})
            MicrophoneDropBanner(dropped, "The phone is listening", onChooseMicrophone = {}, onDismiss = {})
            EmergencyChannelBanner(EmergencyChannelNotice.Warning.Off) {}
            AwayAlertsBlockedBanner {}
            HomeComputerOutOfDateBanner("192.168.1.20", onHelp = {}, onDismiss = {}, talkBack = false)
            BatteryBanner(BatteryWarning.Low(19), onDismiss = {})
            RecentConversationCard(recent, CaptionTheme.of(Theme.Dark, systemDark = true), "en", onOpen = {}, onDismiss = {})
        }
        val stops = walk()
        titles.forEach { stops.assertHeading(it) }
        stops.assertHeading("See you on Tuesday")
    }
}
