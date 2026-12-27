package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.arbelonson.ozen.ui.OzenTheme
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class CaptionControlMotionDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    private val previousMotion = ReducedMotion.isOn

    @After
    fun restore() {
        compose.mainClock.autoAdvance = true
        ReducedMotion.isOn = previousMotion
    }

    private fun checkTransition(reduced: Boolean) {
        val hidden = mutableStateOf(false)
        compose.runOnUiThread {
            ReducedMotion.isOn = { reduced }
            compose.activity.setContent {
                OzenTheme(dark = true) {
                    Box(Modifier.width(280.dp).testTag("slot")) {
                        CaptionControlsVisibility(hidden.value, onReveal = { hidden.value = false }) {
                            Box(Modifier.height(144.dp).width(280.dp))
                        }
                    }
                }
            }
        }
        val slot = compose.onNodeWithTag("slot")
        val expanded = slot.fetchSemanticsNode().size.height
        val collapsed = with(compose.density) { 48.dp.roundToPx() }
        compose.mainClock.autoAdvance = false
        fun heights(hide: Boolean): List<Int> {
            compose.runOnUiThread { hidden.value = hide }
            return List(12) {
                compose.mainClock.advanceTimeBy(32)
                slot.fetchSemanticsNode().size.height
            }
        }
        val hiding = heights(true)
        val revealing = heights(false)
        assertEquals(collapsed, hiding.last())
        assertEquals(expanded, revealing.last())
        assertTrue(hiding.zipWithNext().all { (a, b) -> a >= b } && hiding.first() <= expanded)
        assertTrue(revealing.zipWithNext().all { (a, b) -> a <= b } && revealing.first() >= collapsed)
        if (reduced) {
            assertEquals(collapsed, hiding.first())
            assertEquals(expanded, revealing.first())
        }
    }

    @Test fun controlsNeverPushTheCaptionsBackOnTheirWayOutOrIn() = checkTransition(reduced = false)

    @Test fun reducedMotionSkipsBothTransitions() = checkTransition(reduced = true)

    @Test
    fun onlyTheHingeSideNeedsExtraRoomForCaptionMarksEvenInRtl() {
        val left = mutableStateOf(72.dp)
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                    val fold = FoldPlacement(left.value, 72.dp - left.value, 0.dp, 0.dp, 0.dp, null)
                    Box(Modifier.size(280.dp, 48.dp).testTag("frame")) {
                        Box(Modifier.fillMaxSize().captionContentPadding(fold)) {
                            Box(Modifier.fillMaxSize().testTag("lines"))
                        }
                    }
                }
            }
        }
        fun insets() = with(compose.density) {
            val frame = compose.onNodeWithTag("frame").fetchSemanticsNode().boundsInRoot
            val lines = compose.onNodeWithTag("lines").fetchSemanticsNode().boundsInRoot
            (lines.left - frame.left).toDp().value to (frame.right - lines.right).toDp().value
        }
        val first = insets()
        assertEquals(88f, first.first, 0.6f)
        assertEquals(8f, first.second, 0.6f)
        compose.runOnIdle { left.value = 0.dp }
        val second = insets()
        assertEquals(8f, second.first, 0.6f)
        assertEquals(88f, second.second, 0.6f)
    }
}
