package com.arbelonson.ozen

import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.toPixelMap
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.assertIsNotSelected
import androidx.compose.ui.test.assertIsSelected
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performImeAction
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.performTextInput
import androidx.compose.ui.unit.LayoutDirection
import com.arbelonson.ozen.core.HistoryRetention
import com.arbelonson.ozen.core.TranscriptHistoryStore
import com.arbelonson.ozen.core.TranscriptSessionSummary
import com.arbelonson.ozen.core.TranscriptionEngineKind
import com.arbelonson.ozen.core.tr
import com.arbelonson.ozen.ui.OzenTheme
import java.util.UUID
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class HistoryBrowseDeviceTest {
    @get:Rule
    val compose = createAndroidComposeRule<MainActivity>()

    @Test
    fun searchLensFollowsReadingDirectionWithoutResizingAndRestsInTheSamePlaceWithoutMotion() {
        val travel = mutableFloatStateOf(0f)
        val direction = mutableStateOf(LayoutDirection.Rtl)
        val still = mutableStateOf(false)
        compose.runOnUiThread {
            compose.activity.setContent {
                CompositionLocalProvider(LocalLayoutDirection provides direction.value) {
                    Box(Modifier.testTag("lens")) {
                        HistorySearchIllustration(if (still.value) null else travel)
                    }
                }
            }
        }
        val art = compose.onNodeWithTag("lens")
        val size = art.fetchSemanticsNode().size
        fun lensCenter(): Float {
            val pixels = art.captureToImage().toPixelMap()
            assertEquals(size, art.fetchSemanticsNode().size)
            val yellow = (0 until pixels.width).filter { x ->
                val color = pixels[x, pixels.height / 2]
                color.red > 0.9f && color.green > 0.7f && color.blue < 0.4f
            }
            assertTrue(yellow.isNotEmpty())
            return (yellow.first() + yellow.last()) / (2f * pixels.width)
        }
        val start = lensCenter()
        compose.runOnIdle { travel.floatValue = 1f }
        val end = lensCenter()
        assertTrue(start - end > 0.18f)
        compose.runOnIdle { still.value = true }
        assertEquals(end, lensCenter(), 0.01f)
        compose.runOnIdle { direction.value = LayoutDirection.Ltr }
        assertEquals(1f - end, lensCenter(), 0.03f)
    }

    @Test
    fun showAllConversationsResetsTheSpeakerAndTheWordsTogether() {
        val now = System.currentTimeMillis() / 1_000.0
        fun session(speaker: String, text: String) = TranscriptSessionSummary(
            id = UUID.randomUUID(), startedAt = now, endedAt = null, segmentCount = 1,
            preview = text, engine = TranscriptionEngineKind.HomeServer, speakerNames = listOf(speaker),
        )
        val rows = listOf(session("Noa", "Library"), session("Dana", "Clinic"))
        compose.runOnUiThread {
            val app = compose.activity.application as OzenApplication
            val conversations = object : SavedConversations by app.captions.savedConversations {
                override suspend fun historyForDisplay(query: String) =
                    TranscriptHistoryStore.Listing(rows.filter { it.preview.contains(query) }, null, 0)

                override fun sizeOnDisk() = 0L
            }
            compose.activity.setContent {
                OzenTheme(dark = true) {
                    HistoryScreen(conversations, true, HistoryRetention.Forever, false, false, 30.0, onClose = {}, languageCode = "en")
                }
            }
        }
        val noa = "speakerChip:Noa"
        compose.waitUntil(5_000) { compose.onAllNodesWithTag(noa).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithTag(noa).performClick().assertIsSelected()
        compose.onNode(hasSetTextAction()).performTextInput("Clinic")
        compose.onNode(hasSetTextAction()).performImeAction()
        val showAll = tr("הצגת כל השיחות", "Show all conversations")
        val deleteAll = tr("מחיקת הכול", "Delete all")
        compose.waitUntil(5_000) { compose.onAllNodesWithText(showAll).fetchSemanticsNodes().isNotEmpty() }
        compose.onNodeWithText(deleteAll).assertIsNotEnabled()
        compose.onNodeWithText(showAll).performScrollTo().performClick()
        compose.waitUntil(5_000) {
            compose.onAllNodesWithText(showAll).fetchSemanticsNodes().isEmpty() &&
                compose.onAllNodesWithTag(noa).fetchSemanticsNodes().isNotEmpty()
        }
        compose.onNodeWithTag(noa).assertIsNotSelected()
        compose.onNodeWithTag("speakerChip:Dana").assertIsNotSelected()
        compose.onNodeWithContentDescription(tr("ניקוי", "Clear")).assertDoesNotExist()
        compose.onNodeWithText(showAll).assertDoesNotExist()
        compose.onNodeWithText(deleteAll).assertIsEnabled()
    }
}
