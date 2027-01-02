package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.AudioInputDescriptor
import com.arbelonson.ozen.core.AudioPortType
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.EnginePreparationProgress
import com.arbelonson.ozen.core.PipelineFailure
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CaptionStatusPlacementDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val previousLanguage = Localization.language
    private var taps = 0

    @After
    fun restore() {
        Localization.language = previousLanguage
    }

    private fun show(phase: PipelinePhase, language: UILanguage, scale: Float, interrupted: Boolean = false, external: Boolean = false) {
        compose.runOnUiThread {
            Localization.language = language
            val status = PhasePresentation(phase, null, interrupted, null)
            val direction = if (language.isRightToLeft) LayoutDirection.Rtl else LayoutDirection.Ltr
            compose.activity.setContent {
                val density = Density(LocalDensity.current.density, scale)
                CompositionLocalProvider(LocalDensity provides density, LocalLayoutDirection provides direction) {
                    OzenTheme(dark = true) {
                        Box(Modifier.width(if (external) 328.dp else 288.dp)) {
                            val mic = if (external) AudioInputDescriptor("usb", "Long microphone name".repeat(12), AudioPortType.Usb) else null
                            StatusLine(status, CaptionTheme.of(Theme.Dark, true), phase.isListening && !interrupted, mic) { taps++ }
                        }
                    }
                }
            }
        }
        compose.waitForIdle()
    }

    private fun assertSeparateRows() {
        val state = compose.onNodeWithTag(STATUS_STATE).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        val action = compose.onNodeWithTag(STATUS_BUTTON).assertIsDisplayed()
        val button = action.fetchSemanticsNode().boundsInRoot
        assertTrue("Status $state squeezed beside action $button", state.bottom < button.top)
        action.performClick()
        compose.runOnIdle { assertEquals(1, taps) }
    }

    @Test
    fun theWholeReasonFitsAtBothSizesInEveryLanguage() {
        for (language in UILanguage.entries) for (scale in listOf(1f, 2f)) {
            show(PipelinePhase.Listening, language, scale, interrupted = true)
            val status = PhasePresentation(PipelinePhase.Listening, null, true, null)
            val frame = compose.onNodeWithTag(STATUS_STATE).fetchSemanticsNode().boundsInRoot
            for (words in listOf(status.title, checkNotNull(status.detail))) {
                val node = compose.onNodeWithText(words, useUnmergedTree = true).assertIsDisplayed().fetchSemanticsNode()
                assertTrue("$language $words $frame", node.positionInRoot.y >= frame.top - 1 &&
                    node.positionInRoot.y + node.size.height <= frame.bottom + 1)
                assertEquals(node.size.width.toFloat(), node.boundsInRoot.width, 1f)
            }
        }
    }

    @Test
    fun faultsAndDownloadsShowAllWordsBeforeTheMicrophoneName() {
        val phases = listOf(
            PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.DownloadingModel, fraction = 0.42)),
            PipelinePhase.Failed(PipelineFailure(PipelineFailure.Kind.MicrophonePermissionDenied, "test")),
            PipelinePhase.Failed(PipelineFailure(PipelineFailure.Kind.TranscriptionStopped, "test")),
        )
        for (language in UILanguage.entries) for (scale in listOf(1f, 2f)) for (phase in phases) {
            show(phase, language, scale, external = true)
            val status = PhasePresentation(phase, null, false, null)
            for (words in listOfNotNull(status.title, status.detail)) {
                val text = compose.onNodeWithText(words, useUnmergedTree = true).assertIsDisplayed()
                val node = text.fetchSemanticsNode()
                assertEquals("$language $words", node.size.height.toFloat(), node.boundsInRoot.height, 1f)
                assertEquals("$language $words", node.size.width.toFloat(), node.boundsInRoot.width, 1f)
                val layouts = mutableListOf<androidx.compose.ui.text.TextLayoutResult>()
                text.performSemanticsAction(androidx.compose.ui.semantics.SemanticsActions.GetTextLayoutResult) { it(layouts) }
                val result = layouts.single()
                assertTrue("$language $scale $words ${result.size} ${result.multiParagraph.width} x ${result.multiParagraph.height}", !result.hasVisualOverflow)
            }
        }
    }

    @Test
    fun bothStatusLinesFitAbovePauseAtDoubleSize() {
        show(PipelinePhase.Listening, UILanguage.English, 2f)
        val hint = compose.onNodeWithText("Tap to pause", useUnmergedTree = true).assertIsDisplayed().fetchSemanticsNode()
        val state = compose.onNodeWithTag(STATUS_STATE).fetchSemanticsNode().boundsInRoot
        val bottom = hint.positionInRoot.y + hint.size.height
        assertTrue("Hint bottom $bottom outside $state, hint ${hint.boundsInRoot}", bottom <= state.bottom + 1)
        assertSeparateRows()
    }

    @Test
    fun aLongInterruptionKeepsTheButtonAtDoubleSize() {
        show(PipelinePhase.Listening, UILanguage.Russian, 2f, interrupted = true)
        assertSeparateRows()
    }

    @Test
    fun aCallExplanationUsesTheWholeRowInHebrew() {
        show(PipelinePhase.Listening, UILanguage.Hebrew, 1f, interrupted = true)
        assertSeparateRows()
    }

    @Test
    fun aLongContinueActionDoesNotCrowdThePausedStatus() {
        show(PipelinePhase.Paused, UILanguage.German, 1.3f)
        assertSeparateRows()
    }

    @Test
    fun longLabelsKeepFiveFullTargetsThatStayPutWhenSayChangesToStop() {
        val speaking = mutableStateOf(false)
        val microphone = AudioInputDescriptor("usb:lapel", "External mic".repeat(30), AudioPortType.Usb)
        compose.runOnUiThread {
            Localization.language = UILanguage.Ukrainian
            compose.activity.setContent {
                val density = Density(LocalDensity.current.density, 1.3f)
                CompositionLocalProvider(LocalDensity provides density) {
                    OzenTheme(dark = true) {
                        Box(Modifier.width(288.dp)) {
                            androidx.compose.foundation.layout.Column {
                                val phase = if (speaking.value) PipelinePhase.Paused else PipelinePhase.Listening
                                StatusLine(PhasePresentation(phase, null, false, pausedForSpeech = speaking.value), CaptionTheme.of(Theme.Dark, true), !speaking.value, microphone) {}
                                CaptionToolbar(
                                    speaking = speaking.value, hasLines = true,
                                    onHistory = {}, onSay = { speaking.value = !speaking.value },
                                    onClear = {}, onSettings = {},
                                )
                            }
                        }
                    }
                }
            }
        }
        fun bounds() = compose.onAllNodes(hasClickAction()).fetchSemanticsNodes().map { it.boundsInRoot }.sortedBy { it.left }
        val before = bounds()
        val minimum = with(compose.density) { 60.dp.roundToPx() }
        assertEquals(5, before.size)
        assertTrue("a touch target shrank below 60 dp: $before", before.all { it.width >= minimum && it.height >= minimum })
        val say = tr("להגיד", "Say")
        val stop = tr("עצירה", "Stop")
        compose.onNodeWithText(stop).assertDoesNotExist()
        compose.onNodeWithText(say).performClick()
        compose.onNodeWithText(stop).assertIsDisplayed()
        compose.onNodeWithText(say).assertDoesNotExist()
        assertEquals(before, bounds())
        compose.onNodeWithText(stop).performClick()
        compose.onNodeWithText(say).assertIsDisplayed()
        compose.onNodeWithText(stop).assertDoesNotExist()
        assertEquals(before, bounds())
    }

    @Test
    fun sidewaysStatusSpeaksTheFullExternalMicrophoneAtDoubleSize() {
        val name = "Conference room microphone on the far side of the table"
        compose.runOnUiThread {
            Localization.language = UILanguage.English
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(1f, 2f)) {
                    OzenTheme(dark = true) {
                        Box(Modifier.width(640.dp)) {
                            StatusLine(
                                PhasePresentation(PipelinePhase.Listening, null, false, null),
                                CaptionTheme.of(Theme.Dark, true), true,
                                AudioInputDescriptor("usb", name, AudioPortType.Usb),
                                sideways = true, tools = { CaptionToolbar(false, true, {}, {}, {}, {}) },
                            ) {}
                        }
                    }
                }
            }
        }
        val status = compose.onNodeWithTag(STATUS_STATE).fetchSemanticsNode().config
        assertEquals(name, status.getOrNull(androidx.compose.ui.semantics.SemanticsProperties.StateDescription))
    }
}
