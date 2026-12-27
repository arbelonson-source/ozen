package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.requiredSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.isHeading
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.arbelonson.ozen.core.FileModelChoice
import com.arbelonson.ozen.core.FileTranscription
import com.arbelonson.ozen.core.HistorySave
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.TranscribedLine
import com.arbelonson.ozen.core.TranscriptFormats
import com.arbelonson.ozen.core.TranscriptionProgress
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.title
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class TranscribeLayoutDeviceTest {
    @get:Rule val compose = createAndroidComposeRule<MainActivity>()

    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private val model = FileModelChoice.toDownload(UILanguage.English)
    private var previousLanguage: UILanguage? = null

    @After
    fun restoreLanguage() {
        compose.runOnUiThread { previousLanguage?.let { Localization.language = it } }
    }

    private fun show(state: FileTranscription) {
        compose.runOnUiThread {
            if (previousLanguage == null) previousLanguage = Localization.language
            Localization.language = UILanguage.English
            compose.activity.setContent {
                CompositionLocalProvider(
                    LocalDensity provides Density(LocalDensity.current.density, fontScale = 2f),
                    LocalLayoutDirection provides LayoutDirection.Rtl,
                ) {
                    OzenTheme(dark = true) {
                        Box(Modifier.requiredSize(280.dp, 600.dp)) { TranscribeScreen(app.transcriber, state, onClose = {}) }
                    }
                }
            }
        }
    }

    @Test
    fun languageValueMovesBelowItsLabelWhenTheyCannotFitTogether() {
        val language = UILanguage.Ukrainian
        show(FileTranscription.Ready("Talk.wav", language, model, listOf(model), model, 60.0, false))
        val label = compose.onNodeWithText("Language", useUnmergedTree = true).fetchSemanticsNode()
        val value = compose.onNodeWithText(language.nativeName, useUnmergedTree = true).fetchSemanticsNode()
        assertTrue(value.positionInRoot.y >= label.positionInRoot.y + label.size.height - 1)
        compose.onNodeWithTag("transcribe-language").performScrollTo().performClick()
        compose.onNodeWithText("Language of the recording").assertIsDisplayed()
    }

    @Test
    fun longFileNameLeavesProgressAndCancelWithinReach() {
        val stage = FileTranscription.Working.Stage.Transcribing
        val name = "Talk at the community centre ".repeat(8) + ".wav"
        show(FileTranscription.Working(name, UILanguage.English, model, stage, 0.427f, 90.0, emptyList()))
        compose.onNode(hasText(stage.title) and isHeading()).assertIsDisplayed()
        compose.onNodeWithTag("transcribe-progress").assertIsDisplayed()
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.ProgressBarRangeInfo, ProgressBarRangeInfo(0.42f, 0f..1f)))
            .assert(hasText(TranscriptionProgress.timeLeftText(90.0), substring = true))
        compose.onNodeWithTag(TRANSCRIBE_CANCEL).performScrollTo().assertIsDisplayed().performClick()
        compose.onNodeWithText("Keep going").assertIsDisplayed()
    }

    @Test
    fun largeEnglishWordsUseTheWholeLineUnderTheirTimeEvenInARightToLeftApp() {
        val line = TranscribedLine(3650.0, 3652.0, "Good morning")
        show(FileTranscription.Done("Talk.wav", UILanguage.English, model, listOf(line), HistorySave.Off))
        val row = compose.onNodeWithTag(TRANSCRIBE_LINE).assertIsDisplayed().fetchSemanticsNode()
        val time = compose.onNodeWithText(TranscriptFormats.clock(line.startSeconds), useUnmergedTree = true).fetchSemanticsNode()
        val words = compose.onNodeWithText(line.text, useUnmergedTree = true).fetchSemanticsNode()
        assertEquals(row.positionInRoot.x, time.positionInRoot.x, 1f)
        assertTrue(words.positionInRoot.y >= time.positionInRoot.y + time.size.height - 1)
        assertEquals(row.size.width, words.size.width)
    }
}
