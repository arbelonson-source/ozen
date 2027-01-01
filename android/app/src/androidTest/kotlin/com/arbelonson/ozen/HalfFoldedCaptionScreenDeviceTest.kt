package com.arbelonson.ozen

import android.graphics.Rect
import androidx.compose.ui.test.hasText
import androidx.compose.ui.test.junit4.createAndroidComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.window.layout.FoldingFeature
import androidx.window.testing.layout.FoldingFeature
import androidx.window.testing.layout.TestWindowLayoutInfo
import androidx.window.testing.layout.WindowLayoutInfoPublisherRule
import com.arbelonson.ozen.core.PipelinePhase
import com.arbelonson.ozen.core.TranscriptSegment
import com.arbelonson.ozen.core.TranscriptionEngineKind
import java.util.UUID
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.RuleChain
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class HalfFoldedCaptionScreenDeviceTest {
    private val publisher = WindowLayoutInfoPublisherRule()
    private val compose = createAndroidComposeRule<MainActivity>()

    @get:Rule
    val rules: RuleChain = RuleChain.outerRule(publisher).around(compose)

    private val app = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext as OzenApplication
    private val before = app.settings.current.value.copy()

    private val said = listOf(
        "Good morning, the doctor will see you in a few minutes",
        "Please bring the letter from the pharmacy",
        "Yes",
    )

    @Before
    fun keepTheButtonsUp() {
        app.settings.change { it.display = it.display.copy(autoHideControls = false) }
        val start = System.currentTimeMillis() / 1_000.0 - 60
        val lines = said.mapIndexed { index, text ->
            TranscriptSegment(UUID.randomUUID(), text, isCommitted = true, startTimestamp = start + index * 8, lastUpdateTimestamp = start + index * 8 + 6)
        }
        compose.runOnUiThread {
            CaptionState.clear()
            CaptionState.show(PipelinePhase.Listening, engine = TranscriptionEngineKind.WhisperKit, interruptedBySystem = false, scheduledRetry = null, segments = lines, listeningStartedAt = start, languageCode = "en")
        }
        compose.waitUntil(5_000) { compose.onAllNodes(hasText(said.last())).fetchSemanticsNodes().isNotEmpty() }
        compose.waitForIdle()
    }

    @After
    fun putTheScreenBack() {
        compose.runOnUiThread { CaptionState.clear() }
        app.settings.change { it.display = before.display }
    }

    private fun halfFold(orientation: FoldingFeature.Orientation, thickness: Int = 0): Rect {
        val feature = FoldingFeature(compose.activity, center = -1, size = thickness, state = FoldingFeature.State.HALF_OPENED, orientation = orientation)
        publisher.overrideWindowLayoutInfo(TestWindowLayoutInfo(listOf(feature)))
        compose.waitForIdle()
        return feature.bounds
    }

    private fun rowBounds(text: String): Rect {
        val node = compose.onAllNodes(hasText(text)).fetchSemanticsNodes().first()
        val bounds = node.boundsInWindow
        return Rect(bounds.left.toInt(), bounds.top.toInt(), bounds.right.toInt(), bounds.bottom.toInt())
    }

    @Test
    fun aHalfFoldedPhoneKeepsEveryCaptionLineOffTheHingeAndTheButtonsBelowIt() {
        val hinge = halfFold(FoldingFeature.Orientation.HORIZONTAL)
        compose.waitUntil(5_000) { rowBounds(said.last()).bottom <= hinge.top }
        for (line in said) {
            val row = rowBounds(line)
            assertTrue("a caption line crosses the hinge at ${hinge.top}: $row", row.bottom <= hinge.top)
        }
        val settings = compose.onAllNodes(hasText("Settings")).fetchSemanticsNodes().first().boundsInWindow
        assertTrue("the buttons start above the hinge's lower edge: $settings", settings.top >= hinge.bottom)
    }

    @Test
    fun aThickHorizontalHingeStaysClearOnBothSides() {
        val hinge = halfFold(FoldingFeature.Orientation.HORIZONTAL, 96)
        compose.waitUntil(5_000) { rowBounds(said.last()).bottom <= hinge.top }
        assertTrue(rowBounds(said.last()).height() > 0)
        assertTrue(rowBounds("Settings").top >= hinge.bottom)
    }

    @Test
    fun aFlatPhoneKeepsTheWholeScreenForTheCaptions() {
        val whole = compose.onAllNodes(hasText("Settings")).fetchSemanticsNodes().first().boundsInWindow
        val flat = FoldingFeature(compose.activity, center = -1, size = 0, state = FoldingFeature.State.FLAT, orientation = FoldingFeature.Orientation.HORIZONTAL)
        publisher.overrideWindowLayoutInfo(TestWindowLayoutInfo(listOf(flat)))
        compose.waitForIdle()
        val after = compose.onAllNodes(hasText("Settings")).fetchSemanticsNodes().first().boundsInWindow
        assertTrue("the buttons moved on a flat phone: $whole then $after", whole == after)
    }
}
