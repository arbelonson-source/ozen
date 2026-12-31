package com.arbelonson.ozen

import android.os.Build
import android.os.ParcelFileDescriptor
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.SavedSegment
import com.arbelonson.ozen.core.SpeakerProfile
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptSessionRecord
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityCheckResult.AccessibilityCheckResultType
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityViewCheckResult
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.TranscriptSegment
import com.google.android.apps.common.testing.accessibility.framework.integrations.espresso.AccessibilityValidator
import java.io.File
import java.util.Locale
import java.util.UUID
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
class AccessibilityChecksDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val app = instrumentation.targetContext.applicationContext as OzenApplication
    private val store = TranscriptHistoryStore(File(app.filesDir, CaptionSession.HISTORY_FOLDER))
    private val seeded = mutableListOf<UUID>()
    private val savingBefore = app.settings.current.value.saveHistory
    private val speakersBefore = app.settings.current.value.speakerProfiles

    @After
    fun restore() {
        seeded.forEach(store::delete)
        app.settings.change {
            it.saveHistory = savingBefore
            it.speakerProfiles = speakersBefore
        }
    }

    private fun seedConversation() {
        val startedAt = System.currentTimeMillis() / 1_000.0 - 60
        val lines = (1..12).map { "Nice weather we are having" } + "Come back at 10:30 on Sunday"
        val record = TranscriptSessionRecord(
            startedAt = startedAt,
            endedAt = startedAt + 30,
            engine = TranscriptionEngineKind.HomeServer,
            modelVariant = "home server",
            inputName = null,
            segments = lines.mapIndexed { index, text -> SavedSegment(UUID.randomUUID(), text, null, null, startedAt + index, true) },
        )
        store.save(record)
        seeded += record.id
    }

    private fun seedSpeaker() {
        val print = FloatArray(512) { 0.1f }
        app.settings.change { it.speakerProfiles = listOf(SpeakerProfile(name = "Dana", embedding = print)) }
    }

    private fun waitFor(text: String) = compose.waitUntil(10_000) {
        compose.onAllNodesWithText(text, substring = true).fetchSemanticsNodes().isNotEmpty()
    }

    private fun check(screen: String) {
        assumeTrue("Compose controls reach the accessibility checks only on API 34 and newer", Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE)
        compose.waitForIdle()
        val validator = AccessibilityValidator().setRunChecksFromRootView(true)
        var results = emptyList<AccessibilityViewCheckResult>()
        compose.runOnUiThread { results = validator.checkAndReturnResults(compose.activity.window.decorView) }
        val found = results
            .filter { it.type == AccessibilityCheckResultType.ERROR || it.type == AccessibilityCheckResultType.WARNING }
        val report = found.joinToString("\n") { result ->
            val element = result.element
            "${result.type} ${result.sourceCheckClass.simpleName}: ${result.getMessage(Locale.US)} [${element?.className} text=${element?.text} description=${element?.contentDescription} bounds=${element?.boundsInScreen}]"
        }
        assertTrue("$screen has ${found.size} accessibility findings of ${results.size} results:\n$report", found.isEmpty())
    }

    private fun shell(command: String): String =
        ParcelFileDescriptor.AutoCloseInputStream(instrumentation.uiAutomation.executeShellCommand(command)).use { it.readBytes().decodeToString() }

    private fun atFontScale(scale: String, body: () -> Unit) {
        val before = shell("settings get system font_scale").trim().takeIf { it.toFloatOrNull() != null } ?: "1.0"
        try {
            shell("settings put system font_scale $scale")
            compose.waitUntil(10_000) { compose.activity.resources.configuration.fontScale == scale.toFloat() }
            compose.waitForIdle()
            body()
        } finally {
            shell("settings put system font_scale $before")
        }
    }

    @Test
    fun theCaptionScreenPassesTheAccessibilityChecks() {
        compose.onNodeWithText("Clear").assertDoesNotExist()
        check("the empty caption screen")
        val line = TranscriptSegment(UUID.randomUUID(), "Good morning", true, startTimestamp = 0.0, lastUpdateTimestamp = 1.0)
        try {
            compose.runOnUiThread {
                CaptionState.show(PipelinePhase.Listening, TranscriptionEngineKind.WhisperKit, false, null, listOf(line))
            }
            compose.onNodeWithText("Clear").assertIsEnabled().assertIsDisplayed()
            check("the caption screen with words")
        } finally {
            compose.runOnUiThread { CaptionState.clear() }
        }
    }

    @Test
    fun settingsPassesTheAccessibilityChecksWithASavedSpeaker() {
        seedSpeaker()
        compose.onNodeWithText("Settings").performClick()
        waitFor("Saved speakers")
        check("Settings")
        compose.onNodeWithText("Saved speakers").performScrollTo().performClick()
        compose.onNode(hasText("Dana") and hasClickAction()).performScrollTo()
        check("Settings scrolled to the saved speakers")
    }

    @Test
    fun historyAndAConversationWithNumbersPassTheAccessibilityChecks() {
        seedConversation()
        compose.onNodeWithText("History").performClick()
        waitFor("Nice weather we are having")
        check("History")
        compose.onNodeWithText("Nice weather we are having", substring = true).performClick()
        waitFor("Numbers mentioned")
        check("a conversation with numbers")
    }

    private fun assertFingerBig(label: String, matcher: androidx.compose.ui.test.SemanticsMatcher) {
        val bounds = compose.onNode(matcher).getUnclippedBoundsInRoot()
        assertTrue("$label is ${bounds.bottom - bounds.top} tall", bounds.bottom - bounds.top >= 48.dp)
    }

    private fun speakerRowAt(scale: String) = atFontScale(scale) {
        seedSpeaker()
        compose.onNodeWithText("Settings").performClick()
        waitFor("Saved speakers")
        compose.onNodeWithText("Saved speakers").performScrollTo().performClick()
        compose.onNode(hasText("Dana") and hasClickAction()).performScrollTo()
        assertFingerBig("the saved speaker's rename row", hasText("Dana") and hasClickAction())
    }

    private fun numbersRowAt(scale: String) = atFontScale(scale) {
        seedConversation()
        compose.onNodeWithText("History").performClick()
        waitFor("Nice weather we are having")
        compose.onNodeWithText("Nice weather we are having", substring = true).performClick()
        waitFor("Numbers mentioned")
        val heading = compose.onNodeWithText("Numbers mentioned")
        if (heading.fetchSemanticsNode().config.getOrNull(SemanticsActions.Expand) != null) {
            heading.performSemanticsAction(SemanticsActions.Expand)
        }
        val shortcut = hasTestTag("history-number-shortcut") and hasText("Come back at 10:30", substring = true) and hasClickAction()
        compose.onNode(shortcut).performScrollTo().assertIsDisplayed()
        assertFingerBig("the numbers mentioned row", shortcut)
    }

    @Test
    fun theSavedSpeakerRenameIsFingerBigAtNormalTextSize() = speakerRowAt("1.0")

    @Test
    fun theSavedSpeakerRenameIsFingerBigAtTheLargestTextSize() = speakerRowAt("2.0")

    @Test
    fun theNumbersRowIsFingerBigAtNormalTextSize() = numbersRowAt("1.0")

    @Test
    fun theNumbersRowIsFingerBigAtTheLargestTextSize() = numbersRowAt("2.0")
}
