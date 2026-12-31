package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Keyboard
import androidx.compose.material.icons.rounded.Stop
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.focusTarget
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PixelMap
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.test.assertIsNotFocused
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.ui.OzenColors
import com.arbelonson.ozen.ui.OzenTheme
import com.arbelonson.ozen.ui.ToolbarButton
import kotlin.math.abs
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ToolbarSelectionDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun reducedMotionShowsTheWholeStopHighlightImmediatelyInTheSameTarget() = checkStop(reduced = true)

    @Test
    fun theStopSymbolSettlesInPlaceWithoutDelayingTheAction() = checkStop(reduced = false)

    private fun checkStop(reduced: Boolean) {
        val previous = ReducedMotion.isOn
        val speaking = mutableStateOf(false)
        val backgroundFocus = FocusRequester()
        val colors = OzenColors.scheme(dark = true)
        try {
            ReducedMotion.isOn = { reduced }
            compose.runOnUiThread {
                compose.activity.setContent {
                    OzenTheme(dark = true) {
                        Box(
                            Modifier.fillMaxSize().background(colors.surfaceContainer)
                                .focusRequester(backgroundFocus).focusTarget(),
                            contentAlignment = Alignment.Center,
                        ) {
                            ToolbarButton(
                                icon = if (speaking.value) Icons.Rounded.Stop else Icons.Rounded.Keyboard,
                                label = if (speaking.value) "Stop" else "Say",
                                onClick = { speaking.value = false },
                                modifier = Modifier.width(96.dp),
                                selected = speaking.value,
                            )
                        }
                    }
                }
            }
            compose.runOnIdle { backgroundFocus.requestFocus() }
            val before = compose.onNodeWithText("Say").assertIsNotFocused().fetchSemanticsNode().boundsInRoot
            compose.mainClock.autoAdvance = false
            compose.runOnIdle { speaking.value = true }
            compose.mainClock.advanceTimeBy(32)
            val stop = compose.onNodeWithText("Stop").assertIsSelected().assertIsNotFocused()
            assertEquals(before, stop.fetchSemanticsNode().boundsInRoot)
            compose.onNodeWithText("Say").assertDoesNotExist()
            val first = stop.captureToImage().toPixelMap()
            fun width(pixels: PixelMap, color: Color): Int =
                (0 until pixels.height / 2).maxOf { y ->
                    (0 until pixels.width).count { x ->
                        val c = pixels[x, y]
                        abs(c.red - color.red) + abs(c.green - color.green) + abs(c.blue - color.blue) < 0.04f
                    }
                }
            val early = width(first, colors.onPrimary)
            assertTrue("Stop must already be visible", early >= with(compose.density) { 8.dp.roundToPx() })
            if (reduced) {
                val widest = width(first, colors.primary)
                assertTrue("Stop has only $widest pixels of highlight", widest >= with(compose.density) { 40.dp.roundToPx() })
            }
            // Stop is actionable during the entrance, even on a quick reversal.
            stop.performClick()
            compose.mainClock.advanceTimeBy(32)
            compose.onNodeWithText("Stop").assertDoesNotExist()
            assertEquals(before, compose.onNodeWithText("Say").fetchSemanticsNode().boundsInRoot)
            compose.runOnIdle { speaking.value = true }
            compose.mainClock.advanceTimeBy(224)
            val last = stop.captureToImage().toPixelMap()
            val settled = width(last, colors.onPrimary)
            if (reduced) {
                assertEquals(settled, early)
            } else {
                assertTrue("Stop went from $early to $settled", early < settled)
                assertTrue("The highlight should widen", width(first, colors.primary) < width(last, colors.primary))
            }
            assertEquals(before, stop.assertIsSelected().fetchSemanticsNode().boundsInRoot)
        } finally {
            ReducedMotion.isOn = previous
            compose.mainClock.autoAdvance = true
        }
    }
}
