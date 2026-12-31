package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.MutableState
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.SemanticsMatcher
import androidx.compose.ui.test.assert
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.getUnclippedBoundsInRoot
import androidx.compose.ui.test.hasImeAction
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performSemanticsAction
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import com.arbelonson.ozen.core.DisplayPreferences.Theme
import com.arbelonson.ozen.core.Localization
import com.arbelonson.ozen.core.UILanguage
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class SayComposerDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val previousLanguage = Localization.language
    private val previousMotion = ReducedMotion.isOn
    private val additions = mutableListOf<String>()
    private val spoken = mutableListOf<String>()
    private val speaking = mutableStateOf(false)

    @After
    fun restore() {
        compose.mainClock.autoAdvance = true
        ReducedMotion.isOn = previousMotion
        Localization.language = previousLanguage
    }

    private fun show(text: String = "", draft: MutableState<String> = mutableStateOf(text)) {
        compose.runOnUiThread {
            Localization.language = UILanguage.English
            compose.activity.setContent {
                CompositionLocalProvider(LocalDensity provides Density(LocalDensity.current.density, 1.5f)) {
                    OzenTheme(dark = true) {
                        Box(
                            Modifier.wrapContentSize(Alignment.TopStart)
                                .size(320.dp, 256.dp)
                                .consumeWindowInsets(WindowInsets.safeDrawing),
                        ) {
                            SayScreen(
                                draft = draft.value, onDraft = { draft.value = it }, speaking = speaking.value, phrases = listOf("Hello"),
                                canSay = { true }, onSpeak = { speaking.value = true; spoken.add(it) }, onStop = { speaking.value = false },
                                onAddPhrase = { additions.add(it) }, onRemovePhrase = {},
                                onRestorePhrase = { _, _ -> }, onMovePhrase = { _, _ -> }, onRestorePhrases = {},
                                phrasesAreDefault = false, look = CaptionTheme.of(Theme.Dark, true),
                                captionSize = 30.0, onClose = {},
                            )
                        }
                    }
                }
            }
        }
    }

    @Test
    fun aLongDraftLeavesPlaybackWithinReachInTheSpaceAboveTheKeyboard() {
        val draft = "First\nSecond\nThird\nFourth\nLast"
        show(draft)
        for (label in listOf("Play", "Stop")) {
            val visible = compose.onNodeWithText(label).fetchSemanticsNode().boundsInRoot
            assertTrue("$label clipped to $visible", visible.height >= with(compose.density) { 47.dp.toPx() })
        }
        val fullScreen = compose.onNodeWithText("Full screen, big letters")
        val before = fullScreen.getUnclippedBoundsInRoot()
        compose.onNode(hasImeAction(ImeAction.Send)).performImeAction()
        val replay = compose.onNodeWithContentDescription("Play again: $draft").getUnclippedBoundsInRoot()
        val save = compose.onNodeWithContentDescription("Add to quick phrases").getUnclippedBoundsInRoot()
        assertTrue("Save $save lost halfway down the reply $replay", save.top <= replay.top + 8.dp)
        assertEquals(before, fullScreen.getUnclippedBoundsInRoot())
        compose.runOnIdle { assertEquals(listOf(draft), spoken) }
    }

    @Test
    fun sendSpeaksTheWordTheKeyboardCorrectedInTheSameMoment() {
        val draft = mutableStateOf("See you tomorow")
        show(draft = draft)
        val field = compose.onNode(hasImeAction(ImeAction.Send)).fetchSemanticsNode().config
        // Both reach the field before the screen is drawn again, as from the keyboard.
        compose.runOnUiThread {
            field[SemanticsActions.SetText].action!!(AnnotatedString("See you tomorrow"))
            field[SemanticsActions.OnImeAction].action!!()
        }
        compose.runOnIdle {
            assertEquals(listOf("See you tomorrow"), spoken)
            assertEquals("See you tomorrow", draft.value)
        }
    }

    @Test
    fun stopWorksWhileTheReplyIsAppearingAndTheTargetsStayPut() {
        ReducedMotion.isOn = { false }
        show("Yes")
        val play = compose.onNodeWithText("Play")
        val stop = compose.onNodeWithText("Stop")
        val playBounds = play.getUnclippedBoundsInRoot()
        val stopBounds = stop.getUnclippedBoundsInRoot()
        compose.mainClock.autoAdvance = false
        play.performSemanticsAction(SemanticsActions.OnClick)
        compose.mainClock.advanceTimeBy(64)
        stop.assertIsEnabled()
        assertEquals(stopBounds, stop.getUnclippedBoundsInRoot())
        compose.onNodeWithContentDescription("Stop speaking").performSemanticsAction(SemanticsActions.OnClick)
        compose.mainClock.advanceTimeBy(64)
        stop.assertIsNotEnabled()
        assertEquals(playBounds, play.getUnclippedBoundsInRoot())
        compose.onNodeWithContentDescription("Play again: Yes").performSemanticsAction(SemanticsActions.OnClick)
        compose.mainClock.advanceTimeBy(64)
        stop.assertIsEnabled()
        compose.runOnIdle { assertEquals(listOf("Yes", "Yes"), spoken) }
    }

    @Test
    fun reducedMotionShowsTheFullStopOutlineFromTheFirstFrame() {
        ReducedMotion.isOn = { true }
        show("Yes")
        val stop = compose.onNodeWithText("Stop")
        val band = with(compose.density) { 4.dp.roundToPx() }
        fun edgeBrightness(): Float {
            val pixels = stop.captureToImage().toPixelMap()
            return (0 until band).maxOf { y -> pixels[pixels.width / 2, y].luminance() }
        }
        val idle = edgeBrightness()
        compose.mainClock.autoAdvance = false
        compose.runOnUiThread { speaking.value = true }
        compose.mainClock.advanceTimeBy(32)
        val first = edgeBrightness()
        compose.mainClock.advanceTimeBy(400)
        val settled = edgeBrightness()
        assertTrue("No active outline: $idle to $settled", settled > idle + 0.1f)
        assertEquals(settled, first, 0.02f)
    }

    @Test
    fun aDuplicateStaysEditableAndTheKeyboardOnlyAddsTheCorrectedPhrase() {
        show()
        compose.onNodeWithText("Edit").performScrollTo().performClick()
        val editor = compose.onNode(hasImeAction(ImeAction.Done))
        editor.performScrollTo().performTextInput(" Hello ")
        val add = compose.onNodeWithContentDescription("Add")
        add.assertIsNotEnabled()
        compose.onNodeWithText("“Hello” is already in the list.")
            .assert(SemanticsMatcher.expectValue(SemanticsProperties.LiveRegion, LiveRegionMode.Polite))
        editor.performImeAction()
        editor.assert(hasText(" Hello "))
        editor.performTextReplacement("Hello again")
        add.assertIsEnabled()
        editor.performImeAction()
        compose.runOnIdle { assertEquals(listOf("Hello again"), additions) }
    }
}
