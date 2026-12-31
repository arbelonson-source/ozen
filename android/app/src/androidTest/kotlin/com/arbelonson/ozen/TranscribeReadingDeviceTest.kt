package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertHasClickAction
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertTextEquals
import androidx.compose.ui.test.isDialog
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.FileModelChoice
import com.arbelonson.ozen.core.FileTranscription
import com.arbelonson.ozen.core.FileTranscriptionProblem
import com.arbelonson.ozen.core.HistorySave
import com.arbelonson.ozen.core.TranscribedLine
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.endMissingMessage
import com.arbelonson.ozen.ui.OzenTheme
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class TranscribeReadingDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private val model = FileModelChoice.toDownload(UILanguage.English)

    private fun show(state: FileTranscription, scale: Float): MutableState<FileTranscription> {
        val current = mutableStateOf(state)
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = scale),
                    LocalLayoutDirection provides LayoutDirection.Rtl,
                ) {
                    OzenTheme(dark = true, highContrast = true) {
                        Box(Modifier.requiredSize(340.dp, 660.dp)) { TranscribeScreen(app.transcriber, current.value, onClose = {}) }
                    }
                }
            }
        }
        return current
    }

    @Test
    fun stopQuestionStaysThroughProgressAndClosesWhenTheRecordingFinishes() {
        val working = FileTranscription.Working(
            "Talk.wav", UILanguage.English, model, FileTranscription.Working.Stage.Transcribing,
            0.8f, null, listOf(TranscribedLine(0.0, 2.0, "Welcome")),
        )
        val current = show(working, scale = 1f)
        compose.onNodeWithTag(TRANSCRIBE_CANCEL).performClick()
        compose.onNode(isDialog()).assertExists()
        compose.runOnIdle { current.value = working.copy(fraction = 0.95f) }
        compose.onNode(isDialog()).assertExists()
        compose.runOnIdle {
            current.value = FileTranscription.Done(working.name, working.language, model, working.lines, HistorySave.Off)
        }
        compose.onNode(isDialog()).assertDoesNotExist()
        compose.onNodeWithTag(TRANSCRIBE_LINE).assertIsDisplayed()
        compose.runOnIdle { current.value = working }
        compose.onNodeWithTag(TRANSCRIBE_CANCEL).assertIsDisplayed().performClick()
        compose.onNode(isDialog()).assertExists()
        compose.runOnIdle { current.value = FileTranscription.Failed(working.name, FileTranscriptionProblem.ModelFailed) }
        compose.onNode(isDialog()).assertDoesNotExist()
        compose.runOnIdle { current.value = working }
        compose.onNodeWithTag(TRANSCRIBE_CANCEL).assertIsDisplayed()
        compose.onNode(isDialog()).assertDoesNotExist()
    }

    @Test
    fun reducedMotionKeepsCancelAndTheWordsInPlaceWhenProgressBecomesKnown() {
        val previousMotion = ReducedMotion.isOn
        try {
            ReducedMotion.isOn = { true }
            val working = FileTranscription.Working(
                "Talk.wav", UILanguage.English, model, FileTranscription.Working.Stage.Transcribing,
                null, null, listOf(TranscribedLine(0.0, 2.0, "Welcome")),
            )
            val current = show(working, scale = 1f)
            fun position(tag: String) = compose.onNodeWithTag(tag).assertIsDisplayed().fetchSemanticsNode().positionInRoot
            val cancel = position(TRANSCRIBE_CANCEL)
            val line = position(TRANSCRIBE_LINE)
            val progress = compose.onNodeWithTag("transcribe-progress")
            val range = SemanticsProperties.ProgressBarRangeInfo
            progress.assert(SemanticsMatcher.expectValue(range, ProgressBarRangeInfo.Indeterminate))
            for (percent in listOf(9, 10, 100)) {
                val fraction = percent / 100f
                compose.runOnIdle { current.value = working.copy(fraction = fraction) }
                progress.assert(SemanticsMatcher.expectValue(range, ProgressBarRangeInfo(fraction, 0f..1f)))
                assertEquals(cancel.y, position(TRANSCRIBE_CANCEL).y, 1f)
                assertEquals(line.y, position(TRANSCRIBE_LINE).y, 1f)
            }
        } finally {
            ReducedMotion.isOn = previousMotion
        }
    }

    @Test
    fun accessibilityValueTracksProgressAndCompletionKeepsWordsAndSharingStill() {
        val previousMotion = ReducedMotion.isOn
        try {
            ReducedMotion.isOn = { false }
            val working = FileTranscription.Working(
                "Meeting.wav", UILanguage.English, model, FileTranscription.Working.Stage.Transcribing,
                0.10f, 90.0, listOf(TranscribedLine(0.0, 2.0, "Welcome")),
            )
            val current = show(working, scale = 1f)
            val progress = compose.onNodeWithTag("transcribe-progress").assertIsDisplayed()
            compose.mainClock.autoAdvance = false
            compose.runOnUiThread { current.value = working.copy(fraction = 0.86f) }
            compose.mainClock.advanceTimeBy(64)
            progress.assert(SemanticsMatcher.expectValue(SemanticsProperties.ProgressBarRangeInfo, ProgressBarRangeInfo(0.86f, 0f..1f)))
            compose.runOnUiThread {
                current.value = FileTranscription.Done(working.name, working.language, model, working.lines, HistorySave.Saved(UUID.randomUUID()))
            }
            compose.mainClock.advanceTimeBy(64)
            fun bounds(tag: String) = compose.onNodeWithTag(tag).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
            val line = bounds(TRANSCRIBE_LINE)
            val share = bounds(TRANSCRIBE_SHARE)
            compose.mainClock.advanceTimeBy(320)
            assertEquals(line, bounds(TRANSCRIBE_LINE))
            assertEquals(share, bounds(TRANSCRIBE_SHARE))
        } finally {
            compose.mainClock.autoAdvance = true
            ReducedMotion.isOn = previousMotion
        }
    }

    @Test
    fun longNameLeavesBothShareActionsAndTextInViewAndCanBeReadInFull() {
        val name = "Meeting at the community centre ".repeat(6) + "part two.wav"
        val lines = listOf(TranscribedLine(1.0, 2.0, "Welcome"))
        show(FileTranscription.Done(name, UILanguage.English, model, lines, HistorySave.Failed), scale = 2f)
        compose.onNodeWithTag(TRANSCRIBE_LINE).assertIsDisplayed()
        for (tag in listOf(TRANSCRIBE_SHARE, TRANSCRIBE_SUBTITLES)) {
            val action = compose.onNodeWithTag(tag).assertHasClickAction().assertHeightIsAtLeast(48.dp).assertIsDisplayed().fetchSemanticsNode()
            assertEquals(tag, action.size.height.toFloat(), action.boundsInRoot.height, 1f)
        }
        val heading = compose.onNodeWithTag("transcribe-name").assertTextEquals(name)
        val privacy = compose.onNodeWithTag("transcribe-privacy")
        val modelDetails = compose.onNodeWithText(model.displayName, substring = true)
        privacy.assertExists()
        modelDetails.assertDoesNotExist()
        heading.performSemanticsAction(SemanticsActions.Expand)
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText(name, useUnmergedTree = true).performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        assertTrue(layouts.single().lineCount > 1)
        assertFalse(layouts.single().hasVisualOverflow)
        compose.onNodeWithTag(TRANSCRIBE_LINE).assertIsDisplayed()
        modelDetails.assertExists()
        privacy.performScrollTo().assertIsDisplayed()
        heading.performSemanticsAction(SemanticsActions.Collapse)
        modelDetails.assertDoesNotExist()
        privacy.performScrollTo().assertIsDisplayed()
        compose.onNodeWithTag("transcribe-saved").performScrollTo().assertIsDisplayed().assertTextEquals(HistorySave.Failed.message)
    }

    @Test
    fun aSavedTranscriptWithAMissingEndingShowsTheWarningBeforeTheSaveConfirmation() {
        val history = HistorySave.Saved(UUID.randomUUID())
        val lines = listOf(TranscribedLine(65.0, 67.0, "Welcome"))
        val name = "מפגש במרכז הקהילתי ".repeat(8) + "part two.wav"
        show(FileTranscription.Done(name, UILanguage.English, model, lines, history, endMissing = true), scale = 1f)
        val warning = compose.onNodeWithTag("transcribe-end-missing").assertIsDisplayed().assertTextEquals(endMissingMessage).fetchSemanticsNode()
        val saved = compose.onNodeWithTag("transcribe-saved").assertTextEquals(history.message).fetchSemanticsNode()
        assertTrue(warning.positionInRoot.y + warning.size.height <= saved.positionInRoot.y)
    }

    @Test
    fun anInterruptedRecordingShowsBothTheSavedWordsAndTheCause() {
        val lines = listOf(TranscribedLine(1.0, 3.0, "Welcome"))
        val problem = FileTranscriptionProblem.ModelFailed
        val history = HistorySave.Saved(UUID.randomUUID())
        val partial = FileTranscription.Done(
            "Talk.wav", UILanguage.English, model, lines, history, endMissing = true, stoppedBy = problem,
        )
        show(partial, scale = 1f)
        compose.onNodeWithText(partial.title).assertIsDisplayed()
        compose.onNodeWithText("Welcome", useUnmergedTree = true).assertIsDisplayed()
        compose.onNodeWithTag("transcribe-end-missing").performScrollTo().assertIsDisplayed()
            .assertTextEquals("Turning the recording into text stopped partway, so the text ends early. ${problem.message}")
        compose.onNodeWithTag("transcribe-saved").performScrollTo().assertIsDisplayed().assertTextEquals(history.message)
    }

    @Test
    fun onlySettingsThatCanChangeAreAnnouncedAsButtons() {
        show(FileTranscription.Ready("Meeting.wav", UILanguage.English, model, listOf(model), model, 60.0, false), scale = 1f)
        compose.onNodeWithTag("transcribe-language").assertHasClickAction()
        compose.onNodeWithTag("transcribe-model").assert(SemanticsMatcher.keyNotDefined(SemanticsActions.OnClick))
    }

    @Test
    fun wordsLineUpAcrossTheHourInAnOppositeDirectionApp() {
        val early = TranscribedLine(65.0, 67.0, "Welcome")
        val late = TranscribedLine(3650.0, 3655.0, "Goodbye")
        show(FileTranscription.Done("Talk.wav", UILanguage.English, model, listOf(early, late), HistorySave.Off), scale = 1f)
        fun start(line: TranscribedLine) =
            compose.onNodeWithText(line.text, useUnmergedTree = true).assertIsDisplayed().fetchSemanticsNode().positionInRoot.x
        assertEquals(start(early), start(late), 1f)
    }
}
