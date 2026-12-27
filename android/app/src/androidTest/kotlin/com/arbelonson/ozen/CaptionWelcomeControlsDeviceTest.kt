package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.input.InputMode
import androidx.compose.ui.input.InputModeManager
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalInputModeManager
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertHeightIsAtLeast
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsFocused
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performKeyInput
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.pressKey
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import com.arbelonson.ozen.core.EnginePreparationProgress
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CaptionWelcomeControlsDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val previousLanguage = Localization.language
    private val look = CaptionTheme.of(Theme.Dark, true)

    @After
    fun restore() {
        Localization.language = previousLanguage
    }

    private fun show(width: Dp, scale: Float, highContrast: Boolean = false, content: @Composable () -> Unit) {
        compose.runOnUiThread {
            Localization.language = UILanguage.English
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, scale)) {
                    OzenTheme(dark = true, highContrast = highContrast) { Box(Modifier.width(width)) { content() } }
                }
            }
        }
    }

    @Test
    fun pauseAndContinueStayUnderTheSameFinger() {
        val listening = mutableStateOf(true)
        show(360.dp, 1f) {
            val phase = if (listening.value) PipelinePhase.Listening else PipelinePhase.Paused
            StatusLine(PhasePresentation(phase, null, false), look, listening.value) { listening.value = !listening.value }
        }
        val button = compose.onNodeWithTag(STATUS_BUTTON)
        val pause = button.assert(hasText("Pause captions")).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        button.performClick()
        val resume = button.assert(hasText("Continue captions")).assertIsDisplayed().fetchSemanticsNode().boundsInRoot
        assertEquals(pause, resume)
    }

    @Test
    fun pauseAndContinueKeepFocusAtDoubleTextSizeWithoutMotion() {
        val listening = mutableStateOf(true)
        val motion = ReducedMotion.isOn
        lateinit var input: InputModeManager
        var previousMode: InputMode? = null
        try {
            ReducedMotion.isOn = { true }
            show(280.dp, 2f) {
                input = LocalInputModeManager.current
                val phase = if (listening.value) PipelinePhase.Listening else PipelinePhase.Paused
                StatusLine(PhasePresentation(phase, null, false), look, listening.value) { listening.value = !listening.value }
            }
            previousMode = compose.runOnIdle { input.inputMode }
            compose.runOnIdle { input.requestInputMode(InputMode.Keyboard) }
            val button = compose.onNodeWithTag(STATUS_BUTTON)
            button.performSemanticsAction(SemanticsActions.RequestFocus)
            fun target(action: String, state: String) = button.assertIsDisplayed().assertIsFocused()
                .assert(hasText(action))
                .assert(SemanticsMatcher.expectValue(SemanticsProperties.StateDescription, state))
                .fetchSemanticsNode().boundsInRoot

            val pause = target("Pause captions", "Listening")
            button.performSemanticsAction(SemanticsActions.OnClick)
            val resume = target("Continue captions", "Paused")
            assertTrue(resume.contains(pause.center))
            button.performKeyInput { pressKey(Key.Enter) }
            assertEquals(pause, target("Pause captions", "Listening"))
        } finally {
            ReducedMotion.isOn = motion
            previousMode?.let { mode -> compose.runOnIdle { input.requestInputMode(mode) } }
        }
    }

    @Test
    fun tipsCanBeExpandedAndCollapsedWithTalkBack() {
        show(280.dp, 1.3f) { CaptionWelcomeHeader(CaptionScreenState(phase = PipelinePhase.Listening), look, compact = true) }
        val tips = compose.onNodeWithText("Tips").assertHeightIsAtLeast(48.dp)
        tips.assert(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Button))
        val details = compose.onNodeWithText("Press and hold a line", substring = true)
        details.assertDoesNotExist()
        tips.performSemanticsAction(SemanticsActions.Expand)
        details.assertIsDisplayed()
        tips.performSemanticsAction(SemanticsActions.Collapse)
        details.assertDoesNotExist()
    }

    @Test
    fun aNarrowPaneKeepsThePreparationHeadingInWholeWords() {
        val phase = PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.LoadingModel))
        show(144.dp, 2f) { CaptionWelcomeHeader(CaptionScreenState(phase = phase), look, compact = true) }
        val layouts = mutableListOf<TextLayoutResult>()
        compose.onNodeWithText("Preparing captions").performSemanticsAction(SemanticsActions.GetTextLayoutResult) { it(layouts) }
        assertEquals(2, layouts.single().lineCount)
        assertFalse(layouts.single().breaksAWord())
    }

    @Test
    fun listeningAndIdleHaveDifferentShapesWithoutColorOrMotion() {
        val phase = mutableStateOf<PipelinePhase>(PipelinePhase.Idle)
        val contrast = CaptionTheme.of(Theme.HighContrast, true)
        val motion = ReducedMotion.isOn
        try {
            ReducedMotion.isOn = { true }
            show(264.dp, 1f, highContrast = true) {
                Box(Modifier.padding(top = 40.dp)) {
                    Box(Modifier.testTag("welcome").background(contrast.background)) {
                        CaptionWelcomeHeader(CaptionScreenState(phase = phase.value), contrast, compact = false)
                    }
                }
            }
            // The outer quarter above the heading contains only the wave.
            fun waveRows(heading: String): Int {
                val panel = compose.onNodeWithTag("welcome")
                val top = panel.fetchSemanticsNode().boundsInRoot.top
                val bottom = compose.onNodeWithText(heading).fetchSemanticsNode().boundsInRoot.top
                val pixels = panel.captureToImage().toPixelMap()
                return (0 until (bottom - top).toInt()).count { y ->
                    (0 until pixels.width / 4).any { x -> pixels[x, y].red > 0.7f }
                }
            }
            val idle = waveRows("Captions will appear here.")
            compose.runOnIdle {
                phase.value = PipelinePhase.PreparingEngine(EnginePreparationProgress(EnginePreparationProgress.Stage.LoadingModel))
            }
            assertEquals("Preparing should keep the idle dots", idle, waveRows("Preparing captions"))
            compose.runOnIdle { phase.value = PipelinePhase.Listening }
            val listening = waveRows("Listening.")
            assertTrue("No idle dots were visible", idle > 0)
            assertTrue("Idle occupied $idle rows, listening occupied $listening", listening > idle * 3)
        } finally {
            ReducedMotion.isOn = motion
        }
    }
}
